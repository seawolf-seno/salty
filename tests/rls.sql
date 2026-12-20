-- Roles and row-level security (migration 0004). Throwaway database; rolls back anyway.
-- Each check switches to a tools role with a person id, exactly as pacifica-tools will:
--   set local role <role>; set local salty.person_id = '<uuid>';
-- Fictional people (fixtures/01): Mateo (…04) TF + Physics; Iris (…05) AP CSP, AP Physics 1, ACS;
-- Ben (…06) TF, AP CSP, Physics; Amara (…01) applicant, no sections. Casey (7a…01) teaches all five
-- sections; Dana (7a…02) teaches none. ai_processing: Mateo yes, Iris no, Ben revoked.
\set ON_ERROR_STOP on
begin;

create function pg_temp.check(ok boolean, what text) returns void language plpgsql as $$
begin
  if ok is distinct from true then raise exception 'FAILED: %', what; end if;
  raise notice 'ok: %', what;
end $$;

-- Run a query returning one number as a role + person id, then return to the test role.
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

-- The statement must fail when run as the role (permission denied, RLS check, or trigger).
create function pg_temp.refuses_as(r text, pid text, q text, what text) returns void language plpgsql as $$
begin
  begin
    execute format('set local role %I', r);
    perform set_config('salty.person_id', coalesce(pid, ''), true);
    execute q;
  exception when others then
    raise notice 'ok: %', what;        -- the failed block rolls back the role switch too
    return;
  end;
  execute 'reset role';
  raise exception 'FAILED: % (statement succeeded)', what;
end $$;

-- Like refuses_as, but the error message must match (proves which guard refused it).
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

-- The statement must succeed when run as the role.
create function pg_temp.allows_as(r text, pid text, q text, what text) returns void language plpgsql as $$
begin
  execute format('set local role %I', r);
  perform set_config('salty.person_id', coalesce(pid, ''), true);
  execute q;
  execute 'reset role';
  perform set_config('salty.person_id', '', true);
  raise notice 'ok: %', what;
end $$;

\set mateo '5a000000-0000-4000-8000-000000000004'
\set iris  '5a000000-0000-4000-8000-000000000005'
\set ben   '5a000000-0000-4000-8000-000000000006'
\set amara '5a000000-0000-4000-8000-000000000001'
\set casey '7a000000-0000-4000-8000-000000000001'
\set dana  '7a000000-0000-4000-8000-000000000002'

-- ---------------------------------------------------------------- roles and identity
select pg_temp.check((select count(*) from pg_roles where rolname in
  ('salty_owner', 'salty_tools_teacher', 'salty_tools_student', 'salty_agent') and not rolcanlogin) = 4,
  'four NOLOGIN group roles exist');
select pg_temp.check((select count(*) from pg_tables where schemaname in ('public', 'restricted') and not rowsecurity) = 0,
  'RLS is on for every table in public and restricted');
select pg_temp.check((select count(*) from pg_tables where schemaname in ('public', 'restricted')
                      and tablename <> 'schema_migrations' and tableowner <> 'salty_owner') = 0,
  'salty_owner owns every table');
select pg_temp.check(not has_table_privilege('public', 'person', 'select')
                     and not has_table_privilege('public', 'consent_grant', 'select')
                     and not has_function_privilege('public', 'consent_allows(uuid, text)', 'execute'),
  'PUBLIC has no access to tables or the gate');
select pg_temp.check(current_person_id() is null, 'current_person_id() is null when unset');
select pg_temp.check(pg_temp.as_text('salty_tools_student', :'mateo', 'select current_person_id()::text') = :'mateo',
  'current_person_id() reads salty.person_id');
select pg_temp.check(pg_temp.as_num('salty_tools_student', null, 'select count(*) from mastery_check') = 0,
  'no person id: a student role sees nothing');
select pg_temp.check(pg_temp.as_num('salty_tools_teacher', null, 'select count(*) from person') = 0,
  'no person id: a teacher role sees nothing');
select pg_temp.refuses_as('salty_tools_student', 'not-a-uuid', 'select count(*) from mastery_check',
  'a malformed person id is an error, not a wildcard');
select pg_temp.check(pg_temp.as_num('salty_tools_student', null, format(
  'select count(*) filter (where is_active_student(id)) from (values (%L::uuid), (%L::uuid), (%L::uuid)) v(id)',
  :'mateo', :'amara', :'casey')) = 1,
  'is_active_student() works before a person id is set (Mateo yes; applicant Amara and staff Casey no)');

-- ---------------------------------------------------------------- student A cannot read student B
select pg_temp.check(pg_temp.as_num('salty_tools_student', :'mateo', 'select count(*) from mastery_check') = 4,
  'student sees their own mastery checks (Mateo: 4)');
select pg_temp.check(pg_temp.as_num('salty_tools_student', :'mateo',
  format('select count(*) from mastery_check where student_person_id <> %L', :'mateo')) = 0,
  'student A cannot read student B''s mastery checks');
select pg_temp.check(pg_temp.as_num('salty_tools_student', :'mateo', 'select count(*) from current_mastery') = 3
                     and pg_temp.as_num('salty_tools_student', :'mateo',
                       format('select count(*) from current_mastery where student_person_id <> %L', :'mateo')) = 0,
  'current_mastery (security_invoker view) shows only the student''s own levels');
select pg_temp.check(pg_temp.as_num('salty_tools_student', :'mateo',
  format('select count(*) from practice_attempt where student_person_id <> %L', :'mateo')) = 0
  and pg_temp.as_num('salty_tools_student', :'mateo',
  format('select count(*) from locker_ref where person_id <> %L', :'mateo')) = 0
  and pg_temp.as_num('salty_tools_student', :'mateo',
  format('select count(*) from reflection where person_id <> %L', :'mateo')) = 0
  and pg_temp.as_num('salty_tools_student', :'mateo',
  format('select count(*) from ai_level where student_person_id <> %L', :'mateo')) = 0
  and pg_temp.as_num('salty_tools_student', :'mateo',
  format('select count(*) from consent_grant where subject_person_id <> %L', :'mateo')) = 0,
  'student A cannot read B''s practice, Locker pointers, reflections, AI level or consent');
select pg_temp.check(pg_temp.as_num('salty_tools_student', :'mateo', 'select count(*) from consent_grant') = 6,
  'student can see their own consent grants (Mateo: 6)');
select pg_temp.check(pg_temp.as_num('salty_tools_student', :'mateo', 'select count(*) from person') = 3
                     and pg_temp.as_num('salty_tools_student', :'mateo',
                       format('select count(*) from person where id = %L', :'iris')) = 0,
  'student sees own name, classmates and their teacher only (Mateo: self, Ben, Casey; not Iris)');
select pg_temp.refuses_as('salty_tools_student', :'mateo', 'select birth_date from person',
  'student cannot read birth dates');
select pg_temp.refuses_as('salty_tools_student', :'mateo', 'select primary_email from person',
  'student cannot read email addresses');
select pg_temp.refuses_as('salty_tools_student', :'mateo', 'select * from household_member',
  'student cannot read households');

-- Moments: only visible_to_student, only with moments consent
select pg_temp.check(pg_temp.as_num('salty_tools_student', :'mateo', 'select count(*) from moment') = 4
                     and pg_temp.as_num('salty_tools_student', :'mateo',
                       'select count(*) from moment where not visible_to_student') = 0,
  'student sees only their own moments marked visible (Mateo: 4 of 5)');
select pg_temp.check(pg_temp.as_num('salty_tools_student', :'ben',
  format('select count(*) from moment where subject_person_id = %L', :'mateo')) = 0,
  'student cannot read another student''s moments');
select pg_temp.check(pg_temp.as_num('salty_tools_student', :'mateo', 'select count(*) from observation') = 0,
  'staff-only observations stay hidden from the student');
select pg_temp.check(pg_temp.as_num('salty_tools_student', :'ben', 'select count(*) from gift_observation') = 0
                     and pg_temp.as_num('salty_tools_student', :'mateo', 'select count(*) from gift_observation') = 1,
  'a gift shows to the student only after a human affirms it');

-- answer_key: never as a column; through practice_answer() only after an attempt
select pg_temp.refuses_as('salty_tools_student', :'ben', 'select answer_key from practice_item',
  'student cannot read the answer_key column');
select pg_temp.check(pg_temp.as_num('salty_tools_student', :'mateo', 'select count(*) from practice_item') = 3
                     and pg_temp.as_num('salty_tools_student', :'iris', 'select count(*) from practice_item') = 0,
  'student sees practice prompts for their own courses only');
select pg_temp.check(pg_temp.as_text('salty_tools_student', :'ben',
  $$select practice_answer(id) from practice_item where prompt like 'What does `cd ..`%'$$) = 'Moves up one folder.',
  'practice_answer() returns the key after the student''s attempt');
select pg_temp.check(pg_temp.as_text('salty_tools_student', :'mateo',
  $$select practice_answer(id) from practice_item where prompt like 'What does `git switch%'$$) is null,
  'practice_answer() returns nothing before the attempt (scheduled, not attempted)');
select pg_temp.check(pg_temp.as_text('salty_tools_student', :'mateo',
  $$select practice_answer(id) from practice_item where prompt like 'What does `cd ..`%'$$) is null,
  'another student''s attempt does not unlock the key');

-- Student writes: own rows only; no staff tables
select pg_temp.allows_as('salty_tools_student', :'mateo',
  $$update practice_attempt set attempted_at = now(), correct = true where item_id in
    (select id from practice_item where prompt like 'What does `git switch%')$$,
  'student records an attempt on their own practice');
select pg_temp.allows_as('salty_tools_student', :'mateo',
  format($$update practice_attempt set correct = false where student_person_id = %L$$, :'ben'),
  'student update aimed at another student runs …');
select pg_temp.check((select bool_and(correct) from practice_attempt where student_person_id = :'ben'),
  '… and changes none of that student''s rows');
select pg_temp.refuses_as('salty_tools_student', :'mateo',
  format($$update practice_attempt set student_person_id = %L$$, :'ben'),
  'student cannot reassign an attempt to someone else');
select pg_temp.allows_as('salty_tools_student', :'mateo',
  format($$insert into locker_ref (person_id, path, note_type, sha256, share, note_updated_at)
           values (%L, 'Journal/2027-01-06.md', 'journal', repeat('d', 64), '{teacher}', now())$$, :'mateo'),
  'student syncs their own Locker pointer');
select pg_temp.refuses_as('salty_tools_student', :'mateo',
  format($$insert into locker_ref (person_id, path, note_type, sha256, share, note_updated_at)
           values (%L, 'Journal/2027-01-06.md', 'journal', repeat('d', 64), '{teacher}', now())$$, :'ben'),
  'student cannot write a Locker pointer for another student');
select pg_temp.refuses_as('salty_tools_student', :'mateo',
  format($$insert into mastery_check (student_person_id, objective_id, level, checked_by)
           select %L, id, 'extending', %L from objective where code = 'TF-02'$$, :'mateo', :'casey'),
  'student cannot write a mastery check, even naming a teacher');
select pg_temp.refuses_as('salty_tools_student', :'mateo', 'select count(*) from approval_item',
  'student cannot read approval items');
select pg_temp.refuses_as('salty_tools_student', :'mateo', 'select count(*) from agent_run',
  'student cannot read agent runs');
select pg_temp.refuses_as('salty_tools_student', :'mateo', 'select count(*) from restricted.pseudonym',
  'student cannot read restricted.pseudonym');

-- ---------------------------------------------------------------- teacher scope: own sections only
select pg_temp.check(pg_temp.as_num('salty_tools_teacher', :'casey', 'select count(*) from mastery_check') = 10,
  'teacher sees mastery checks for their own sections (Casey: 10)');
select pg_temp.check(pg_temp.as_num('salty_tools_teacher', :'dana', 'select count(*) from mastery_check') = 0
                     and pg_temp.as_num('salty_tools_teacher', :'dana', 'select count(*) from moment') = 0
                     and pg_temp.as_num('salty_tools_teacher', :'dana', 'select count(*) from section_roster') = 0,
  'a teacher with no sections reads no student records (Dana)');
select pg_temp.check(pg_temp.as_num('salty_tools_teacher', :'dana',
  format('select count(*) from person where id in (%L, %L, %L)', :'mateo', :'iris', :'ben')) = 0,
  'teacher cannot read a student outside their sections');
-- Give Dana one ACS section with Iris only (rolled back at the end).
insert into section (id, course_id, term_id, teacher_person_id, label)
values ('2b000000-0000-4000-8000-000000000099', '2a000000-0000-4000-8000-000000000002',
        '3b000000-0000-4000-8000-000000000001', :'dana', 'Test section');
insert into section_roster (section_id, student_person_id) values ('2b000000-0000-4000-8000-000000000099', :'iris');
select pg_temp.check(pg_temp.as_num('salty_tools_teacher', :'dana',
  format('select count(*) from person where id = %L', :'iris')) = 1
  and pg_temp.as_num('salty_tools_teacher', :'dana',
  format('select count(*) from person where id in (%L, %L)', :'mateo', :'ben')) = 0,
  'teacher sees a student in their section and no one else');
select pg_temp.check(pg_temp.as_num('salty_tools_teacher', :'dana', 'select count(*) from mastery_check') = 1,
  'teacher sees mastery only in the course they teach that student (Dana: Iris ACS-06, not CSP-01)');
select pg_temp.check(pg_temp.as_num('salty_tools_teacher', :'casey',
  format('select count(*) from person where id = %L', '9a000000-0000-4000-8000-000000000004')) = 1
  and pg_temp.as_num('salty_tools_teacher', :'casey',
  format('select count(*) from person where id = %L', '9a000000-0000-4000-8000-000000000001')) = 0,
  'teacher sees parents of their students only (Lucia yes, Claire no)');
select pg_temp.check(pg_temp.as_num('salty_tools_teacher', :'casey',
  format('select count(*) from consent_grant where subject_person_id = %L', :'amara')) = 0,
  'teacher cannot read consent of a student outside their sections');

-- Consent applies to teacher reads too
insert into moment (subject_person_id, author_person_id, text_pointer) values (:'iris', :'casey', 'Inbox/test.md');
select pg_temp.check(pg_temp.as_num('salty_tools_teacher', :'casey',
  format('select count(*) from moment where subject_person_id = %L', :'iris')) = 0,
  'teacher cannot read moments for a student whose family denied moments (Iris)');
select pg_temp.check(pg_temp.as_num('salty_tools_teacher', :'casey', 'select count(*) from locker_ref') = 3,
  'teacher sees Locker pointers shared with teachers (2 fixtures + Mateo''s new one)');

-- Teacher writes
select pg_temp.allows_as('salty_tools_teacher', :'casey',
  format($$insert into mastery_check (student_person_id, objective_id, level, checked_by)
           select %L, id, 'proficient', %L from objective where code = 'TF-03'$$, :'mateo', :'casey'),
  'teacher records a mastery check for their own student, as themselves');
select pg_temp.refuses_as('salty_tools_teacher', :'casey',
  format($$insert into mastery_check (student_person_id, objective_id, level, checked_by)
           select %L, id, 'proficient', %L from objective where code = 'TF-03'$$, :'mateo', :'dana'),
  'teacher cannot record a check in another teacher''s name');
select pg_temp.refuses_as('salty_tools_teacher', :'casey',
  format($$insert into mastery_check (student_person_id, objective_id, level, checked_by)
           select %L, id, 'proficient', %L from objective where code = 'TF-01'$$, :'amara', :'casey'),
  'teacher cannot record a check for a student outside their sections');
select pg_temp.refuses_as('salty_tools_teacher', :'casey', 'update mastery_check set level = ''extending''',
  'teacher cannot rewrite past mastery checks');
select pg_temp.refuses_as('salty_tools_teacher', :'casey', 'select count(*) from access_log',
  'teacher cannot read access_log');
select pg_temp.refuses_as('salty_tools_teacher', :'casey', 'select count(*) from audit_event',
  'teacher cannot read audit_event');
select pg_temp.allows_as('salty_tools_teacher', :'casey',
  format($$insert into access_log (actor_person_id, subject_person_id, table_name, action, purpose)
           values (%L, %L, 'mastery_check', 'read', 'mastery')$$, :'casey', :'mateo'),
  'teacher tools can append to access_log');
select pg_temp.refuses_as('salty_tools_teacher', :'casey',
  format($$insert into access_log (actor_person_id, table_name, action) values (%L, 'x', 'read')$$, :'dana'),
  'teacher tools cannot log as someone else');
select pg_temp.refuses_as('salty_tools_teacher', :'casey', 'select count(*) from financial_aid_application',
  'teacher cannot read financial aid');

-- Approval items: only the owner's
insert into approval_item (id, kind, draft, owner_person_id) values
  ('da000000-0000-4000-8000-000000000011', 'family_update', 'x', :'casey'),
  ('da000000-0000-4000-8000-000000000012', 'family_update', 'y', :'dana');
select pg_temp.check(pg_temp.as_num('salty_tools_teacher', :'casey', 'select count(*) from approval_item') = 1,
  'teacher sees only their own approval items');

-- Pilot closed: a non-sample person is invisible to every role, even with consent and a roster
update pilot_setting set leadership_opened_at = now(), opened_by = 'test';
insert into person (id, legal_first_name, last_name, birth_date, is_sample)
values ('8a000000-0000-4000-8000-000000000002', 'Test', 'Adultlearner', '1990-01-01', false);
insert into consent_grant (subject_person_id, grantor_person_id, scope, status) values
  ('8a000000-0000-4000-8000-000000000002', '8a000000-0000-4000-8000-000000000002', 'mastery', 'granted');
insert into section_roster (section_id, student_person_id) values
  ('2b000000-0000-4000-8000-000000000001', '8a000000-0000-4000-8000-000000000002');
insert into mastery_check (student_person_id, objective_id, level, checked_by)
select '8a000000-0000-4000-8000-000000000002', id, 'developing', :'casey' from objective where code = 'TF-01';
select pg_temp.check(pg_temp.as_num('salty_tools_teacher', :'casey',
  $$select count(*) from mastery_check where student_person_id = '8a000000-0000-4000-8000-000000000002'$$) = 1,
  'pilot open + consent: teacher sees the non-sample student''s check');
update pilot_setting set leadership_opened_at = null;
select pg_temp.check(pg_temp.as_num('salty_tools_teacher', :'casey',
  $$select count(*) from mastery_check where student_person_id = '8a000000-0000-4000-8000-000000000002'$$) = 0
  and pg_temp.as_num('salty_tools_teacher', :'casey',
  $$select count(*) from person where id = '8a000000-0000-4000-8000-000000000002'$$) = 0
  and pg_temp.as_num('salty_tools_teacher', :'casey',
  $$select count(*) from section_roster where student_person_id = '8a000000-0000-4000-8000-000000000002'$$) = 0,
  'pilot closed: teacher sees nothing of a non-sample student');
select pg_temp.check(pg_temp.as_num('salty_tools_student', '8a000000-0000-4000-8000-000000000002',
  'select count(*) from mastery_check') = 0
  and pg_temp.as_num('salty_tools_student', '8a000000-0000-4000-8000-000000000002', 'select count(*) from person') = 0
  and pg_temp.as_num('salty_tools_student', '8a000000-0000-4000-8000-000000000002', 'select count(*) from section_roster') = 0
  and pg_temp.as_num('salty_tools_student', '8a000000-0000-4000-8000-000000000002', 'select count(*) from project') = 0
  and pg_temp.as_num('salty_tools_student', '8a000000-0000-4000-8000-000000000002', 'select count(*) from service_opportunity') = 0,
  'pilot closed: a non-sample student sees nothing, not even themselves or classmates');
select pg_temp.check(pg_temp.as_num('salty_tools_student', :'mateo', 'select count(*) from project') = 1
                     and pg_temp.as_num('salty_tools_student', :'mateo', 'select count(*) from service_opportunity') = 3,
  'a sample student still reads projects and service opportunities');

-- ---------------------------------------------------------------- agent: like teacher, no mastery writes
select pg_temp.refuses_as('salty_agent', :'casey',
  format($$insert into mastery_check (student_person_id, objective_id, level, checked_by)
           select %L, id, 'proficient', %L from objective where code = 'TF-03'$$, :'mateo', :'casey'),
  'agent cannot write a mastery check');
select pg_temp.check(pg_temp.as_num('salty_agent', :'casey', 'select count(*) from mastery_check') = 5,
  'agent reads mastery only for students who allow ai_processing (Mateo: 4 + 1 added above; Iris denied, Ben revoked)');
select pg_temp.check(pg_temp.as_num('salty_agent', :'casey',
  format('select count(*) from person where id in (%L, %L)', :'iris', :'ben')) = 0,
  'agent cannot read students without ai_processing consent');
select pg_temp.check(pg_temp.as_num('salty_agent', :'dana', 'select count(*) from moment') = 0,
  'agent acting for a teacher sees only that teacher''s students');
select pg_temp.refuses_as('salty_agent', :'casey',
  format($$insert into moment (subject_person_id, author_person_id, text_pointer) values (%L, %L, 'x.md')$$, :'mateo', :'casey'),
  'agent cannot author a moment');
select pg_temp.allows_as('salty_agent', :'casey',
  format($$insert into approval_item (kind, draft, owner_person_id) values ('family_update', 'draft', %L)$$, :'casey'),
  'agent queues an approval item for its teacher');
select pg_temp.refuses_as('salty_agent', :'casey',
  format($$insert into approval_item (kind, draft, owner_person_id) values ('family_update', 'draft', %L)$$, :'dana'),
  'agent cannot queue an item for another teacher');
select pg_temp.refuses_as('salty_agent', :'casey',
  format($$update approval_item set status = 'approved', decided_by = %L, decided_at = now()$$, :'casey'),
  'agent cannot decide an approval item');
select pg_temp.refuses_as('salty_agent', :'casey', 'select count(*) from consent_grant',
  'agent cannot read consent rows');
select pg_temp.refuses_as('salty_agent', :'casey', 'select primary_email from person',
  'agent cannot read contact details');
select pg_temp.check(pg_temp.as_num('salty_agent', :'casey',
  format('select count(*) from person where id = %L', '9a000000-0000-4000-8000-000000000004')) = 1
  and pg_temp.as_num('salty_agent', :'casey',
  format('select count(*) from person where id = %L', '9a000000-0000-4000-8000-000000000005')) = 0,
  'agent reads a parent''s name only when the student allows ai_processing (Lucia yes, Chidi no)');

-- ---------------------------------------------------------------- the run log works for every role
select pg_temp.check(pg_temp.as_num('salty_tools_student', :'mateo', $$select count(*) from (select
  finish_agent_run(start_agent_run('student:pacos', 'student', 'deterministic', 'get_my_unlocks', 'mastery'), true, 'ok')) x$$) = 1,
  'student tools can start and finish their own run log');
select pg_temp.check((select acting_for_person_id from agent_run where tool = 'get_my_unlocks') = :'mateo'
                     and (select finished_at is not null and ok from agent_run where tool = 'get_my_unlocks'),
  'the run is stamped with the caller''s person id and finished');
select pg_temp.refuses_as('salty_tools_student', :'ben',
  $$select finish_agent_run((select id from agent_run limit 1), false, 'tamper')$$,
  'a student cannot read agent_run to find a run id');
select pg_temp.refuses_as('salty_tools_teacher', :'dana',
  format($$select finish_agent_run(%L, false, 'tamper')$$, (select id from agent_run where tool = 'get_my_unlocks')),
  'a caller cannot finish someone else''s run');
select pg_temp.refuses_as('salty_agent', null,
  $$select start_agent_run('mastery', 'agent:mastery', 'cloud:x', 't', 'mastery')$$,
  'no person id: the run log refuses');
select pg_temp.refuses_as('salty_agent', :'casey',
  $$select start_agent_run('mastery', 'superuser', 'cloud:x', 't', 'mastery')$$,
  'the run log refuses an unknown caller role');

-- ---------------------------------------------------------------- only the owner opens the pilot or flips AI
select pg_temp.refuses_as('salty_tools_teacher', :'casey', 'update pilot_setting set leadership_opened_at = now()',
  'teacher cannot open the pilot');
select pg_temp.refuses_as('salty_tools_student', :'mateo', 'update pilot_setting set leadership_opened_at = now()',
  'student cannot open the pilot');
select pg_temp.refuses_as('salty_agent', :'casey', 'update pilot_setting set leadership_opened_at = now()',
  'agent cannot open the pilot');
select pg_temp.refuses_as('salty_tools_teacher', :'casey', 'update platform_flag set enabled = true',
  'teacher cannot turn on student_ai_enabled');
select pg_temp.refuses_as('salty_tools_student', :'mateo', 'update platform_flag set enabled = true',
  'student cannot turn on student_ai_enabled');
select pg_temp.refuses_as('salty_agent', :'casey', 'update platform_flag set enabled = true',
  'agent cannot turn on student_ai_enabled');
select pg_temp.refuses_as('salty_tools_teacher', :'casey',
  $$insert into person (legal_first_name, last_name, is_sample) values ('Fake', 'Sample', true)$$,
  'teacher cannot add sample people');
select pg_temp.check(not pilot_is_open() and not flag_enabled('student_ai_enabled'),
  'pilot still closed and student AI still off');
select pg_temp.check(pg_temp.as_num('salty_tools_student', :'mateo',
  $$select count(*) from platform_flag where name = 'student_ai_enabled' and not enabled$$) = 1,
  'student tools can read that student AI is off');

-- Defense in depth: even with a stray grant and an open policy, the triggers refuse non-owners.
grant update on platform_flag, pilot_setting to salty_tools_teacher;
grant insert on person to salty_tools_teacher;
create policy test_stray on platform_flag for update to salty_tools_teacher using (true) with check (true);
create policy test_stray on pilot_setting for update to salty_tools_teacher using (true) with check (true);
create policy test_stray on person for insert to salty_tools_teacher with check (true);
select pg_temp.refuses_with('salty_tools_teacher', :'casey', 'update platform_flag set enabled = true',
  'only salty_owner may change platform_flag%', 'stray grant: trigger still refuses flipping student_ai_enabled');
select pg_temp.refuses_with('salty_tools_teacher', :'casey', 'update pilot_setting set leadership_opened_at = now()',
  'only salty_owner may change pilot_setting%', 'stray grant: trigger still refuses opening the pilot');
select pg_temp.refuses_with('salty_tools_teacher', :'casey',
  $$insert into person (legal_first_name, last_name, is_sample) values ('Fake', 'Sample', true)$$,
  'only salty_owner may add sample people%', 'stray grant: trigger still refuses a non-owner adding sample people');

-- The owner can.
select pg_temp.allows_as('salty_owner', null,
  $$update platform_flag set enabled = true, set_by = 'test' where name = 'student_ai_enabled'$$,
  'salty_owner can flip student_ai_enabled');
select pg_temp.allows_as('salty_owner', null,
  $$update platform_flag set enabled = false where name = 'student_ai_enabled'$$,
  'salty_owner can turn it back off');
select pg_temp.allows_as('salty_owner', null,
  $$insert into person (legal_first_name, last_name, is_sample) values ('Owner', 'Sample', true)$$,
  'salty_owner can add sample people');

-- ---------------------------------------------------------------- privacy review 2026-12-20
-- B2: nobody calls consent_allows() directly; consent_ok() answers only about self or taught students.
select pg_temp.refuses_as('salty_tools_student', :'mateo',
  format($$select consent_allows(%L, 'ai_processing')$$, :'iris'),
  'a student cannot call consent_allows() about a classmate');
select pg_temp.refuses_as('salty_tools_teacher', :'casey',
  format($$select consent_allows(%L, 'ai_processing')$$, :'mateo'),
  'a teacher cannot call consent_allows() directly either');
select pg_temp.check(pg_temp.as_text('salty_tools_student', :'mateo',
  format($$select consent_ok(%L, 'research')::text$$, :'iris')) = 'false'
  and pg_temp.as_text('salty_tools_student', :'mateo',
  format($$select consent_ok(%L, 'research')::text$$, :'mateo')) = 'true',
  'consent_ok: a student learns only their own consent, never a classmate''s');
select pg_temp.check(pg_temp.as_text('salty_tools_teacher', :'casey',
  format($$select consent_ok(%L, 'research')::text$$, :'mateo')) = 'true'
  and pg_temp.as_text('salty_tools_teacher', :'dana',
  format($$select consent_ok(%L, 'mastery')::text$$, :'mateo')) = 'false',
  'consent_ok: a teacher learns consent only for students they teach');

-- B1: projects and memberships are scoped to the teacher's own students, never school-wide.
insert into project (id, name, kind, course_id, owner_person_id, status)
select 'a1000000-0000-4000-8000-000000000001', 'Iris lab logger (fictional)', 'forge', id, :'iris', 'proposed'
from course where code = 'ACS';
insert into project (id, name, kind, course_id, owner_person_id, status)
select 'a1000000-0000-4000-8000-000000000002', 'Adult learner tool (fictional)', 'forge', id,
       '8a000000-0000-4000-8000-000000000002', 'proposed'
from course where code = 'TF';
select pg_temp.check(pg_temp.as_num('salty_tools_teacher', :'dana', 'select count(*) from project') = 1
  and pg_temp.as_text('salty_tools_teacher', :'dana', 'select name from project') = 'Iris lab logger (fictional)',
  'a teacher sees only their own students'' projects (Dana teaches Iris above, not Mateo)');
select pg_temp.check(pg_temp.as_num('salty_tools_teacher', :'casey', 'select count(*) from project') = 2,
  'a teacher sees their own students'' projects (Mateo, Iris), not a real student''s while the pilot is closed');
select pg_temp.check(pg_temp.as_num('salty_agent', :'casey', 'select count(*) from project') = 1,
  'an agent sees only projects whose owner allows ai_processing (Mateo, not Iris)');
select pg_temp.check(pg_temp.as_num('salty_tools_student', :'ben', 'select count(*) from project') = 0,
  'a student does not see classmates'' projects they are not part of');
select pg_temp.refuses_as('salty_tools_teacher', :'dana',
  format($$insert into project_member (project_id, person_id, role)
           values ('a1000000-0000-4000-8000-000000000001', %L, 'reviewer')$$, :'mateo'),
  'a teacher cannot add a student they don''t teach, even to a project they can see');
select pg_temp.allows_as('salty_tools_teacher', :'casey',
  format($$insert into project_member (project_id, person_id, role)
           select id, %L, 'reviewer' from project where name = 'Wolf Shack inventory script'$$, :'ben'),
  'a teacher can add their own student to a project');
select pg_temp.check(pg_temp.as_num('salty_tools_student', :'ben', 'select count(*) from project') = 1,
  'once a member, the student sees that project');

rollback;
