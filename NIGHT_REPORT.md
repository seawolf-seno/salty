# Night report: 09-salty-rls-followups (day queue, 2026-12-20)

Branch `overnight/2026-12-20-09-salty-rls-followups`, from salty `main` (bc8dc6c). Not pushed, not merged.
Fictional data only. `salty_dev` was not touched (no migrate, seed, reset or import).

## What I did

One migration, `migrations/0006_rls_followups.sql`, and one test file, `tests/rls_followups.sql`
(49 checks, one `-- @item N` section per review item). 0001–0005 are unchanged.

| # | Item | What 0006 does | Tests (notice prefix) |
|---|---|---|---|
| 1 | approval_item | `approval_teacher` (FOR ALL) split into read / insert / update. Teacher insert requires `status = 'pending'`. New trigger `approval_item_decided_frozen` (`freeze_decided_approval()`): a row whose old status is not pending can be updated or deleted only by `salty_owner`. | `f1`: pre-approved insert refused; pending insert ok; owner still decides; decided item can't be edited or reopened; salty_owner can correct it |
| 2 | agent_run | Revoked INSERT/UPDATE/DELETE from teacher tools and agents; `run_staff` replaced by a SELECT-only policy. `start_agent_run`/`finish_agent_run` (security definer, owner) still write. | `f2`: direct insert refused (teacher, agent); direct update refused (agent, teacher); own runs still readable; finish still works |
| 3 | project | Revoked table-wide UPDATE from students; granted `update (name, repo_url, beneficiary, status)`. The member-only policy from 0004 still applies. | `f3`: the four columns update; `is_salty_feature`, `archived_at`, `kind`/`required_objective_ids`, `section_id` refused |
| 4 | gift_observation | Check `gift_affirmed_together`: `affirmed_at` and `affirmed_by` both null or both set. `gift_student` now also requires `affirmed_by is not null`. | `f4`: each half alone refused; with the check lifted inside the test, the policy alone hides an affirmed_at-only gift; the affirmed fixture gift still shows |
| 5 | measure | Agents lose UPDATE/DELETE. New column `measure.recorded_by_run` (FK agent_run). `measure_staff` split: read as before; teacher insert/update need a section they teach; agent insert needs a taught section, or `section_id is null` with `is_open_run(recorded_by_run, 'evidence')`. | `f5`: agent update refused; agent section insert ok; school-wide refused for teacher tools, for an agent with no run, with a mastery run, with another person's evidence run, with a finished evidence run; allowed with an open evidence run and for salty_owner; teacher still corrects own-section measure |
| 6 | approval_item about a person (agents) | `approval_agent` split into read / insert. Insert needs `about_person_id is null or (teaches_student(about_person_id) and consent_ok(about_person_id, 'ai_processing'))`, plus pending as before. | `f6`: refused for Iris (denied), Ben (revoked), Amara (not taught); allowed for Mateo and for no one |
| 7 | household / person | `household_member_teacher` and `household_member_agent`: parent/guardian rows now also need `can_view_student_records`, the same rule `parent_of_taught_student()` uses for `person`. | `f7`: with Lucia's record access turned off in the test, she is gone from both person and household_member (teacher and agent); parent counts match between the two tables for teacher and agent |
| 8 | catalog | Re-ran 0004's sweep: every function in `public`/`restricted` owned by `salty_owner`, EXECUTE revoked from PUBLIC. It found one: `objective_levels_ok(jsonb)` (0005, owned by the migration user, PUBLIC execute). Granted it to `salty_tools_teacher`, because a CHECK constraint runs its function as the writing role. | `f8`: RLS on every table in public (lists any missing); salty_owner owns every table/view (lists others); no PUBLIC-executable function in public/restricted (lists them); salty_owner owns every function; teacher tools can still insert an objective with `levels` |

### How the evidence agent path is told apart (item 5)

The database can see only the role and the run log. A school-wide measure from a tools role needs
the `salty_agent` role (teacher and student policies require a section) and `recorded_by_run` set
to an **unfinished** `agent_run` of the same caller (`acting_for_person_id = salty.person_id`) with
`agent = 'evidence'` and `caller_role = 'agent:evidence'`, which only `start_agent_run` can create.
Limit: the agent name is declared by pacifica-tools, not proven; any salty_agent session could
start a run called evidence. A dedicated database role for the Evidence agent would make it
unforgeable (question 2).

## Proof that each test fails before 0006

Scratch scripts in `.night/` (untracked): `before_db.sh` builds a throwaway database with
migrations up to a cutoff plus fixtures; `prove_items.sh` runs the test header + one item section
+ rollback. Results:

```
== before (0001-0005)
item 1: FAIL -> FAILED: f1 teacher tools cannot insert an approval item that is already approved (statement succeeded)
item 2: FAIL -> FAILED: f2 teacher tools cannot insert a run directly (statement succeeded)
item 3: FAIL -> FAILED: f3 a student cannot mark their project a Salty feature (statement succeeded)
item 4: FAIL -> FAILED: f4 affirmed_by without affirmed_at is refused (statement succeeded)
item 5: FAIL -> FAILED: f5 an agent cannot update a measure (statement succeeded)
item 6: FAIL -> FAILED: f6 an agent cannot draft about a taught student who denied ai_processing (Iris) (statement succeeded)
item 7: FAIL -> FAILED: f7 teacher does not see that parent in household_member either
item 8: FAIL -> FAILED: f8 no function in public or restricted is executable by PUBLIC: objective_levels_ok(jsonb)
== after (0001-0006)
item 1..8: PASS
```

The item 4 student-policy check alone also fails before and passes after. Both throwaway databases
were dropped.

## Commands run

- `make test` before any change: all 6 suites PASS.
- `.night/before_db.sh` (0005 and 0006 cutoffs) + `.night/prove_items.sh`: results above.
- `make test` after: PASS approval_owner, consent_gate, five_levels, rls_followups (49 checks),
  rls, v02_mastery_studentos, import_objectives.sh. 216 `ok:` lines in total.

## Not done, and why

- **No separate AI role for approvals** (`salty_tools_teacher_ai`): the task said not to build it.
  A model session working through teacher tools can still *decide* the teacher's own pending
  items, because the database can't tell a model session from the teacher (question 1).
- **Teacher approval items about a person** are not limited to their own students; item 6 asked
  for agents only (question 3).
- **No event trigger** to enable RLS and set the owner on new tables automatically. The f8 checks
  will fail `make test` if 0007/0008 (or later) add a table without RLS, owned by someone other
  than salty_owner, or a function executable by PUBLIC; that is the guard. Note for 0007/0008:
  migrations run as the migration user, so a new function there will be PUBLIC-executable and
  owned by that user unless the migration revokes and re-owns it.
- **pacifica-tools** is not changed (other repo). It does not write agent_run directly or update
  measures as an agent, as far as I read `src/tools/teacher.ts` (log_measure inserts a section
  measure), so nothing there should break. A school-wide evidence tool would need to pass
  `recorded_by_run`.

## Questions for Seno

1. Should approvals be decided only from a session the model can't drive (a separate
   `salty_tools_teacher_ai` role for model sessions, without UPDATE on approval_item), or is the
   teacher-tools approval flow trusted as is?
2. Evidence agent: is "salty_agent + an open evidence run" enough, or do you want a dedicated
   `salty_evidence_agent` database role (its own login) for school-wide measures?
3. Should a teacher's own approval items about a person also require that they teach that
   person (agents now must)?
4. Should students also lose the ability to change `status` freely (any text today), e.g. limit it
   to a fixed list such as proposed / building / shipped?
