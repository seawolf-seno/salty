-- Peer checkers (migration 0008). Throwaway database; rolls back anyway.
-- Fictional people (fixtures/01, 02): Iris (…05) holds Extending on CSP-01 (AP CSP); Ben (…06) is
-- in AP CSP, TF and Physics; Mateo (…04) is in TF and Physics and holds Proficient on TF-01.
-- All three allow 'mastery'. Casey (7a…01) teaches every section.
\set ON_ERROR_STOP on
begin;

create function pg_temp.check(ok boolean, what text) returns void language plpgsql as $$
begin
  if ok is distinct from true then raise exception 'FAILED: %', what; end if;
  raise notice 'ok: %', what;
end $$;

create function pg_temp.as_num(r text, pid text, q text) returns bigint language plpgsql as $$
declare n bigint;
begin
  execute format('set local role %I', r);
  perform set_config('salty.person_id', coalesce(pid, ''), true);
  execute q into n;
  execute 'reset role';
  perform set_config('salty.person_id', '', true);
  return n;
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

-- The statement must fail as the role, and the error must match (proves which guard refused it).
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

create function pg_temp.allows_as(r text, pid text, q text, what text) returns void language plpgsql as $$
begin
  execute format('set local role %I', r);
  perform set_config('salty.person_id', coalesce(pid, ''), true);
  execute q;
  execute 'reset role';
  perform set_config('salty.person_id', '', true);
  raise notice 'ok: %', what;
end $$;

-- A peer check insert, as the tool would send it. The objective id is looked up here (as the test
-- role), so the insert is one VALUES row: an "insert ... select" could insert nothing and pass.
create function pg_temp.peer(p_student text, p_code text, p_level text, p_checker text) returns text
language sql as $$
  select format($q$insert into mastery_check (student_person_id, objective_id, level, checked_by, checked_by_role, evidence)
                   values (%L, %L, %L, %L, 'peer', 'Explained it back at the desk, AI off.')$q$,
                p_student, (select id from objective where code = p_code), p_level, p_checker)
$$;

\set mateo '5a000000-0000-4000-8000-000000000004'
\set iris  '5a000000-0000-4000-8000-000000000005'
\set ben   '5a000000-0000-4000-8000-000000000006'
\set casey '7a000000-0000-4000-8000-000000000001'

-- ---------------------------------------------------------------- column and existing rows
select pg_temp.check((select count(*) from mastery_check where checked_by_role <> 'teacher') = 0
                     and (select count(*) from mastery_check) = 10,
  'existing mastery checks are all teacher checks');
select pg_temp.check(pg_temp.as_text('salty_tools_student', :'iris',
  'select level::text from current_mastery where objective_id = (select id from objective where code = ''CSP-01'')') = 'extending',
  'fixture: Iris holds extending on CSP-01');

-- ---------------------------------------------------------------- the allowed peer check
select pg_temp.allows_as('salty_tools_student', :'iris', pg_temp.peer(:'ben', 'CSP-01', 'proficient', :'iris'),
  'a student holding extending checks a classmate in the same course at proficient');
select pg_temp.check((select count(*) from mastery_check m join objective o on o.id = m.objective_id
                      where m.student_person_id = :'ben' and o.code = 'CSP-01'
                        and m.checked_by = :'iris' and m.checked_by_role = 'peer' and m.level = 'proficient') = 1,
  'the peer check is recorded with checked_by_role = peer');
select pg_temp.check(pg_temp.as_text('salty_tools_student', :'ben',
  'select checked_by_role || '':'' || level from current_mastery where objective_id = (select id from objective where code = ''CSP-01'')')
  = 'peer:proficient',
  'the checked student sees the peer check as their current level (current_mastery.checked_by_role)');
select pg_temp.check(pg_temp.as_num('salty_tools_teacher', :'casey',
  format('select count(*) from mastery_check where student_person_id = %L and checked_by_role = ''peer''', :'ben')) = 1,
  'the teacher sees peer checks for their students');
select pg_temp.check(pg_temp.as_num('salty_tools_student', :'iris',
  format('select count(*) from mastery_check where student_person_id = %L', :'ben')) = 0,
  'the checker does not read the classmate''s checks');

-- ---------------------------------------------------------------- refusals (trigger messages)
-- Mateo holds Proficient on TF-01 and shares TF with Ben.
select pg_temp.refuses_with('salty_tools_student', :'mateo', pg_temp.peer(:'ben', 'TF-01', 'proficient', :'mateo'),
  '%must hold extending%', 'refused: the checker holds only proficient');
-- Iris holds Extending on CSP-01, but Mateo is not in AP CSP.
select pg_temp.refuses_with('salty_tools_student', :'iris', pg_temp.peer(:'mateo', 'CSP-01', 'developing', :'iris'),
  '%both be in the objective''s course%', 'refused: the student is in another course');
select pg_temp.refuses_with('salty_tools_student', :'iris', pg_temp.peer(:'iris', 'CSP-01', 'proficient', :'iris'),
  '%cannot check themselves%', 'refused: checking themselves');
select pg_temp.refuses_with('salty_tools_student', :'iris', pg_temp.peer(:'ben', 'CSP-01', 'extending', :'iris'),
  '%at most proficient%', 'refused: a peer issuing extending');

-- Consent, each side in turn (savepoints undo the denial).
savepoint no_consent;
insert into consent_grant (subject_person_id, grantor_person_id, scope, status, granted_at)
values (:'ben', '9a000000-0000-4000-8000-000000000006', 'mastery', 'denied', now());
select pg_temp.refuses_with('salty_tools_student', :'iris', pg_temp.peer(:'ben', 'CSP-01', 'proficient', :'iris'),
  '%mastery consent is missing%', 'refused: the checked student''s family denied mastery');
rollback to savepoint no_consent;
insert into consent_grant (subject_person_id, grantor_person_id, scope, status, granted_at)
values (:'iris', '9a000000-0000-4000-8000-000000000005', 'mastery', 'denied', now());
select pg_temp.refuses_with('salty_tools_student', :'iris', pg_temp.peer(:'ben', 'CSP-01', 'proficient', :'iris'),
  '%mastery consent is missing%', 'refused: the checker''s family denied mastery');
rollback to savepoint no_consent;

-- Dropped from the course: the checker's roster row no longer counts.
savepoint dropped;
update section_roster set dropped_on = current_date
where student_person_id = :'iris' and section_id = '2b000000-0000-4000-8000-000000000003';
select pg_temp.refuses_with('salty_tools_student', :'iris', pg_temp.peer(:'ben', 'CSP-01', 'proficient', :'iris'),
  '%both be in the objective''s course%', 'refused: a checker who dropped the course');
rollback to savepoint dropped;

-- ---------------------------------------------------------------- refusals (RLS and grants)
select pg_temp.refuses_with('salty_tools_student', :'ben', pg_temp.peer(:'ben', 'CSP-01', 'proficient', :'iris'),
  '%row-level security%', 'refused: a student cannot record a peer check in a classmate''s name');
select pg_temp.refuses_with('salty_tools_student', :'iris',
  format($$insert into mastery_check (student_person_id, objective_id, level, checked_by)
           select %L, id, 'proficient', %L from objective where code = 'CSP-01'$$, :'ben', :'iris'),
  '%staff%', 'refused: a student cannot record a teacher check');
select pg_temp.refuses_with('salty_tools_student', :'iris',
  format($$insert into mastery_check (student_person_id, objective_id, level, checked_by)
           select %L, id, 'proficient', %L from objective where code = 'CSP-01'$$, :'ben', :'casey'),
  '%row-level security%', 'refused: a student cannot record a teacher check in the teacher''s name');
select pg_temp.refuses_with('salty_tools_student', :'iris',
  format($$insert into mastery_check (student_person_id, objective_id, level, checked_by, checked_by_role, checked_at)
           select %L, id, 'proficient', %L, 'peer', now() + interval '30 days' from objective where code = 'CSP-01'$$,
         :'ben', :'iris'),
  '%permission denied%', 'refused: a peer check cannot be dated (checked_at stays now())');
select pg_temp.refuses_with('salty_tools_student', :'iris',
  'update mastery_check set level = ''extending''', '%permission denied%',
  'refused: a student cannot update mastery checks');
select pg_temp.refuses_with('salty_agent', :'casey', pg_temp.peer(:'ben', 'CSP-01', 'proficient', :'iris'),
  '%permission denied%', 'refused: an agent cannot write a peer check');
select pg_temp.refuses_with('salty_agent', :'iris', pg_temp.peer(:'ben', 'CSP-01', 'proficient', :'iris'),
  '%permission denied%', 'refused: an agent cannot write a peer check even with a student''s id');
select pg_temp.refuses_with('salty_agent', :'casey',
  format($$insert into mastery_check (student_person_id, objective_id, level, checked_by)
           select %L, id, 'proficient', %L from objective where code = 'CSP-01'$$, :'ben', :'casey'),
  '%permission denied%', 'refused: an agent still cannot write a teacher check');
select pg_temp.refuses_with('salty_tools_teacher', :'casey', pg_temp.peer(:'ben', 'CSP-01', 'proficient', :'casey'),
  '%refused%', 'refused: a teacher cannot record a check as a peer');

-- The trigger holds for the owner too (the rule is in the database, not in app code).
do $$
begin
  insert into mastery_check (student_person_id, objective_id, level, checked_by, checked_by_role)
  select '5a000000-0000-4000-8000-000000000006', id, 'extending', '5a000000-0000-4000-8000-000000000005', 'peer'
  from objective where code = 'CSP-01';
  raise exception 'FAILED: owner inserted a peer check at extending';
exception when raise_exception then
  if sqlerrm like 'FAILED%' then raise; end if;
  raise notice 'ok: the trigger refuses an invalid peer check even for the owner';
end $$;
select pg_temp.check(not has_function_privilege('salty_tools_student', 'peer_check_refusal(uuid, uuid, uuid, mastery_level)', 'execute')
                     and not has_function_privilege('salty_agent', 'peer_check_refusal(uuid, uuid, uuid, mastery_level)', 'execute'),
  'peer_check_refusal() (answers about anyone) is owner-only');

-- ---------------------------------------------------------------- teacher checks unchanged
select pg_temp.allows_as('salty_tools_teacher', :'casey',
  -- One test transaction shares now(); the later timestamp stands in for "the next class".
  format($$insert into mastery_check (student_person_id, objective_id, level, checked_by, checked_at)
           select %L, id, 'extending', %L, now() + interval '1 day' from objective where code = 'CSP-01'$$, :'ben', :'casey'),
  'a teacher still confirms extending');
select pg_temp.check(pg_temp.as_text('salty_tools_student', :'ben',
  'select checked_by_role || '':'' || level from current_mastery where objective_id = (select id from objective where code = ''CSP-01'')')
  = 'teacher:extending',
  'the teacher''s extending replaces the peer''s proficient as current');
-- Now Ben holds extending and can check Iris? Iris is already extending; a peer check would lower her,
-- which the rule allows (open question for Seno). Ben checks a fresh classmate in TF instead.
insert into mastery_check (student_person_id, objective_id, level, checked_by)
select :'ben', id, 'extending', :'casey' from objective where code = 'TF-02';
select pg_temp.allows_as('salty_tools_student', :'ben', pg_temp.peer(:'mateo', 'TF-02', 'developing', :'ben'),
  'a student who reached extending (from a teacher) may then check a classmate');

rollback;
