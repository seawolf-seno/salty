# Night report: 05-salty-roles-rls (2026-12-18)

Branch `overnight/2026-12-18-05-salty-roles-rls`. Not pushed, not merged, not deployed. Fictional
data only. `salty_dev` was not touched; every run used `make test`'s throwaway database.

## What I did

1. **`migrations/0004_roles_rls.sql`** (0001–0003 not edited):
   - **Roles.** `salty_owner`, `salty_tools_teacher`, `salty_tools_student`, `salty_agent`, all NOLOGIN
     group roles, created only if missing (roles are cluster-wide). No login roles or passwords were
     created; that is a secrets step for a human (see below).
   - **Ownership.** Every table, view, function and enum in `public` and `restricted` now belongs to
     `salty_owner`, plus the `restricted` schema. Extension objects (pgcrypto) are left alone.
   - **PUBLIC revoked.** All table privileges, EXECUTE on every Salty function, and USAGE on schema
     `public` are revoked from PUBLIC. The three tools roles get USAGE on `public` and nothing in
     `restricted`. Default privileges for `salty_owner` revoke function EXECUTE and table access from
     PUBLIC for future objects.
   - **Session identity.** `current_person_id()` reads `salty.person_id`. Unset or empty returns null,
     and every policy then returns nothing. A malformed id raises an error.
   - **The gate sees everything.** `consent_allows`, `pilot_is_open`, `flag_enabled` and `is_staff` are
     now SECURITY DEFINER (with a fixed search_path), so RLS can never hide a newer denial from the gate.
   - **RLS on every table** in `public` and `restricted`. A table with no policy for a role returns
     nothing to that role. Policies follow the records table in next-72h.md. Each per-student read
     calls `consent_allows(subject, purpose)` inside the policy:
     | Records | Purpose checked |
     |---|---|
     | `mastery_check`, `current_mastery`, `practice_attempt`, `ai_level` | `mastery` |
     | `moment`, `observation`, `gift_observation`, `service_commitment` | `moments` |
     | `locker_ref`, `reflection` | `locker_sync` |
     | anything read by `salty_agent` about a student | the above **and** `ai_processing` |
     | `person`, `section_roster`, `consent_grant`, households | the pilot half of the gate (`in_record`): a real person is invisible while the pilot is closed |
   - **Student:** only rows where they are the subject. Moments only with `visible_to_student`.
     Observations only with `visibility = 'student'`. Gifts only once affirmed. Names only
     (column privilege) for self, classmates and their section teachers. No `answer_key` column
     (column privilege). `practice_answer(item)` returns the key only after their own attempt.
     Updating attempts is limited to `attempted_at` and `correct`.
   - **Teacher:** students on active rosters of sections where `section.teacher_person_id` is the
     caller (and the caller is staff). Course records (mastery, practice, AI level) only in the course
     where they teach that student. Writes only as themselves: `checked_by`, `author_person_id`,
     `observer_person_id` and `set_by` must equal the caller. Approval items and agent runs are the
     caller's own only.
   - **Agent:** same scope as the teacher it acts for, plus `ai_processing`. No grant on
     `mastery_check` insert. Cannot author moments, decide approvals or read consent rows or contact
     details. Can queue `approval_item` rows (pending only, owned by its teacher), propose gifts
     (`proposed_by = 'body_agent'`, unaffirmed) and schedule practice.
   - **Owner only:** no tools role is granted writes on `pilot_setting` or `platform_flag`, or insert on
     `person`. Triggers (`require_salty_owner`, `require_owner_for_sample`) also refuse non-owners even
     if a stray grant and policy are added later. The tests prove this.
   - **Added for pacifica-tools** (from reading its code, without editing it):
     `start_agent_run(...)` and `finish_agent_run(...)` (SECURITY DEFINER; write only the caller's own
     run, stamped with `current_person_id()`), and `is_active_student(uuid)` (the student twin of
     `is_staff`, for its startup check).
   - Views `current_mastery` and `current_section_mode` are now `security_invoker`, so RLS applies
     through them. Without this they would have bypassed RLS.
2. **`tests/rls.sql`**: 93 checks. Each check switches to a role with `set local role` and
   `salty.person_id`, the same way pacifica-tools will.
3. README (new "Roles and row-level security" section; trust-auth warning) and CLAUDE.md (header and status log).

Commits: `cb6c0bb`, `7c1c12c`, `631845f`, `200dd8e`, plus this report.

## How I checked it

`make test` (fresh throwaway database: migrate 0001–0004, load both fixtures, run every test). Last run:

```
PASS tests/approval_owner.sql          3 checks
PASS tests/consent_gate.sql           28 checks
PASS tests/rls.sql                    93 checks
PASS tests/v02_mastery_studentos.sql  22 checks
PASS tests/import_objectives.sh        4 checks
```

All 50 earlier checks (28 + 22) pass unchanged. The checks the task asked for are in `tests/rls.sql`:
- Student A cannot read student B: mastery, current_mastery, practice, Locker pointers, reflections,
  AI level, consent and moments. Mateo sees 3 people (himself, Ben, Casey), never Iris.
- A teacher cannot read a student outside their sections. Dana has no sections and sees nothing.
  Given one ACS section with Iris, Dana sees Iris's ACS check but not her AP CSP check, and never
  sees Mateo or Ben.
- The agent cannot write `mastery_check`. It reads only Mateo (Iris denied ai_processing; Ben's
  grant was revoked).
- No role but the owner can open the pilot or turn on `student_ai_enabled`. This holds for all three
  tools roles, and still holds after a stray grant and an open policy are added. `salty_owner` can
  flip the flag back and forth.
- With the pilot closed, a non-sample person returns nothing for teacher or student (contract test 4).
  This holds even with consent and a roster row.

A real gap the tests caught: at first, a non-sample student could still see classmates' and
teachers' names while the pilot was closed. Fixed: student-side helpers now require the caller
to be in the record too.

## Ambiguities: where I picked the stricter reading

1. Course-scoped records (mastery, practice, AI level) are visible only to the teacher who teaches
   that student **in that course**, not to every teacher of the student.
2. Agents need `ai_processing` consent on top of the table's purpose, because an agent sends what it
   reads to a model.
3. Rows with no purpose of their own (person, roster, consent rows, households) get only the pilot
   half of the gate, not a purpose. Otherwise rosters would vanish for students without a
   particular consent.
4. `service_commitment` uses the `moments` purpose (the Body); there is no service-specific purpose.
5. Student-visible observations: only `visibility = 'student'` (`family` is not treated as visible to the student).
6. Students see only practice items with `reviewed_by` set (agent-made items need a human review first).
7. No update or delete of `mastery_check` for any tools role; a check is an event.
8. Students insert and update their Locker pointers but cannot delete them. They update projects
   they belong to but cannot create projects or change members.
9. Agents read objectives but don't write them. They read no consent rows (they call `consent_allows`).
10. Students can see their section teachers' names. The contract says "classmates' names only";
    I read that as protecting students and allowed teacher names because `get_my_today` needs them.
11. A student's own rows also need consent (e.g. no `mastery` consent means the student sees no
    levels of their own; the gateway then reads AI level 0). This is the "applies for both" reading.
12. Tables not in the contract's records table get no grant at all: grades, enrollment, tiers,
    v0.1 formation, admissions, aid, alumni, governance, `restricted.*` and `audit_event`. Tools can
    *append* to `access_log` as themselves but cannot read it.

One place I chose **less** strict, to match pacifica-tools' privacy-reviewed design: agents can read
parents' **first names** and household language (for `draft_family_update`) for students who allow
ai_processing. They still get no email or phone.

## What pacifica-tools must change to adopt the roles (follow-up task; I did not edit that repo)

Today it connects as the superuser (`DATABASE_URL=postgres://localhost/salty_dev`), which bypasses all of this.

1. **One login role per caller type**, each a member of exactly one group role:
   `pacifica_teacher` → `salty_tools_teacher`, `pacifica_student` → `salty_tools_student`,
   `pacifica_agent` → `salty_agent`. A human creates them with passwords from `pass`, for example
   `create role pacifica_teacher login password '…' in role salty_tools_teacher;`. They must not be
   superuser, must not own tables, must not have BYPASSRLS. Pick the URL by `caller.role` in
   `src/db.ts` (`makePool`), e.g. `SALTY_URL_TEACHER` / `SALTY_URL_STUDENT` / `SALTY_URL_AGENT`.
2. **Set the person id in every transaction**, right after `begin` in `src/tool.ts` `callTool`:
   `select set_config('salty.person_id', $1, true)` with `caller.personId`. Use `set_config(..., true)`
   because `set local` cannot take a bind parameter. Never set it at session level on a pooled
   connection.
3. **agent_run logging** (`src/tool.ts` lines ~74–81 and ~102) currently runs on the pool outside a
   transaction. Students have no `agent_run` grant, and agents and teachers would fail the
   `acting_for_person_id = current_person_id()` check. Replace these with short transactions
   (`begin; select set_config('salty.person_id', $1, true); select start_agent_run(agent, caller_role, model, tool, purpose); commit;`),
   then `finish_agent_run(run_id, ok, summary)` the same way. Refine the purpose with
   `finish_agent_run(run_id, null, null, purpose)`.
4. **`log_practice_attempt`** (`src/tools/student.ts` ~190) selects `i.answer_key` as the student.
   That column is now refused. Instead: record the attempt (`attempted_at = now()`) first, then
   `select practice_answer($1)`, compare, and `update practice_attempt set correct = …`. All of this
   stays in the same transaction.
5. **`verifyCaller`** (`src/gate.ts` ~76) reads `person`, `role_assignment` and `section_roster`
   with no person id set. Use `select is_active_student($1)` for students (`is_staff` already works).
6. **Test setup** (`test/globalSetup.ts`, `test/helpers.ts`): create the three login roles in the
   test cluster (no password needed under local trust), and run tools as them, not as the admin
   connection. Keep using the admin connection only for fixtures and setup.
7. **Expect fewer rows, not errors**, where RLS filters (e.g. a student outside the teacher's sections
   now simply isn't there). The tool-level checks (`teaches`, `allowedFor`) can stay as a second layer
   and for clear refusal messages. RLS is the floor; tools may be stricter (e.g. its
   `requireAiConsent` for cloud models on the teacher role).
8. Students see only reviewed practice items. Agent-made items need `reviewed_by` before
   `get_my_today` shows them.

## Not done

- `salty_dev` not migrated (night rule: throwaway databases only). Run `make migrate` after review.
  The migration only adds things, and it ran cleanly on a fresh database with fixtures loaded
  after it. It has not been run against a database that already holds rows.
- No login roles or passwords created (secrets).
- `access_rule` (v0.1 table) is not used; the policies are code. It could be dropped or turned into
  documentation later.
- pacifica-tools not changed (as instructed).
- Workspace `docs/log.md` and `docs/repos.md` not updated: they live outside this worktree.
- The README now says new migrations should `set local role salty_owner` so new objects belong to
  the owner. 0004 itself runs as the superuser and then transfers ownership.

## Questions for Seno

1. **Teacher role + Claude Code = cloud model.** RLS does not require `ai_processing` for
   `salty_tools_teacher`, because deterministic teacher clients (an OmaMastery teacher view) should
   not need it. pacifica-tools still requires it when the model is cloud. Should Claude Code sessions
   connect as `salty_agent` instead, or as a fourth role (`salty_tools_teacher_ai`), so the database
   enforces that too? I'd lean towards a fourth role.
2. Is `moments` the right consent purpose for service commitments, or should there be a `service` purpose?
3. Should students see their own records when the matching consent is missing (ambiguity 11), or is
   their own data always theirs to see?
4. Should students see observations marked `family` as well as `student`?
5. Agents reading parents' first names for family-update drafts: OK, or should drafts say
   "Dear family" and agents read no parent rows at all?
