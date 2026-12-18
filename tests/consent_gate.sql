-- Consent gate and guard tests. Runs in a throwaway database (scripts/test.sh); rolls back anyway.
\set ON_ERROR_STOP on
begin;

create function pg_temp.check(ok boolean, what text) returns void language plpgsql as $$
begin
  if ok is distinct from true then raise exception 'FAILED: %', what; end if;
  raise notice 'ok: %', what;
end $$;

-- Sample-student grants (pilot closed; sample people are allowed through the pilot check only)
select pg_temp.check(consent_allows('5a000000-0000-4000-8000-000000000004', 'ai_processing'),
                     'granted consent allows (Mateo, ai_processing)');
select pg_temp.check(not consent_allows('5a000000-0000-4000-8000-000000000005', 'ai_processing'),
                     'denied consent blocks (Iris, ai_processing)');
select pg_temp.check(not consent_allows('5a000000-0000-4000-8000-000000000006', 'ai_processing'),
                     'revoked consent blocks (Ben, ai_processing)');
select pg_temp.check(consent_allows('5a000000-0000-4000-8000-000000000006', 'share_with_family'),
                     'revoking one scope leaves another (Ben, share_with_family)');
select pg_temp.check(not consent_allows('5a000000-0000-4000-8000-000000000001', 'share_with_family'),
                     'no grant blocks (Amara)');
select pg_temp.check(not consent_allows('5a000000-0000-4000-8000-000000000004', 'directory_listing'),
                     'purpose not consented blocks (Mateo, directory_listing)');
select pg_temp.check(not consent_allows('5a000000-0000-4000-8000-000000000004', 'no_such_purpose'),
                     'unknown purpose blocks');
select pg_temp.check(not consent_allows(gen_random_uuid(), 'ai_processing'),
                     'unknown person blocks');

-- Expired grant
insert into consent_grant (subject_person_id, grantor_person_id, scope, status, granted_at, expires_at)
values ('5a000000-0000-4000-8000-000000000005', '9a000000-0000-4000-8000-000000000005',
        'directory_listing', 'granted', now() - interval '2 days', now() - interval '1 day');
select pg_temp.check(not consent_allows('5a000000-0000-4000-8000-000000000005', 'directory_listing'),
                     'expired consent blocks');

-- Newest grant wins: a later denial overrides an earlier yes
insert into consent_grant (subject_person_id, grantor_person_id, scope, status, granted_at)
values ('5a000000-0000-4000-8000-000000000004', '9a000000-0000-4000-8000-000000000004',
        'share_with_family', 'denied', now());
select pg_temp.check(not consent_allows('5a000000-0000-4000-8000-000000000004', 'share_with_family'),
                     'newest decision wins (later denial blocks)');

-- Archived person blocks
update person set archived_at = now() where id = '5a000000-0000-4000-8000-000000000004';
select pg_temp.check(not consent_allows('5a000000-0000-4000-8000-000000000004', 'ai_processing'),
                     'archived person blocks');
update person set archived_at = null where id = '5a000000-0000-4000-8000-000000000004';

-- Real (non-sample) people: refused while the pilot is closed
do $$
begin
  insert into person (legal_first_name, last_name, is_sample) values ('Not', 'Allowed', false);
  raise exception 'FAILED: real person inserted while pilot closed';
exception when raise_exception then
  if sqlerrm like 'FAILED%' then raise; end if;
  raise notice 'ok: closed pilot refuses real people';
end $$;

-- Open the pilot, add a (fictional) non-sample person with consent, then close the pilot again
update pilot_setting set leadership_opened_at = now(), opened_by = 'test';
insert into person (id, legal_first_name, last_name, birth_date, is_sample)
values ('8a000000-0000-4000-8000-000000000001', 'Test', 'Nonsample', '1990-01-01', false);
insert into consent_grant (subject_person_id, grantor_person_id, scope, status)   -- adult grants own consent
values ('8a000000-0000-4000-8000-000000000001', '8a000000-0000-4000-8000-000000000001', 'ai_processing', 'granted');
select pg_temp.check(consent_allows('8a000000-0000-4000-8000-000000000001', 'ai_processing'),
                     'open pilot + consent allows a non-sample person');
update pilot_setting set leadership_opened_at = null;
select pg_temp.check(not consent_allows('8a000000-0000-4000-8000-000000000001', 'ai_processing'),
                     'closing the pilot blocks non-sample people even with consent');
select pg_temp.check((select count(*) from audit_event where table_name = 'pilot_setting') = 2,
                     'opening and closing the pilot are both audited');

-- is_sample cannot change after insert, in either direction
do $$
begin
  update person set is_sample = true where id = '8a000000-0000-4000-8000-000000000001';
  raise exception 'FAILED: real person flipped to sample';
exception when raise_exception then
  if sqlerrm like 'FAILED%' then raise; end if;
  raise notice 'ok: real person cannot become a sample';
end $$;
do $$
begin
  update person set is_sample = false where id = '5a000000-0000-4000-8000-000000000004';
  raise exception 'FAILED: sample flipped to real';
exception when raise_exception then
  if sqlerrm like 'FAILED%' then raise; end if;
  raise notice 'ok: sample cannot become real';
end $$;

-- Grant rules
do $$
begin
  insert into consent_grant (subject_person_id, grantor_person_id, scope, status, granted_at)
  values ('5a000000-0000-4000-8000-000000000005', '9a000000-0000-4000-8000-000000000005',
          'ai_processing', 'granted', now() + interval '1 year');
  raise exception 'FAILED: future-dated grant accepted';
exception when raise_exception then
  if sqlerrm like 'FAILED%' then raise; end if;
  raise notice 'ok: future-dated grant refused';
end $$;
do $$
begin
  insert into consent_grant (subject_person_id, grantor_person_id, scope, status)
  values ('5a000000-0000-4000-8000-000000000005', '9a000000-0000-4000-8000-000000000006',
          'ai_processing', 'granted');
  raise exception 'FAILED: another family''s parent granted consent';
exception when raise_exception then
  if sqlerrm like 'FAILED%' then raise; end if;
  raise notice 'ok: grantor from another household refused';
end $$;
do $$
begin
  insert into consent_grant (subject_person_id, grantor_person_id, scope, status)
  values ('5a000000-0000-4000-8000-000000000005', '7a000000-0000-4000-8000-000000000001',
          'ai_processing', 'granted');
  raise exception 'FAILED: staff granted consent for a student';
exception when raise_exception then
  if sqlerrm like 'FAILED%' then raise; end if;
  raise notice 'ok: staff cannot grant a student''s consent';
end $$;
do $$
begin
  insert into consent_grant (subject_person_id, grantor_person_id, scope, status)
  values ('5a000000-0000-4000-8000-000000000005', '5a000000-0000-4000-8000-000000000005',
          'ai_processing', 'granted');
  raise exception 'FAILED: minor granted own consent';
exception when raise_exception then
  if sqlerrm like 'FAILED%' then raise; end if;
  raise notice 'ok: a minor cannot grant their own consent';
end $$;

-- Same-moment grant and denial: denial wins
insert into consent_grant (subject_person_id, grantor_person_id, scope, status, granted_at) values
  ('5a000000-0000-4000-8000-000000000006', '9a000000-0000-4000-8000-000000000006', 'directory_listing', 'granted', '2026-12-15 12:00-08'),
  ('5a000000-0000-4000-8000-000000000006', '9a000000-0000-4000-8000-000000000006', 'directory_listing', 'denied',  '2026-12-15 12:00-08');
select pg_temp.check(not consent_allows('5a000000-0000-4000-8000-000000000006', 'directory_listing'),
                     'tie between grant and denial: denial wins');

-- TRUNCATE cannot get around the guards
do $$
begin
  truncate access_log;
  raise exception 'FAILED: access_log truncated';
exception when raise_exception then
  if sqlerrm like 'FAILED%' then raise; end if;
  raise notice 'ok: access_log cannot be truncated';
end $$;
do $$
begin
  truncate person cascade;
  raise exception 'FAILED: person truncated';
exception when raise_exception then
  if sqlerrm like 'FAILED%' then raise; end if;
  raise notice 'ok: person cannot be truncated';
end $$;

-- person rows are never deleted
do $$
begin
  delete from person where id = '5a000000-0000-4000-8000-000000000001';
  raise exception 'FAILED: person deleted';
exception when raise_exception then
  if sqlerrm like 'FAILED%' then raise; end if;
  raise notice 'ok: person delete refused';
end $$;

-- access_log is append-only
insert into access_log (actor_label, subject_person_id, table_name, action, purpose)
values ('test', '5a000000-0000-4000-8000-000000000004', 'observation', 'read', 'ai_processing');
do $$
begin
  update access_log set action = 'changed';
  raise exception 'FAILED: access_log updated';
exception when raise_exception then
  if sqlerrm like 'FAILED%' then raise; end if;
  raise notice 'ok: access_log is append-only';
end $$;

-- AI-generated rows need an approved prompt version
insert into ai_prompt (id, key, purpose) values ('ba000000-0000-4000-8000-000000000001', 'test-prompt', 'test');
insert into ai_prompt_version (id, prompt_id, version, body, status)
values ('bb000000-0000-4000-8000-000000000001', 'ba000000-0000-4000-8000-000000000001', 1, 'draft text', 'draft');
do $$
begin
  insert into skill_snapshot (student_person_id, skill_id, level, prompt_version_id)
  values ('5a000000-0000-4000-8000-000000000004', '6a000000-0000-4000-8000-000000000001', 'developing',
          'bb000000-0000-4000-8000-000000000001');
  raise exception 'FAILED: snapshot accepted a draft prompt';
exception when raise_exception then
  if sqlerrm like 'FAILED%' then raise; end if;
  raise notice 'ok: draft prompt version refused';
end $$;

-- A tier cannot be granted without evidence
do $$
begin
  insert into tier_grant (student_person_id, tier_id, granted_by, evidence)
  select '5a000000-0000-4000-8000-000000000004', id, '7a000000-0000-4000-8000-000000000001', '{}'
  from mastery_tier where level = 1;
  raise exception 'FAILED: tier granted without evidence';
exception when check_violation then
  raise notice 'ok: tier without evidence refused';
end $$;

rollback;
