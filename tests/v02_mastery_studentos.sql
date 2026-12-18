-- v0.2 tests: mastery, the Body, StudentOS additions. Throwaway database; rolls back anyway.
\set ON_ERROR_STOP on
begin;

create function pg_temp.check(ok boolean, what text) returns void language plpgsql as $$
begin
  if ok is distinct from true then raise exception 'FAILED: %', what; end if;
  raise notice 'ok: %', what;
end $$;

create function pg_temp.refuses(stmt text, what text) returns void language plpgsql as $$
begin
  begin
    execute stmt;
  exception when others then
    raise notice 'ok: %', what;
    return;
  end;
  raise exception 'FAILED: % (statement succeeded)', what;
end $$;

-- Fixtures loaded as expected
select pg_temp.check((select count(*) from objective) = 30, '30 objectives across five courses');
select pg_temp.check((select count(distinct course_id) from objective) = 5, 'every course has objectives');
select pg_temp.check((select count(*) from moment) = 10, '10 moments');
select pg_temp.check((select count(*) from service_opportunity) = 3 and (select count(*) from service_commitment) = 2
                     and (select count(*) from reflection) = 2, 'service fixtures present');

-- New consent purposes go through the same gate
select pg_temp.check(consent_allows('5a000000-0000-4000-8000-000000000004', 'mastery'), 'mastery consent allows (Mateo)');
select pg_temp.check(not consent_allows('5a000000-0000-4000-8000-000000000005', 'moments'), 'moments denied blocks (Iris)');
select pg_temp.check(not consent_allows('5a000000-0000-4000-8000-000000000006', 'research'), 'research never asked blocks (Ben)');

-- current_mastery shows the newest level
select pg_temp.check((select level from current_mastery m join objective o on o.id = m.objective_id
                      where m.student_person_id = '5a000000-0000-4000-8000-000000000004' and o.code = 'TF-01') = 'proficient',
                     'current_mastery shows the newest level');

-- Levels are issued by staff only (not students, not parents, not agents)
select pg_temp.refuses($$insert into mastery_check (student_person_id, objective_id, level, checked_by)
  select '5a000000-0000-4000-8000-000000000004', id, 'extending', '5a000000-0000-4000-8000-000000000006'
  from objective where code = 'TF-02'$$, 'a student cannot issue a level');
select pg_temp.refuses($$insert into mastery_check (student_person_id, objective_id, level, checked_by)
  select '5a000000-0000-4000-8000-000000000004', id, 'extending', '9a000000-0000-4000-8000-000000000004'
  from objective where code = 'TF-02'$$, 'a parent cannot issue a level');

-- AI ladder: nothing above 0 while student AI is off
select pg_temp.check(not flag_enabled('student_ai_enabled'), 'student_ai_enabled is off by default');
select pg_temp.check((select max(level) from ai_level) = 0, 'every student starts at AI level 0');
select pg_temp.refuses($$update ai_level set level = 1, granted_by = '7a000000-0000-4000-8000-000000000001'
  where student_person_id = '5a000000-0000-4000-8000-000000000004'$$, 'AI level above 0 refused while the flag is off');
update platform_flag set enabled = true, set_by = 'test' where name = 'student_ai_enabled';
select pg_temp.check((select count(*) from audit_event where table_name = 'platform_flag' and action = 'UPDATE') = 1,
                     'flipping the flag is audited');
select pg_temp.refuses($$update ai_level set level = 1, granted_by = '5a000000-0000-4000-8000-000000000006'
  where student_person_id = '5a000000-0000-4000-8000-000000000004'$$, 'with the flag on, only staff grant AI levels');
update ai_level set level = 1, granted_by = '7a000000-0000-4000-8000-000000000001'
  where student_person_id = '5a000000-0000-4000-8000-000000000004';
select pg_temp.check((select max(level) from ai_level) = 1, 'with the flag on, staff can grant level 1');
update platform_flag set enabled = false where name = 'student_ai_enabled';

-- Locker pointers never carry private notes
select pg_temp.refuses($$insert into locker_ref (person_id, path, note_type, sha256, share, note_updated_at)
  values ('5a000000-0000-4000-8000-000000000004', 'Journal/x.md', 'journal', repeat('c', 64), '{private}', now())$$,
  'private Locker notes cannot be synced');
select pg_temp.refuses($$insert into locker_ref (person_id, path, note_type, sha256, share, note_updated_at)
  values ('5a000000-0000-4000-8000-000000000004', 'Journal/y.md', 'journal', 'not-a-hash', '{teacher}', now())$$,
  'a Locker pointer needs a real sha256');

-- Section mode: newest wins
select pg_temp.check((select mode from current_section_mode where section_id = '2b000000-0000-4000-8000-000000000001') = 'frontier',
                     'current_section_mode shows the newest mode');
select pg_temp.refuses($$insert into section_mode (section_id, mode) values ('2b000000-0000-4000-8000-000000000001', 'party')$$,
                       'unknown mode refused');

-- Approvals need a human decision record; frontier projects name a beneficiary
select pg_temp.refuses($$insert into approval_item (kind, draft, status) values ('family_update', 'x', 'approved')$$,
                       'an approved item must say who approved it and when');
select pg_temp.refuses($$insert into project (name, kind) values ('No one served', 'frontier')$$,
                       'a frontier project must name a beneficiary');

rollback;
