# Salty

Pacifica Christian High School's school record: one PostgreSQL database, one person record for
life. The consent gate function and its guards live in the database, and row-level security
(migration 0004) enforces the gate on every per-student read for the three tools roles. Part of PacOS (school-owned OS, data and AI
platform on Omarchy). AI and apps reach Salty only through `pacifica-tools`, never directly.

Design: "Salty: Database Schema v0.1" (2026-09-22). This repo is that design written as SQL.

**All data in this repo is fictional.** The six sample students, their families and staff are
invented (`is_sample = true`). Real records never go in git.

## What's here

| Path | What |
|---|---|
| `migrations/0001_v0_1_schema.sql` | v0.1: eight areas (people, admissions, academics, formation, Forge, consent, alumni, connections) |
| `migrations/0002_v0_2_mastery_body_agents.sql` | v0.2: objectives, in-person mastery checks, practice, the Body (moments, gifts, service, reflection), Frontier projects, agent runs and approvals, evidence; StudentOS additions (`locker_ref`, `section_mode`, `ai_level`, `student_ai_enabled` flag, off) |
| `migrations/0003_approval_owner.sql` | Approval items and agent runs record whose they are; only the owner decides |
| `migrations/0004_roles_rls.sql` | Database roles, `current_person_id()`, row-level security on every table, owner-only guards |
| `migrations/0005_five_levels_objective_details.sql` | Beginning level; objective title, unit, tags, week, idea, review, level descriptors |
| `migrations/0006_rls_followups.sql` | Privacy-review follow-ups: decided approvals frozen, run log written only through its functions, students edit four project columns, gift affirmation all-or-nothing, school-wide measures only from the owner or an evidence run, no function executable by PUBLIC |
| `migrations/0007_school_calendar.sql` | One school calendar: A/B weekdays on `school_year`, bells (`school_block`), days off, Friday letters, `school_day(d)`, `teaching_week` |
| `migrations/0008_peer_checkers.sql` | Peer checks: a student holding Extending may certify a classmate in the course at Proficient, through `record_peer_check()` |
| `migrations/0009_peer_check_suspension.sql` | Abuse of peer checks: a teacher voids the check and strikes the checker; suspended 7 days, 30 days, then the rest of the school year (strikes reset each year) |
| `fixtures/01_people_classes.sql` | Six fictional students, their families, two staff, five spring 2027 courses, mixed consent |
| `fixtures/02_mastery_body.sql` | 30 placeholder objectives, mastery checks, practice, 10 moments, service, modes, AI level 0 for everyone |
| `tests/consent_gate.sql` | Consent gate and guard tests (28 checks) |
| `tests/v02_mastery_studentos.sql` | Mastery, AI ladder, Locker pointer, mode and approval rules (22 checks) |
| `tests/approval_owner.sql` | Approval items need an owner; only the owner decides (3 checks) |
| `tests/rls.sql` | Roles and row-level security, run as each role with a person id |
| `tests/peer_checkers.sql` | Peer checks: the allowed case and each refusal, as each role (48 checks) |
| `tests/peer_suspension.sql` | Peer-check strikes: durations, year reset, voiding, who may flag and retract, reads, review fixes (94 checks) |
| `tests/rls_followups.sql` | The eight 0006 follow-ups, one section each, plus a catalog check that every table has RLS and no function is executable by PUBLIC (49 checks) |
| `tests/calendar.sql`, `tests/import_calendar.sh` | School calendar and its importer, against the fictional `tests/data/schedule.toml` |
| `scripts/import_calendar.py` | Loads OmaMastery's `schedule.toml` (first/last day, A/B days, bells, Friday letters, days off); `make import-calendar` |
| `scripts/import_objectives.py` | Loads OmaMastery `plan.toml` course maps into `objective` (upsert by course + code); `make import-drafts` loads the spring 2027 maps |
| `scripts/migrate.sh` | Applies numbered migrations once each, tracked in `schema_migrations` |

## The consent gate

`consent_allows(person_id, purpose)` is true only when the person exists and is not archived,
leadership has opened the pilot (or the person is a fictional sample), and their newest grant
for that purpose is `granted`, not revoked and not expired. Other guards in the database:

- Real (non-sample) people cannot be added while the pilot is closed (`pilot_setting`), and
  `is_sample` cannot change after insert. Opening or closing the pilot writes an `audit_event`.
- Consent grants cannot be future-dated; a tie between a grant and a denial goes to the denial.
  The grantor must be a parent/guardian with record access in the student's household, or the
  subject themselves if 18+.
- `person` rows are never deleted or truncated; archive them.
- `access_log` and `audit_event` are append-only (no update, delete or truncate).
- AI-generated rows must point to an `approved` prompt version.
- A Forge tier cannot be granted without evidence.

v0.2 guards: only staff issue mastery levels (five: not yet, beginning, developing, proficient, extending; 0005),
except a peer check (0008): a student who currently holds Extending on an objective may certify a
classmate in the same course at Proficient (AI off), never themselves, with mastery consent on both sides.
A peer check never lowers a level: `current_mastery` ignores it unless it is above the student's
latest teacher level. A teacher who finds a peer check abused voids it and strikes the checker (0009);
a voided check does not count, and the checker is suspended from peer checks for 7 days, then 30
days, then the rest of the school year (strikes count per school year and can be retracted, never
deleted); `ai_level` stays 0 while `student_ai_enabled` is off
(flag changes are audited); Locker pointers never carry `private` notes; approved items record who
approved them; Frontier projects name a beneficiary.

Not built yet: importers beyond course maps, and the consent reset at graduation.

## Roles and row-level security (0004)

Four NOLOGIN group roles. Each caller connects as its own login role that is a member of one:

| Role | Who | Sees |
|---|---|---|
| `salty_owner` | migrations | everything; owns every table, view and function |
| `salty_tools_teacher` | pacifica-tools, teacher caller | own sections' students and their parents; writes as themselves |
| `salty_tools_student` | pacifica-tools, student caller | only rows where they are the subject; classmates' names; records peer checks only through `record_peer_check()` (0008) |
| `salty_agent` | night and scheduled agents | like the teacher it acts for, only students who allow `ai_processing`; never writes `mastery_check` |

Peer checks (0008): students have no INSERT on `mastery_check`. pacifica-tools must call
`select record_peer_check(student, objective, evidence)`, which returns the new check's id. Don't use
`INSERT ... RETURNING`: the checker can't read the row back. A refusal returns null with no reason
(show the student "not recorded; ask your teacher") and is logged in `peer_check_attempt`, which only
the student's teachers can read. Evidence is at most 2000 characters.

Peer-check suspension (0009). Only a human teacher flags abuse. The database refuses agent logins
(`salty_agent`) only; it can't tell a teacher from a model inside a teacher's session. So
**pacifica-tools must never expose `flag_peer_check_abuse` or `retract_peer_check_strike` as MCP tools a
model can call**: only a human-only CLI, or an `approval_item` that a human decides.
- Teacher: `select * from flag_peer_check_abuse(check_id, note)` returns `strike_id, strike_number,
  suspended_through`. The teacher must teach the checked student in that course. The check is voided,
  so the classmate's level falls back. `select retract_peer_check_strike(strike_id, note)` (the flagging
  teacher or any teacher of the checker) returns the checker's new suspension date or null; the voided
  check stays voided (re-check the classmate in person).
- Student: when `record_peer_check` returns null, call `select peer_check_suspended_until(<self>)`.
  If it is not null, tell the student plainly: "You can record peer checks again on <date + 1>" (after
  a third strike: next school year), and show `select * from my_peer_check_strikes()` (number, date,
  the teacher's note, the flagging teacher's name). Otherwise show "not recorded; ask your teacher".
- One incident counts once. A flag on a check recorded before the checker's most recent counted strike
  that school year was flagged attaches to that strike's incident, even if its suspension is over
  (recorded, no new number, no extra time). Retracting an incident's first strike hands the count to the
  next strike attached to it.
- `flag_peer_check_abuse` refuses to run unless the transaction is READ COMMITTED (the default): its
  advisory lock on the checker only serializes flags at that level.
- A flag fails closed when the classmate has left the course or withdrawn mastery consent (the teacher
  can't see the check either). Dates are the school's (`school_today()`, America/Los_Angeles).
- `peer_check_suspended_until(person)` is the last day of the suspension (inclusive), for yourself or
  a student you teach (with mastery consent). Strikes are readable by the checker and the checker's
  teachers, both only while the checker allows mastery, and the owner. The classmate and agents see no
  voided rows (a void would reveal the strike); the classmate's teacher sees the void. Agents read nothing.

Per transaction the caller sets who it acts for:

```sql
begin;
set local salty.person_id = '<person uuid>';   -- read by current_person_id(); unset = sees nothing
...
commit;
```

Every per-student read passes `consent_allows(subject, purpose)` in the policy itself (purposes
`mastery`, `moments`, `locker_sync`; agents also need `ai_processing`). A real person is invisible to
every tools role while the pilot is closed. Students never get `practice_item.answer_key`;
`practice_answer(item)` returns it after their attempt. `start_agent_run` / `finish_agent_run` are
the only way a tools role writes `agent_run`. Only `salty_owner` may change `pilot_setting` or
`platform_flag` or add sample people (grants plus triggers). Superusers and the table owner bypass
RLS, so tools must never connect as either. New migrations should run `set local role salty_owner`
after any statement that needs a superuser, so new objects belong to `salty_owner`.

## The school calendar (0007)

One calendar for every block (decided 2026-12-20). OmaMastery builds `schedule.toml` from Blackbaud,
Canvas and Google Calendar; `make import-calendar` loads it (default `~/Classes/schedule.toml`,
override with `CALENDAR=...`). A re-import replaces that year's bells, days off and Friday letters
in one transaction, so running it twice changes nothing. pacifica-tools and agents read Salty's copy:

```sql
select * from school_day('2027-01-08');   -- day, school_year_id, meets, letter (A/B), off_label
select week_of, school_days, monday_meets from teaching_week;   -- Monday-dated weeks with school
```

Every tools role reads the calendar; only `salty_owner` writes it.

## Run it locally (Omarchy)

PostgreSQL 18 runs in a rootless Podman container on `127.0.0.1:5432`, managed by systemd as a
quadlet. Put this in `~/.config/containers/systemd/salty-db.container`:

```ini
[Container]
ContainerName=salty-db
Image=docker.io/library/postgres:18
PublishPort=127.0.0.1:5432:5432
Volume=salty-db-data:/var/lib/postgresql
Environment=POSTGRES_USER=your-login-name
Environment=POSTGRES_DB=salty_dev
# trust auth: safe only because the port is localhost-only and the data is fictional
Environment=POSTGRES_HOST_AUTH_METHOD=trust

[Install]
WantedBy=default.target
```

Trust auth gives any local user full access, and that user is a superuser, which bypasses
row-level security. Before any real data: replace trust auth, and connect tools only as login
roles that are members of the tools roles above.

```bash
systemctl --user daemon-reload && systemctl --user start salty-db
make migrate seed     # build salty_dev with the sample data
make test             # throwaway database; never touches salty_dev
make reset            # drop and rebuild salty_dev
```

The plain SQL migrations also apply to a hosted Postgres (for example Supabase) when hosting is decided.

## License

MIT
