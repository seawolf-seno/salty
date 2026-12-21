-- RLS follow-ups from the 2026-12-20 privacy review (migration 0006). Throwaway database; rolls back.
-- Same people and helpers as tests/rls.sql: Mateo (…04), Iris (…05), Ben (…06), Amara (…01, no
-- sections); Casey (7a…01) teaches all five sections, Dana (7a…02) none. ai_processing: Mateo yes,
-- Iris no, Ben revoked. Each "-- @item N" section is one review item (.night proof runs them alone).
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

\set mateo '5a000000-0000-4000-8000-000000000004'
\set iris  '5a000000-0000-4000-8000-000000000005'
\set ben   '5a000000-0000-4000-8000-000000000006'
\set amara '5a000000-0000-4000-8000-000000000001'
\set casey '7a000000-0000-4000-8000-000000000001'
\set dana  '7a000000-0000-4000-8000-000000000002'
\set tf    '2b000000-0000-4000-8000-000000000001'

-- @item 1: approval_item inserted pending by teachers; decided items frozen except for salty_owner
select pg_temp.refuses_with('salty_tools_teacher', :'casey',
  format($$insert into approval_item (kind, draft, owner_person_id, status, decided_by, decided_at)
           values ('family_update', 'pre-approved', %L, 'approved', %L, now())$$, :'casey', :'casey'),
  '%row-level security%', 'f1 teacher tools cannot insert an approval item that is already approved');
select pg_temp.allows_as('salty_tools_teacher', :'casey',
  format($$insert into approval_item (id, kind, draft, owner_person_id)
           values ('da000000-0000-4000-8000-000000000101', 'family_update', 'draft', %L)$$, :'casey'),
  'f1 teacher tools insert a pending item');
select pg_temp.allows_as('salty_tools_teacher', :'casey',
  format($$update approval_item set status = 'approved', final_text = 'draft', decided_by = %L, decided_at = now()
           where id = 'da000000-0000-4000-8000-000000000101'$$, :'casey'),
  'f1 the owner still decides their pending item');
select pg_temp.refuses_with('salty_tools_teacher', :'casey',
  $$update approval_item set final_text = 'changed after approval' where id = 'da000000-0000-4000-8000-000000000101'$$,
  'only salty_owner may change a decided approval item%', 'f1 a decided item cannot be edited by its owner');
select pg_temp.refuses_with('salty_tools_teacher', :'casey',
  $$update approval_item set status = 'pending' where id = 'da000000-0000-4000-8000-000000000101'$$,
  'only salty_owner may change a decided approval item%', 'f1 a decided item cannot be reopened');
select pg_temp.allows_as('salty_owner', null,
  $$update approval_item set final_text = 'owner correction' where id = 'da000000-0000-4000-8000-000000000101'$$,
  'f1 salty_owner can still correct a decided item');

-- @item 2: agent_run writes only through start_agent_run / finish_agent_run
select pg_temp.refuses_with('salty_tools_teacher', :'casey',
  format($$insert into agent_run (agent, caller_role, tool, acting_for_person_id, finished_at, ok)
           values ('mastery', 'teacher', 'forged', %L, now(), true)$$, :'casey'),
  'permission denied%', 'f2 teacher tools cannot insert a run directly');
select pg_temp.refuses_with('salty_agent', :'casey',
  format($$insert into agent_run (agent, caller_role, tool, acting_for_person_id)
           values ('mastery', 'agent:mastery', 'forged', %L)$$, :'casey'),
  'permission denied%', 'f2 agents cannot insert a run directly');
select pg_temp.as_text('salty_agent', :'casey',
  $$select start_agent_run('mastery', 'agent:mastery', 'deterministic', 'f2_tool', 'mastery')::text$$) as f2run \gset
select pg_temp.refuses_with('salty_agent', :'casey',
  format($$update agent_run set summary = 'rewritten', ok = true where id = %L$$, :'f2run'),
  'permission denied%', 'f2 agents cannot update their run directly');
select pg_temp.refuses_with('salty_tools_teacher', :'casey',
  format($$update agent_run set summary = 'rewritten' where id = %L$$, :'f2run'),
  'permission denied%', 'f2 teacher tools cannot update a run directly');
select pg_temp.check(pg_temp.as_num('salty_agent', :'casey',
  format($$select count(*) from agent_run where id = %L$$, :'f2run')) = 1,
  'f2 agents still read their own runs');
select pg_temp.allows_as('salty_agent', :'casey',
  format($$select finish_agent_run(%L, true, 'done')$$, :'f2run'),
  'f2 finish_agent_run still writes the log');
select pg_temp.check((select ok and finished_at is not null from agent_run where id = :'f2run'),
  'f2 the run is finished');

-- @item 3: students update only name, repo_url, beneficiary, status on their projects
select pg_temp.allows_as('salty_tools_student', :'mateo',
  $$update project set name = 'Wolf Shack inventory script v2', repo_url = 'https://example.org/wolf-shack',
           beneficiary = 'Wolf Shack student store', status = 'building'
    where name = 'Wolf Shack inventory script'$$,
  'f3 a student member updates name, repo_url, beneficiary and status');
select pg_temp.refuses_with('salty_tools_student', :'mateo',
  $$update project set is_salty_feature = true$$, 'permission denied%',
  'f3 a student cannot mark their project a Salty feature');
select pg_temp.refuses_with('salty_tools_student', :'mateo',
  $$update project set archived_at = now()$$, 'permission denied%',
  'f3 a student cannot archive a project');
select pg_temp.refuses_with('salty_tools_student', :'mateo',
  $$update project set required_objective_ids = '{}', kind = 'forge'$$, 'permission denied%',
  'f3 a student cannot change kind or required objectives');
select pg_temp.refuses_with('salty_tools_student', :'mateo',
  format($$update project set section_id = %L$$, :'tf'), 'permission denied%',
  'f3 a student cannot move a project to a section');

-- @item 4: gift affirmation is all or nothing; students see only gifts a person affirmed
select pg_temp.refuses_with('salty_owner', null,
  format($$insert into gift_observation (person_id, gift, proposed_by, affirmed_by) values (%L, 'mercy', 'teacher', %L)$$,
         :'mateo', :'casey'),
  '%gift_affirmed_together%', 'f4 affirmed_by without affirmed_at is refused');
select pg_temp.refuses_with('salty_owner', null,
  format($$insert into gift_observation (person_id, gift, proposed_by, affirmed_at) values (%L, 'mercy', 'teacher', now())$$,
         :'mateo'),
  '%gift_affirmed_together%', 'f4 affirmed_at without affirmed_by is refused');
-- The student policy on its own (constraint lifted inside this transaction): no affirmer, no gift.
alter table gift_observation drop constraint if exists gift_affirmed_together;
insert into gift_observation (id, person_id, gift, proposed_by, affirmed_at)
values ('ab000000-0000-4000-8000-000000000401', :'mateo', 'mercy', 'body_agent', now());
select pg_temp.check(pg_temp.as_num('salty_tools_student', :'mateo',
  $$select count(*) from gift_observation where id = 'ab000000-0000-4000-8000-000000000401'$$) = 0,
  'f4 the student policy hides a gift with no affirmed_by even if affirmed_at is set');
delete from gift_observation where id = 'ab000000-0000-4000-8000-000000000401';
select pg_temp.check(pg_temp.as_num('salty_tools_student', :'mateo', 'select count(*) from gift_observation') = 1,
  'f4 the affirmed fixture gift still shows (Mateo: 1)');

-- @item 5: measures: agents insert only; school-wide only from salty_owner or an evidence run
insert into measure (id, name, value, unit, section_id, week_of, source)
values ('ac000000-0000-4000-8000-000000000501', 'levels_gained', 4, 'levels', :'tf', '2027-01-11', 'test');
select pg_temp.refuses_with('salty_agent', :'casey',
  $$update measure set value = 40 where id = 'ac000000-0000-4000-8000-000000000501'$$,
  'permission denied%', 'f5 an agent cannot update a measure');
select pg_temp.allows_as('salty_agent', :'casey',
  format($$insert into measure (name, value, unit, section_id, week_of, source)
           values ('conversations', 12, 'count', %L, '2027-01-11', 'pim digest')$$, :'tf'),
  'f5 an agent inserts a measure for a section its teacher teaches');
select pg_temp.refuses_with('salty_tools_teacher', :'casey',
  $$insert into measure (name, value, unit, week_of, source) values ('admin_minutes', 30, 'minutes', '2027-01-11', 'x')$$,
  '%row-level security%', 'f5 teacher tools cannot insert a school-wide measure');
select pg_temp.refuses_with('salty_agent', :'casey',
  $$insert into measure (name, value, unit, week_of, source) values ('admin_minutes', 30, 'minutes', '2027-01-11', 'x')$$,
  '%row-level security%', 'f5 an agent without an evidence run cannot insert a school-wide measure');
select pg_temp.as_text('salty_agent', :'casey',
  $$select start_agent_run('evidence', 'agent:evidence', 'deterministic', 'school_measure', 'research')::text$$) as evrun \gset
select pg_temp.as_text('salty_agent', :'casey',
  $$select start_agent_run('mastery', 'agent:mastery', 'deterministic', 'school_measure', 'research')::text$$) as mrun \gset
select pg_temp.as_text('salty_agent', :'dana',
  $$select start_agent_run('evidence', 'agent:evidence', 'deterministic', 'school_measure', 'research')::text$$) as danarun \gset
select pg_temp.refuses_with('salty_agent', :'casey',
  format($$insert into measure (name, value, unit, week_of, source, recorded_by_run)
           values ('admin_minutes', 30, 'minutes', '2027-01-11', 'x', %L)$$, :'mrun'),
  '%row-level security%', 'f5 a mastery agent run cannot record a school-wide measure');
select pg_temp.refuses_with('salty_agent', :'casey',
  format($$insert into measure (name, value, unit, week_of, source, recorded_by_run)
           values ('admin_minutes', 30, 'minutes', '2027-01-11', 'x', %L)$$, :'danarun'),
  '%row-level security%', 'f5 another person''s evidence run cannot be borrowed');
select pg_temp.allows_as('salty_agent', :'casey',
  format($$insert into measure (name, value, unit, week_of, source, recorded_by_run)
           values ('admin_minutes', 30, 'minutes', '2027-01-11', 'access_log weekly', %L)$$, :'evrun'),
  'f5 the evidence agent path records a school-wide measure');
select pg_temp.allows_as('salty_agent', :'casey', format($$select finish_agent_run(%L, true, 'done')$$, :'evrun'),
  'f5 the evidence run finishes');
select pg_temp.refuses_with('salty_agent', :'casey',
  format($$insert into measure (name, value, unit, week_of, source, recorded_by_run)
           values ('admin_minutes', 31, 'minutes', '2027-01-18', 'x', %L)$$, :'evrun'),
  '%row-level security%', 'f5 a finished evidence run cannot record more');
select pg_temp.allows_as('salty_owner', null,
  $$insert into measure (name, value, unit, week_of, source) values ('admin_minutes', 25, 'minutes', '2027-01-11', 'manual')$$,
  'f5 salty_owner records a school-wide measure');
select pg_temp.allows_as('salty_tools_teacher', :'casey',
  $$update measure set value = 5 where id = 'ac000000-0000-4000-8000-000000000501'$$,
  'f5 teacher tools still correct a measure for their own section');

-- @item 6: an agent's approval item about a person needs a taught student with ai_processing
select pg_temp.refuses_with('salty_agent', :'casey',
  format($$insert into approval_item (kind, draft, owner_person_id, about_person_id)
           values ('family_update', 'draft', %L, %L)$$, :'casey', :'iris'),
  '%row-level security%', 'f6 an agent cannot draft about a taught student who denied ai_processing (Iris)');
select pg_temp.refuses_with('salty_agent', :'casey',
  format($$insert into approval_item (kind, draft, owner_person_id, about_person_id)
           values ('family_update', 'draft', %L, %L)$$, :'casey', :'ben'),
  '%row-level security%', 'f6 an agent cannot draft about a student whose ai_processing was revoked (Ben)');
select pg_temp.refuses_with('salty_agent', :'casey',
  format($$insert into approval_item (kind, draft, owner_person_id, about_person_id)
           values ('family_update', 'draft', %L, %L)$$, :'casey', :'amara'),
  '%row-level security%', 'f6 an agent cannot draft about someone its teacher does not teach (Amara)');
select pg_temp.allows_as('salty_agent', :'casey',
  format($$insert into approval_item (kind, draft, owner_person_id, about_person_id)
           values ('family_update', 'draft', %L, %L)$$, :'casey', :'mateo'),
  'f6 an agent drafts about a taught student who allows ai_processing (Mateo)');
select pg_temp.allows_as('salty_agent', :'casey',
  format($$insert into approval_item (kind, draft, owner_person_id) values ('pim_reply', 'draft', %L)$$, :'casey'),
  'f6 an agent drafts an item about no one');

-- @item 7: household_member shows the same parents as person (can_view_student_records)
-- Lucia (9a…04, Mateo's parent) loses record access inside this transaction.
update household_member set can_view_student_records = false
where person_id = '9a000000-0000-4000-8000-000000000004';
select pg_temp.check(pg_temp.as_num('salty_tools_teacher', :'casey',
  $$select count(*) from person where id = '9a000000-0000-4000-8000-000000000004'$$) = 0,
  'f7 (as before) teacher does not see a parent without record access in person');
select pg_temp.check(pg_temp.as_num('salty_tools_teacher', :'casey',
  $$select count(*) from household_member where person_id = '9a000000-0000-4000-8000-000000000004'$$) = 0,
  'f7 teacher does not see that parent in household_member either');
select pg_temp.check(pg_temp.as_num('salty_agent', :'casey',
  $$select count(*) from household_member where person_id = '9a000000-0000-4000-8000-000000000004'$$) = 0,
  'f7 agent does not see that parent in household_member either');
select pg_temp.check(pg_temp.as_num('salty_tools_teacher', :'casey',
  $$select count(*) from household_member where relationship in ('parent', 'guardian')$$)
  = pg_temp.as_num('salty_tools_teacher', :'casey',
  $$select count(*) from person p where exists (select 1 from household_member h
      where h.person_id = p.id and h.relationship in ('parent', 'guardian'))$$),
  'f7 teacher: parents in household_member = parents in person');
select pg_temp.check(pg_temp.as_num('salty_agent', :'casey',
  $$select count(*) from household_member where relationship in ('parent', 'guardian')$$)
  = pg_temp.as_num('salty_agent', :'casey',
  $$select count(*) from person p where exists (select 1 from household_member h
      where h.person_id = p.id and h.relationship in ('parent', 'guardian'))$$),
  'f7 agent: parents in household_member = parents in person');
select pg_temp.check(pg_temp.as_num('salty_tools_teacher', :'casey',
  $$select count(*) from household_member where relationship = 'parent'$$) > 0,
  'f7 teacher still sees parents who have record access');

-- @item 8: every table has RLS and belongs to salty_owner; no function is executable by PUBLIC
select pg_temp.check(not exists (
  select 1 from pg_class c join pg_namespace n on n.oid = c.relnamespace
  where n.nspname = 'public' and c.relkind in ('r', 'p') and not c.relrowsecurity),
  'f8 RLS is enabled on every table in public: '
  || coalesce((select string_agg(c.relname, ', ') from pg_class c join pg_namespace n on n.oid = c.relnamespace
               where n.nspname = 'public' and c.relkind in ('r', 'p') and not c.relrowsecurity), 'none missing'));
select pg_temp.check(not exists (
  select 1 from pg_class c join pg_namespace n on n.oid = c.relnamespace
  where n.nspname = 'public' and c.relkind in ('r', 'p', 'v', 'm') and pg_get_userbyid(c.relowner) <> 'salty_owner'
    and not exists (select 1 from pg_depend d where d.classid = 'pg_class'::regclass and d.objid = c.oid and d.deptype = 'e')),
  'f8 salty_owner owns every table and view in public: '
  || coalesce((select string_agg(c.relname || ' (' || pg_get_userbyid(c.relowner) || ')', ', ')
               from pg_class c join pg_namespace n on n.oid = c.relnamespace
               where n.nspname = 'public' and c.relkind in ('r', 'p', 'v', 'm')
                 and pg_get_userbyid(c.relowner) <> 'salty_owner'), 'none other'));
select pg_temp.check(not exists (
  select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where n.nspname in ('public', 'restricted')
    and not exists (select 1 from pg_depend d where d.classid = 'pg_proc'::regclass and d.objid = p.oid and d.deptype = 'e')
    and exists (select 1 from aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a
                where a.grantee = 0 and a.privilege_type = 'EXECUTE')),
  'f8 no function in public or restricted is executable by PUBLIC: '
  || coalesce((select string_agg(p.oid::regprocedure::text, ', ') from pg_proc p join pg_namespace n on n.oid = p.pronamespace
               where n.nspname in ('public', 'restricted')
                 and not exists (select 1 from pg_depend d where d.classid = 'pg_proc'::regclass and d.objid = p.oid and d.deptype = 'e')
                 and exists (select 1 from aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a
                             where a.grantee = 0 and a.privilege_type = 'EXECUTE')), 'none'));
select pg_temp.check(not exists (
  select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where n.nspname in ('public', 'restricted') and pg_get_userbyid(p.proowner) <> 'salty_owner'
    and not exists (select 1 from pg_depend d where d.classid = 'pg_proc'::regclass and d.objid = p.oid and d.deptype = 'e')),
  'f8 salty_owner owns every function in public and restricted');
select pg_temp.allows_as('salty_tools_teacher', :'casey',
  $$insert into objective (course_id, code, i_can, in_person_check, title, levels)
    select id, 'TF-99', 'I can test a check constraint.', 'Show it.', 'Test objective', '{"proficient": "Can."}'::jsonb
    from course where code = 'TF'$$,
  'f8 teacher tools still write objectives (objective_levels_ok runs as the teacher)');

rollback;
