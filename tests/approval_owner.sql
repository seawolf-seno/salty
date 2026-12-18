\set ON_ERROR_STOP on
begin;
create function pg_temp.check(ok boolean, what text) returns void language plpgsql as $$
begin if ok is distinct from true then raise exception 'FAILED: %', what; end if; raise notice 'ok: %', what; end $$;
create function pg_temp.refuses(stmt text, what text) returns void language plpgsql as $$
begin begin execute stmt; exception when others then raise notice 'ok: %', what; return; end;
raise exception 'FAILED: % (statement succeeded)', what; end $$;

select pg_temp.refuses($$insert into approval_item (kind, draft) values ('family_update', 'x')$$,
  'an approval item needs an owner');
insert into approval_item (id, kind, draft, owner_person_id)
values ('da000000-0000-4000-8000-000000000001', 'family_update', 'x', '7a000000-0000-4000-8000-000000000001');
select pg_temp.refuses($$update approval_item set status = 'approved', decided_by = '7a000000-0000-4000-8000-000000000002',
  decided_at = now() where id = 'da000000-0000-4000-8000-000000000001'$$, 'someone else cannot decide your item');
update approval_item set status = 'approved', decided_by = '7a000000-0000-4000-8000-000000000001', decided_at = now()
where id = 'da000000-0000-4000-8000-000000000001';
select pg_temp.check((select status from approval_item where id = 'da000000-0000-4000-8000-000000000001') = 'approved',
  'the owner can decide their item');
rollback;
