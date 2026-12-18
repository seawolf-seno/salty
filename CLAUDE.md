# salty

Fizzy: PacOS board, card #76.

Shared context: `~/pacifica/CLAUDE.md` (read it first). This repo's one job: be the school record
(PostgreSQL schema, migrations, fictional fixtures) with the consent gate and its guards in the
database. Roles and row-level security are not built yet, so pacifica-tools must call the gate.

## Rules

- Public repo: fictional data only. No real names, no school email, no connection strings or secrets.
- The consent gate lives in the database (`consent_allows`, `pilot_setting`, triggers). Never
  bypass it in tests or fixtures; tests open and close the pilot inside a rolled-back transaction.
- New schema goes in a new numbered migration (`migrations/NNNN_name.sql`); never edit an applied one.
- `make test` must pass on a fresh database before any merge.
- AI and apps reach Salty only through `pacifica-tools`.

## Status log

- 2026-12-18: Repo created. v0.1 schema written from the design doc as `0001`; six fictional
  sample students (the Formation Pathways roster), parents, two staff, five spring 2027 courses;
  consent gate + guards with 28 passing checks (hardened after a privacy-guardian review: is_sample
  fixed at insert, grantor rules, no future grants, deny wins ties, no TRUNCATE, pilot audited). Runs locally in Podman only (`salty_dev`).
  Next: v0.2 migration (mastery, Body, agents, evidence) is night task 01.
- 2026-12-18 (later): v0.2 done in the day session instead of overnight: migration 0002 (mastery,
  practice, the Body, Frontier on v0.1's project, agent_run/approval_item, evidence) plus StudentOS's
  locker_ref, section_mode, ai_level and the student_ai_enabled flag (off). 50 checks pass. Fictional
  data, local Podman only. Next: roles + RLS; real course maps from OmaMastery replace the placeholders.
- 2026-12-18 (later): `scripts/import_objectives.py` + `make import-drafts`: OmaMastery plan.toml →
  objective (upsert). All 69 draft objectives import cleanly into a throwaway DB; salty_dev keeps the
  placeholders until Seno approves the drafts.
