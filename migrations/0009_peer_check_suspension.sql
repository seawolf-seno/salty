-- Salty 0009: a student who abuses peer checks loses the privilege (Seno, 2026-12-21).
--
-- 0008 stays as it is: a student holding Extending may certify a classmate at Proficient. This
-- migration adds the consequence for abusing it.
--
-- 1. Only a teacher decides what counts as abuse. It is a human judgment: no agent or model may
--    flag. What the database enforces: EXECUTE on flag/retract is granted to salty_tools_teacher
--    only, and a login that is a member of salty_agent is refused. The database cannot tell a
--    teacher typing from a model calling through a teacher's pacifica-tools session, so
--    pacifica-tools MUST NOT expose flag_peer_check_abuse or retract_peer_check_strike as MCP tools
--    a model can call: only a human-only CLI, or an approval_item that a human decides.
--    The teacher must teach the checked student in the objective's course with mastery consent
--    (the same test as mastery_teacher_read). So a flag fails closed when the classmate has left
--    the course or the family withdrew mastery consent: the teacher can't see the check either.
--    flag_peer_check_abuse(check, note):
--      a. records a strike against the checker, with the teacher's note;
--      b. voids the peer check (voided_at, voided_by, void_reason). current_mastery ignores voided
--         checks, so the classmate's level falls back to what it was without it. The trigger allows
--         a void only by staff and only when a strike for that check exists.
-- 2. Strikes count per school year: the school_year that contains the flag date. They reset each
--    year (Seno confirmed 2026-12-21). Strike 1: suspended 7 days, the flag day included (flagged
--    Monday, back the next Monday). Strike 2: 30 days. Strike 3 or more: through the school year's
--    last day. A strike's number is its place among the checker's counted strikes that year, so it
--    is computed, not stored; retracting one renumbers the rest.
--    One incident does not escalate: a flag on a check recorded before the checker's most recent
--    counted strike that school year was flagged attaches to that strike's incident, whether or not
--    its suspension is still running (recorded and linked in attached_to, which always points at the
--    incident's first strike; it gets no number and adds no time). An incident counts once: as its
--    earliest unretracted strike, so retracting the first strike of an incident hands the count to
--    the next one attached to it, and abuse found later is not erased with it. Open for Seno.
--    Flags must run at READ COMMITTED (the default): the advisory lock that serializes flags on one
--    checker only helps if the statements after it see the other flag's commit.
--    "Today" is the school's date (school_today(), America/Los_Angeles), whatever the session's
--    TimeZone. peer_check_suspended_until(person) is the last day of the suspension (inclusive), or
--    null when the person is not suspended. The privilege returns the day after.
-- 3. A suspended checker is refused like any other refusal in 0008: record_peer_check returns null
--    and the attempt is logged in peer_check_attempt (raising would roll the log row back). The
--    refusal is about the student themselves, so pacifica-tools may tell them plainly: on null it
--    calls peer_check_suspended_until(self) and, when that is not null, says "You can record peer
--    checks again on <date + 1>" (or "next school year" after a third strike), and can show the
--    strikes from my_peer_check_strikes(). The trigger enforces the suspension for every writer.
-- 4. A teacher can retract a strike made in error (the flagging teacher or any teacher of the
--    checker). Retraction is recorded (who, when, why); strikes are never deleted. Retracting does
--    NOT restore the voided check: the teacher can check the classmate directly, in person.
-- 5. Reads. The checker reads their own strikes, the teacher's note and the flagging teacher's id
--    and name (Seno, 2026-12-21: a student should know why and who), while they allow mastery.
--    Teachers of the checker read strikes, gated on the checker's mastery consent. A teacher of the
--    classmate only sees the void on the classmate's check (mastery_teacher_read), not the strike.
--    The classmate and agents see no voided rows and no strikes: a void reveals that the checker
--    got a strike. Nobody writes except through the functions; salty_owner has everything.

set local role salty_owner;

-- ======================================================= the school's date
create function school_today() returns date
language sql stable security definer set search_path = public, pg_temp as $$
  select (now() at time zone 'America/Los_Angeles')::date
$$;
comment on function school_today() is
  'Today at the school (America/Los_Angeles), independent of the session TimeZone (0009)';

-- ======================================================= voiding a peer check
alter table mastery_check
  add column voided_at timestamptz,
  add column voided_by uuid references person(id),
  add column void_reason text check (void_reason in ('peer_check_abuse'));
alter table mastery_check add constraint mastery_check_void_shape
  check ((voided_at is null and voided_by is null and void_reason is null)
      or (voided_at is not null and voided_by is not null and void_reason is not null
          and checked_by_role = 'peer'));
comment on column mastery_check.voided_at is
  'Set when a teacher voids a peer check for abuse (0009). A voided check does not count in current_mastery.';

-- Same columns as 0008; voided checks no longer count.
create or replace view current_mastery with (security_invoker = true) as
select distinct on (m.student_person_id, m.objective_id)
       m.student_person_id, m.objective_id, m.level, m.checked_by, m.checked_at, m.checked_by_role
from mastery_check m
where m.voided_at is null
  and (m.checked_by_role = 'teacher'
   or coalesce((select t.level from mastery_check t
                where t.student_person_id = m.student_person_id and t.objective_id = m.objective_id
                  and t.checked_by_role = 'teacher' and t.voided_at is null and t.checked_at <= m.checked_at
                order by t.checked_at desc, t.id desc limit 1), 'not_yet') < m.level)
order by m.student_person_id, m.objective_id, m.checked_at desc, (m.checked_by_role = 'teacher') desc, m.id;

-- The classmate and agents never see a voided row (it would reveal the checker's strike).
alter policy mastery_student on mastery_check
  using (student_person_id = current_person_id() and consent_ok(student_person_id, 'mastery')
         and voided_at is null);
alter policy mastery_agent_read on mastery_check
  using (teaches_student_in_course(student_person_id, objective_course(objective_id))
         and consent_ok(student_person_id, 'mastery') and consent_ok(student_person_id, 'ai_processing')
         and voided_at is null);

-- ======================================================= strikes
create table peer_check_strike (
  id uuid primary key default gen_random_uuid(),
  checker_person_id uuid not null references person(id),
  student_person_id uuid not null references person(id),      -- the classmate the check was about
  mastery_check_id uuid not null unique references mastery_check(id),
  school_year_id uuid not null references school_year(id),
  flagged_on date not null,
  flagged_at timestamptz not null default now(),
  flagged_by uuid not null references person(id),
  note text not null check (btrim(note) <> '' and length(note) <= 2000),
  attached_to uuid references peer_check_strike(id),          -- the incident's first strike (same checker, same year)
  retracted_at timestamptz,
  retracted_by uuid references person(id),
  retract_note text check (retract_note is null or (btrim(retract_note) <> '' and length(retract_note) <= 2000)),
  check (attached_to is distinct from id),
  check ((retracted_at is null and retracted_by is null and retract_note is null)
      or (retracted_at is not null and retracted_by is not null and retract_note is not null))
);
create index on peer_check_strike (checker_person_id, school_year_id, flagged_at);
alter table peer_check_strike enable row level security;
comment on table peer_check_strike is
  'A teacher''s finding that a student abused peer checks (0009). Never deleted; retraction is recorded. '
  'Strike numbers and suspensions are computed per school year by peer_check_suspended_until(). '
  'attached_to: the first strike of the same incident (a check made before that incident was flagged); '
  'an incident counts once, as its earliest unretracted strike.';

-- attached_to points at the first strike of an incident by the same checker in the same school year.
create function peer_check_strike_attach_ok() returns trigger
language plpgsql set search_path = public, pg_temp as $$
begin
  if new.attached_to is not null and not exists (
       select 1 from peer_check_strike h
       where h.id = new.attached_to and h.attached_to is null
         and h.checker_person_id = new.checker_person_id and h.school_year_id = new.school_year_id) then
    raise exception 'attached_to must be the first strike of an incident by the same checker in the same school year';
  end if;
  return new;
end $$;
create trigger peer_check_strike_attach_ok before insert on peer_check_strike
  for each row execute function peer_check_strike_attach_ok();

-- Strikes are audited: no delete, and the only change is a one-time retraction. Applies to the owner too.
create function peer_check_strike_guard() returns trigger
language plpgsql set search_path = public, pg_temp as $$
begin
  if tg_op = 'DELETE' then
    raise exception 'peer check strikes are never deleted (retract instead)';
  end if;
  if old.retracted_at is not null
     or (to_jsonb(new) - 'retracted_at' - 'retracted_by' - 'retract_note')
        is distinct from (to_jsonb(old) - 'retracted_at' - 'retracted_by' - 'retract_note') then
    raise exception 'a peer check strike can only be retracted, once';
  end if;
  return new;
end $$;
create trigger peer_check_strike_guard before update or delete on peer_check_strike
  for each row execute function peer_check_strike_guard();
create function peer_check_strike_no_truncate() returns trigger
language plpgsql set search_path = public, pg_temp as $$
begin raise exception 'peer check strikes are never deleted'; end $$;
create trigger peer_check_strike_no_truncate before truncate on peer_check_strike
  for each statement execute function peer_check_strike_no_truncate();

-- ======================================================= suspension (computed)
-- Each counted strike flagged on or before p_today, numbered within its school year, and the last
-- day it keeps the checker suspended. An incident (a first strike and those attached to it) counts
-- once, as its earliest unretracted strike. Owner-only (any person, any date).
create function peer_check_strike_terms(p_person uuid, p_today date)
returns table (strike_id uuid, strike_number int, suspended_through date)
language sql stable security definer set search_path = public, pg_temp as $$
  select s.id, s.n::int,
         case when s.n = 1 then s.flagged_on + 6
              when s.n = 2 then s.flagged_on + 29
              else y.ends_on end
  from (select k.*, row_number() over (partition by k.school_year_id order by k.flagged_at, k.id) as n
        from (select distinct on (coalesce(i.attached_to, i.id)) i.*
              from peer_check_strike i
              where i.checker_person_id = p_person and i.retracted_at is null and i.flagged_on <= p_today
              order by coalesce(i.attached_to, i.id), (i.attached_to is not null), i.flagged_at, i.id) k) s
  join school_year y on y.id = s.school_year_id
$$;

-- Last day of the suspension on p_today (inclusive), or null. Owner-only: tests pass fixed dates.
create function peer_check_suspended_until(p_person uuid, p_today date) returns date
language sql stable security definer set search_path = public, pg_temp as $$
  select max(suspended_through) from peer_check_strike_terms(p_person, p_today)
  where suspended_through >= p_today
$$;

-- The callable form: the school's today, about yourself or a student you teach (with mastery
-- consent). Anyone else is an error, not a null (null means "not suspended").
create function peer_check_suspended_until(p_person uuid) returns date
language plpgsql stable security definer set search_path = public, pg_temp as $$
begin
  if current_person_id() is null or p_person is null
     or not ((p_person = current_person_id() and in_record(p_person))
             or (teaches_student(p_person) and consent_ok(p_person, 'mastery'))) then
    raise exception 'not allowed';
  end if;
  return peer_check_suspended_until(p_person, school_today());
end $$;

-- A student's own strikes, with number, suspension, the teacher's note and who flagged them.
create function my_peer_check_strikes()
returns table (strike_id uuid, school_year text, flagged_on date, strike_number int, suspended_through date,
               note text, flagged_by uuid, flagged_by_name text, attached_to uuid,
               retracted_at timestamptz, retract_note text)
language sql stable security definer set search_path = public, pg_temp as $$
  select k.id, y.label, k.flagged_on, t.strike_number, t.suspended_through, k.note, k.flagged_by,
         concat_ws(' ', coalesce(p.preferred_name, p.legal_first_name), p.last_name),
         k.attached_to, k.retracted_at, k.retract_note
  from peer_check_strike k
  join school_year y on y.id = k.school_year_id
  join person p on p.id = k.flagged_by
  left join peer_check_strike_terms(k.checker_person_id, school_today()) t on t.strike_id = k.id
  where k.checker_person_id = current_person_id() and in_record(current_person_id())
    and consent_ok(current_person_id(), 'mastery')
  order by k.flagged_at
$$;

-- ======================================================= the rule (0008) + suspension, and the trigger
-- Suspension is checked first: it is about the checker alone, so it reveals nothing about the classmate.
create or replace function peer_check_refusal(p_checker uuid, p_student uuid, p_objective uuid, p_level mastery_level)
returns text language sql stable security definer set search_path = public, pg_temp as $$
  select case
    when p_checker is null or p_student is null or p_objective is null or p_level is null
      then 'peer check refused: checker, student, objective and level are required'
    when peer_check_suspended_until(p_checker, school_today()) is not null
      then 'peer check refused: the checker''s peer-check privilege is suspended through '
           || peer_check_suspended_until(p_checker, school_today())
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

-- As 0008, plus: an update that only voids a check skips the rule (the checker may since have been
-- suspended or left the course), but a void needs a staff voider and a strike for that check, and a
-- void is permanent.
create or replace function require_valid_checker() returns trigger
language plpgsql set search_path = public, pg_temp as $$
declare
  why text;
  is_owner boolean := pg_has_role(current_user, 'salty_owner', 'member');
begin
  if tg_op = 'UPDATE' then
    if old.voided_at is not null and (new.voided_at, new.voided_by, new.void_reason)
                                       is distinct from (old.voided_at, old.voided_by, old.void_reason) then
      raise exception 'a voided check stays voided';
    end if;
    if (to_jsonb(new) - 'voided_at' - 'voided_by' - 'void_reason')
       = (to_jsonb(old) - 'voided_at' - 'voided_by' - 'void_reason') then
      if old.voided_at is null and new.voided_at is not null then
        if not is_staff(new.voided_by) then
          raise exception 'a check is voided only by staff';
        end if;
        if not exists (select 1 from peer_check_strike where mastery_check_id = new.id) then
          raise exception 'a check is voided only with a strike (flag_peer_check_abuse)';
        end if;
      end if;
      return new;
    end if;
  end if;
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

-- ======================================================= who may flag or retract
-- A staff caller whose login is not a member of salty_agent (superusers are members of everything,
-- so they are skipped: they bypass the grants anyway). This is all the database can check; see the
-- pacifica-tools requirement at the top of this file.
create function peer_check_judge_ok() returns boolean
language sql stable security definer set search_path = public, pg_temp as $$
  select current_person_id() is not null and is_staff(current_person_id())
     and ((select rolsuper from pg_roles where rolname = session_user)
          or not pg_has_role(session_user, 'salty_agent', 'member'))
$$;

-- Strike the checker and void the peer check. The teacher must teach the checked student in the
-- objective's course with mastery consent (the test mastery_teacher_read uses), so a teacher can flag
-- only a check they can see. Any other check id gets the same 'peer check flag refused'.
-- Returns the strike's number and the suspension it sets (for an attached flag: the strike it joined).
create function flag_peer_check_abuse(p_check uuid, p_note text)
returns table (strike_id uuid, strike_number int, suspended_through date)
language plpgsql volatile security definer set search_path = public, pg_temp as $$
declare
  m mastery_check;
  v_today date := school_today();
  v_year uuid;
  v_id uuid;
  v_incident uuid;         -- the incident this flag belongs to, if the check predates a counted strike
begin
  if current_setting('transaction_isolation') <> 'read committed' then
    raise exception 'flag_peer_check_abuse must run at read committed isolation';
  end if;
  if not peer_check_judge_ok() or p_check is null then
    raise exception 'peer check flag refused';
  end if;
  if p_note is null or btrim(p_note) = '' or length(p_note) > 2000 then
    raise exception 'a note (1 to 2000 characters) saying what happened is required';
  end if;
  select * into m from mastery_check where id = p_check for update;
  if not found or m.checked_by_role <> 'peer'
     or not teaches_student_in_course(m.student_person_id, objective_course(m.objective_id))
     or not consent_ok(m.student_person_id, 'mastery') then
    raise exception 'peer check flag refused';
  end if;
  if m.voided_at is not null then
    raise exception 'this peer check is already voided';
  end if;
  select id into v_year from school_year where v_today between starts_on and ends_on;
  if v_year is null then
    raise exception 'no school year contains %: load the school calendar before flagging', v_today;
  end if;
  -- Serialize flags on one checker so two at once can't both count.
  perform pg_advisory_xact_lock(hashtext('peer_check_strike:' || m.checked_by::text));
  -- The most recent counted strike this year that was flagged after the check was made: same incident.
  select coalesce(k.attached_to, k.id) into v_incident
  from peer_check_strike_terms(m.checked_by, v_today) t join peer_check_strike k on k.id = t.strike_id
  where k.school_year_id = v_year and k.flagged_at > m.checked_at
  order by k.flagged_at desc, k.id desc limit 1;
  insert into peer_check_strike (checker_person_id, student_person_id, mastery_check_id, school_year_id,
                                 flagged_on, flagged_by, note, attached_to)
  values (m.checked_by, m.student_person_id, p_check, v_year, v_today, current_person_id(), btrim(p_note),
          v_incident)
  returning id into v_id;
  update mastery_check set voided_at = now(), voided_by = current_person_id(), void_reason = 'peer_check_abuse'
  where id = p_check;
  return query select t.strike_id, t.strike_number, t.suspended_through
               from peer_check_strike_terms(m.checked_by, v_today) t join peer_check_strike k on k.id = t.strike_id
               where coalesce(k.attached_to, k.id) = coalesce(v_incident, v_id);
end $$;

-- Retract a strike made in error: the flagging teacher or any teacher of the checker. Returns the
-- checker's suspension after the change (null: not suspended). The voided check stays voided.
-- If the strike was the first of an incident, the next unretracted strike attached to it counts instead.
create function retract_peer_check_strike(p_strike uuid, p_note text) returns date
language plpgsql volatile security definer set search_path = public, pg_temp as $$
declare k peer_check_strike;
begin
  if not peer_check_judge_ok() or p_strike is null then
    raise exception 'strike retraction refused';
  end if;
  if p_note is null or btrim(p_note) = '' or length(p_note) > 2000 then
    raise exception 'a note (1 to 2000 characters) saying why is required';
  end if;
  select * into k from peer_check_strike where id = p_strike for update;
  if not found or not (k.flagged_by = current_person_id() or teaches_student(k.checker_person_id)) then
    raise exception 'strike retraction refused';
  end if;
  if k.retracted_at is not null then
    raise exception 'this strike is already retracted';
  end if;
  update peer_check_strike set retracted_at = now(), retracted_by = current_person_id(), retract_note = btrim(p_note)
  where id = p_strike;
  return peer_check_suspended_until(k.checker_person_id, school_today());
end $$;

-- ======================================================= grants and RLS
revoke execute on function school_today() from public;
revoke execute on function peer_check_strike_guard() from public;
revoke execute on function peer_check_strike_attach_ok() from public;
revoke execute on function peer_check_strike_no_truncate() from public;
revoke execute on function peer_check_strike_terms(uuid, date) from public;
revoke execute on function peer_check_suspended_until(uuid, date) from public;
revoke execute on function peer_check_suspended_until(uuid) from public;
revoke execute on function my_peer_check_strikes() from public;
revoke execute on function peer_check_judge_ok() from public;
revoke execute on function flag_peer_check_abuse(uuid, text) from public;
revoke execute on function retract_peer_check_strike(uuid, text) from public;

grant execute on function school_today() to salty_tools_teacher, salty_tools_student, salty_agent;
grant execute on function flag_peer_check_abuse(uuid, text), retract_peer_check_strike(uuid, text)
  to salty_tools_teacher;
grant execute on function peer_check_suspended_until(uuid) to salty_tools_teacher, salty_tools_student;
grant execute on function my_peer_check_strikes() to salty_tools_student;

-- Reads only; writes go through the functions (no INSERT/UPDATE/DELETE grant). Agents: nothing.
grant select on peer_check_strike to salty_tools_teacher, salty_tools_student;
create policy strike_teacher on peer_check_strike for select to salty_tools_teacher
  using (teaches_student(checker_person_id) and consent_ok(checker_person_id, 'mastery'));
create policy strike_student on peer_check_strike for select to salty_tools_student
  using (checker_person_id = current_person_id() and in_record(current_person_id())
         and consent_ok(current_person_id(), 'mastery'));
