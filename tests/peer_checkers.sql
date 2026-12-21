-- Peer checkers (migration 0008). Throwaway database; rolls back anyway.
-- Fictional people (fixtures/01, 02): Iris (…05) holds Extending on CSP-01 (AP CSP); Ben (…06) is
-- in AP CSP, TF and Physics; Mateo (…04) is in TF and Physics and holds Proficient on TF-01.
-- All three allow 'mastery'. Casey (7a…01) teaches every section; Dana (7a…02) is staff.
-- Students record peer checks only through record_peer_check(); every refusal a non-owner sees
-- is exactly 'peer check refused'. Detailed reasons are checked as the owner (direct inserts).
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

-- record_peer_check(student, objective) as a student would call it through pacifica-tools.
create function pg_temp.rpc(p_student text, p_code text) returns text language sql as $$
  select format('select record_peer_check(%L, %L, %L)', p_student,
                (select id from objective where code = p_code), 'Explained it back at the desk, AI off.')
$$;

-- A direct peer-row insert (owner, teacher or agent paths). One VALUES row, never insert ... select,
-- which could insert nothing under RLS and "pass".
create function pg_temp.peer(p_student text, p_code text, p_level text, p_checker text, p_at text default 'now()')
returns text language sql as $$
  select format($q$insert into mastery_check (student_person_id, objective_id, level, checked_by, checked_by_role, checked_at)
                   values (%L, %L, %L, %L, 'peer', %s)$q$,
                p_student, (select id from objective where code = p_code), p_level, p_checker, p_at)
$$;

create function pg_temp.teacher_check(p_student text, p_code text, p_level text, p_at interval) returns void
language sql as $$
  insert into mastery_check (student_person_id, objective_id, level, checked_by, checked_at)
  select p_student::uuid, id, p_level::mastery_level, '7a000000-0000-4000-8000-000000000001', now() + p_at
  from objective where code = p_code
$$;

-- The owner's direct insert must fail with this exact reason.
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

\set mateo '5a000000-0000-4000-8000-000000000004'
\set iris  '5a000000-0000-4000-8000-000000000005'
\set ben   '5a000000-0000-4000-8000-000000000006'
\set casey '7a000000-0000-4000-8000-000000000001'
\set dana  '7a000000-0000-4000-8000-000000000002'

create function pg_temp.ben_csp01() returns text language sql as $$
  select checked_by_role || ':' || level from current_mastery
  where student_person_id = '5a000000-0000-4000-8000-000000000006'
    and objective_id = (select id from objective where code = 'CSP-01')
$$;

-- ---------------------------------------------------------------- column and existing rows
select pg_temp.check((select count(*) from mastery_check where checked_by_role <> 'teacher') = 0
                     and (select count(*) from mastery_check) = 10,
  'existing mastery checks are all teacher checks');
select pg_temp.check(pg_temp.as_text('salty_tools_student', :'iris',
  'select level::text from current_mastery where objective_id = (select id from objective where code = ''CSP-01'')') = 'extending',
  'fixture: Iris holds extending on CSP-01');

-- ---------------------------------------------------------------- no oracle for students
select pg_temp.check(not has_table_privilege('salty_tools_student', 'mastery_check', 'insert')
                     and not has_any_column_privilege('salty_tools_student', 'mastery_check', 'insert'),
  'students have no INSERT on mastery_check');
select pg_temp.check(to_regprocedure('peer_may_check(uuid, uuid, mastery_level)') is null,
  'peer_may_check() is gone');
select pg_temp.check(not has_function_privilege('salty_tools_student', 'consent_allows(uuid, text)', 'execute')
                     and not has_function_privilege('salty_tools_student', 'peer_check_refusal(uuid, uuid, uuid, mastery_level)', 'execute')
                     and not has_function_privilege('salty_tools_student', 'on_course_roster(uuid, uuid)', 'execute')
                     and not has_function_privilege('salty_agent', 'peer_check_refusal(uuid, uuid, uuid, mastery_level)', 'execute')
                     and not has_function_privilege('salty_tools_teacher', 'peer_check_refusal(uuid, uuid, uuid, mastery_level)', 'execute'),
  'no tools role can execute a function that answers about another person''s consent, roster or level');
select pg_temp.check(pg_temp.as_text('salty_tools_student', :'iris', format('select consent_ok(%L, ''mastery'')::text', :'ben')) = 'false',
  'consent_ok() still answers false about a classmate');
select pg_temp.check(has_function_privilege('salty_tools_student', 'record_peer_check(uuid, uuid, text)', 'execute')
                     and not has_function_privilege('salty_tools_teacher', 'record_peer_check(uuid, uuid, text)', 'execute')
                     and not has_function_privilege('salty_agent', 'record_peer_check(uuid, uuid, text)', 'execute'),
  'only the student role may call record_peer_check()');
select pg_temp.refuses_with('salty_tools_student', :'ben', pg_temp.peer(:'ben', 'CSP-01', 'proficient', :'iris'),
  'permission denied%', 'a student naming another checker gets only permission denied');
select pg_temp.refuses_with('salty_tools_teacher', :'casey', pg_temp.peer(:'ben', 'CSP-01', 'proficient', :'iris'),
  'peer check refused', 'a teacher naming a student as peer checker gets only the generic error');
select pg_temp.refuses_with('salty_tools_teacher', :'casey', pg_temp.peer(:'mateo', 'CSP-01', 'proficient', :'iris'),
  'peer check refused', 'the same generic error when the named checker''s check would be invalid');
select pg_temp.refuses_with('salty_tools_teacher', :'casey',
  format($$insert into mastery_check (student_person_id, objective_id, level, checked_by) values (%L, %L, 'proficient', %L)$$,
         :'ben', (select id from objective where code = 'CSP-01'), :'iris'),
  'mastery check refused', 'a teacher naming someone else as a teacher checker gets only a generic error');

-- ---------------------------------------------------------------- the allowed peer check (and raising a level)
select pg_temp.teacher_check(:'ben', 'CSP-01', 'developing', interval '-3 days');
select pg_temp.check(pg_temp.as_text('salty_tools_student', :'iris', pg_temp.rpc(:'ben', 'CSP-01')) is not null,
  'record_peer_check: a student holding extending certifies a classmate in the same course');
select pg_temp.check((select count(*) from mastery_check m join objective o on o.id = m.objective_id
                      where m.student_person_id = :'ben' and o.code = 'CSP-01' and m.checked_by = :'iris'
                        and m.checked_by_role = 'peer' and m.level = 'proficient' and m.ai_condition = 'ai_off') = 1,
  'the check is stored as peer, proficient, ai_off, checked by the caller');
select pg_temp.check(pg_temp.as_text('salty_tools_student', :'ben', 'select pg_temp.ben_csp01()') = 'peer:proficient',
  'a peer check raises Developing to Proficient (the checked student sees it in current_mastery)');
select pg_temp.check(pg_temp.as_num('salty_tools_teacher', :'casey',
  format('select count(*) from mastery_check where student_person_id = %L and checked_by_role = ''peer''', :'ben')) = 1,
  'the teacher sees peer checks for their students');
select pg_temp.check(pg_temp.as_num('salty_tools_student', :'iris',
  format('select count(*) from mastery_check where student_person_id = %L', :'ben')) = 0,
  'the checker does not read the classmate''s checks');

-- ---------------------------------------------------------------- a peer check never lowers a level
select pg_temp.teacher_check(:'ben', 'CSP-01', 'extending', interval '1 day');
do $$ begin execute pg_temp.peer('5a000000-0000-4000-8000-000000000006', 'CSP-01', 'proficient',
                                 '5a000000-0000-4000-8000-000000000005', $q$now() + interval '2 days'$q$); end $$;
select pg_temp.check(pg_temp.as_text('salty_tools_student', :'ben', 'select pg_temp.ben_csp01()') = 'teacher:extending',
  'a teacher''s Extending survives a later peer check');
select pg_temp.check(pg_temp.as_text('salty_tools_teacher', :'casey', 'select pg_temp.ben_csp01()') = 'teacher:extending',
  'the teacher sees the same current level');
select pg_temp.check(pg_temp.as_text('salty_tools_student', :'iris', pg_temp.rpc(:'ben', 'CSP-01')) is not null
                     and pg_temp.as_text('salty_tools_student', :'ben', 'select pg_temp.ben_csp01()') = 'teacher:extending',
  'a peer check of a student already above Proficient is accepted (no level signal) and changes nothing');
select pg_temp.teacher_check(:'ben', 'CSP-01', 'developing', interval '3 days');
select pg_temp.check(pg_temp.as_text('salty_tools_student', :'ben', 'select pg_temp.ben_csp01()') = 'teacher:developing',
  'a teacher can still lower a level');

-- ---------------------------------------------------------------- record_peer_check refusals: null, logged, no reason
create function pg_temp.refused_null(pid text, q text, what text) returns void language plpgsql as $$
declare before bigint := (select count(*) from peer_check_attempt);
begin
  if pg_temp.as_text('salty_tools_student', pid, q) is not null then
    raise exception 'FAILED: % (returned an id)', what;
  end if;
  if (select count(*) from peer_check_attempt) <> before + 1 then
    raise exception 'FAILED: % (no attempt logged)', what;
  end if;
  raise notice 'ok: %', what;
end $$;
-- Mateo holds Proficient on TF-01 and shares TF with Ben.
select pg_temp.refused_null(:'mateo', pg_temp.rpc(:'ben', 'TF-01'), 'refused (null, logged): the checker holds only proficient');
select pg_temp.refused_null(:'iris', pg_temp.rpc(:'mateo', 'CSP-01'), 'refused (null, logged): the student is in another course');
select pg_temp.refused_null(:'iris', pg_temp.rpc(:'iris', 'CSP-01'), 'refused (null, logged): checking themselves');
select pg_temp.check((select count(*) from peer_check_attempt where checker_person_id = :'iris') = 2
                     and (select count(*) from peer_check_attempt where checker_person_id = :'mateo') = 1,
  'the log records who tried, and nothing about why (no reason column)');
select pg_temp.check(not exists (select 1 from information_schema.columns
                                 where table_name = 'peer_check_attempt' and column_name not in
                                   ('id', 'checker_person_id', 'student_person_id', 'objective_id', 'attempted_at')),
  'peer_check_attempt has only checker, student, objective and time');
select pg_temp.refuses_with('salty_tools_student', :'iris', 'select count(*) from peer_check_attempt',
  'permission denied%', 'a student cannot read the refusal log');
select pg_temp.refuses_with('salty_agent', :'casey', 'select count(*) from peer_check_attempt',
  'permission denied%', 'an agent cannot read the refusal log');
select pg_temp.refuses_with('salty_tools_teacher', :'casey',
  format($$insert into peer_check_attempt (checker_person_id, student_person_id, objective_id) values (%L, %L, %L)$$,
         :'iris', :'ben', (select id from objective where code = 'CSP-01')),
  'permission denied%', 'a teacher cannot write the refusal log');
select pg_temp.check(pg_temp.as_num('salty_tools_teacher', :'casey', 'select count(*) from peer_check_attempt') = 3
                     and pg_temp.as_num('salty_tools_teacher', :'dana', 'select count(*) from peer_check_attempt') = 0,
  'the teacher of the student reads the refusal log; a teacher who doesn''t teach them reads nothing');
select pg_temp.refuses_with('salty_tools_student', null, pg_temp.rpc(:'ben', 'CSP-01'),
  'peer check refused', 'no person id: an error, nothing logged');
select pg_temp.refuses_with('salty_tools_student', :'iris',
  format('select record_peer_check(%L, %L, %L)', :'ben', (select id from objective where code = 'CSP-01'), repeat('x', 2001)),
  'peer check evidence is too long%', 'evidence over 2000 characters is refused before any rule');
select pg_temp.check(pg_temp.as_text('salty_tools_student', :'iris',
  format('select record_peer_check(%L, %L, %L)', :'ben', (select id from objective where code = 'CSP-01'), repeat('x', 2000))) is not null,
  'evidence of exactly 2000 characters is accepted');
savepoint no_consent;
insert into consent_grant (subject_person_id, grantor_person_id, scope, status, granted_at)
values (:'ben', '9a000000-0000-4000-8000-000000000006', 'mastery', 'denied', now());
select pg_temp.refused_null(:'iris', pg_temp.rpc(:'ben', 'CSP-01'), 'refused (null, logged): the checked student''s family denied mastery');
select pg_temp.owner_refused(pg_temp.peer(:'ben', 'CSP-01', 'proficient', :'iris'),
  '%mastery consent is missing%', 'owner sees the reason: consent');
rollback to savepoint no_consent;
insert into consent_grant (subject_person_id, grantor_person_id, scope, status, granted_at)
values (:'iris', '9a000000-0000-4000-8000-000000000005', 'mastery', 'denied', now());
select pg_temp.refused_null(:'iris', pg_temp.rpc(:'ben', 'CSP-01'), 'refused (null, logged): the checker''s family denied mastery');
rollback to savepoint no_consent;
update section_roster set dropped_on = current_date
where student_person_id = :'iris' and section_id = '2b000000-0000-4000-8000-000000000003';
select pg_temp.refused_null(:'iris', pg_temp.rpc(:'ben', 'CSP-01'), 'refused (null, logged): a checker who dropped the course');
rollback to savepoint no_consent;
select pg_temp.refuses_with('salty_agent', :'iris', pg_temp.rpc(:'ben', 'CSP-01'),
  'permission denied%', 'an agent cannot call record_peer_check');
select pg_temp.refuses_with('salty_agent', :'casey', pg_temp.peer(:'ben', 'CSP-01', 'proficient', :'iris'),
  'permission denied%', 'an agent cannot insert a peer check');
select pg_temp.refuses_with('salty_agent', :'casey',
  format($$insert into mastery_check (student_person_id, objective_id, level, checked_by) values (%L, %L, 'proficient', %L)$$,
         :'ben', (select id from objective where code = 'CSP-01'), :'casey'),
  'permission denied%', 'an agent still cannot write a teacher check');
select pg_temp.refuses_with('salty_tools_teacher', :'casey', pg_temp.rpc(:'ben', 'CSP-01'),
  'permission denied%', 'a teacher cannot call record_peer_check');

-- ---------------------------------------------------------------- the rule, as the owner sees it
select pg_temp.owner_refused(pg_temp.peer(:'ben', 'TF-01', 'proficient', :'mateo'),
  '%must hold extending%', 'owner sees the reason: checker only proficient');
select pg_temp.owner_refused(pg_temp.peer(:'mateo', 'CSP-01', 'proficient', :'iris'),
  '%both be in the objective''s course%', 'owner sees the reason: another course');
select pg_temp.owner_refused(pg_temp.peer(:'iris', 'CSP-01', 'proficient', :'iris'),
  '%cannot check themselves%', 'owner sees the reason: checking themselves');
select pg_temp.owner_refused(pg_temp.peer(:'ben', 'CSP-01', 'extending', :'iris'),
  '%proficient only%', 'owner sees the reason: a peer issuing extending');
select pg_temp.owner_refused(pg_temp.peer(:'ben', 'CSP-01', 'developing', :'iris'),
  '%proficient only%', 'owner sees the reason: a peer issuing a lower level');
select pg_temp.owner_refused(
  format($$insert into mastery_check (student_person_id, objective_id, level, checked_by, checked_by_role, ai_condition)
           values (%L, %L, 'proficient', %L, 'peer', 'ai_on')$$, :'ben', (select id from objective where code = 'CSP-01'), :'iris'),
  '%mastery_check_peer_shape%', 'a peer check must be AI-off (constraint)');
select pg_temp.owner_refused(
  format($$insert into mastery_check (student_person_id, objective_id, level, checked_by, checked_by_role, evidence)
           values (%L, %L, 'proficient', %L, 'peer', repeat('x', 2001))$$, :'ben', (select id from objective where code = 'CSP-01'), :'iris'),
  '%mastery_check_peer_evidence%', 'peer evidence is at most 2000 characters (constraint)');

-- ---------------------------------------------------------------- a new Extending (from a teacher) can check
select pg_temp.teacher_check(:'ben', 'TF-02', 'extending', interval '-1 hour');
select pg_temp.check(pg_temp.as_text('salty_tools_student', :'ben', pg_temp.rpc(:'mateo', 'TF-02')) is not null
                     and pg_temp.as_text('salty_tools_student', :'mateo',
                       'select checked_by_role || '':'' || level from current_mastery where objective_id = (select id from objective where code = ''TF-02'')')
                       = 'peer:proficient',
  'a student who reached extending (from a teacher) may then certify a classmate');

rollback;
