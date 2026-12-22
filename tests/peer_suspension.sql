-- Peer check suspension (migration 0009). Throwaway database; rolls back anyway.
-- Fictional people (fixtures/01, 02): Iris (…05) holds Extending on CSP-01 and is the checker here;
-- Ben (…06) is the classmate she checks; Casey (7a…01) teaches every section; Dana (7a…02) is staff
-- and teaches nobody. Robin (7a…09, made below, fictional) teaches Iris but not Ben.
-- Durations and the year reset use fixed dates in two fictional school years (2040-41, 2041-42) and
-- the owner-only peer_check_suspended_until(person, date). Today's paths use school_today() (America/Los_Angeles).
\set ON_ERROR_STOP on
begin;

create function pg_temp.check(ok boolean, what text) returns void language plpgsql as $$
begin
  if ok is distinct from true then raise exception 'FAILED: %', what; end if;
  raise notice 'ok: %', what;
end $$;

create function pg_temp.as_text(r text, pid text, q text) returns text language plpgsql as $$
declare t text;
begin
  execute format('set local role %I', r);
  perform set_config('salty.person_id', coalesce(pid, ''), true);
  execute q into t;
  execute 'reset role';
  perform set_config('salty.person_id', '', true);
  return t;
end $$;

create function pg_temp.refuses_with(r text, pid text, q text, pattern text, what text) returns void language plpgsql as $$
begin
  begin
    execute format('set local role %I', r);
    perform set_config('salty.person_id', coalesce(pid, ''), true);
    execute q;
  exception when others then
    if sqlerrm not like pattern then
      raise exception 'FAILED: % (refused for another reason: %)', what, sqlerrm;
    end if;
    raise notice 'ok: %', what;
    return;
  end;
  execute 'reset role';
  raise exception 'FAILED: % (statement succeeded)', what;
end $$;

create function pg_temp.owner_refused(q text, pattern text, what text) returns void language plpgsql as $$
begin
  begin
    execute q;
  exception when others then
    if sqlerrm not like pattern then raise exception 'FAILED: % (refused for another reason: %)', what, sqlerrm; end if;
    raise notice 'ok: %', what;
    return;
  end;
  raise exception 'FAILED: % (statement succeeded)', what;
end $$;

create function pg_temp.rpc(p_student text, p_code text) returns text language sql as $$
  select format('select record_peer_check(%L, %L, %L)', p_student,
                (select id from objective where code = p_code), 'Explained it back at the desk, AI off.')
$$;

\set mateo '5a000000-0000-4000-8000-000000000004'
\set iris  '5a000000-0000-4000-8000-000000000005'
\set ben   '5a000000-0000-4000-8000-000000000006'
\set casey '7a000000-0000-4000-8000-000000000001'
\set dana  '7a000000-0000-4000-8000-000000000002'
\set robin '7a000000-0000-4000-8000-000000000009'
\set avery '7a000000-0000-4000-8000-000000000008'

create function pg_temp.ben_csp01() returns text language sql as $$
  select checked_by_role || ':' || level from current_mastery
  where student_person_id = '5a000000-0000-4000-8000-000000000006'
    and objective_id = (select id from objective where code = 'CSP-01')
$$;
-- Iris's newest unvoided peer check of Ben (as the owner).
create function pg_temp.last_check() returns uuid language sql as $$
  select id from mastery_check where checked_by = '5a000000-0000-4000-8000-000000000005'
    and student_person_id = '5a000000-0000-4000-8000-000000000006' and checked_by_role = 'peer' and voided_at is null
  order by checked_at desc, id desc limit 1
$$;
create function pg_temp.flag_sql(p_check uuid, p_note text) returns text language sql as $$
  select format('select concat_ws(''|'', strike_number, suspended_through) from flag_peer_check_abuse(%L, %L)', p_check, p_note)
$$;

-- ---------------------------------------------------------------- setup (fictional)
-- A school year must contain today for flagging. The fixture year covers 2026-08-19..2027-06-04; add a
-- one-day year if the suite runs outside it.
insert into school_year (label, starts_on, ends_on)
select 'test-today', school_today(), school_today()
where not exists (select 1 from school_year where school_today() between starts_on and ends_on);
-- Robin teaches Iris (Advanced CS, a new section) and not Ben.
insert into person (id, legal_first_name, last_name, is_sample) values (:'robin', 'Robin', 'Achebe', true);
insert into role_assignment (person_id, role, starts_on) values (:'robin', 'staff', '2026-08-01');
insert into staff_profile (person_id, title, department, is_faculty) values (:'robin', 'Teacher', 'Science and Technology', true);
insert into section (id, course_id, term_id, teacher_person_id, label) values
  ('2b000000-0000-4000-8000-000000000099', '2a000000-0000-4000-8000-000000000002', '3b000000-0000-4000-8000-000000000001', :'robin', 'Test');
insert into section_roster (section_id, student_person_id, added_on) values
  ('2b000000-0000-4000-8000-000000000099', :'iris', '2027-01-05');
-- Avery teaches Ben (Physics, a new section) and not Iris.
insert into person (id, legal_first_name, last_name, is_sample) values (:'avery', 'Avery', 'Lindqvist', true);
insert into role_assignment (person_id, role, starts_on) values (:'avery', 'staff', '2026-08-01');
insert into staff_profile (person_id, title, department, is_faculty) values (:'avery', 'Teacher', 'Science and Technology', true);
insert into section (id, course_id, term_id, teacher_person_id, label) values
  ('2b000000-0000-4000-8000-000000000098', '2a000000-0000-4000-8000-000000000004', '3b000000-0000-4000-8000-000000000001', :'avery', 'Test');
insert into section_roster (section_id, student_person_id, added_on) values
  ('2b000000-0000-4000-8000-000000000098', :'ben', '2027-01-05');
insert into mastery_check (student_person_id, objective_id, level, checked_by, checked_at)
select :'ben', id, 'developing', :'casey', now() - interval '3 days' from objective where code = 'CSP-01';

-- ---------------------------------------------------------------- the peer check that will be flagged
select pg_temp.check(pg_temp.as_text('salty_tools_student', :'iris', pg_temp.rpc(:'ben', 'CSP-01')) is not null
                     and pg_temp.as_text('salty_tools_student', :'ben', 'select pg_temp.ben_csp01()') = 'peer:proficient',
  'Iris certifies Ben (0008 unchanged): Ben is at Proficient');
select pg_temp.check(pg_temp.as_text('salty_tools_student', :'iris', format('select coalesce(peer_check_suspended_until(%L)::text, ''none'')', :'iris')) = 'none',
  'Iris is not suspended');
select pg_temp.last_check() as chk1 \gset
-- A second check of Ben by Iris, recorded an hour earlier (owner backdates it; the rule still holds).
select pg_temp.as_text('salty_tools_student', :'iris', pg_temp.rpc(:'ben', 'CSP-01'));
select (select id from mastery_check where checked_by = :'iris' and checked_by_role = 'peer' and id <> :'chk1') as chka \gset
update mastery_check set checked_at = now() - interval '1 hour' where id = :'chka';
select pg_temp.check(pg_temp.last_check() = :'chk1', 'fixture: chk1 is the newer of two peer checks of Ben');

-- ---------------------------------------------------------------- who may flag
select pg_temp.check(not has_function_privilege('salty_agent', 'flag_peer_check_abuse(uuid, text)', 'execute')
                     and not has_function_privilege('salty_tools_student', 'flag_peer_check_abuse(uuid, text)', 'execute')
                     and has_function_privilege('salty_tools_teacher', 'flag_peer_check_abuse(uuid, text)', 'execute'),
  'only the teacher role may execute flag_peer_check_abuse');
select pg_temp.refuses_with('salty_agent', :'casey', pg_temp.flag_sql(:'chk1', 'agent says so'),
  'permission denied%', 'an agent (acting for Casey) cannot flag');
select pg_temp.refuses_with('salty_tools_student', :'ben', pg_temp.flag_sql(:'chk1', 'student says so'),
  'permission denied%', 'a student cannot flag');
select pg_temp.refuses_with('salty_tools_teacher', :'dana', pg_temp.flag_sql(:'chk1', 'not my student'),
  'peer check flag refused', 'a teacher who does not teach the checked student cannot flag');
select pg_temp.refuses_with('salty_tools_teacher', :'robin', pg_temp.flag_sql(:'chk1', 'I teach the checker only'),
  'peer check flag refused', 'teaching only the checker is not enough to flag');
select pg_temp.refuses_with('salty_tools_teacher', :'casey',
  pg_temp.flag_sql((select id from mastery_check where checked_by_role = 'teacher' limit 1), 'a teacher check'),
  'peer check flag refused', 'a teacher check cannot be flagged (same generic error)');
select pg_temp.refuses_with('salty_tools_teacher', :'casey', pg_temp.flag_sql(gen_random_uuid(), 'no such check'),
  'peer check flag refused', 'an unknown id gets the same generic error');
select pg_temp.refuses_with('salty_tools_teacher', :'casey', pg_temp.flag_sql(:'chk1', '  '),
  'a note%required', 'a blank note is refused');
select pg_temp.refuses_with('salty_tools_teacher', null, pg_temp.flag_sql(:'chk1', 'no person'),
  'peer check flag refused', 'no person id: refused');
-- A login that is a member of salty_agent is refused even with the teacher grant.
create role salty_test_agent_login nologin;
grant salty_agent, salty_tools_teacher to salty_test_agent_login;
set local session authorization salty_test_agent_login;
select set_config('salty.person_id', :'casey', true);
do $$ begin
  perform flag_peer_check_abuse(pg_temp.last_check(), 'via an agent login');
  raise exception 'FAILED: an agent login flagged';
exception when others then
  if sqlerrm <> 'peer check flag refused' then raise exception 'FAILED: agent login refused for another reason: %', sqlerrm; end if;
end $$;
reset session authorization;
select set_config('salty.person_id', '', true);
select pg_temp.check(true, 'a login that is also salty_agent cannot flag, even with the teacher role');

-- ---------------------------------------------------------------- the flag: void + strike 1
select pg_temp.check(pg_temp.as_text('salty_tools_teacher', :'casey', pg_temp.flag_sql(:'chk1', 'Signed off without watching Ben explain it.'))
                     = '1|' || (school_today() + 6)::text,
  'Casey flags: strike 1, suspended through today + 6 (7 days with the flag day)');
select pg_temp.check((select voided_at is not null and voided_by = :'casey' and void_reason = 'peer_check_abuse'
                      from mastery_check where id = :'chk1'),
  'the peer check is voided (who, when, fixed reason), not deleted');
select pg_temp.check(pg_temp.as_text('salty_tools_teacher', :'casey', format(
  'select count(*)::text from current_mastery c join mastery_check m on m.student_person_id = c.student_person_id and m.objective_id = c.objective_id and m.checked_at = c.checked_at where m.id = %L', :'chk1')) = '0',
  'the voided check no longer counts in current_mastery (Ben''s other, unflagged peer check still does)');
select pg_temp.check(pg_temp.as_text('salty_tools_student', :'ben', 'select count(*)::text from mastery_check where voided_at is not null') = '0'
                     and pg_temp.as_text('salty_tools_student', :'ben', format('select count(*)::text from mastery_check where id = %L', :'chk1')) = '0'
                     and pg_temp.as_text('salty_tools_student', :'ben', 'select count(*)::text from mastery_check') <> '0',
  'B1: the classmate reads none of the voided rows (they would reveal the strike), still reads his other checks');
savepoint ai_on;
insert into consent_grant (subject_person_id, grantor_person_id, scope, status, granted_at)
values (:'ben', '9a000000-0000-4000-8000-000000000006', 'ai_processing', 'granted', now());
select pg_temp.check(pg_temp.as_text('salty_agent', :'casey', format('select count(*)::text from mastery_check where student_person_id = %L', :'ben')) <> '0'
                     and pg_temp.as_text('salty_agent', :'casey', 'select count(*)::text from mastery_check where voided_at is not null') = '0',
  'B2: with the classmate allowing ai_processing, an agent reads his checks but no voided row');
rollback to savepoint ai_on;
select pg_temp.check(pg_temp.as_text('salty_tools_teacher', :'casey', format('select count(*)::text from mastery_check where id = %L and voided_at is not null', :'chk1')) = '1',
  'the classmate''s teacher still sees the void');
select pg_temp.check((select count(*) from peer_check_strike where checker_person_id = :'iris' and student_person_id = :'ben'
                        and mastery_check_id = :'chk1' and flagged_by = :'casey' and flagged_on = school_today()) = 1,
  'one strike recorded against Iris');
select pg_temp.refuses_with('salty_tools_teacher', :'casey', pg_temp.flag_sql(:'chk1', 'again'),
  'this peer check is already voided', 'a check is flagged once');
select pg_temp.owner_refused(format('update mastery_check set voided_at = null, voided_by = null, void_reason = null where id = %L', :'chk1'),
  'a voided check stays voided', 'a void cannot be undone, even by the owner');
select pg_temp.owner_refused(format($$update mastery_check set voided_at = now(), voided_by = %L, void_reason = 'peer_check_abuse' where id = %L$$, :'casey', :'chka'),
  'a check is voided only with a strike%', 'S4: no void without a strike, even by the owner');
select pg_temp.owner_refused(format($$update mastery_check set voided_at = now(), voided_by = %L, void_reason = 'peer_check_abuse' where id = %L$$, :'ben', :'chka'),
  'a check is voided only by staff', 'S4: a void names a staff member');

-- ---------------------------------------------------------------- refused while suspended
select pg_temp.check(pg_temp.as_text('salty_tools_student', :'iris', format('select peer_check_suspended_until(%L)::text', :'iris'))
                     = (school_today() + 6)::text,
  'Iris sees her own suspension date');
create temp table n0 as select count(*) as n from peer_check_attempt where checker_person_id = :'iris';
select pg_temp.check(pg_temp.as_text('salty_tools_student', :'iris', pg_temp.rpc(:'ben', 'CSP-01')) is null,
  'while suspended, record_peer_check returns null (no error, so the log row survives)');
select pg_temp.check((select count(*) from peer_check_attempt where checker_person_id = :'iris') = (select n + 1 from n0),
  'and the attempt is logged in peer_check_attempt');
select pg_temp.check((select count(*) from mastery_check where checked_by = :'iris' and checked_by_role = 'peer') = 2,
  'and no check is stored');
select pg_temp.owner_refused(
  format($$insert into mastery_check (student_person_id, objective_id, level, checked_by, checked_by_role)
           values (%L, %L, 'proficient', %L, 'peer')$$, :'ben', (select id from objective where code = 'CSP-01'), :'iris'),
  '%privilege is suspended through%', 'the trigger refuses a suspended checker for every writer (owner sees the reason)');
select pg_temp.check(pg_temp.as_text('salty_tools_teacher', :'casey', format('select peer_check_suspended_until(%L)::text', :'iris'))
                     = (school_today() + 6)::text,
  'a teacher of the checker sees the suspension date');
select pg_temp.refuses_with('salty_tools_student', :'ben', format('select peer_check_suspended_until(%L)', :'iris'),
  'not allowed', 'a classmate cannot ask about another student''s suspension');
select pg_temp.refuses_with('salty_tools_teacher', :'dana', format('select peer_check_suspended_until(%L)', :'iris'),
  'not allowed', 'a teacher who doesn''t teach the checker cannot ask');
select pg_temp.refuses_with('salty_agent', :'casey', format('select peer_check_suspended_until(%L)', :'iris'),
  'permission denied%', 'an agent cannot ask');
select pg_temp.check(not has_function_privilege('salty_tools_student', 'peer_check_suspended_until(uuid, date)', 'execute')
                     and not has_function_privilege('salty_tools_teacher', 'peer_check_suspended_until(uuid, date)', 'execute')
                     and not has_function_privilege('salty_tools_teacher', 'peer_check_strike_terms(uuid, date)', 'execute'),
  'the dated forms are owner-only (nobody picks their own "today")');

-- ---------------------------------------------------------------- reads (RLS)
select pg_temp.check(pg_temp.as_text('salty_tools_student', :'iris',
  'select strike_number || ''|'' || note || ''|'' || flagged_by || ''|'' || flagged_by_name || ''|'' || suspended_through from my_peer_check_strikes()')
  = '1|Signed off without watching Ben explain it.|' || :'casey' || '|Casey Morgan|' || (school_today() + 6)::text,
  'the checker sees strike number, note, flagging teacher (id and name) and the date');
select pg_temp.check(pg_temp.as_text('salty_tools_student', :'iris', 'select count(*)::text from peer_check_strike where flagged_by is not null and note <> ''''') = '1',
  'the checker reads her strike row directly, note and flagging teacher included');
select pg_temp.check(pg_temp.as_text('salty_tools_student', :'ben', 'select count(*)::text from peer_check_strike') = '0'
                     and pg_temp.as_text('salty_tools_student', :'ben', 'select count(*)::text from my_peer_check_strikes()') = '0',
  'the classmate reads no strikes (the note is about the checker)');
select pg_temp.check(pg_temp.as_text('salty_tools_teacher', :'casey', 'select count(*)::text from peer_check_strike') = '1'
                     and pg_temp.as_text('salty_tools_teacher', :'robin', 'select count(*)::text from peer_check_strike') = '1'
                     and pg_temp.as_text('salty_tools_teacher', :'dana', 'select count(*)::text from peer_check_strike') = '0',
  'teachers of the checker read the strike; other staff read nothing');
select pg_temp.check(pg_temp.as_text('salty_tools_teacher', :'avery', 'select count(*)::text from peer_check_strike') = '0',
  'B3: a teacher of only the classmate reads no strike');
savepoint iris_no_mastery;
insert into consent_grant (subject_person_id, grantor_person_id, scope, status, granted_at)
values (:'iris', '9a000000-0000-4000-8000-000000000005', 'mastery', 'denied', now());
select pg_temp.check(pg_temp.as_text('salty_tools_teacher', :'casey', 'select count(*)::text from peer_check_strike') = '0'
                     and pg_temp.as_text('salty_tools_teacher', :'robin', 'select count(*)::text from peer_check_strike') = '0',
  'B3: when the checker''s family denies mastery, her teachers read no strikes');
select pg_temp.refuses_with('salty_tools_teacher', :'casey', format('select peer_check_suspended_until(%L)', :'iris'),
  'not allowed', 'B3: and cannot ask her suspension date');
select pg_temp.check(pg_temp.as_text('salty_tools_student', :'iris', 'select count(*)::text from peer_check_strike') = '0'
                     and pg_temp.as_text('salty_tools_student', :'iris', 'select count(*)::text from my_peer_check_strikes()') = '0',
  'B3: the checker herself reads no strike rows without mastery consent');
select pg_temp.check(pg_temp.as_text('salty_tools_student', :'iris', format('select peer_check_suspended_until(%L)::text', :'iris'))
                     = (school_today() + 6)::text,
  'B3: she can still ask her own suspension date');
rollback to savepoint iris_no_mastery;

-- ---------------------------------------------------------------- S1: the school's date, not the session's
create function pg_temp.in_zone(z text) returns text language plpgsql as $$
declare t text;
begin
  perform set_config('timezone', z, true);
  t := school_today()::text || '|' || peer_check_suspended_until('5a000000-0000-4000-8000-000000000005', school_today())::text;
  perform set_config('timezone', 'America/Los_Angeles', true);
  return t;
end $$;
select pg_temp.check(pg_temp.in_zone('Pacific/Kiritimati') = pg_temp.in_zone('Etc/GMT+12')
                     and pg_temp.in_zone('UTC') = pg_temp.in_zone('America/Los_Angeles')
                     and split_part(pg_temp.in_zone('UTC'), '|', 1) = (now() at time zone 'America/Los_Angeles')::date::text,
  'S1: school_today() and the suspension answer do not move with the session TimeZone (UTC+14 vs UTC-12)');

-- ---------------------------------------------------------------- S3: one incident does not escalate in one sitting
select pg_temp.check(pg_temp.as_text('salty_tools_teacher', :'casey', pg_temp.flag_sql(:'chka', 'Same afternoon: also signed off Ben earlier.'))
                     = '1|' || (school_today() + 6)::text,
  'S3: flagging a check made before the current suspension began attaches to strike 1 (same date)');
select pg_temp.check((select attached_to = (select id from peer_check_strike where mastery_check_id = :'chk1')
                      from peer_check_strike where mastery_check_id = :'chka')
                     and (select voided_at is not null from mastery_check where id = :'chka'),
  'S3: the attached strike is recorded and linked, and its check is voided');
select pg_temp.check(pg_temp.as_text('salty_tools_student', :'iris',
                       'select string_agg(coalesce(strike_number::text, ''attached''), '','' order by flagged_on, attached_to nulls first) from my_peer_check_strikes()') = '1,attached'
                     and pg_temp.as_text('salty_tools_student', :'iris', format('select peer_check_suspended_until(%L)::text', :'iris')) = (school_today() + 6)::text,
  'S3: still strike 1 and 7 days; the checker sees the second flag as attached');
select pg_temp.check(pg_temp.as_text('salty_tools_student', :'ben', 'select pg_temp.ben_csp01()') = 'teacher:developing'
                     and pg_temp.as_text('salty_tools_teacher', :'casey', 'select pg_temp.ben_csp01()') = 'teacher:developing',
  'both peer checks voided: Ben falls back to the teacher''s Developing (as Ben and as his teacher)');
select pg_temp.refuses_with('salty_agent', :'casey', 'select count(*) from peer_check_strike',
  'permission denied%', 'agents read no strikes');
select pg_temp.refuses_with('salty_agent', :'casey', 'select count(*) from my_peer_check_strikes()',
  'permission denied%', 'agents cannot call my_peer_check_strikes');
select pg_temp.refuses_with('salty_tools_teacher', :'casey',
  format('update peer_check_strike set note = ''edited'' where checker_person_id = %L', :'iris'),
  'permission denied%', 'teachers cannot edit strikes directly');
select pg_temp.refuses_with('salty_tools_teacher', :'casey', 'delete from peer_check_strike',
  'permission denied%', 'teachers cannot delete strikes');
select pg_temp.refuses_with('salty_tools_student', :'iris', 'delete from peer_check_strike',
  'permission denied%', 'the checker cannot delete her strike');
select pg_temp.refuses_with('salty_tools_teacher', :'casey',
  format($$insert into peer_check_strike (checker_person_id, student_person_id, mastery_check_id, school_year_id, flagged_on, flagged_by, note)
           values (%L, %L, %L, (select id from school_year limit 1), school_today(), %L, 'x')$$, :'iris', :'ben', :'chk1', :'casey'),
  'permission denied%', 'teachers cannot insert strikes (only through the function)');
select pg_temp.owner_refused('delete from peer_check_strike', 'peer check strikes are never deleted%', 'not even the owner deletes a strike');
select pg_temp.owner_refused('update peer_check_strike set note = ''edited''', 'a peer check strike can only be retracted, once',
  'not even the owner edits a strike');

-- ---------------------------------------------------------------- retraction
select pg_temp.check(not has_function_privilege('salty_agent', 'retract_peer_check_strike(uuid, text)', 'execute')
                     and not has_function_privilege('salty_tools_student', 'retract_peer_check_strike(uuid, text)', 'execute'),
  'agents and students cannot retract');
select (select id from peer_check_strike where mastery_check_id = :'chk1') as s1 \gset
select pg_temp.refuses_with('salty_tools_teacher', :'dana', format('select retract_peer_check_strike(%L, ''no'')', :'s1'),
  'strike retraction refused', 'a teacher who neither flagged nor teaches the checker cannot retract');
select pg_temp.refuses_with('salty_tools_teacher', :'robin', format('select retract_peer_check_strike(%L, '''')', :'s1'),
  'a note%required', 'retraction needs a note');
select (select id from peer_check_strike where mastery_check_id = :'chka') as sa \gset
select pg_temp.refuses_with('salty_tools_teacher', :'robin', format('select retract_peer_check_strike(%L, ''not mine'')', :'s1'),
  'strike retraction refused', '0010: a teacher of the checker who did not flag cannot retract');
select pg_temp.check(pg_temp.as_text('salty_tools_teacher', :'casey',
                       format('select coalesce(retract_peer_check_strike(%L, ''Iris was checking a different objective; my mistake.'')::text, ''none'')', :'s1'))
                     = (school_today() + 6)::text,
  'R1: retracting the first strike of an incident hands the count to the strike attached to it (still suspended)');
select pg_temp.check((select string_agg(strike_id::text || ':' || strike_number, ',') from peer_check_strike_terms(:'iris', school_today()))
                     = :'sa' || ':1',
  'R1: exactly one counted strike remains, the attached one, as strike 1');
select pg_temp.check(pg_temp.as_text('salty_tools_teacher', :'casey',
                       format('select coalesce(retract_peer_check_strike(%L, ''Same mistake.'')::text, ''none'')', :'sa')) = 'none',
  'retracting that one too: the suspension recomputes to none');
select pg_temp.check((select retracted_at is not null and retracted_by = :'casey' from peer_check_strike where id = :'s1')
                     and (select count(*) from peer_check_strike) = 2,
  'the retraction is recorded; the strikes are kept');
select pg_temp.check(pg_temp.as_text('salty_tools_student', :'iris', format('select coalesce(peer_check_suspended_until(%L)::text, ''none'')', :'iris')) = 'none',
  'Iris is no longer suspended');
select pg_temp.check((select voided_at is not null from mastery_check where id = :'chk1')
                     and pg_temp.as_text('salty_tools_student', :'ben', 'select pg_temp.ben_csp01()') = 'teacher:developing',
  'retracting does not restore the voided check (the teacher re-checks in person)');
select pg_temp.refuses_with('salty_tools_teacher', :'casey', format('select retract_peer_check_strike(%L, ''again'')', :'s1'),
  'this strike is already retracted', 'a strike is retracted once');
select pg_temp.check(pg_temp.as_text('salty_tools_student', :'iris', pg_temp.rpc(:'ben', 'CSP-01')) is not null
                     and pg_temp.as_text('salty_tools_student', :'ben', 'select pg_temp.ben_csp01()') = 'peer:proficient',
  'after the retraction Iris can certify again');
select pg_temp.check(pg_temp.as_text('salty_tools_student', :'iris', format('select retract_note from my_peer_check_strikes() where strike_id = %L', :'s1'))
                       = 'Iris was checking a different objective; my mistake.'
                     and pg_temp.as_text('salty_tools_student', :'iris', format('select coalesce(strike_number::text, ''none'') from my_peer_check_strikes() where strike_id = %L', :'s1')) = 'none',
  'the checker sees the retraction and the strike no longer has a number');
-- The flagging teacher can retract too (a second flag, retracted by Casey).
select pg_temp.check(pg_temp.as_text('salty_tools_teacher', :'casey', pg_temp.flag_sql(pg_temp.last_check(), 'Second look.')) like '1|%',
  'a new flag after a retraction is strike 1 again');
select (select id from peer_check_strike where retracted_at is null) as s2 \gset
select pg_temp.check(pg_temp.as_text('salty_tools_teacher', :'casey', format('select coalesce(retract_peer_check_strike(%L, ''Wrong student.'')::text, ''none'')', :'s2')) = 'none',
  'the flagging teacher retracts their own strike');

-- ---------------------------------------------------------------- R2: an incident found after its suspension ended
-- Strike S was flagged 8 days ago (through today - 2). Check X was made 9 days ago, before S. Flagging X today
-- attaches to S: no strike 2.
select pg_temp.as_text('salty_tools_student', :'iris', pg_temp.rpc(:'ben', 'CSP-01')) from generate_series(1, 2);
create temp table r2 as
  select id, row_number() over (order by id) as k from mastery_check
  where checked_by = :'iris' and checked_by_role = 'peer' and voided_at is null
    and id not in (select mastery_check_id from peer_check_strike);
select (select id from r2 where k = 1) as r2x, (select id from r2 where k = 2) as r2y \gset
update mastery_check set checked_at = now() - interval '9 days' where id = :'r2x';
insert into peer_check_strike (id, checker_person_id, student_person_id, mastery_check_id, school_year_id, flagged_on, flagged_at, flagged_by, note)
values ('5f000000-0000-4000-8000-0000000000a1', :'iris', :'ben', :'r2y',
        (select id from school_year where school_today() between starts_on and ends_on),
        school_today() - 8, now() - interval '8 days', :'casey', 'Fictional: strike S, eight days ago');
select pg_temp.check(pg_temp.as_text('salty_tools_student', :'iris', format('select coalesce(peer_check_suspended_until(%L)::text, ''none'')', :'iris')) = 'none',
  'fixture: strike S''s 7 days are over');
select pg_temp.check(pg_temp.as_text('salty_tools_teacher', :'casey', pg_temp.flag_sql(:'r2x', 'Found today: this one was the same afternoon as S.'))
                     = '1|' || (school_today() - 2)::text,
  'R2: a check made before strike 1, flagged after its suspension ended, attaches to strike 1');
select pg_temp.check((select attached_to from peer_check_strike where mastery_check_id = :'r2x') = '5f000000-0000-4000-8000-0000000000a1'
                     and (select count(*) from peer_check_strike_terms(:'iris', school_today())) = 1
                     and pg_temp.as_text('salty_tools_student', :'iris', format('select coalesce(peer_check_suspended_until(%L)::text, ''none'')', :'iris')) = 'none',
  'R2: no strike 2 and no new suspension');
-- A check made after S was flagged is a new incident: strike 2.
select pg_temp.as_text('salty_tools_student', :'iris', pg_temp.rpc(:'ben', 'CSP-01'));
select (select id from mastery_check where checked_by = :'iris' and checked_by_role = 'peer' and voided_at is null
          and id not in (select mastery_check_id from peer_check_strike)) as r2z \gset
select pg_temp.check(pg_temp.as_text('salty_tools_teacher', :'casey', pg_temp.flag_sql(:'r2z', 'A new one, after S.'))
                     = '2|' || (school_today() + 29)::text,
  'R2: a check made after strike 1 was flagged counts as strike 2 (30 days from its flag)');
select pg_temp.as_text('salty_tools_teacher', :'casey', format(
  'select retract_peer_check_strike(id, ''Fictional: clean up.'') from peer_check_strike where checker_person_id = %L and retracted_at is null and attached_to is null and flagged_on = school_today()', :'iris'));
select pg_temp.as_text('salty_tools_teacher', :'casey',
  'select retract_peer_check_strike(''5f000000-0000-4000-8000-0000000000a1'', ''Fictional: clean up.'')');
select pg_temp.as_text('salty_tools_teacher', :'casey', format(
  'select retract_peer_check_strike(id, ''Fictional: clean up.'') from peer_check_strike where mastery_check_id = %L', :'r2x'));
select pg_temp.check(pg_temp.as_text('salty_tools_student', :'iris', format('select coalesce(peer_check_suspended_until(%L)::text, ''none'')', :'iris')) = 'none',
  'fixture: R2 strikes retracted, Iris not suspended');

-- ---------------------------------------------------------------- durations and the year reset (fixed dates)
insert into school_year (id, label, starts_on, ends_on) values
  ('3a000000-0000-4000-8000-0000000000e1', 'test 2040-41', '2040-08-20', '2041-06-01'),
  ('3a000000-0000-4000-8000-0000000000e2', 'test 2041-42', '2041-08-19', '2042-06-03');
-- Five more peer checks of Ben by Iris for the strikes to point at (she is not suspended today).
select pg_temp.as_text('salty_tools_student', :'iris', pg_temp.rpc(:'ben', 'CSP-01')) from generate_series(1, 5);
create temp table spare as
  select id, row_number() over (order by checked_at, id) as k from mastery_check
  where checked_by = :'iris' and checked_by_role = 'peer' and voided_at is null and id not in (select mastery_check_id from peer_check_strike);
insert into peer_check_strike (id, checker_person_id, student_person_id, mastery_check_id, school_year_id, flagged_on, flagged_at, flagged_by, note)
select ('5f000000-0000-4000-8000-00000000000' || k)::uuid, :'iris', :'ben', id,
       case when k <= 4 then '3a000000-0000-4000-8000-0000000000e1' else '3a000000-0000-4000-8000-0000000000e2' end::uuid,
       d, d::timestamptz + interval '10 hours', :'casey', 'Fictional strike ' || k
from spare join (values (1, '2040-09-10'::date), (2, '2040-10-01'), (3, '2041-01-14'), (4, '2041-03-05'), (5, '2041-09-01')) v(kk, d) on v.kk = spare.k;
select pg_temp.check((select count(*) from peer_check_strike where flagged_on >= '2040-01-01') = 5, 'fixture: five dated strikes');

create function pg_temp.until(d text) returns text language sql as $$
  select coalesce(peer_check_suspended_until('5a000000-0000-4000-8000-000000000005', d::date)::text, 'none')
$$;
select pg_temp.check(pg_temp.until('2040-09-09') = 'none', 'before strike 1: not suspended');
select pg_temp.check(pg_temp.until('2040-09-10') = '2040-09-16' and pg_temp.until('2040-09-16') = '2040-09-16',
  'strike 1: 7 days (flag day through flag day + 6)');
select pg_temp.check(pg_temp.until('2040-09-17') = 'none', 'strike 1 ends: back on day 8');
select pg_temp.check(pg_temp.until('2040-10-01') = '2040-10-30' and pg_temp.until('2040-10-30') = '2040-10-30'
                     and pg_temp.until('2040-10-31') = 'none',
  'strike 2: 30 days');
select pg_temp.check(pg_temp.until('2041-01-14') = '2041-06-01' and pg_temp.until('2041-06-01') = '2041-06-01'
                     and pg_temp.until('2041-06-02') = 'none',
  'strike 3: through the school year''s last day');
select pg_temp.check(pg_temp.until('2041-03-05') = '2041-06-01', 'strike 4: still through the last day');
select pg_temp.check(pg_temp.until('2041-09-01') = '2041-09-07' and pg_temp.until('2041-09-08') = 'none',
  'a new school year resets the count: the first strike of 2041-42 is strike 1 (7 days)');
select pg_temp.check((select string_agg(strike_number::text, ',' order by strike_number)
                      from peer_check_strike_terms(:'iris', '2042-01-01') t
                      join peer_check_strike k on k.id = t.strike_id where k.flagged_on >= '2040-01-01') = '1,1,2,3,4',
  'strike numbers per year: 1-4 in 2040-41, 1 in 2041-42');
-- Retract strike 1 of 2040-41 (Casey teaches Iris): the others renumber and their suspensions shrink.
select pg_temp.as_text('salty_tools_teacher', :'casey',
  'select retract_peer_check_strike(''5f000000-0000-4000-8000-000000000001'', ''Fictional: made in error.'')');
select pg_temp.check(pg_temp.until('2040-09-10') = 'none', 'retracted strike: no suspension from it');
select pg_temp.check(pg_temp.until('2040-10-01') = '2040-10-07' and pg_temp.until('2040-10-08') = 'none',
  'retraction recomputes: the old strike 2 is now strike 1 (7 days)');
select pg_temp.check(pg_temp.until('2041-01-14') = '2041-02-12' and pg_temp.until('2041-02-13') = 'none',
  'retraction recomputes: the old strike 3 is now strike 2 (30 days)');
select pg_temp.check(pg_temp.until('2041-03-05') = '2041-06-01', 'the old strike 4 is now strike 3 (rest of the year)');

-- ---------------------------------------------------------------- R1: one incident, three strikes, the first retracted
select pg_temp.as_text('salty_tools_student', :'iris', pg_temp.rpc(:'ben', 'CSP-01')) from generate_series(1, 3);
create temp table r1 as
  select id, row_number() over (order by id) as k from mastery_check
  where checked_by = :'iris' and checked_by_role = 'peer' and voided_at is null
    and id not in (select mastery_check_id from peer_check_strike);
insert into school_year (id, label, starts_on, ends_on) values
  ('3a000000-0000-4000-8000-0000000000e3', 'test 2042-43', '2042-08-18', '2043-06-02');
insert into peer_check_strike (id, checker_person_id, student_person_id, mastery_check_id, school_year_id, flagged_on, flagged_at, flagged_by, note, attached_to)
select ('5f000000-0000-4000-8000-0000000000b' || k)::uuid, :'iris', :'ben', id, '3a000000-0000-4000-8000-0000000000e3',
       '2042-09-07'::date + k::int, '2042-09-07'::timestamptz + k * interval '1 day', :'casey', 'Fictional incident, part ' || k,
       case when k > 1 then '5f000000-0000-4000-8000-0000000000b1'::uuid end
from r1 order by k;
select pg_temp.check(pg_temp.until('2042-09-08') = '2042-09-14'
                     and (select count(*) from peer_check_strike_terms(:'iris', '2042-12-01') t
                          join peer_check_strike k on k.id = t.strike_id where k.school_year_id = '3a000000-0000-4000-8000-0000000000e3') = 1,
  'R1: A with B and C attached is one strike (7 days from A)');
update peer_check_strike set retracted_at = now(), retracted_by = :'casey', retract_note = 'Fictional: A was in error.'
where id = '5f000000-0000-4000-8000-0000000000b1';
select pg_temp.check((select string_agg(t.strike_id::text || ':' || t.strike_number || ':' || t.suspended_through, ',')
                      from peer_check_strike_terms(:'iris', '2042-12-01') t
                      join peer_check_strike k on k.id = t.strike_id where k.school_year_id = '3a000000-0000-4000-8000-0000000000e3')
                     = '5f000000-0000-4000-8000-0000000000b2:1:2042-09-15',
  'R1: retract A with B and C attached: exactly one strike, B, 7 days from B''s flag');

-- ---------------------------------------------------------------- R4: attached_to stays within one checker's incident
select pg_temp.owner_refused(format($$insert into peer_check_strike (checker_person_id, student_person_id, mastery_check_id, school_year_id, flagged_on, flagged_by, note, attached_to)
  values (%L, %L, (select id from mastery_check where checked_by_role = 'teacher' limit 1), '3a000000-0000-4000-8000-0000000000e3', '2042-09-20', %L, 'x',
          '5f000000-0000-4000-8000-0000000000b2')$$, :'mateo', :'ben', :'casey'),
  'attached_to must be the first strike%', 'R4: a strike cannot attach to another checker''s strike');
select pg_temp.owner_refused(format($$insert into peer_check_strike (checker_person_id, student_person_id, mastery_check_id, school_year_id, flagged_on, flagged_by, note, attached_to)
  values (%L, %L, (select id from mastery_check where checked_by_role = 'teacher' limit 1), '3a000000-0000-4000-8000-0000000000e3', '2042-09-20', %L, 'x',
          '5f000000-0000-4000-8000-0000000000b2')$$, :'iris', :'ben', :'casey'),
  'attached_to must be the first strike%', 'R4: a strike attaches only to the first strike of an incident');
select pg_temp.owner_refused(format($$insert into peer_check_strike (checker_person_id, student_person_id, mastery_check_id, school_year_id, flagged_on, flagged_by, note, attached_to)
  values (%L, %L, (select id from mastery_check where checked_by_role = 'teacher' limit 1), '3a000000-0000-4000-8000-0000000000e1', '2041-03-20', %L, 'x',
          '5f000000-0000-4000-8000-0000000000b1')$$, :'iris', :'ben', :'casey'),
  'attached_to must be the first strike%', 'R4: and only within the same school year');

rollback;

-- ---------------------------------------------------------------- R3: flags run only at read committed
begin isolation level repeatable read;
set local role salty_tools_teacher;
select set_config('salty.person_id', '7a000000-0000-4000-8000-000000000001', true);
do $$ begin
  perform flag_peer_check_abuse(gen_random_uuid(), 'at repeatable read');
  raise exception 'FAILED: a flag ran at repeatable read';
exception when others then
  if sqlerrm not like '%must run at read committed%' then raise exception 'FAILED: R3 refused for another reason: %', sqlerrm; end if;
  raise notice 'ok: R3: flag_peer_check_abuse refuses to run at repeatable read';
end $$;
rollback;
