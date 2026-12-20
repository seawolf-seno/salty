# Night report: 10-salty-school-calendar (2026-12-20, day run)

Branch `overnight/2026-12-20-10-salty-school-calendar`. Not pushed, not merged, not deployed.
Fictional data only. `salty_dev` was not touched (no migrate, seed, reset or import targets run);
every database run was `make test`'s throwaway database, plus one throwaway `salty_night_cal_*`
database I created and dropped to debug a test. Nothing under `~/Classes` was read. (This replaces
the 05-salty-roles-rls report, which is in git history at commit 3fffd7b.)

## What I did

1. **`migrations/0007_school_calendar.sql`** (0001–0005 not edited; runs as `salty_owner`):
   - `school_year` already existed (0001, with `starts_on` / `ends_on`), so I reused it instead of
     making a second table. It gains `a_days` / `b_days` (ISO weekdays, default Mon+Wed / Tue+Thu),
     a dates check, a check that no weekday is both A and B, and a trigger that refuses
     overlapping years (so every date belongs to at most one year).
   - New tables: `school_block` (number, `starts_at`, `ends_at`), `school_day_off` (`starts_on`,
     `ends_on` inclusive, label), `school_friday` (day, letter A/B, must be a Friday). Column names
     avoid the SQL keywords `from`, `to`, `start`, `end`. Each table has RLS on, a `ref_read` select
     policy for all three tools roles (the 0004 pattern for `school_year` and `term`), and no write
     grants, so only `salty_owner` writes.
   - `school_day(d date)` returns one row for any date: `day, school_year_id, meets, letter,
     off_label`. Outside every year: `school_year_id` null, `meets` false. Weekends don't meet.
     Days off don't meet and carry their label. Mon/Wed A, Tue/Thu B (from the year's
     `a_days`/`b_days`); a Friday's letter comes from `school_friday`.
   - `teaching_week` view (security_invoker): Monday-dated weeks of each year with at least one
     school day, with `school_days` and `monday_meets`. The task's "Mondays that are school days"
     is `select week_of from teaching_week where monday_meets`. I kept weeks whose Monday is off
     (a Monday holiday), because they still teach 4 days and `objective.week` is a Monday.
   - `school_day` is executable by the three tools roles; PUBLIC has no access.
2. **`scripts/import_calendar.py <schedule.toml> [--dry-run]`**, same style as
   `import_objectives.py` (tomllib, psql, `DATABASE_URL`). Validates the file (dates, Mon..Fri
   names, A/B overlap, block times, Friday letters on Fridays and A/B only, off `to` not before
   `from`, label required), ignores other tables such as `[score_levels]`, and warns about school
   Fridays with no letter. In one transaction it finds the school year whose dates overlap the
   file (updates its dates and A/B days) or inserts one labelled like `2026-27`, then deletes and
   reloads that year's bells, days off and Friday letters. Accepts TOML dates quoted or bare.
3. **`make import-calendar`** with `CALENDAR ?= $(HOME)/Classes/schedule.toml`. Not run.
4. **Fictional fixture** `tests/data/schedule.toml`: invented days off (Founders Day, Thanksgiving
   Break, Winter Break, a Teacher Planning Monday, a mid-March Spring Break, Memorial Day), four
   bells, alternating Fridays, and a `[score_levels]` table to prove it is ignored.
5. **Tests**: `tests/calendar.sql` (its own invented 2030-31 year, rolled back) and
   `tests/import_calendar.sh`. README (what's here, a calendar section) and the CLAUDE.md status
   log are updated.

Commits: 0cbe038 (migration), b602852 (importer), 383b9e8 (tests + fixture), f52aa8a (Makefile,
README, status log), then this report.

## Commands run and results

- `make test` (throwaway DB): **all 8 files pass**: approval_owner, calendar (28 checks),
  consent_gate, five_levels, rls, v02_mastery_studentos, import_calendar (12 checks),
  import_objectives. The earlier suites still pass with 0007 applied; rls.sql's "salty_owner owns
  every table" and "RLS is on for every table" also cover the new tables.
- Calendar checks cover: A/B days, alternating Fridays, a Friday with no letter, a Saturday, a
  single-day off, a multi-day break (both ends inclusive, school again after), the day before
  `first_day` and after `last_day`, teaching weeks (break week absent, Monday-off week flagged),
  overlapping years refused, bad Friday / A-B / day-off rows refused, every tools role reads but
  cannot write, `--dry-run` writes nothing, re-import idempotent (md5 of all calendar rows), a
  changed file replaces bells and days off, four kinds of bad file refused without changing anything.
- One failure on the way: my test helpers compared booleans as `true` but `concat_ws` prints `t`.
  Fixed in the tests; the function was right.

## Not done

- The real calendar is not imported. Seno, after 0007 is merged and `make migrate` has run on
  salty_dev: preview with `scripts/import_calendar.py ~/Classes/schedule.toml --dry-run`, then
  `make import-calendar`.
- No pacifica-tools changes (other repo). Suggested next tools below.

## What pacifica-tools should call next

- **`get_my_today`** (student or teacher): `select * from school_day(current_date)`. If `meets`,
  list the caller's sections for today's letter with times from `school_block`; if not, return
  `off_label` (or "no school"). Next school day: the first `d > today` where `school_day(d).meets`.
- **`get_class_today(section)`** (teacher): the same for one section, plus the teaching week
  (`teaching_week` row for `date_trunc('week', today)`) so it can pull that week's objectives
  (`objective.week`).
- **Missing piece for both:** `section` has no block number or A/B letter, so Salty can't yet say
  *when* a class meets. That needs a small migration (for example `section.block smallint` and
  `section.day_letter text check (day_letter in ('A','B'))`) and a source for the values.

## Questions for Seno

1. Does the real `schedule.toml` give a letter for **every** school Friday? If one is missing,
   `school_day` says school meets with an unknown letter, and the importer prints a warning.
2. Are there **special bell schedules** (late start, assembly, half days, finals)? The format has
   one bell schedule; those days would need their own table.
3. Where should each section's **block and A/B day** come from (OmaMastery, Blackbaud)?
4. Spring break: today you said March 29 – April 9; `docs/decisions.md` says 2027-03-29 to 04-11.
   April 10–11 is a weekend, so both give the same school days. The calendar file is the source of
   truth either way; nothing here hard-codes it.
5. The fixture year in `fixtures/01_people_classes.sql` starts 2026-08-19. Importing the real file
   moves `school_year` 2026-27 to the real first and last day (matched by overlapping dates, label
   kept). Is matching by dates OK, rather than requiring a `label` key in the file? (An optional
   `label = "..."` in the file is used when a new year is created.)
