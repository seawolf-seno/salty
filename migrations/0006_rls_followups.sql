-- Salty 0006: row-level security follow-ups from the 2026-12-20 privacy review
-- (workspace docs/decisions.md, "Salty RLS follow-ups"). Tests: tests/rls_followups.sql.
--
-- 1. approval_item: teachers insert only pending items; a decided item is frozen for everyone
--    but salty_owner (trigger).
-- 2. agent_run: tools roles read their own runs; writes only through start/finish_agent_run.
-- 3. project: students update only name, repo_url, beneficiary, status (column grant).
-- 4. gift_observation: affirmed_at and affirmed_by set together; students see affirmed gifts only.
-- 5. measure: agents insert, never update; a school-wide measure (section_id null) only from
--    salty_owner or an evidence agent run (see "How the evidence agent path is told apart").
-- 6. approval_item about a person, from an agent: a taught student who allows ai_processing.
-- 7. household_member: teachers and agents see the same parents there as in person
--    (can_view_student_records).
-- 8. objective_levels_ok (0005) was executable by PUBLIC and owned by the migration user; every
--    function in public and restricted now belongs to salty_owner with no PUBLIC execute.

-- ======================================================= 1. approval_item
-- Teacher: read and decide their own items; insert only as pending. A model session working
-- through teacher tools could otherwise insert an item that is already "approved".
drop policy approval_teacher on approval_item;
create policy approval_teacher_read on approval_item for select to salty_tools_teacher
  using (owner_person_id = current_person_id() and is_staff(current_person_id()));
create policy approval_teacher_insert on approval_item for insert to salty_tools_teacher
  with check (owner_person_id = current_person_id() and is_staff(current_person_id()) and status = 'pending');
create policy approval_teacher_update on approval_item for update to salty_tools_teacher
  using (owner_person_id = current_person_id() and is_staff(current_person_id()))
  with check (owner_person_id = current_person_id() and is_staff(current_person_id()));

-- A decided item (approved, edited, skipped) is a record of what a human approved: only
-- salty_owner may change or delete it.
create function freeze_decided_approval() returns trigger language plpgsql as $$
begin
  if old.status <> 'pending' and not pg_has_role(current_user, 'salty_owner', 'member') then
    raise exception 'only salty_owner may change a decided approval item (current role: %)', current_user;
  end if;
  if tg_op = 'DELETE' then return old; end if;
  return new;
end $$;
create trigger approval_item_decided_frozen before update or delete on approval_item
  for each row execute function freeze_decided_approval();

-- ======================================================= 2. agent_run
-- start_agent_run/finish_agent_run (0004) are security definer and owned by salty_owner, so they
-- still write; a direct insert or update could forge or rewrite the log.
revoke insert, update, delete on agent_run from salty_tools_teacher, salty_agent;
drop policy run_staff on agent_run;
create policy run_staff_read on agent_run for select to salty_tools_teacher, salty_agent
  using (acting_for_person_id = current_person_id() and is_staff(current_person_id()));

-- ======================================================= 3. project
-- Members may rename the project, point it at its repo, name who it serves and move its status.
-- Owner, section, course, kind, required objectives, Salty feature and archive stay with teachers.
revoke update on project from salty_tools_student;
grant update (name, repo_url, beneficiary, status) on project to salty_tools_student;

-- ======================================================= 4. gift_observation
alter table gift_observation add constraint gift_affirmed_together
  check ((affirmed_at is null) = (affirmed_by is null));
drop policy gift_student on gift_observation;
create policy gift_student on gift_observation for select to salty_tools_student
  using (person_id = current_person_id() and affirmed_by is not null and affirmed_at is not null
         and consent_ok(person_id, 'moments'));

-- ======================================================= 5. measure
-- How the evidence agent path is told apart: the database cannot see which program is calling,
-- only the database role and the run log. A school-wide measure needs all of:
--   * the salty_agent role (teachers' and students' insert policies require a section), and
--   * recorded_by_run = an unfinished agent_run of the caller (acting_for = salty.person_id)
--     with agent = 'evidence' and caller_role = 'agent:evidence', started through
--     start_agent_run, which only pacifica-tools calls.
-- So the evidence path is "salty_agent + an open evidence run". Any salty_agent session could
-- start a run named evidence; the name is declared by pacifica-tools, not proven. A dedicated
-- database role for the Evidence agent would make it unforgeable (open question in NIGHT_REPORT.md).
alter table measure add column recorded_by_run uuid references agent_run(id);
comment on column measure.recorded_by_run is
  'The agent_run that recorded it; required for school-wide (section_id null) measures from agents';

-- The caller's own unfinished run, optionally of one agent (agent = p_agent, caller_role agent:<p_agent>).
create function is_open_run(p_run uuid, p_agent text default null) returns boolean
language sql stable security definer set search_path = public, pg_temp as $$
  select exists (
    select 1 from agent_run
    where id = p_run and acting_for_person_id = current_person_id() and finished_at is null
      and (p_agent is null or (agent = p_agent and caller_role = 'agent:' || p_agent)))
$$;

revoke update, delete on measure from salty_agent;
drop policy measure_staff on measure;
create policy measure_staff_read on measure for select to salty_tools_teacher, salty_agent
  using (is_staff(current_person_id()) and (section_id is null or teaches_section(section_id)));
create policy measure_teacher_insert on measure for insert to salty_tools_teacher
  with check (is_staff(current_person_id()) and section_id is not null and teaches_section(section_id)
              and (recorded_by_run is null or is_open_run(recorded_by_run)));
create policy measure_teacher_update on measure for update to salty_tools_teacher
  using (is_staff(current_person_id()) and section_id is not null and teaches_section(section_id))
  with check (is_staff(current_person_id()) and section_id is not null and teaches_section(section_id)
              and (recorded_by_run is null or is_open_run(recorded_by_run)));
create policy measure_agent_insert on measure for insert to salty_agent
  with check (is_staff(current_person_id()) and (
    (section_id is not null and teaches_section(section_id)
     and (recorded_by_run is null or is_open_run(recorded_by_run)))
    or (section_id is null and is_open_run(recorded_by_run, 'evidence'))));

-- ======================================================= 6. approval_item about a person (agents)
-- An agent drafts about a student only if the teacher it acts for teaches them and the family
-- allows ai_processing (the draft came from a model). Agents still never decide items.
drop policy approval_agent on approval_item;
create policy approval_agent_read on approval_item for select to salty_agent
  using (owner_person_id = current_person_id() and is_staff(current_person_id()));
create policy approval_agent_insert on approval_item for insert to salty_agent
  with check (owner_person_id = current_person_id() and is_staff(current_person_id()) and status = 'pending'
              and (about_person_id is null
                   or (teaches_student(about_person_id) and consent_ok(about_person_id, 'ai_processing'))));

-- ======================================================= 7. household_member parents
-- person_teacher/person_agent show a parent only through parent_of_taught_student(), which needs
-- can_view_student_records. household_member showed every parent/guardian row. Same rule now.
drop policy household_member_teacher on household_member;
create policy household_member_teacher on household_member for select to salty_tools_teacher
  using (household_of_taught_student(household_id, false)
         and (teaches_student(person_id)
              or (relationship in ('parent', 'guardian') and can_view_student_records and in_record(person_id))));
drop policy household_member_agent on household_member;
create policy household_member_agent on household_member for select to salty_agent
  using (household_of_taught_student(household_id, true)
         and ((teaches_student(person_id) and consent_ok(person_id, 'ai_processing'))
              or (relationship in ('parent', 'guardian') and can_view_student_records and in_record(person_id))));

-- ======================================================= 8. functions: owner salty_owner, no PUBLIC
-- 0005 ran as the migration user, so objective_levels_ok() was owned by it and executable by
-- PUBLIC (0004's default privileges apply only to objects salty_owner creates). Re-run 0004's
-- sweep for every function, including the two above.
do $$
declare r record;
begin
  for r in
    select p.oid::regprocedure as fn from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname in ('public', 'restricted')
      and not exists (select 1 from pg_depend d where d.classid = 'pg_proc'::regclass and d.objid = p.oid and d.deptype = 'e')
  loop
    execute format('alter function %s owner to salty_owner', r.fn);
    execute format('revoke execute on function %s from public', r.fn);
  end loop;
end $$;

-- A CHECK constraint runs its function as the writing role: teachers write objectives.
grant execute on function objective_levels_ok(jsonb) to salty_tools_teacher;
-- Policies call is_open_run() as the caller.
grant execute on function is_open_run(uuid, text) to salty_tools_teacher, salty_agent;
