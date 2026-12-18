# Salty

Pacifica Christian High School's school record: one PostgreSQL database, one person record for
life, with the consent gate enforced in the database. Part of PacOS (school-owned OS, data and AI
platform on Omarchy). AI and apps reach Salty only through `pacifica-tools`, never directly.

Design: "Salty: Database Schema v0.1" (2026-09-22). This repo is that design written as SQL.

**All data in this repo is fictional.** The six sample students, their families and staff are
invented (`is_sample = true`). Real records never go in git.

## What's here

| Path | What |
|---|---|
| `migrations/0001_v0_1_schema.sql` | v0.1: eight areas (people, admissions, academics, formation, Forge, consent, alumni, connections) |
| `fixtures/sample.sql` | Six fictional students, their families, two staff, five spring 2027 courses, mixed consent |
| `tests/consent_gate.sql` | Consent gate and guard tests (18 checks) |
| `scripts/migrate.sh` | Applies numbered migrations once each, tracked in `schema_migrations` |

## The consent gate

`consent_allows(person_id, purpose)` is true only when the person exists and is not archived,
leadership has opened the pilot (or the person is a fictional sample), and their newest grant
for that purpose is `granted`, not revoked and not expired. Other guards in the database:

- Real (non-sample) people cannot be added while the pilot is closed (`pilot_setting`).
- `person` rows are never deleted; archive them.
- `access_log` and `audit_event` are append-only.
- AI-generated rows must point to an `approved` prompt version.
- A Forge tier cannot be granted without evidence.

Not built yet: row-level security from `access_rule`, importers, the consent reset at graduation.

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

```bash
systemctl --user daemon-reload && systemctl --user start salty-db
make migrate seed     # build salty_dev with the sample data
make test             # throwaway database; never touches salty_dev
make reset            # drop and rebuild salty_dev
```

The plain SQL migrations also apply to a hosted Postgres (for example Supabase) when hosting is decided.

## License

MIT
