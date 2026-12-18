-- Salty v0.1: Pacifica's school record.
-- Written from the design doc "Salty: Database Schema v0.1" (2026-09-22).
-- Eight areas, one person record for life.
--
-- Conventions (from the doc): UUID primary keys, created_at/updated_at timestamptz on every
-- table, archived_at for soft delete, snake_case, enums or check constraints, jsonb payloads.
--
-- Additions beyond the doc, so the consent gate can live in the database:
--   * person.is_sample marks fictional people; real people cannot be inserted until
--     leadership opens the pilot (pilot_setting), as in Formation Pathways.
--   * consent_allows(person_id, purpose) is the one gate function every tool calls.
-- Not done in v0.1: row-level security policies from access_rule (pacifica-tools enforces
-- roles first; RLS follows), importers, the alumni consent reset job.

create extension if not exists pgcrypto;

-- ------------------------------------------------------------------ enums
create type relationship_kind as enum ('parent', 'guardian', 'student', 'sibling');
create type person_role as enum ('inquirer', 'applicant', 'student', 'parent', 'staff', 'alum', 'mentor');
create type consent_scope as enum
  ('ai_processing', 'share_with_family', 'directory_listing', 'alumni_story_share', 'alumni_contact');
create type consent_status as enum ('granted', 'denied');
create type prompt_status as enum ('draft', 'in_review', 'approved', 'retired');
create type source_status as enum ('active', 'absorbing', 'retiring', 'retired');

-- ======================================================= 6a. Pilot gate (addition)
create table pilot_setting (
  id boolean primary key default true check (id),      -- single row
  leadership_opened_at timestamptz,                     -- null = pilot closed
  opened_by text,
  note text
);
insert into pilot_setting (id) values (true);

create function pilot_is_open() returns boolean language sql stable as
$$ select coalesce((select leadership_opened_at is not null from pilot_setting), false) $$;

-- ======================================================= 1. People & Families
create table person (
  id uuid primary key default gen_random_uuid(),
  legal_first_name text not null,
  preferred_name text,
  last_name text not null,
  birth_date date,
  primary_email text,
  phone text,
  is_sample boolean not null default false,             -- fictional person (fixtures, demos)
  archived_at timestamptz
);

create table household (
  id uuid primary key default gen_random_uuid(),
  display_name text not null,
  address jsonb,
  primary_language text,
  archived_at timestamptz
);

create table household_member (
  household_id uuid not null references household(id),
  person_id uuid not null references person(id),
  relationship relationship_kind not null,
  is_primary_contact boolean not null default false,
  can_view_student_records boolean not null default false,
  primary key (household_id, person_id)
);

create table role_assignment (
  id uuid primary key default gen_random_uuid(),
  person_id uuid not null references person(id),
  role person_role not null,
  starts_on date not null default current_date,
  ends_on date
);

create table staff_profile (
  person_id uuid primary key references person(id),
  title text,
  department text,
  bio text,
  is_faculty boolean not null default false
);

-- ======================================================= 3a. Academics (calendar, catalog)
create table school_year (
  id uuid primary key default gen_random_uuid(),
  label text not null unique,
  starts_on date not null,
  ends_on date not null
);

create table term (
  id uuid primary key default gen_random_uuid(),
  school_year_id uuid not null references school_year(id),
  label text not null,
  starts_on date not null,
  ends_on date not null,
  unique (school_year_id, label)
);

create table program (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  program_type text,
  lead_person_id uuid references person(id)
);

create table course (
  id uuid primary key default gen_random_uuid(),
  code text not null unique,
  title text not null,
  department text,
  archived_at timestamptz
);

create table section (
  id uuid primary key default gen_random_uuid(),
  course_id uuid not null references course(id),
  term_id uuid not null references term(id),
  teacher_person_id uuid references person(id),
  label text,
  archived_at timestamptz
);

-- ======================================================= 6b. Governance (policies, prompts)
create table policy (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  version text not null,
  document_url text,
  approved_on date,
  effective_on date,
  unique (name, version)
);

create table governance_seat (
  id uuid primary key default gen_random_uuid(),
  person_id uuid not null references person(id),
  seat text not null check (seat in ('leadership', 'IT', 'theology', 'parent')),
  starts_on date not null,
  ends_on date
);

create table ai_prompt (
  id uuid primary key default gen_random_uuid(),
  key text not null unique,
  purpose text not null,
  owner_person_id uuid references person(id)
);

create table ai_prompt_version (
  id uuid primary key default gen_random_uuid(),
  prompt_id uuid not null references ai_prompt(id),
  version int not null,
  body text not null,
  status prompt_status not null default 'draft',
  unique (prompt_id, version)
);

create table prompt_review (
  id uuid primary key default gen_random_uuid(),
  prompt_version_id uuid not null references ai_prompt_version(id),
  reviewer_person_id uuid not null references person(id),
  review_type text not null check (review_type in ('theological', 'privacy')),
  decision text not null check (decision in ('approved', 'changes_requested', 'rejected')),
  notes text,
  reviewed_at timestamptz not null default now()
);

-- AI-generated rows must point to an approved prompt version (doc rule).
create function require_approved_prompt() returns trigger language plpgsql as $$
begin
  if new.prompt_version_id is not null and not exists (
       select 1 from ai_prompt_version where id = new.prompt_version_id and status = 'approved') then
    raise exception 'AI-generated row in % must reference an approved ai_prompt_version', tg_table_name;
  end if;
  return new;
end $$;

-- ======================================================= 2. Admissions & Aid
create table inquiry (
  id uuid primary key default gen_random_uuid(),
  person_id uuid references person(id),
  household_id uuid references household(id),
  channel text,
  interests jsonb,
  submitted_at timestamptz not null default now()
);

create table admissions_event (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  event_type text,
  starts_at timestamptz,
  location text
);

create table event_attendance (
  event_id uuid not null references admissions_event(id),
  person_id uuid not null references person(id),
  registered_at timestamptz,
  checked_in_at timestamptz,
  primary key (event_id, person_id)
);

create table application (
  id uuid primary key default gen_random_uuid(),
  applicant_person_id uuid not null references person(id),
  household_id uuid references household(id),
  entry_year int not null,
  grade_applying int,
  status text not null default 'started',
  submitted_at timestamptz,
  decision text,
  decided_at timestamptz
);

create table application_review (
  application_id uuid not null references application(id),
  reviewer_person_id uuid not null references person(id),
  rubric_scores jsonb,
  notes text,
  is_blinded boolean not null default true,
  primary key (application_id, reviewer_person_id)
);

create table pathway_intake (
  id uuid primary key default gen_random_uuid(),
  person_id uuid not null references person(id),
  application_id uuid references application(id),
  answers jsonb not null,
  submitted_at timestamptz not null default now()
);

create table pathway_suggestion (
  id uuid primary key default gen_random_uuid(),
  intake_id uuid not null references pathway_intake(id),
  rank int not null check (rank between 1 and 3),
  title text not null,
  summary text,
  faculty_person_ids uuid[],
  program_ids uuid[],
  prompt_version_id uuid not null references ai_prompt_version(id),
  approved_by uuid references person(id),
  approved_at timestamptz
);
create trigger pathway_suggestion_prompt before insert or update on pathway_suggestion
  for each row execute function require_approved_prompt();

create table financial_aid_application (
  id uuid primary key default gen_random_uuid(),
  household_id uuid not null references household(id),
  school_year_id uuid not null references school_year(id),
  status text not null default 'started',
  award_amount numeric(10,2),                           -- aid office role only (enforce in tools/RLS)
  decided_at timestamptz
);

-- ======================================================= 3b. Academics (people in classes)
create table enrollment (
  id uuid primary key default gen_random_uuid(),
  student_person_id uuid not null references person(id),
  school_year_id uuid not null references school_year(id),
  grade_level int,
  status text not null default 'enrolled',
  entered_on date,
  exited_on date,
  unique (student_person_id, school_year_id)
);

create table section_roster (
  section_id uuid not null references section(id),
  student_person_id uuid not null references person(id),
  added_on date not null default current_date,
  dropped_on date,
  primary key (section_id, student_person_id)
);

create table assignment_result (
  id uuid primary key default gen_random_uuid(),
  section_id uuid not null references section(id),
  student_person_id uuid not null references person(id),
  title text not null,
  score numeric,
  max_score numeric,
  submitted_at timestamptz,
  graded_at timestamptz
);

create table term_grade (
  id uuid primary key default gen_random_uuid(),
  section_id uuid not null references section(id),
  student_person_id uuid not null references person(id),
  term_id uuid not null references term(id),
  grade text,
  is_official boolean not null default false
);

create table document (
  id uuid primary key default gen_random_uuid(),
  owner_person_id uuid not null references person(id),
  title text not null,
  kind text,
  storage_url text,                                      -- link, never a copy (doc rule)
  archived_at timestamptz
);

-- ======================================================= 4. Formation
create table skill (
  id uuid primary key default gen_random_uuid(),
  name text not null unique,
  category text not null check (category in ('academic', 'character', 'faith', 'technical')),
  description text,
  rubric jsonb
);

create table skill_snapshot (
  id uuid primary key default gen_random_uuid(),
  student_person_id uuid not null references person(id),
  skill_id uuid not null references skill(id),
  level text not null,
  evidence_summary text,
  evidence_source text,
  observed_on date not null default current_date,
  recorded_by uuid references person(id),
  prompt_version_id uuid references ai_prompt_version(id)   -- set when AI-assisted
);
create trigger skill_snapshot_prompt before insert or update on skill_snapshot
  for each row execute function require_approved_prompt();

create table observation (
  id uuid primary key default gen_random_uuid(),
  student_person_id uuid not null references person(id),
  observer_person_id uuid not null references person(id),
  observed_at timestamptz not null default now(),
  transcript text,
  audio_url text,
  summary text,
  visibility text not null default 'staff' check (visibility in ('staff', 'student', 'family'))
);

create table observation_skill (
  observation_id uuid not null references observation(id),
  skill_id uuid not null references skill(id),
  primary key (observation_id, skill_id)
);

create table pathway (
  id uuid primary key default gen_random_uuid(),
  student_person_id uuid not null references person(id),
  origin_suggestion_id uuid references pathway_suggestion(id),
  status text not null default 'active',
  started_on date not null default current_date,
  horizon_year int
);

create table pathway_goal (
  id uuid primary key default gen_random_uuid(),
  pathway_id uuid not null references pathway(id),
  title text not null,
  target_term_id uuid references term(id),
  status text not null default 'open',
  completed_on date
);

create table pathway_portrait (
  id uuid primary key default gen_random_uuid(),
  pathway_id uuid not null references pathway(id),
  content text not null,
  prompt_version_id uuid not null references ai_prompt_version(id),
  generated_at timestamptz not null default now(),
  reviewed_by uuid references person(id),
  shared_with_family_at timestamptz
);
create trigger pathway_portrait_prompt before insert or update on pathway_portrait
  for each row execute function require_approved_prompt();

-- ======================================================= 5. The Forge
create table dev_account (
  person_id uuid not null references person(id),
  platform text not null check (platform in ('github', 'vercel', 'claude')),
  username text not null,
  provisioned_at timestamptz,
  deprovisioned_at timestamptz,
  primary key (person_id, platform)
);

create table class_team (
  id uuid primary key default gen_random_uuid(),
  section_id uuid not null references section(id),
  github_team_slug text not null
);

create table project (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  repo_url text,
  owner_person_id uuid references person(id),
  section_id uuid references section(id),
  is_salty_feature boolean not null default false,
  archived_at timestamptz
);

create table project_member (
  project_id uuid not null references project(id),
  person_id uuid not null references person(id),
  role text not null check (role in ('author', 'co-maintainer', 'reviewer')),
  credited_publicly boolean not null default false,
  primary key (project_id, person_id)
);

create table deployment (
  id uuid primary key default gen_random_uuid(),
  project_id uuid not null references project(id),
  environment text not null check (environment in ('preview', 'production')),
  url text,
  commit_sha text,
  status text,
  deployed_at timestamptz
);

create table mastery_tier (
  id uuid primary key default gen_random_uuid(),
  level int not null unique check (level between 1 and 3),
  name text not null,
  unlocks jsonb not null default '{}'
);

create table tier_criterion (
  id uuid primary key default gen_random_uuid(),
  tier_id uuid not null references mastery_tier(id),
  skill_id uuid references skill(id),
  min_level text,
  min_deployments int
);

create table tier_grant (
  id uuid primary key default gen_random_uuid(),
  student_person_id uuid not null references person(id),
  tier_id uuid not null references mastery_tier(id),
  granted_on date not null default current_date,
  granted_by uuid not null references person(id),
  evidence jsonb not null check (evidence <> '{}'::jsonb and evidence <> '[]'::jsonb),  -- no evidence, no tier
  revoked_on date
);

create table salty_app (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  project_id uuid references project(id),
  audience text not null check (audience in ('students', 'teachers', 'select parents')),
  min_tier int,
  approved_by uuid references person(id),
  status text not null default 'proposed'
);

-- ======================================================= 6c. Consent & access
create table consent_grant (
  id uuid primary key default gen_random_uuid(),
  subject_person_id uuid not null references person(id),
  grantor_person_id uuid not null references person(id),
  scope consent_scope not null,
  status consent_status not null,
  policy_id uuid references policy(id),
  granted_at timestamptz not null default now(),
  expires_at timestamptz,                               -- parent grants end at graduation / 18
  revoked_at timestamptz
);
create index on consent_grant (subject_person_id, scope);

create table access_rule (
  id uuid primary key default gen_random_uuid(),
  role text not null,
  area text not null,
  permission text not null check (permission in ('read', 'write', 'none')),
  unique (role, area)
);

create table access_log (                               -- append-only
  id bigint generated always as identity primary key,
  actor_person_id uuid references person(id),
  actor_label text,                                     -- e.g. agent name when no person
  subject_person_id uuid references person(id),
  table_name text not null,
  action text not null,
  purpose text,
  salty_app_id uuid references salty_app(id),
  occurred_at timestamptz not null default now()
);

-- The consent gate. Every tool that reads per-student data calls this first.
-- True only when: the person exists and is not archived; the pilot is open or the person is a
-- fictional sample; and their newest grant for this purpose is 'granted', not revoked, not expired.
create function consent_allows(p_person uuid, p_purpose text) returns boolean
language sql stable as $$
  select coalesce((
    select (pilot_is_open() or p.is_sample)
       and g.status = 'granted'
       and g.revoked_at is null
       and (g.expires_at is null or g.expires_at > now())
    from person p
    join lateral (
      select * from consent_grant c
      where c.subject_person_id = p.id and c.scope::text = p_purpose
      order by c.granted_at desc, (c.status = 'denied') desc, c.id limit 1   -- ties: deny wins
    ) g on true
    where p.id = p_person and p.archived_at is null
  ), false)
$$;

-- ======================================================= 7. Alumni
create table alumni_profile (
  person_id uuid primary key references person(id),
  graduation_year int not null,
  consent_reset_on date,
  current_city text,
  pursuits text
);

create table life_update (
  id uuid primary key default gen_random_uuid(),
  person_id uuid not null references person(id),
  prompt text,
  response text,
  share_level text,
  submitted_at timestamptz not null default now()
);

create table mentorship (
  id uuid primary key default gen_random_uuid(),
  mentor_person_id uuid not null references person(id),
  mentee_person_id uuid not null references person(id),
  program_id uuid references program(id),
  status text not null default 'proposed',
  started_on date,
  ended_on date
);

create table story_feature (
  id uuid primary key default gen_random_uuid(),
  alum_person_id uuid not null references person(id),
  excerpt text not null,
  consent_grant_id uuid not null references consent_grant(id),
  published_on date
);

-- ======================================================= 8. Connections & Audit
create table source_system (
  id uuid primary key default gen_random_uuid(),
  name text not null unique,
  owner text,
  status source_status not null default 'active',
  target_date date
);

create table external_ref (
  entity_table text not null,
  entity_id uuid not null,
  source_system_id uuid not null references source_system(id),
  external_id text not null,
  last_synced_at timestamptz,
  primary key (entity_table, entity_id, source_system_id),
  unique (source_system_id, entity_table, external_id)
);

create table import_run (
  id uuid primary key default gen_random_uuid(),
  source_system_id uuid not null references source_system(id),
  started_at timestamptz not null default now(),
  finished_at timestamptz,
  rows_in int,
  rows_rejected int,
  triggered_by text
);

create schema restricted;
revoke all on schema restricted from public;
create table restricted.pseudonym (
  person_id uuid primary key references public.person(id),
  pseudonym text not null unique,
  created_at timestamptz not null default now()
);

create table audit_event (                              -- append-only
  id bigint generated always as identity primary key,
  actor_person_id uuid references person(id),
  table_name text not null,
  row_id text,
  action text not null,
  before jsonb,
  after jsonb,
  occurred_at timestamptz not null default now()
);

-- ======================================================= Guards and conventions
-- A person row is never deleted; archive it instead.
create function forbid_person_delete() returns trigger language plpgsql as $$
begin
  raise exception 'person rows are never deleted; set archived_at instead';
end $$;
create trigger person_no_delete before delete on person
  for each row execute function forbid_person_delete();

-- No real (non-sample) person until leadership opens the pilot.
create function require_pilot_for_real_people() returns trigger language plpgsql as $$
begin
  if not new.is_sample and not pilot_is_open() then
    raise exception 'pilot is closed: only fictional sample people (is_sample = true) may be added';
  end if;
  return new;
end $$;
create trigger person_pilot_gate before insert on person
  for each row execute function require_pilot_for_real_people();

-- is_sample is fixed at insert: flipping it either way could slip a real person past the pilot gate.
create function forbid_is_sample_change() returns trigger language plpgsql as $$
begin
  if new.is_sample is distinct from old.is_sample then
    raise exception 'person.is_sample cannot change after insert';
  end if;
  return new;
end $$;
create trigger person_is_sample_fixed before update of is_sample on person
  for each row execute function forbid_is_sample_change();

-- Consent grants: no future dates (a future grant would outrank later denials), and the grantor
-- must be the student's parent/guardian with record access, or the subject themselves as an adult.
create function check_consent_grant() returns trigger language plpgsql as $$
begin
  if new.granted_at > now() then
    raise exception 'consent_grant.granted_at cannot be in the future';
  end if;
  if new.grantor_person_id = new.subject_person_id then
    if not exists (select 1 from person where id = new.subject_person_id
                   and birth_date is not null and birth_date <= current_date - interval '18 years') then
      raise exception 'a person may grant their own consent only as an adult (birth_date on file, 18+)';
    end if;
  elsif not exists (
    select 1 from household_member g
    join household_member s on s.household_id = g.household_id
    where g.person_id = new.grantor_person_id and g.relationship in ('parent', 'guardian')
      and g.can_view_student_records
      and s.person_id = new.subject_person_id and s.relationship = 'student') then
    raise exception 'grantor must be a parent or guardian with record access in the student''s household';
  end if;
  return new;
end $$;
create trigger consent_grant_check before insert or update on consent_grant
  for each row execute function check_consent_grant();

-- Opening or closing the pilot is always recorded.
create function audit_pilot_setting() returns trigger language plpgsql as $$
begin
  insert into audit_event (actor_person_id, table_name, row_id, action, before, after)
  values (null, 'pilot_setting', 'true', 'update', to_jsonb(old), to_jsonb(new));
  return new;
end $$;
create trigger pilot_setting_audit after update on pilot_setting
  for each row execute function audit_pilot_setting();

-- Append-only logs.
create function forbid_change() returns trigger language plpgsql as $$
begin
  raise exception '% is append-only', tg_table_name;
end $$;
create trigger access_log_append_only before update or delete on access_log
  for each row execute function forbid_change();
create trigger audit_event_append_only before update or delete on audit_event
  for each row execute function forbid_change();

-- Row triggers don't fire on TRUNCATE; block it on the tables that must never lose rows.
create trigger access_log_no_truncate before truncate on access_log
  for each statement execute function forbid_change();
create trigger audit_event_no_truncate before truncate on audit_event
  for each statement execute function forbid_change();
create trigger person_no_truncate before truncate on person
  for each statement execute function forbid_change();

-- created_at / updated_at on every table (doc convention), with an updated_at trigger.
create function set_updated_at() returns trigger language plpgsql as $$
begin
  new.updated_at := now();
  return new;
end $$;

do $$
declare t text;
begin
  for t in select tablename from pg_tables
           where schemaname = 'public'
             and tablename not in ('schema_migrations', 'access_log', 'audit_event')
  loop
    execute format('alter table %I add column if not exists created_at timestamptz not null default now()', t);
    execute format('alter table %I add column if not exists updated_at timestamptz not null default now()', t);
    execute format('create trigger %I before update on %I for each row execute function set_updated_at()',
                   t || '_updated_at', t);
  end loop;
end $$;
