# salty

Fizzy: PacOS board, card #76.

Shared context: `~/pacifica/CLAUDE.md` (read it first). This repo's one job: be the school record
(PostgreSQL schema, migrations, fictional fixtures) with the consent gate and its guards in the
database. Roles and row-level security (0004, on branch `overnight/2026-12-18-05-salty-roles-rls`
until merged) enforce the gate for the three tools roles; superusers and the owner bypass RLS, so
pacifica-tools must connect as a tools login role and `set local salty.person_id` per transaction.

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
- 2026-12-18 (night, branch overnight/2026-12-18-05-salty-roles-rls, not merged): migration 0004 adds
  roles (salty_owner, salty_tools_teacher, salty_tools_student, salty_agent; all NOLOGIN),
  current_person_id(), RLS on every table with consent_allows in the policies, owner-only guards on
  pilot_setting, platform_flag and sample people, practice_answer(), start/finish_agent_run,
  is_active_student(). tests/rls.sql: 93 checks; all 50 earlier checks still pass. Fictional data, throwaway DB only;
  salty_dev not migrated. Next: pacifica-tools connects as tools login roles (NIGHT_REPORT.md).
- 2026-12-20: Morning review fixes before merge (privacy review blockers): projects and project
  membership scoped to the teacher's own students and sections (agents also need ai_processing);
  callers ask consent only through consent_ok() (self or a taught student), consent_allows() is
  owner-only; practice_answer only for reviewed items in the student's course; is_active_student
  for the student role only. Ten smaller review items are open (docs/decisions.md in the workspace).
- 2026-12-20 (day queue, branch overnight/2026-12-20-09-salty-rls-followups, not merged): migration
  0006 closes the eight RLS follow-ups from the privacy review (decided approvals frozen, run log
  only through its functions, four student-editable project columns, gift affirmation, agent
  measures insert-only with school-wide ones only from an evidence run, agent approvals about a
  person need ai_processing, household/person parents match, no PUBLIC-executable function).
  tests/rls_followups.sql: 49 checks; all suites pass on a fresh throwaway DB; salty_dev not migrated.
- 2026-12-20 (day task 10, branch overnight/2026-12-20-10-salty-school-calendar, not merged): migration
  0007 school calendar (A/B weekdays on school_year, school_block, school_day_off, school_friday,
  school_day(d), teaching_week; read by every tools role, written only by salty_owner) and
  `scripts/import_calendar.py` + `make import-calendar` for OmaMastery's schedule.toml. Fictional
  fixture `tests/data/schedule.toml`; tests/calendar.sql + tests/import_calendar.sh pass on a throwaway DB.
  salty_dev not touched; the real calendar is not imported. Next: pacifica-tools get_class_today / get_my_today.
- 2026-12-20 (day task 12, branch overnight/2026-12-20-12-salty-peer-checkers, not merged): migration 0008
  peer checkers. `mastery_check.checked_by_role` (teacher | peer). Students record a peer check only through
  `record_peer_check()` (no INSERT): allowed when the checker currently holds Extending on the objective, both
  are in its course, checker != student, both allow mastery; level fixed at Proficient, AI off, evidence
  <= 2000 chars. A refusal returns null with no reason and is logged in `peer_check_attempt` (teachers of the
  student only). A peer check never lowers `current_mastery`. Two privacy reviews addressed; main (0006, 0007)
  merged in. tests/peer_checkers.sql: 48 checks; all suites pass. Fictional data, throwaway DB only.
- 2026-12-21: 0004 through 0008 are merged to main, pushed, and applied to `salty_dev` (the real school
  calendar is imported there; it is local only). The branch notes above are from before the merges.
- 2026-12-21 (night task 19, branch overnight/2026-12-21-19-salty-peer-suspension, not merged): migration 0009
  peer-check suspension (Seno's decision 2026-12-21). A teacher of the checked student calls
  `flag_peer_check_abuse(check, note)`: the peer check is voided (current_mastery ignores it) and the checker
  gets a strike. Strikes count per school year (reset each year): 7 days, 30 days, then through the year's last
  day. A suspended checker's `record_peer_check` returns null and is logged; `peer_check_suspended_until()` and
  `my_peer_check_strikes()` let StudentOS say when it returns, why, and which teacher flagged. Retraction is
  audited, never deleted, and does not restore the check. Agents can't flag or read strikes.
  tests/peer_suspension.sql: 65 checks; all suites pass. Fictional data, throwaway DB only; salty_dev not touched.
  Same day, privacy review (blocked) fixed in 0009 itself (never applied): classmate and agents see no voided
  rows; strike reads need the checker's mastery consent; school_today() (America/Los_Angeles); a flag during a
  suspension for an earlier check attaches to that strike; a void needs staff + a strike; flag/retract must never
  be model-callable MCP tools (pacifica-tools). 81 checks; all suites pass. Re-review clear on privacy; four
  pre-merge fixes (R1-R4: retracting an incident's first strike hands the count on, late-found checks attach
  even after the suspension, flags only at read committed, attached_to same checker/year). 94 checks.
- 2026-12-21: 0010: only the teacher who flagged a peer check may withdraw the strike (Seno). All suites pass.
