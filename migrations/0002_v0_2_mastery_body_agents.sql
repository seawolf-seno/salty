-- Salty v0.2: Fundamentals to Frontier: The Body.
-- From the workspace draft (salty/v0.2-draft.sql), aligned to v0.1: *_person_id names,
-- created_at/updated_at everywhere, v0.1's Forge `project` extended rather than duplicated.
-- Also adds what StudentOS needs from the shared record (docs/next-72h.md in the workspace):
-- locker_ref, section_mode, ai_level, and the student_ai_enabled flag (off).

-- ------------------------------------------------------------------ consent purposes
-- New values can't be used in this same transaction; fixtures and tools use them afterwards.
alter type consent_scope add value if not exists 'mastery';      -- levels, checks, practice
alter type consent_scope add value if not exists 'moments';      -- observations of a person
alter type consent_scope add value if not exists 'locker_sync';  -- pointers to Locker notes
alter type consent_scope add value if not exists 'research';     -- measures in the study

-- ------------------------------------------------------------------ platform flags
create table platform_flag (
  name text primary key,
  enabled boolean not null default false,
  set_by text,
  note text
);
insert into platform_flag (name, enabled, note) values
  ('student_ai_enabled', false, 'Off until leadership approves the minors AI-use policy (docs/decisions.md).');

create function flag_enabled(p_name text) returns boolean language sql stable as
$$ select coalesce((select enabled from platform_flag where name = p_name), false) $$;

create function audit_platform_flag() returns trigger language plpgsql as $$
begin
  insert into audit_event (table_name, row_id, action, before, after)
  values ('platform_flag', new.name, tg_op, to_jsonb(old), to_jsonb(new));
  return new;
end $$;
create trigger platform_flag_audit after insert or update on platform_flag
  for each row execute function audit_platform_flag();

-- Is this person staff today? (v0.1 role_assignment)
create function is_staff(p_person uuid) returns boolean language sql stable as $$
  select exists (select 1 from role_assignment
                 where person_id = p_person and role = 'staff'
                   and starts_on <= current_date and (ends_on is null or ends_on >= current_date))
$$;

-- ======================================================= Mastery
create type mastery_level as enum ('not_yet', 'developing', 'proficient', 'extending');

create table objective (
  id uuid primary key default gen_random_uuid(),
  course_id uuid not null references course(id),
  code text not null,                          -- e.g. TF-01
  i_can text not null,                         -- plain-language statement
  in_person_check text not null,               -- how a teacher certifies it, AI-off
  sort int not null default 0,
  archived_at timestamptz,
  unique (course_id, code)
);

create table mastery_check (                   -- in-person certification events only
  id uuid primary key default gen_random_uuid(),
  student_person_id uuid not null references person(id),
  objective_id uuid not null references objective(id),
  level mastery_level not null,
  checked_by uuid not null references person(id),
  evidence text,                               -- short note; long work stays in the Locker
  ai_condition text not null default 'ai_off' check (ai_condition in ('ai_off', 'ai_on')),
  checked_at timestamptz not null default now()
);
create index on mastery_check (student_person_id, objective_id, checked_at desc);

-- Levels are issued by a person on staff, never by an agent.
create function require_staff_checker() returns trigger language plpgsql as $$
begin
  if not is_staff(new.checked_by) then
    raise exception 'mastery checks are issued in person by staff (checked_by must be staff)';
  end if;
  return new;
end $$;
create trigger mastery_check_staff before insert or update on mastery_check
  for each row execute function require_staff_checker();

create view current_mastery as
select distinct on (student_person_id, objective_id)
       student_person_id, objective_id, level, checked_by, checked_at
from mastery_check
order by student_person_id, objective_id, checked_at desc, id;

-- ======================================================= Practice (spaced retrieval)
create table practice_item (
  id uuid primary key default gen_random_uuid(),
  objective_id uuid not null references objective(id),
  prompt text not null,
  answer_key text,                             -- never shown to a student before their attempt
  created_by text not null default 'teacher' check (created_by in ('teacher', 'mastery_agent')),
  reviewed_by uuid references person(id)       -- agent-made items need a human review
);

create table practice_attempt (
  id uuid primary key default gen_random_uuid(),
  student_person_id uuid not null references person(id),
  item_id uuid not null references practice_item(id),
  due_on date not null,
  attempted_at timestamptz,
  correct boolean
);

-- ======================================================= The Body
create table moment (                          -- a short observation of a person
  id uuid primary key default gen_random_uuid(),
  subject_person_id uuid not null references person(id),
  author_person_id uuid not null references person(id),
  text_pointer text not null,                  -- path in the subject's Locker; Salty keeps the pointer
  tags text[] not null default '{}',           -- e.g. {served, stretched, explained, encouraged}
  captured_via text not null default 'pocket',
  visible_to_student boolean not null default false
);

create table gift_observation (
  id uuid primary key default gen_random_uuid(),
  person_id uuid not null references person(id),
  gift text not null,                          -- e.g. teaching, mercy, service, leadership, craft
  source_moment_ids uuid[] not null default '{}',
  proposed_by text not null check (proposed_by in ('body_agent', 'teacher', 'peer', 'self')),
  affirmed_by uuid references person(id),      -- a human affirms before it shows anywhere
  affirmed_at timestamptz
);

create table service_opportunity (
  id uuid primary key default gen_random_uuid(),
  title text not null,
  beneficiary text not null,                   -- who is served
  gifts_used text[] not null default '{}',
  stretch text,                                -- what makes it uncomfortable in a good way
  contact_person_id uuid references person(id),
  is_open boolean not null default true
);

create table service_commitment (
  id uuid primary key default gen_random_uuid(),
  person_id uuid not null references person(id),
  opportunity_id uuid not null references service_opportunity(id),
  invited_by uuid references person(id),       -- invitations are made in person
  status text not null check (status in ('invited', 'committed', 'done', 'declined')),
  hours numeric(5,1)
);

create table reflection (
  id uuid primary key default gen_random_uuid(),
  person_id uuid not null references person(id),
  commitment_id uuid references service_commitment(id),
  text_pointer text not null                   -- the words live in the Locker
);

-- ======================================================= Frontier projects (extends v0.1 project)
alter table project
  add column kind text not null default 'forge' check (kind in ('forge', 'frontier')),
  add column course_id uuid references course(id),
  add column beneficiary text,                 -- who it serves; required for frontier projects
  add column required_objective_ids uuid[] not null default '{}',
  add column status text not null default 'proposed',
  add constraint frontier_needs_beneficiary check (kind <> 'frontier' or beneficiary is not null);

-- ======================================================= Agents and approvals
create table agent_run (
  id uuid primary key default gen_random_uuid(),
  agent text not null,                         -- mastery | body | bridge | ops | evidence | digest | tool:<name>
  caller_role text,                            -- teacher | student | agent:<name>
  model text,                                  -- e.g. claude-opus-5-5, local:<name>
  tool text,
  purpose text,
  started_at timestamptz not null default now(),
  finished_at timestamptz,
  ok boolean,
  summary text
);

create table approval_item (
  id uuid primary key default gen_random_uuid(),
  kind text not null,                          -- family_update | canvas_sync | college_narrative | pim_reply | ...
  about_person_id uuid references person(id),
  draft text not null,
  created_by_run uuid references agent_run(id),
  status text not null default 'pending' check (status in ('pending', 'approved', 'edited', 'skipped')),
  final_text text,                             -- what a human approved (edited or not)
  decided_by uuid references person(id),
  decided_at timestamptz,
  check (status = 'pending' or (decided_by is not null and decided_at is not null))
);

-- ======================================================= Evidence
create table study_condition (
  id uuid primary key default gen_random_uuid(),
  section_id uuid not null references section(id),
  week_of date not null,
  condition text not null check (condition in ('ai_on', 'ai_off')),
  unique (section_id, week_of)
);

create table measure (
  id uuid primary key default gen_random_uuid(),
  name text not null,                          -- e.g. levels_gained, admin_minutes, conversations
  value numeric not null,
  unit text,
  section_id uuid references section(id),
  week_of date,
  source text not null                         -- which log or query produced it
);

-- ======================================================= StudentOS: shared-record additions
-- Pointers to Locker notes (never their text). Private notes are never synced.
create table locker_ref (
  id uuid primary key default gen_random_uuid(),
  person_id uuid not null references person(id),
  path text not null,                          -- e.g. Journal/2027-01-06.md
  note_type text not null,                     -- OmaLocker type: journal, work, milestone, ...
  sha256 text not null check (sha256 ~ '^[0-9a-f]{64}$'),
  share text[] not null default '{}',
  note_updated_at timestamptz not null,
  unique (person_id, path),
  check (not ('private' = any(share)))
);

-- Classroom mode, set by the teacher (OmaClass) or a schedule. History kept; newest wins.
create table section_mode (
  id uuid primary key default gen_random_uuid(),
  section_id uuid not null references section(id),
  mode text not null check (mode in ('fundamentals', 'frontier', 'exam', 'home')),
  set_by uuid references person(id),           -- null = schedule
  set_at timestamptz not null default now()
);
create view current_section_mode as
select distinct on (section_id) section_id, mode, set_by, set_at
from section_mode order by section_id, set_at desc, id;

-- The AI ladder, per student per course (docs/studentos.md). Nothing above 0 while the flag is off.
create table ai_level (
  student_person_id uuid not null references person(id),
  course_id uuid not null references course(id),
  level int not null default 0 check (level between 0 and 4),
  granted_by uuid references person(id),
  granted_at timestamptz not null default now(),
  primary key (student_person_id, course_id)
);

create function check_ai_level() returns trigger language plpgsql as $$
begin
  if new.level > 0 and not flag_enabled('student_ai_enabled') then
    raise exception 'student AI is off (platform_flag student_ai_enabled): ai_level must stay 0';
  end if;
  if new.level > 0 and (new.granted_by is null or not is_staff(new.granted_by)) then
    raise exception 'ai_level above 0 must be granted by staff';
  end if;
  return new;
end $$;
create trigger ai_level_check before insert or update on ai_level
  for each row execute function check_ai_level();

-- ======================================================= conventions for the new tables
do $$
declare t text;
begin
  for t in select unnest(array['platform_flag','objective','mastery_check','practice_item',
             'practice_attempt','moment','gift_observation','service_opportunity','service_commitment',
             'reflection','agent_run','approval_item','study_condition','measure','locker_ref',
             'section_mode','ai_level'])
  loop
    execute format('alter table %I add column if not exists created_at timestamptz not null default now()', t);
    execute format('alter table %I add column if not exists updated_at timestamptz not null default now()', t);
    execute format('create trigger %I before update on %I for each row execute function set_updated_at()',
                   t || '_updated_at', t);
  end loop;
end $$;
