-- Salty 0008: peer checkers (Seno, 2026-12-19, decisions.md; omamastery NOTES.md Q11).
--
-- The rule. A student may certify a classmate's mastery on an objective (a "peer check") only when
-- ALL of these hold at the moment of the check:
--   1. the checker is not the student being checked;
--   2. the checker and the student are both on an active roster of a section of the objective's
--      course (same course, not necessarily the same section);
--   3. the checker's current level on that objective (newest check, as current_mastery) is Extending;
--   4. both the checker and the student allow the 'mastery' purpose (consent_allows; this also
--      means both are in the record: not archived, and the pilot is open or they are samples);
--   5. the level issued is at most Proficient.
-- A teacher check (checked_by_role = 'teacher', the default and every existing row) still needs a
-- staff checker, as in 0002. The trigger enforces the rule for every caller, the owner included;
-- the RLS policy repeats it for salty_tools_student so a student insert is refused twice over.
--
-- Why the cap at Proficient. Extending means going beyond the objective (applying it to something
-- new, teaching it). A peer who holds Extending can fairly confirm the fundamental: "you can do it
-- in front of me, without help, AI off". Judging that someone went beyond it is a call about the
-- frontier of the objective, and the person who sets the objective should make it. The cap also
-- stops a chain: if peers could issue Extending, each new Extending student could certify the next,
-- and a class could reach Extending without a teacher ever seeing the work. With the cap, every
-- Extending in the record traces back to a teacher, and so does every peer checker.
-- (Open for Seno: keep the cap, or allow Extending from peers with a teacher co-sign.)
--
-- No AI on this path: a peer check is a person checking a person in the room.

set local role salty_owner;

-- ======================================================= who issued the level
alter table mastery_check
  add column checked_by_role text not null default 'teacher'
    check (checked_by_role in ('teacher', 'peer'));
comment on column mastery_check.checked_by_role is
  'teacher: a staff member issued the level. peer: a classmate who holds Extending on the objective (0008)';

-- ======================================================= the rule, in one place
-- An active roster row in any unarchived section of the course.
create function on_course_roster(p_person uuid, p_course uuid) returns boolean
language sql stable security definer set search_path = public, pg_temp as $$
  select exists (
    select 1 from section s join section_roster r on r.section_id = s.id
    where s.course_id = p_course and s.archived_at is null and r.student_person_id = p_person
      and (r.dropped_on is null or r.dropped_on > current_date))
$$;

-- Why a peer check would be refused, or null when it is allowed. Owner-only (it answers about any
-- two people); callers ask through peer_may_check(), which fixes the checker to themselves.
create function peer_check_refusal(p_checker uuid, p_student uuid, p_objective uuid, p_level mastery_level)
returns text language sql stable security definer set search_path = public, pg_temp as $$
  select case
    when p_checker is null or p_student is null or p_objective is null or p_level is null
      then 'peer check refused: checker, student, objective and level are required'
    when p_checker = p_student
      then 'peer check refused: a student cannot check themselves'
    when p_level > 'proficient'
      then 'peer check refused: a peer may issue at most proficient (a teacher confirms extending)'
    when not on_course_roster(p_checker, objective_course(p_objective))
      or not on_course_roster(p_student, objective_course(p_objective))
      then 'peer check refused: checker and student must both be in the objective''s course'
    when coalesce((select level from mastery_check
                   where student_person_id = p_checker and objective_id = p_objective
                   order by checked_at desc, id limit 1), 'not_yet') <> 'extending'
      then 'peer check refused: the checker must hold extending on this objective'
    -- One message for both consent cases, so a refusal does not say which family declined.
    when not consent_allows(p_checker, 'mastery') or not consent_allows(p_student, 'mastery')
      then 'peer check refused: mastery consent is missing'
  end
$$;

-- The caller as checker. Used by the student insert policy.
create function peer_may_check(p_student uuid, p_objective uuid, p_level mastery_level) returns boolean
language sql stable security definer set search_path = public, pg_temp as $$
  select peer_check_refusal(current_person_id(), p_student, p_objective, p_level) is null
$$;

-- ======================================================= trigger (replaces 0002's staff-only trigger)
create function require_valid_checker() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
declare why text;
begin
  if new.checked_by_role = 'peer' then
    why := peer_check_refusal(new.checked_by, new.student_person_id, new.objective_id, new.level);
    if why is not null then
      raise exception '%', why;
    end if;
  elsif not is_staff(new.checked_by) then
    raise exception 'mastery checks are issued in person by staff (checked_by must be staff)';
  end if;
  return new;
end $$;

drop trigger mastery_check_staff on mastery_check;
drop function require_staff_checker();
create trigger mastery_check_checker before insert or update on mastery_check
  for each row execute function require_valid_checker();

-- current_mastery says who issued the level (new column at the end; security_invoker kept).
create or replace view current_mastery with (security_invoker = true) as
select distinct on (student_person_id, objective_id)
       student_person_id, objective_id, level, checked_by, checked_at, checked_by_role
from mastery_check
order by student_person_id, objective_id, checked_at desc, id;

-- ======================================================= grants and RLS
revoke execute on function on_course_roster(uuid, uuid) from public;
revoke execute on function peer_check_refusal(uuid, uuid, uuid, mastery_level) from public;
revoke execute on function peer_may_check(uuid, uuid, mastery_level) from public;
revoke execute on function require_valid_checker() from public;
grant execute on function peer_may_check(uuid, uuid, mastery_level) to salty_tools_student;

-- Students insert peer checks only, and only these columns: checked_at stays now(), so a peer
-- check cannot be back- or forward-dated around a teacher's check.
grant insert (student_person_id, objective_id, level, checked_by, checked_by_role, evidence, ai_condition)
  on mastery_check to salty_tools_student;
create policy mastery_peer_insert on mastery_check for insert to salty_tools_student
  with check (checked_by = current_person_id()
              and checked_by_role = 'peer'
              and student_person_id <> current_person_id()
              and level <= 'proficient'
              and peer_may_check(student_person_id, objective_id, level));

-- Teachers record teacher checks only (a teacher is never a peer checker).
alter policy mastery_teacher_insert on mastery_check to salty_tools_teacher
  with check (checked_by = current_person_id()
              and checked_by_role = 'teacher'
              and teaches_student_in_course(student_person_id, objective_course(objective_id))
              and consent_ok(student_person_id, 'mastery'));

-- Reads are unchanged: mastery_teacher_read shows teachers every check (peer or teacher) for the
-- students they teach in that course; mastery_student shows a student their own checks, including
-- peer checks of them. A checker does not read back the checks they issued. Agents still have no
-- insert grant on mastery_check.
