-- 0007: one school calendar for every block (decided 2026-12-20).
--
-- The calendar comes from OmaMastery's schedule.toml (built from Blackbaud, Canvas and Seno's
-- Google Calendar) through scripts/import_calendar.py. Nobody keeps a second calendar: pacifica-tools
-- and agents read Salty's copy.
--
-- 1. school_year (from 0001) is the year's first and last day; it gains which weekdays are A days
--    and B days. Years may not overlap, so a date belongs to at most one year.
-- 2. school_block: the bell schedule (block number, start, end).
-- 3. school_day_off: days with no school, one day or an inclusive range, with a label.
-- 4. school_friday: the alternating Friday letter.
-- 5. school_day(d): does school meet on d, its A/B letter, and the off label if any.
--    teaching_week: Monday-dated weeks with at least one school day (monday_meets says whether
--    the Monday itself is a school day).
--
-- Calendar data is not about any person, so every tools role reads all of it; only salty_owner
-- writes it (no write grants, and the owner bypasses RLS), as with school_year and term in 0004.

-- Objects created below belong to salty_owner (README: run new migrations as salty_owner).
set local role salty_owner;

-- ======================================================= school year: A and B weekdays
alter table school_year
  add column a_days smallint[] not null default '{1,3}',
  add column b_days smallint[] not null default '{2,4}',
  add constraint school_year_dates check (ends_on >= starts_on),
  add constraint school_year_ab_days check (
    a_days <@ '{1,2,3,4,5}'::smallint[] and b_days <@ '{1,2,3,4,5}'::smallint[]
    and not (a_days && b_days));

comment on column school_year.starts_on is 'First day of school (schedule.toml first_day)';
comment on column school_year.ends_on is 'Last day of school (schedule.toml last_day)';
comment on column school_year.a_days is 'ISO weekdays (1 = Mon) that are always A days; Fridays come from school_friday';
comment on column school_year.b_days is 'ISO weekdays (1 = Mon) that are always B days';

create function school_year_no_overlap() returns trigger
language plpgsql set search_path = public, pg_temp as $$
begin
  if exists (select 1 from school_year y
             where y.id <> new.id and y.starts_on <= new.ends_on and y.ends_on >= new.starts_on) then
    raise exception 'school year % (% to %) overlaps another school year', new.label, new.starts_on, new.ends_on
      using errcode = 'exclusion_violation';
  end if;
  return new;
end $$;
create trigger school_year_no_overlap before insert or update of starts_on, ends_on on school_year
  for each row execute function school_year_no_overlap();

-- ======================================================= bells, days off, Fridays
create table school_block (
  school_year_id uuid not null references school_year(id) on delete cascade,
  number smallint not null check (number > 0),
  starts_at time not null,
  ends_at time not null,
  primary key (school_year_id, number),
  check (ends_at > starts_at)
);
comment on table school_block is 'Bell schedule: block number and its start and end time (schedule.toml blocks)';

create table school_day_off (
  id uuid primary key default gen_random_uuid(),
  school_year_id uuid not null references school_year(id) on delete cascade,
  starts_on date not null,
  ends_on date not null,
  label text not null check (btrim(label) <> ''),
  check (ends_on >= starts_on)
);
create index school_day_off_year on school_day_off (school_year_id, starts_on);
comment on table school_day_off is 'No school from starts_on to ends_on inclusive (schedule.toml [[off]] from, to, label)';

create table school_friday (
  school_year_id uuid not null references school_year(id) on delete cascade,
  day date not null,
  letter text not null check (letter in ('A', 'B')),
  primary key (school_year_id, day),
  check (extract(isodow from day) = 5)
);
comment on table school_friday is 'The alternating Friday letter (schedule.toml [fridays])';

-- ======================================================= school_day(d)
-- One row for any date. Outside every school year: school_year_id null, meets false.
-- A weekday in the year that is not a day off meets. Its letter comes from a_days / b_days, or for
-- a Friday from school_friday (null if that Friday has no letter: the importer warns about this).
create function school_day(d date)
returns table (day date, school_year_id uuid, meets boolean, letter text, off_label text)
language sql stable set search_path = public, pg_temp as $$
  with y as (select * from school_year where d between starts_on and ends_on),
       o as (select o.label from school_day_off o join y on o.school_year_id = y.id
             where d between o.starts_on and o.ends_on order by o.starts_on, o.label limit 1),
       w as (select extract(isodow from d)::smallint as dow)
  select d, y.id,
         y.id is not null and w.dow <= 5 and o.label is null,
         case when y.id is null or w.dow > 5 or o.label is not null then null
              when w.dow = any (y.a_days) then 'A'
              when w.dow = any (y.b_days) then 'B'
              else (select f.letter from school_friday f where f.school_year_id = y.id and f.day = d) end,
         o.label
  from w left join y on true left join o on true
$$;
comment on function school_day(date) is
  'Does school meet on this date, its A/B letter, and the day-off label if any (one row for any date)';

-- ======================================================= teaching weeks
-- Weeks of a school year, dated by their Monday (like objective.week), with at least one school day.
-- "Mondays that are school days" is: select week_of from teaching_week where monday_meets.
create view teaching_week with (security_invoker = true) as
select y.id as school_year_id, w.week_of,
       count(*) filter (where sd.meets)::int as school_days,
       bool_or(sd.meets and sd.day = w.week_of) as monday_meets
from school_year y
cross join lateral (select g::date as week_of
                    from generate_series(date_trunc('week', y.starts_on), y.ends_on, interval '1 week') g) w
cross join lateral generate_series(w.week_of, w.week_of + 4, interval '1 day') dd
cross join lateral school_day(dd::date) sd
where sd.school_year_id = y.id
group by y.id, w.week_of
having count(*) filter (where sd.meets) > 0;
comment on view teaching_week is
  'Monday-dated weeks with at least one school day; monday_meets is false when the Monday is off';

-- ======================================================= access
alter table school_block enable row level security;
alter table school_day_off enable row level security;
alter table school_friday enable row level security;

grant select on school_block, school_day_off, school_friday, teaching_week
  to salty_tools_teacher, salty_tools_student, salty_agent;
create policy ref_read on school_block   for select to salty_tools_teacher, salty_tools_student, salty_agent using (true);
create policy ref_read on school_day_off for select to salty_tools_teacher, salty_tools_student, salty_agent using (true);
create policy ref_read on school_friday  for select to salty_tools_teacher, salty_tools_student, salty_agent using (true);

revoke execute on function school_day(date), school_year_no_overlap() from public;
grant execute on function school_day(date) to salty_tools_teacher, salty_tools_student, salty_agent;
