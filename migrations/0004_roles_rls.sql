-- Salty 0004: database roles and row-level security, so the consent gate is enforced, not advisory.
-- Follows "The contract" in the workspace docs/next-72h.md (who is calling; records each role may
-- read or write). Where the contract was ambiguous the stricter reading was taken; each one is
-- marked "STRICT:" below and listed in NIGHT_REPORT.md.
--
-- Roles (cluster-wide, all NOLOGIN group roles; a login role is made a member of exactly one):
--   salty_owner          owns every table, view and function; runs migrations; bypasses RLS as owner.
--   salty_tools_teacher  pacifica-tools for a teacher (stdio on the teacher laptop / Tailscale tag teacher).
--   salty_tools_student  pacifica-tools for a student (Tailscale tag student + laptop certificate).
--   salty_agent          night and scheduled agents, acting for the teacher who owns them.
--
-- Session identity: per transaction, pacifica-tools runs
--   set local salty.person_id = '<uuid>';
-- current_person_id() reads it. Unset or empty means null, and every policy then returns nothing.
-- For salty_agent the person id is the teacher the agent acts for.
--
-- Consent: every per-student read checks consent_allows(subject, purpose) for a fixed purpose per
-- table (mastery, moments, locker_sync). salty_agent also needs ai_processing, because an agent
-- sends what it reads to a model. Rows about people with no purpose of their own (person, roster,
-- consent_grant) still pass the pilot half of the gate: a real person is invisible while the pilot
-- is closed.

-- ======================================================= roles
do $$
declare r text;
begin
  foreach r in array array['salty_owner', 'salty_tools_teacher', 'salty_tools_student', 'salty_agent'] loop
    if not exists (select 1 from pg_roles where rolname = r) then
      execute format('create role %I nologin', r);
    end if;
  end loop;
end $$;

-- ======================================================= session identity
create function current_person_id() returns uuid language sql stable as
$$ select nullif(current_setting('salty.person_id', true), '')::uuid $$;
comment on function current_person_id() is
  'The person pacifica-tools is acting for (set local salty.person_id). Null when unset; a malformed id is an error.';

-- ======================================================= the gate sees everything
-- The gate and its helpers run as salty_owner (security definer) so RLS can never hide a newer
-- denial from them, and so policies can call them without recursion.
alter function pilot_is_open() security definer set search_path = public, pg_temp;
alter function consent_allows(uuid, text) security definer set search_path = public, pg_temp;
alter function flag_enabled(text) security definer set search_path = public, pg_temp;
alter function is_staff(uuid) security definer set search_path = public, pg_temp;

-- Startup check for student callers (pacifica-tools verifyCaller), the student twin of is_staff():
-- in the record, and an active student role or an active roster row.
create function is_active_student(p uuid) returns boolean
language sql stable security definer set search_path = public, pg_temp as $$
  select exists (
    select 1 from person pr where pr.id = p and pr.archived_at is null and (pr.is_sample or pilot_is_open()) and (
      exists (select 1 from role_assignment where person_id = pr.id and role = 'student'
                and starts_on <= current_date and (ends_on is null or ends_on >= current_date))
      or exists (select 1 from section_roster r join section s on s.id = r.section_id
                  where r.student_person_id = pr.id and s.archived_at is null
                    and (r.dropped_on is null or r.dropped_on > current_date))))
$$;

-- ======================================================= scope helpers (used by policies)
-- "Active" roster row: not dropped, or dropped in the future. added_on is not checked, because
-- spring 2027 rosters are entered before the term starts.

-- A person is in the record: exists, not archived, and the pilot is open or they are a fictional sample.
create function in_record(p uuid) returns boolean
language sql stable security definer set search_path = public, pg_temp as $$
  select exists (select 1 from person
                 where id = p and archived_at is null and (is_sample or pilot_is_open()))
$$;

create function teaches_section(p_section uuid) returns boolean
language sql stable security definer set search_path = public, pg_temp as $$
  select is_staff(current_person_id()) and exists (
    select 1 from section
    where id = p_section and teacher_person_id = current_person_id() and archived_at is null)
$$;

create function teaches_course(p_course uuid) returns boolean
language sql stable security definer set search_path = public, pg_temp as $$
  select is_staff(current_person_id()) and exists (
    select 1 from section
    where course_id = p_course and teacher_person_id = current_person_id() and archived_at is null)
$$;

-- The caller teaches this student in at least one active section.
create function teaches_student(p_student uuid) returns boolean
language sql stable security definer set search_path = public, pg_temp as $$
  select is_staff(current_person_id()) and in_record(p_student) and exists (
    select 1 from section s join section_roster r on r.section_id = s.id
    where s.teacher_person_id = current_person_id() and s.archived_at is null
      and r.student_person_id = p_student and (r.dropped_on is null or r.dropped_on > current_date))
$$;

-- STRICT: course-level records (mastery, practice, AI level) are visible only to the teacher who
-- teaches this student in that course, not to every teacher of the student.
create function teaches_student_in_course(p_student uuid, p_course uuid) returns boolean
language sql stable security definer set search_path = public, pg_temp as $$
  select is_staff(current_person_id()) and in_record(p_student) and exists (
    select 1 from section s join section_roster r on r.section_id = s.id
    where s.teacher_person_id = current_person_id() and s.archived_at is null and s.course_id = p_course
      and r.student_person_id = p_student and (r.dropped_on is null or r.dropped_on > current_date))
$$;

-- The consent gate as callers may ask it (privacy review 2026-12-20). consent_allows() answers
-- about anyone, so no tools role may call it directly: a student could learn a classmate's
-- family's decision. Policies and helpers call consent_ok(), which answers only about the
-- caller themselves or a student the caller teaches, and is false for everyone else.
create function consent_ok(p_person uuid, p_purpose text) returns boolean
language sql stable security definer set search_path = public, pg_temp as $$
  select (p_person = current_person_id() or teaches_student(p_person))
     and consent_allows(p_person, p_purpose)
$$;

-- Student-side helpers also require the calling student to be in the record, so a real student
-- sees nothing at all (not even classmates' names) while the pilot is closed.
create function attends_section(p_section uuid) returns boolean
language sql stable security definer set search_path = public, pg_temp as $$
  select in_record(current_person_id()) and exists (
    select 1 from section s join section_roster r on r.section_id = s.id
    where s.id = p_section and s.archived_at is null
      and r.student_person_id = current_person_id() and (r.dropped_on is null or r.dropped_on > current_date))
$$;

create function attends_course(p_course uuid) returns boolean
language sql stable security definer set search_path = public, pg_temp as $$
  select in_record(current_person_id()) and exists (
    select 1 from section s join section_roster r on r.section_id = s.id
    where s.course_id = p_course and s.archived_at is null
      and r.student_person_id = current_person_id() and (r.dropped_on is null or r.dropped_on > current_date))
$$;

-- p shares an active section with the calling student.
create function is_classmate(p uuid) returns boolean
language sql stable security definer set search_path = public, pg_temp as $$
  select in_record(current_person_id()) and exists (
    select 1 from section_roster a
    join section_roster b on b.section_id = a.section_id
    join section s on s.id = a.section_id and s.archived_at is null
    where a.student_person_id = current_person_id() and (a.dropped_on is null or a.dropped_on > current_date)
      and b.student_person_id = p and (b.dropped_on is null or b.dropped_on > current_date))
$$;

-- p teaches an active section the calling student attends.
create function teaches_me(p uuid) returns boolean
language sql stable security definer set search_path = public, pg_temp as $$
  select in_record(current_person_id()) and exists (
    select 1 from section s join section_roster r on r.section_id = s.id
    where s.teacher_person_id = p and s.archived_at is null
      and r.student_person_id = current_person_id() and (r.dropped_on is null or r.dropped_on > current_date))
$$;

-- p is a parent or guardian (with record access) of a student the caller teaches.
-- p_ai_only: count only students who allow ai_processing (agent callers).
create function parent_of_taught_student(p uuid, p_ai_only boolean) returns boolean
language sql stable security definer set search_path = public, pg_temp as $$
  select exists (
    select 1 from household_member g
    join household_member s on s.household_id = g.household_id and s.relationship = 'student'
    where g.person_id = p and g.relationship in ('parent', 'guardian') and g.can_view_student_records
      and teaches_student(s.person_id)
      and (not p_ai_only or consent_ok(s.person_id, 'ai_processing')))
$$;

create function household_of_taught_student(p_household uuid, p_ai_only boolean) returns boolean
language sql stable security definer set search_path = public, pg_temp as $$
  select exists (select 1 from household_member
                 where household_id = p_household and relationship = 'student' and teaches_student(person_id)
                   and (not p_ai_only or consent_ok(person_id, 'ai_processing')))
$$;

-- ---------------------------------------------------------------- run log for every caller
-- pacifica-tools logs every call (students' and refused ones too) to agent_run, outside the work
-- transaction so the log survives a rollback. These two functions are the only way a tools role
-- writes the log; acting_for_person_id is always current_person_id(), never an argument.
create function start_agent_run(p_agent text, p_caller_role text, p_model text, p_tool text, p_purpose text)
returns uuid language plpgsql volatile security definer set search_path = public, pg_temp as $$
declare v_id uuid;
begin
  if current_person_id() is null then
    raise exception 'start_agent_run: set local salty.person_id first';
  end if;
  if p_caller_role !~ '^(teacher|student|agent:[a-z][a-z0-9_-]{0,31})$' then
    raise exception 'start_agent_run: caller_role must be teacher, student or agent:<name>';
  end if;
  insert into agent_run (agent, caller_role, model, tool, purpose, acting_for_person_id)
  values (p_agent, p_caller_role, p_model, p_tool, p_purpose, current_person_id())
  returning id into v_id;
  return v_id;
end $$;

-- Only the caller's own, unfinished run. purpose may be refined once (tools whose purpose depends on input).
create function finish_agent_run(p_run uuid, p_ok boolean, p_summary text, p_purpose text default null)
returns void language plpgsql volatile security definer set search_path = public, pg_temp as $$
begin
  update agent_run set finished_at = case when p_ok is null then finished_at else now() end,
                       ok = coalesce(p_ok, ok), summary = coalesce(p_summary, summary),
                       purpose = coalesce(p_purpose, purpose)
  where id = p_run and acting_for_person_id = current_person_id() and finished_at is null;
  if not found then
    raise exception 'finish_agent_run: no unfinished run % for this caller', p_run;
  end if;
end $$;

create function objective_course(p_objective uuid) returns uuid
language sql stable security definer set search_path = public, pg_temp as
$$ select course_id from objective where id = p_objective $$;

create function item_course(p_item uuid) returns uuid
language sql stable security definer set search_path = public, pg_temp as
$$ select o.course_id from practice_item i join objective o on o.id = i.objective_id where i.id = p_item $$;

create function is_project_member(p_project uuid) returns boolean
language sql stable security definer set search_path = public, pg_temp as $$
  select in_record(current_person_id()) and (
         exists (select 1 from project_member where project_id = p_project and person_id = current_person_id())
      or exists (select 1 from project where id = p_project and owner_person_id = current_person_id()))
$$;

-- The answer key, for a student who has already attempted the item. Students never get the
-- answer_key column itself (column privilege below).
create function practice_answer(p_item uuid) returns text
language sql stable security definer set search_path = public, pg_temp as $$
  select i.answer_key from practice_item i
  where i.id = p_item and consent_ok(current_person_id(), 'mastery')
    and i.reviewed_by is not null and attends_course(item_course(i.id))
    and exists (select 1 from practice_attempt a
                where a.item_id = i.id and a.student_person_id = current_person_id()
                  and a.attempted_at is not null)
$$;

-- ======================================================= owner-only guards (defense in depth)
-- No tools role is granted these writes; the triggers refuse them even if a grant slips in later.
create function require_salty_owner() returns trigger language plpgsql as $$
begin
  if not pg_has_role(current_user, 'salty_owner', 'member') then
    raise exception 'only salty_owner may change % (current role: %)', tg_table_name, current_user;
  end if;
  if tg_op = 'DELETE' then return old; end if;
  return new;
end $$;
create trigger pilot_setting_owner_only before insert or update or delete on pilot_setting
  for each row execute function require_salty_owner();
create trigger pilot_setting_owner_only_truncate before truncate on pilot_setting
  for each statement execute function require_salty_owner();
create trigger platform_flag_owner_only before insert or update or delete on platform_flag
  for each row execute function require_salty_owner();
create trigger platform_flag_owner_only_truncate before truncate on platform_flag
  for each statement execute function require_salty_owner();

create function require_owner_for_sample() returns trigger language plpgsql as $$
begin
  if new.is_sample and not pg_has_role(current_user, 'salty_owner', 'member') then
    raise exception 'only salty_owner may add sample people (is_sample = true)';
  end if;
  return new;
end $$;
create trigger person_sample_owner_only before insert on person
  for each row execute function require_owner_for_sample();

-- ======================================================= ownership and PUBLIC
-- Everything in public and restricted belongs to salty_owner (extension objects excluded).
grant usage, create on schema public to salty_owner;
alter schema restricted owner to salty_owner;

do $$
declare r record;
begin
  for r in
    select c.oid::regclass as obj, c.relkind from pg_class c join pg_namespace n on n.oid = c.relnamespace
    where n.nspname in ('public', 'restricted') and c.relkind in ('r', 'p', 'v', 'm')
      and not exists (select 1 from pg_depend d where d.classid = 'pg_class'::regclass and d.objid = c.oid and d.deptype = 'e')
  loop
    execute format(case r.relkind when 'v' then 'alter view %s owner to salty_owner'
                                  when 'm' then 'alter materialized view %s owner to salty_owner'
                                  else 'alter table %s owner to salty_owner' end, r.obj);
  end loop;
  for r in
    select p.oid::regprocedure as fn from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname in ('public', 'restricted')
      and not exists (select 1 from pg_depend d where d.classid = 'pg_proc'::regclass and d.objid = p.oid and d.deptype = 'e')
  loop
    execute format('alter function %s owner to salty_owner', r.fn);
    execute format('revoke execute on function %s from public', r.fn);
  end loop;
  for r in
    select t.oid::regtype as typ from pg_type t join pg_namespace n on n.oid = t.typnamespace
    where n.nspname = 'public' and t.typtype = 'e'
      and not exists (select 1 from pg_depend d where d.classid = 'pg_type'::regclass and d.objid = t.oid and d.deptype = 'e')
  loop
    execute format('alter type %s owner to salty_owner', r.typ);
  end loop;
end $$;

revoke all on all tables in schema public from public;
revoke all on all tables in schema restricted from public;
revoke all on all sequences in schema public from public;
revoke usage on schema public from public;
grant usage on schema public to salty_tools_teacher, salty_tools_student, salty_agent;
-- restricted: no tools role gets anything.

alter default privileges for role salty_owner revoke execute on functions from public;
alter default privileges for role salty_owner in schema public revoke all on tables from public;

-- Helpers the policies call run with the caller's privileges, so callers need EXECUTE.
grant execute on function
  current_person_id(), pilot_is_open(), consent_ok(uuid, text), flag_enabled(text), is_staff(uuid),
  in_record(uuid), teaches_section(uuid), teaches_course(uuid), teaches_student(uuid),
  teaches_student_in_course(uuid, uuid), attends_section(uuid), attends_course(uuid), is_classmate(uuid),
  teaches_me(uuid), parent_of_taught_student(uuid, boolean), household_of_taught_student(uuid, boolean),
  objective_course(uuid), item_course(uuid), is_project_member(uuid),
  start_agent_run(text, text, text, text, text), finish_agent_run(uuid, boolean, text, text)
  to salty_tools_teacher, salty_tools_student, salty_agent;
grant execute on function practice_answer(uuid), is_active_student(uuid) to salty_tools_student;
-- consent_allows(uuid, text) stays owner-only: callers go through consent_ok().
revoke execute on function consent_allows(uuid, text) from public;

-- ======================================================= RLS on every table
-- Every table gets RLS; a table with no policy for a role returns nothing to it. Owner bypasses.
do $$
declare r record;
begin
  for r in
    select c.oid::regclass as obj from pg_class c join pg_namespace n on n.oid = c.relnamespace
    where n.nspname in ('public', 'restricted') and c.relkind in ('r', 'p')
  loop
    execute format('alter table %s enable row level security', r.obj);
  end loop;
end $$;

-- Views run as the caller so the RLS below applies through them.
alter view current_mastery set (security_invoker = true);
alter view current_section_mode set (security_invoker = true);

-- ======================================================= non-personal reference data
grant select on school_year, term, mastery_tier, platform_flag, pilot_setting
  to salty_tools_teacher, salty_tools_student, salty_agent;
create policy ref_read on school_year  for select to salty_tools_teacher, salty_tools_student, salty_agent using (true);
create policy ref_read on term         for select to salty_tools_teacher, salty_tools_student, salty_agent using (true);
create policy ref_read on mastery_tier for select to salty_tools_teacher, salty_tools_student, salty_agent using (true);
create policy ref_read on platform_flag for select to salty_tools_teacher, salty_tools_student, salty_agent using (true);
create policy ref_read on pilot_setting for select to salty_tools_teacher, salty_tools_student, salty_agent using (true);
-- No insert/update/delete on pilot_setting or platform_flag for any tools role (owner only).

-- ======================================================= person, household
-- Teacher: themselves, staff, own sections' students, and those students' parents/guardians.
-- Student: own name and classmates' names (pim buddy lists), and the teachers of their sections.
-- Agent: names only, of itself, staff, and taught students who allow ai_processing.
grant select on person to salty_tools_teacher;
grant select (id, legal_first_name, preferred_name, last_name) on person to salty_tools_student, salty_agent;
create policy person_teacher on person for select to salty_tools_teacher using (
  is_staff(current_person_id()) and in_record(id)
  and (id = current_person_id() or is_staff(id) or teaches_student(id) or parent_of_taught_student(id, false)));
create policy person_student on person for select to salty_tools_student using (
  in_record(id) and (id = current_person_id() or is_classmate(id) or teaches_me(id)));
create policy person_agent on person for select to salty_agent using (
  is_staff(current_person_id()) and in_record(id)
  and (id = current_person_id() or is_staff(id) or (teaches_student(id) and consent_ok(id, 'ai_processing'))
       or parent_of_taught_student(id, true)));

-- Students get no household rows. Teachers see the student and the parents/guardians, not
-- siblings. Agents see the same rows (draft_family_update greets parents by first name) but only
-- for students who allow ai_processing, and the person policy above gives agents names only.
grant select on household, household_member to salty_tools_teacher, salty_agent;
create policy household_teacher on household for select to salty_tools_teacher
  using (household_of_taught_student(id, false));
create policy household_agent on household for select to salty_agent
  using (household_of_taught_student(id, true));
create policy household_member_teacher on household_member for select to salty_tools_teacher
  using (household_of_taught_student(household_id, false)
         and (teaches_student(person_id) or (relationship in ('parent', 'guardian') and in_record(person_id))));
create policy household_member_agent on household_member for select to salty_agent
  using (household_of_taught_student(household_id, true)
         and ((teaches_student(person_id) and consent_ok(person_id, 'ai_processing'))
              or (relationship in ('parent', 'guardian') and in_record(person_id))));

-- ======================================================= consent_grant
-- STRICT: agents read no consent rows; they call consent_ok().
grant select on consent_grant to salty_tools_teacher, salty_tools_student;
create policy consent_teacher on consent_grant for select to salty_tools_teacher
  using (teaches_student(subject_person_id));
create policy consent_student on consent_grant for select to salty_tools_student
  using (subject_person_id = current_person_id() and in_record(subject_person_id));

-- ======================================================= course, section, roster
grant select on course, section, section_roster to salty_tools_teacher, salty_tools_student, salty_agent;
create policy course_staff on course for select to salty_tools_teacher, salty_agent using (teaches_course(id));
create policy course_student on course for select to salty_tools_student using (attends_course(id));
create policy section_staff on section for select to salty_tools_teacher, salty_agent using (teaches_section(id));
create policy section_student on section for select to salty_tools_student using (attends_section(id));
create policy roster_teacher on section_roster for select to salty_tools_teacher
  using (teaches_section(section_id) and in_record(student_person_id));
create policy roster_agent on section_roster for select to salty_agent
  using (teaches_section(section_id) and in_record(student_person_id)
         and consent_ok(student_person_id, 'ai_processing'));
create policy roster_student on section_roster for select to salty_tools_student
  using (attends_section(section_id) and in_record(student_person_id)
         and (dropped_on is null or dropped_on > current_date));

-- ======================================================= objective, practice_item
-- STRICT: agents may read objectives but not write them.
grant select, insert, update on objective to salty_tools_teacher;
grant select on objective to salty_tools_student, salty_agent;
create policy objective_staff_read on objective for select to salty_tools_teacher, salty_agent
  using (teaches_course(course_id));
create policy objective_teacher_insert on objective for insert to salty_tools_teacher
  with check (teaches_course(course_id));
create policy objective_teacher_update on objective for update to salty_tools_teacher
  using (teaches_course(course_id)) with check (teaches_course(course_id));
create policy objective_student on objective for select to salty_tools_student using (attends_course(course_id));

-- Students never get answer_key (column privilege); practice_answer() returns it after an attempt.
-- STRICT: students see only items a human has reviewed.
grant select, insert, update on practice_item to salty_tools_teacher;
grant select, insert on practice_item to salty_agent;
grant select (id, objective_id, prompt, created_by, created_at, updated_at) on practice_item to salty_tools_student;
create policy item_staff_read on practice_item for select to salty_tools_teacher, salty_agent
  using (teaches_course(objective_course(objective_id)));
create policy item_teacher_insert on practice_item for insert to salty_tools_teacher
  with check (teaches_course(objective_course(objective_id)));
create policy item_teacher_update on practice_item for update to salty_tools_teacher
  using (teaches_course(objective_course(objective_id))) with check (teaches_course(objective_course(objective_id)));
create policy item_agent_insert on practice_item for insert to salty_agent
  with check (teaches_course(objective_course(objective_id)) and created_by = 'mastery_agent' and reviewed_by is null);
create policy item_student on practice_item for select to salty_tools_student
  using (attends_course(objective_course(objective_id)) and reviewed_by is not null);

-- ======================================================= mastery_check (+ current_mastery view)
-- Teachers write only as themselves (checked_by = caller). Agents never write (no grant).
-- STRICT: no update or delete for anyone but the owner; a check is an event, history is kept.
grant select, insert on mastery_check to salty_tools_teacher;
grant select on mastery_check to salty_agent, salty_tools_student;
grant select on current_mastery to salty_tools_teacher, salty_agent, salty_tools_student;
create policy mastery_teacher_read on mastery_check for select to salty_tools_teacher
  using (teaches_student_in_course(student_person_id, objective_course(objective_id))
         and consent_ok(student_person_id, 'mastery'));
create policy mastery_teacher_insert on mastery_check for insert to salty_tools_teacher
  with check (checked_by = current_person_id()
              and teaches_student_in_course(student_person_id, objective_course(objective_id))
              and consent_ok(student_person_id, 'mastery'));
create policy mastery_agent_read on mastery_check for select to salty_agent
  using (teaches_student_in_course(student_person_id, objective_course(objective_id))
         and consent_ok(student_person_id, 'mastery') and consent_ok(student_person_id, 'ai_processing'));
create policy mastery_student on mastery_check for select to salty_tools_student
  using (student_person_id = current_person_id() and consent_ok(student_person_id, 'mastery'));

-- ======================================================= practice_attempt
-- Teachers and agents schedule practice (insert); students attempt their own (update two columns).
grant select, insert on practice_attempt to salty_tools_teacher, salty_agent;
grant select, insert on practice_attempt to salty_tools_student;
grant update (attempted_at, correct) on practice_attempt to salty_tools_student;
create policy attempt_teacher on practice_attempt for all to salty_tools_teacher
  using (teaches_student_in_course(student_person_id, item_course(item_id)) and consent_ok(student_person_id, 'mastery'))
  with check (teaches_student_in_course(student_person_id, item_course(item_id)) and consent_ok(student_person_id, 'mastery'));
create policy attempt_agent on practice_attempt for all to salty_agent
  using (teaches_student_in_course(student_person_id, item_course(item_id)) and consent_ok(student_person_id, 'mastery')
         and consent_ok(student_person_id, 'ai_processing'))
  with check (teaches_student_in_course(student_person_id, item_course(item_id)) and consent_ok(student_person_id, 'mastery')
              and consent_ok(student_person_id, 'ai_processing'));
create policy attempt_student on practice_attempt for all to salty_tools_student
  using (student_person_id = current_person_id() and consent_ok(student_person_id, 'mastery'))
  with check (student_person_id = current_person_id() and consent_ok(student_person_id, 'mastery')
              and attends_course(item_course(item_id)));

-- ======================================================= the Body: moment, observation, gift_observation
-- STRICT: agents read moments but never author them (moments are human observations).
grant select, insert, update on moment, observation, gift_observation to salty_tools_teacher;
grant select on moment, observation, gift_observation to salty_agent;
grant insert on gift_observation to salty_agent;
grant select on moment, observation, gift_observation to salty_tools_student;

create policy moment_teacher_read on moment for select to salty_tools_teacher
  using (teaches_student(subject_person_id) and consent_ok(subject_person_id, 'moments'));
create policy moment_teacher_insert on moment for insert to salty_tools_teacher
  with check (author_person_id = current_person_id() and teaches_student(subject_person_id)
              and consent_ok(subject_person_id, 'moments'));
create policy moment_teacher_update on moment for update to salty_tools_teacher
  using (author_person_id = current_person_id() and teaches_student(subject_person_id)
         and consent_ok(subject_person_id, 'moments'))
  with check (author_person_id = current_person_id() and teaches_student(subject_person_id)
              and consent_ok(subject_person_id, 'moments'));
create policy moment_agent on moment for select to salty_agent
  using (teaches_student(subject_person_id) and consent_ok(subject_person_id, 'moments')
         and consent_ok(subject_person_id, 'ai_processing'));
create policy moment_student on moment for select to salty_tools_student
  using (subject_person_id = current_person_id() and visible_to_student
         and consent_ok(subject_person_id, 'moments'));

create policy observation_teacher_read on observation for select to salty_tools_teacher
  using (teaches_student(student_person_id) and consent_ok(student_person_id, 'moments'));
create policy observation_teacher_insert on observation for insert to salty_tools_teacher
  with check (observer_person_id = current_person_id() and teaches_student(student_person_id)
              and consent_ok(student_person_id, 'moments'));
create policy observation_teacher_update on observation for update to salty_tools_teacher
  using (observer_person_id = current_person_id() and teaches_student(student_person_id)
         and consent_ok(student_person_id, 'moments'))
  with check (observer_person_id = current_person_id() and teaches_student(student_person_id)
              and consent_ok(student_person_id, 'moments'));
create policy observation_agent on observation for select to salty_agent
  using (teaches_student(student_person_id) and consent_ok(student_person_id, 'moments')
         and consent_ok(student_person_id, 'ai_processing'));
-- STRICT: 'student' visibility only ('family' is not read as visible to the student).
create policy observation_student on observation for select to salty_tools_student
  using (student_person_id = current_person_id() and visibility = 'student'
         and consent_ok(student_person_id, 'moments'));

create policy gift_teacher_read on gift_observation for select to salty_tools_teacher
  using (teaches_student(person_id) and consent_ok(person_id, 'moments'));
create policy gift_teacher_insert on gift_observation for insert to salty_tools_teacher
  with check (teaches_student(person_id) and consent_ok(person_id, 'moments')
              and (affirmed_by is null or affirmed_by = current_person_id()));
create policy gift_teacher_update on gift_observation for update to salty_tools_teacher
  using (teaches_student(person_id) and consent_ok(person_id, 'moments'))
  with check (teaches_student(person_id) and consent_ok(person_id, 'moments')
              and (affirmed_by is null or affirmed_by = current_person_id()));
create policy gift_agent_read on gift_observation for select to salty_agent
  using (teaches_student(person_id) and consent_ok(person_id, 'moments') and consent_ok(person_id, 'ai_processing'));
create policy gift_agent_insert on gift_observation for insert to salty_agent
  with check (teaches_student(person_id) and consent_ok(person_id, 'moments') and consent_ok(person_id, 'ai_processing')
              and proposed_by = 'body_agent' and affirmed_by is null and affirmed_at is null);
-- A gift shows to the student only once a human has affirmed it.
create policy gift_student on gift_observation for select to salty_tools_student
  using (person_id = current_person_id() and affirmed_at is not null and consent_ok(person_id, 'moments'));

-- ======================================================= reflection, service_commitment
-- reflection is a Locker pointer: purpose locker_sync. STRICT: service_commitment uses 'moments'
-- (the Body purpose); there is no service-specific consent purpose yet.
grant select on reflection, service_commitment to salty_tools_teacher, salty_agent;
grant select, insert, update on reflection, service_commitment to salty_tools_student;
create policy reflection_teacher on reflection for select to salty_tools_teacher
  using (teaches_student(person_id) and consent_ok(person_id, 'locker_sync'));
create policy reflection_agent on reflection for select to salty_agent
  using (teaches_student(person_id) and consent_ok(person_id, 'locker_sync') and consent_ok(person_id, 'ai_processing'));
create policy reflection_student on reflection for all to salty_tools_student
  using (person_id = current_person_id() and consent_ok(person_id, 'locker_sync'))
  with check (person_id = current_person_id() and consent_ok(person_id, 'locker_sync'));
create policy commitment_teacher on service_commitment for select to salty_tools_teacher
  using (teaches_student(person_id) and consent_ok(person_id, 'moments'));
create policy commitment_agent on service_commitment for select to salty_agent
  using (teaches_student(person_id) and consent_ok(person_id, 'moments') and consent_ok(person_id, 'ai_processing'));
create policy commitment_student on service_commitment for all to salty_tools_student
  using (person_id = current_person_id() and consent_ok(person_id, 'moments'))
  with check (person_id = current_person_id() and consent_ok(person_id, 'moments'));

-- ======================================================= service_opportunity, project, project_member
grant select, insert, update on service_opportunity, project, project_member to salty_tools_teacher;
grant select on service_opportunity, project to salty_agent, salty_tools_student;
grant select on project_member to salty_tools_student;
grant update on project to salty_tools_student;
create policy opportunity_staff_read on service_opportunity for select
  to salty_tools_teacher, salty_agent using (is_staff(current_person_id()));
create policy opportunity_student_read on service_opportunity for select
  to salty_tools_student using (in_record(current_person_id()));
create policy opportunity_teacher_insert on service_opportunity for insert to salty_tools_teacher
  with check (is_staff(current_person_id()));
create policy opportunity_teacher_update on service_opportunity for update to salty_tools_teacher
  using (is_staff(current_person_id())) with check (is_staff(current_person_id()));
-- A project is visible to the teacher of its owner or its section, and to its own members and
-- section; never school-wide (privacy review 2026-12-20). Agents also need the owner's
-- ai_processing consent. Real owners stay hidden while the pilot is closed (in_record).
create policy project_teacher_read on project for select to salty_tools_teacher
  using (in_record(owner_person_id) and (owner_person_id = current_person_id()
         or teaches_student(owner_person_id) or teaches_section(section_id)));
create policy project_agent_read on project for select to salty_agent
  using (in_record(owner_person_id) and teaches_student(owner_person_id)
         and consent_ok(owner_person_id, 'ai_processing'));
create policy project_student_read on project for select to salty_tools_student
  using (in_record(owner_person_id) and (is_project_member(id) or attends_section(section_id)));
create policy project_teacher_insert on project for insert to salty_tools_teacher
  with check (is_staff(current_person_id()) and (owner_person_id = current_person_id()
              or teaches_student(owner_person_id)));
create policy project_teacher_update on project for update to salty_tools_teacher
  using (owner_person_id = current_person_id() or teaches_student(owner_person_id) or teaches_section(section_id))
  with check (owner_person_id = current_person_id() or teaches_student(owner_person_id) or teaches_section(section_id));
-- STRICT: students update projects they belong to; they do not create projects or change members.
create policy project_student_update on project for update to salty_tools_student
  using (is_project_member(id)) with check (is_project_member(id));
-- A teacher adds or changes membership only for their own students (or themselves).
create policy member_teacher on project_member for all to salty_tools_teacher
  using (person_id = current_person_id() or teaches_student(person_id))
  with check (person_id = current_person_id() or teaches_student(person_id));
create policy member_student on project_member for select to salty_tools_student
  using (person_id = current_person_id() and in_record(person_id));

-- ======================================================= section_mode (+ current_section_mode view)
grant select, insert on section_mode to salty_tools_teacher;
grant select on section_mode to salty_agent, salty_tools_student;
grant select on current_section_mode to salty_tools_teacher, salty_agent, salty_tools_student;
create policy mode_staff_read on section_mode for select to salty_tools_teacher, salty_agent
  using (teaches_section(section_id));
create policy mode_teacher_insert on section_mode for insert to salty_tools_teacher
  with check (teaches_section(section_id) and set_by = current_person_id());
create policy mode_student on section_mode for select to salty_tools_student using (attends_section(section_id));

-- ======================================================= ai_level
-- The trigger from 0002 still caps every level at 0 while student_ai_enabled is off.
grant select, insert, update on ai_level to salty_tools_teacher;
grant select on ai_level to salty_agent, salty_tools_student;
create policy ai_level_teacher on ai_level for all to salty_tools_teacher
  using (teaches_student_in_course(student_person_id, course_id) and consent_ok(student_person_id, 'mastery'))
  with check (teaches_student_in_course(student_person_id, course_id) and consent_ok(student_person_id, 'mastery')
              and (granted_by is null or granted_by = current_person_id()));
create policy ai_level_agent on ai_level for select to salty_agent
  using (teaches_student_in_course(student_person_id, course_id) and consent_ok(student_person_id, 'mastery')
         and consent_ok(student_person_id, 'ai_processing'));
create policy ai_level_student on ai_level for select to salty_tools_student
  using (student_person_id = current_person_id() and consent_ok(student_person_id, 'mastery'));

-- ======================================================= locker_ref
-- STRICT: students insert and update their own pointers but cannot delete them.
grant select on locker_ref to salty_tools_teacher, salty_agent;
grant select, insert, update on locker_ref to salty_tools_student;
create policy locker_teacher on locker_ref for select to salty_tools_teacher
  using ('teacher' = any(share) and teaches_student(person_id) and consent_ok(person_id, 'locker_sync'));
create policy locker_agent on locker_ref for select to salty_agent
  using ('teacher' = any(share) and teaches_student(person_id) and consent_ok(person_id, 'locker_sync')
         and consent_ok(person_id, 'ai_processing'));
create policy locker_student on locker_ref for all to salty_tools_student
  using (person_id = current_person_id() and consent_ok(person_id, 'locker_sync'))
  with check (person_id = current_person_id() and consent_ok(person_id, 'locker_sync'));

-- ======================================================= approvals, agent runs, evidence
-- Only the owner sees or decides an approval item (0003). STRICT: agents create items for the
-- teacher they act for and never decide them.
grant select, insert, update on approval_item, agent_run to salty_tools_teacher;
grant select, insert on approval_item to salty_agent;
grant select, insert, update on agent_run to salty_agent;
create policy approval_teacher on approval_item for all to salty_tools_teacher
  using (owner_person_id = current_person_id() and is_staff(current_person_id()))
  with check (owner_person_id = current_person_id() and is_staff(current_person_id()));
create policy approval_agent on approval_item for all to salty_agent
  using (owner_person_id = current_person_id() and is_staff(current_person_id()))
  with check (owner_person_id = current_person_id() and is_staff(current_person_id()) and status = 'pending');
create policy run_staff on agent_run for all to salty_tools_teacher, salty_agent
  using (acting_for_person_id = current_person_id() and is_staff(current_person_id()))
  with check (acting_for_person_id = current_person_id() and is_staff(current_person_id()));

grant select, insert, update on measure, study_condition to salty_tools_teacher;
grant select, insert, update on measure to salty_agent;
grant select on study_condition to salty_agent;
create policy measure_staff on measure for all to salty_tools_teacher, salty_agent
  using (is_staff(current_person_id()) and (section_id is null or teaches_section(section_id)))
  with check (is_staff(current_person_id()) and (section_id is null or teaches_section(section_id)));
create policy condition_teacher on study_condition for all to salty_tools_teacher
  using (teaches_section(section_id)) with check (teaches_section(section_id));
create policy condition_agent on study_condition for select to salty_agent using (teaches_section(section_id));

-- ======================================================= access_log (write-only for tools)
-- Tools log their reads; nobody but the owner reads the log (Ops/Evidence review).
grant insert on access_log to salty_tools_teacher, salty_tools_student, salty_agent;
create policy access_log_staff on access_log for insert to salty_tools_teacher, salty_agent
  with check (actor_person_id = current_person_id() and is_staff(current_person_id()));
create policy access_log_student on access_log for insert to salty_tools_student
  with check (actor_person_id = current_person_id()
              and (subject_person_id is null or subject_person_id = current_person_id()));

-- Not granted to any tools role (no policy, RLS on): audit_event, financial_aid_application,
-- application_review, admissions, formation v0.1 tables (skill_snapshot, pathway*, observation_skill),
-- grades and enrollment, Forge accounts and tiers, governance and prompts, alumni, connections,
-- restricted.*. Add them in a later migration when a tool needs them.
