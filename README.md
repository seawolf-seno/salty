# Salty

Pacifica Christian High School's school record: one PostgreSQL database, one person record for
life. The consent gate function and its guards live in the database; `pacifica-tools` must
call the gate on every per-student read (row-level security that forces it is not built yet). Part of PacOS (school-owned OS, data and AI
platform on Omarchy). AI and apps reach Salty only through `pacifica-tools`, never directly.

Design: "Salty: Database Schema v0.1" (2026-09-22). This repo is that design written as SQL.

**All data in this repo is fictional.** The six sample students, their families and staff are
invented (`is_sample = true`). Real records never go in git.

## What's here

| Path | What |
|---|---|
| `migrations/0001_v0_1_schema.sql` | v0.1: eight areas (people, admissions, academics, formation, Forge, consent, alumni, connections) |
| `migrations/0002_v0_2_mastery_body_agents.sql` | v0.2: objectives, in-person mastery checks, practice, the Body (moments, gifts, service, reflection), Frontier projects, agent runs and approvals, evidence; StudentOS additions (`locker_ref`, `section_mode`, `ai_level`, `student_ai_enabled` flag, off) |
| `fixtures/01_people_classes.sql` | Six fictional students, their families, two staff, five spring 2027 courses, mixed consent |
| `fixtures/02_mastery_body.sql` | 30 placeholder objectives, mastery checks, practice, 10 moments, service, modes, AI level 0 for everyone |
| `tests/consent_gate.sql` | Consent gate and guard tests (28 checks) |
| `tests/v02_mastery_studentos.sql` | Mastery, AI ladder, Locker pointer, mode and approval rules (22 checks) |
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

v0.2 guards: only staff issue mastery levels (five: not yet, beginning, developing, proficient, extending; 0005); `ai_level` stays 0 while `student_ai_enabled` is off
(flag changes are audited); Locker pointers never carry `private` notes; approved items record who
approved them; Frontier projects name a beneficiary.

Not built yet: database roles and row-level security from `access_rule` (so today any direct
connection can read tables without calling the gate), a rule limiting who may insert sample rows,
importers, and the consent reset at graduation.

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

Trust auth gives any local user full access. Replace it with real roles and passwords before
any real data.

```bash
systemctl --user daemon-reload && systemctl --user start salty-db
make migrate seed     # build salty_dev with the sample data
make test             # throwaway database; never touches salty_dev
make reset            # drop and rebuild salty_dev
```

The plain SQL migrations also apply to a hosted Postgres (for example Supabase) when hosting is decided.

## License

MIT
