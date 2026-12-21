-- Salty 0008: peer checkers (Seno, 2026-12-19, decisions.md; omamastery NOTES.md Q11).
--
-- The rule. A student may certify a classmate's mastery on an objective (a "peer check") only when
-- ALL of these hold at the moment of the check:
--   1. the checker is not the student being checked;
--   2. the checker and the student are both on an active roster of a section of the objective's
--      course (same course, not necessarily the same section);
--   3. the checker's current level on that objective (as current_mastery shows it) is Extending;
--   4. both the checker and the student allow the 'mastery' purpose (consent_allows; this also
--      means both are in the record: not archived, and the pilot is open or they are samples);
--   5. the level issued is Proficient (peers certify; they never issue a lower level), AI off.
-- A teacher check (checked_by_role = 'teacher', the default and every existing row) still needs a
-- staff checker, as in 0002. The trigger enforces the rule for every caller, the owner included.
--
-- Students never INSERT into mastery_check. pacifica-tools calls record_peer_check(student,
-- objective), which fixes the checker (the caller), role, level, AI condition and time. A refusal
-- returns null and gives no reason. No student-callable function answers about another person's
-- consent or level (privacy review 2026-12-20).
-- What a refusal still tells the checker: success or failure means "all five conditions hold" or
-- "one does not". A student who holds Extending and knows the classmate is in the course can
-- infer by elimination that the classmate's family declined mastery consent, and timing differs
-- a little between the paths. That can't be hidden without lying to students about whether their
-- check counted. So probing is made visible instead: every refusal is written to
-- peer_check_attempt (checker, student, objective, time; no reason), which only the teachers of
-- that student and salty_owner can read.
--
-- A peer check never lowers a level: current_mastery ignores a peer check unless it is higher than
-- the student's latest teacher level at that time (so it can raise Not yet..Developing to
-- Proficient, and does nothing to a teacher's Proficient or Extending). It is stored either way, so
-- the refusal can't reveal the current level.
--
-- Why the cap at Proficient. Extending means going beyond the objective (applying it to something
-- new, teaching it). A peer who holds Extending can fairly confirm the fundamental: "you can do it
-- in front of me, without help, AI off". Judging that someone went beyond it is a call about the
-- frontier of the objective, and the person who sets the objective should make it. The cap also
-- stops a chain: if peers could issue Extending, each new Extending student could certify the next,
-- and a class could reach Extending without a teacher ever seeing the work. With the cap, every
-- Extending in the record traces back to a teacher, and so does every peer checker.
-- (Open for Seno: keep Proficient-only, or allow Extending from peers with a teacher co-sign.)
--
-- No AI on this path: a peer check is a person checking a person in the room.

set local role salty_owner;

-- ======================================================= who issued the level
alter table mastery_check
  add column checked_by_role text not null default 'teacher'
    check (checked_by_role in ('teacher', 'peer'));
alter table mastery_check add constraint mastery_check_peer_shape
  check (checked_by_role <> 'peer' or (level = 'proficient' and ai_condition = 'ai_off'));
alter table mastery_check add constraint mastery_check_peer_evidence
  check (checked_by_role <> 'peer' or evidence is null or length(evidence) <= 2000);
comment on column mastery_check.checked_by_role is
  'teacher: a staff member issued the level. peer: a classmate who holds Extending certified Proficient, AI off (0008)';

-- ======================================================= current level (peer checks never lower it)
-- A peer row counts only if the newest teacher check at or before it is lower than the peer's level
-- (or there is none). Ties go to the teacher row. security_invoker kept: callers see what RLS allows.
create or replace view current_mastery with (security_invoker = true) as
select distinct on (m.student_person_id, m.objective_id)
       m.student_person_id, m.objective_id, m.level, m.checked_by, m.checked_at, m.checked_by_role
from mastery_check m
where m.checked_by_role = 'teacher'
   or coalesce((select t.level from mastery_check t
                where t.student_person_id = m.student_person_id and t.objective_id = m.objective_id
                  and t.checked_by_role = 'teacher' and t.checked_at <= m.checked_at
                order by t.checked_at desc, t.id desc limit 1), 'not_yet') < m.level
order by m.student_person_id, m.objective_id, m.checked_at desc, (m.checked_by_role = 'teacher') desc, m.id;

-- ======================================================= the rule, in one place
-- An active roster row in any unarchived section of the course.
create function on_course_roster(p_person uuid, p_course uuid) returns boolean
language sql stable security definer set search_path = public, pg_temp as $$
  select exists (
    select 1 from section s join section_roster r on r.section_id = s.id
    where s.course_id = p_course and s.archived_at is null and r.student_person_id = p_person
      and (r.dropped_on is null or r.dropped_on > current_date))
$$;

-- Why a peer check would be refused, or null when it is allowed. Owner-only: it answers about any
-- two people. Detailed reasons reach only the owner (migrations, fixtures, tests).
create function peer_check_refusal(p_checker uuid, p_student uuid, p_objective uuid, p_level mastery_level)
returns text language sql stable security definer set search_path = public, pg_temp as $$
  select case
    when p_checker is null or p_student is null or p_objective is null or p_level is null
      then 'peer check refused: checker, student, objective and level are required'
    when p_checker = p_student
      then 'peer check refused: a student cannot check themselves'
    when p_level <> 'proficient'
      then 'peer check refused: a peer certifies proficient only (a teacher confirms extending)'
    when not on_course_roster(p_checker, objective_course(p_objective))
      or not on_course_roster(p_student, objective_course(p_objective))
      then 'peer check refused: checker and student must both be in the objective''s course'
    when coalesce((select level from current_mastery
                   where student_person_id = p_checker and objective_id = p_objective), 'not_yet') <> 'extending'
      then 'peer check refused: the checker must hold extending on this objective'
    when not consent_allows(p_checker, 'mastery') or not consent_allows(p_student, 'mastery')
      then 'peer check refused: mastery consent is missing'
  end
$$;

-- ======================================================= trigger (replaces 0002's staff-only trigger)
-- Runs as the caller (security invoker), so it can tell the owner from a tools role. Peer rows are
-- written only by the owner, which includes record_peer_check() (security definer). Any other caller
-- writing a peer row gets the generic error before any rule is looked at, so naming someone else as
-- checker teaches nothing. Detailed reasons reach only the owner (migrations, fixtures, tests).
create function require_valid_checker() returns trigger
language plpgsql set search_path = public, pg_temp as $$
declare
  why text;
  is_owner boolean := pg_has_role(current_user, 'salty_owner', 'member');
begin
  if new.checked_by_role = 'peer' then
    if not is_owner then
      raise exception 'peer check refused';
    end if;
    why := peer_check_refusal(new.checked_by, new.student_person_id, new.objective_id, new.level);
    if why is not null then
      raise exception '%', why;
    end if;
  else
    if not is_owner and new.checked_by is distinct from current_person_id() then
      raise exception 'mastery check refused';
    end if;
    if not is_staff(new.checked_by) then
      raise exception 'mastery checks are issued in person by staff (checked_by must be staff)';
    end if;
  end if;
  return new;
end $$;

drop trigger mastery_check_staff on mastery_check;
drop function require_staff_checker();
create trigger mastery_check_checker before insert or update on mastery_check
  for each row execute function require_valid_checker();

-- ======================================================= refused peer checks (visible probing)
-- One row per refused record_peer_check call. No reason is stored: the teacher sees that a check
-- was tried and refused, and can talk to the students in person.
create table peer_check_attempt (
  id uuid primary key default gen_random_uuid(),
  checker_person_id uuid not null references person(id),
  student_person_id uuid not null references person(id),
  objective_id uuid not null references objective(id),
  attempted_at timestamptz not null default now()
);
create index on peer_check_attempt (student_person_id, attempted_at desc);
alter table peer_check_attempt enable row level security;
comment on table peer_check_attempt is
  'Refused peer checks (0008): who tried to certify whom, on what, when. No reason. Teachers of the student and salty_owner only.';

-- ======================================================= the only way a student records a peer check
-- Checker = the caller; role peer; level proficient; AI off; checked_at now(). Returns the new id
-- (the checker has no select policy on the row, so tools can't use INSERT ... RETURNING).
-- Refused: returns null, and the attempt is logged in peer_check_attempt (no reason, no error).
-- Errors only for input that says nothing about the classmate: no caller, a missing argument,
-- evidence over 2000 characters, or ids that are not in the record ('peer check refused').
create function record_peer_check(p_student uuid, p_objective uuid, p_evidence text default null)
returns uuid language plpgsql volatile security definer set search_path = public, pg_temp as $$
declare v_id uuid;
begin
  if current_person_id() is null or p_student is null or p_objective is null then
    raise exception 'peer check refused';
  end if;
  if length(p_evidence) > 2000 then
    raise exception 'peer check evidence is too long (2000 characters at most)';
  end if;
  if peer_check_refusal(current_person_id(), p_student, p_objective, 'proficient') is null then
    begin
      insert into mastery_check (student_person_id, objective_id, level, checked_by, checked_by_role,
                                 evidence, ai_condition, checked_at)
      values (p_student, p_objective, 'proficient', current_person_id(), 'peer',
              p_evidence, 'ai_off', now())
      returning id into v_id;
      return v_id;
    exception when others then
      null;   -- fall through to the refusal log
    end;
  end if;
  begin
    insert into peer_check_attempt (checker_person_id, student_person_id, objective_id)
    values (current_person_id(), p_student, p_objective);
  exception when foreign_key_violation then
    raise exception 'peer check refused';
  end;
  return null;
end $$;

-- ======================================================= grants and RLS
revoke execute on function on_course_roster(uuid, uuid) from public;
revoke execute on function peer_check_refusal(uuid, uuid, uuid, mastery_level) from public;
revoke execute on function require_valid_checker() from public;
revoke execute on function record_peer_check(uuid, uuid, text) from public;
grant execute on function record_peer_check(uuid, uuid, text) to salty_tools_student;

-- The refusal log: teachers of the student read it; students and agents get nothing (no grant).
grant select on peer_check_attempt to salty_tools_teacher;
create policy peer_attempt_teacher on peer_check_attempt for select to salty_tools_teacher
  using (teaches_student(student_person_id));

-- Teachers record teacher checks only (a teacher is never a peer checker).
alter policy mastery_teacher_insert on mastery_check to salty_tools_teacher
  with check (checked_by = current_person_id()
              and checked_by_role = 'teacher'
              and teaches_student_in_course(student_person_id, objective_course(objective_id))
              and consent_ok(student_person_id, 'mastery'));

-- Reads are unchanged: mastery_teacher_read shows teachers every check (peer or teacher) for the
-- students they teach in that course; mastery_student shows a student their own checks, including
-- peer checks of them. A checker does not read back the checks they issued. Students and agents
-- have no INSERT on mastery_check.
