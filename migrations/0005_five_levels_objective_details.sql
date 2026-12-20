-- 0005: five mastery levels and objective details from the course maps (Seno, 2026-12-19).
--
-- 1. Beginning joins the mastery levels, between Not yet and Developing, as OmaMastery
--    already has it. Canvas scores live in OmaMastery: Not yet = 5/10, Beginning = 7/10.
-- 2. Objectives keep what the course maps (OmaMastery plan.toml) say about them:
--    title, unit (plan.toml "group"), extra groups such as "Lab skills" (tags), the week
--    it's taught, its core idea, and the level descriptors as one jsonb column.
-- 3. Fall 2026 objectives come along for short review assessments: review = true.
--
-- ALTER TYPE ... ADD VALUE can run in this transaction, but the new value can't be used
-- until it commits, so nothing below uses 'beginning'.

alter type mastery_level add value if not exists 'beginning' before 'developing';

alter table objective
  add column title text,
  add column unit text,
  add column tags text[] not null default '{}',
  add column week date,
  add column idea text,
  add column review boolean not null default false,
  add column levels jsonb not null default '{}'::jsonb;

-- Level descriptors: an object whose keys are mastery levels and whose values are text.
create function objective_levels_ok(p jsonb) returns boolean
language sql immutable as $$
  select jsonb_typeof(p) = 'object'
     and not exists (
       select 1 from jsonb_each(p) e
       where e.key not in ('not_yet', 'beginning', 'developing', 'proficient', 'extending')
          or jsonb_typeof(e.value) <> 'string')
$$;

alter table objective
  add constraint objective_levels_shape check (objective_levels_ok(levels)),
  add constraint objective_week_is_monday check (week is null or extract(isodow from week) = 1);

comment on column objective.unit is 'The course unit (plan.toml group); every spring objective sits in one unit';
comment on column objective.tags is 'Extra groups such as Lab skills (plan.toml also)';
comment on column objective.review is 'A fall 2026 objective kept for short review assessments';
comment on column objective.levels is 'Level descriptors: {"not_yet": "...", "beginning": "...", ...}';
