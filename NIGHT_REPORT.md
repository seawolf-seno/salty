# Night report: 12-salty-peer-checkers (day run, 2026-12-20)

Branch `overnight/2026-12-20-12-salty-peer-checkers`, from salty `main` (bc8dc6c). Not pushed, not
merged. Fictional data only; every test ran in a throwaway database. salty_dev was not touched.
No AI on this path. (This replaces task 05's report on this branch; that one is in git history at 3fffd7b.)

## What I did

One migration, `migrations/0008_peer_checkers.sql`:

1. `mastery_check.checked_by_role` text, `'teacher' | 'peer'`, default `'teacher'`. The 10 existing
   fixture rows are teacher checks.
2. The rule, enforced by a trigger (`require_valid_checker`, replacing 0002's `require_staff_checker`).
   A peer check is allowed only when all hold:
   - the checker is not the student;
   - both are on an active roster (not dropped, section not archived) of a section of the
     objective's course (same course, any section);
   - the checker's current level on that objective (newest check) is Extending;
   - both allow `mastery` (`consent_allows`, which also needs both in the record: not archived,
     pilot open or a sample);
   - the level is at most Proficient.
   Teacher checks still need a staff checker. The trigger applies to every caller, the owner too.
   The rule lives in one owner-only function, `peer_check_refusal(checker, student, objective, level)`,
   which returns the reason or null.
3. RLS: `salty_tools_student` gets insert on mastery_check, column by column (not `checked_at`,
   so a peer check can't be dated ahead of or behind a teacher's), and the policy
   `mastery_peer_insert` requires `checked_by = current_person_id()`, `checked_by_role = 'peer'`,
   not themselves, level <= proficient, and `peer_may_check(student, objective, level)` (the same
   rule with the caller as checker). `mastery_teacher_insert` now also requires
   `checked_by_role = 'teacher'`. Reads are unchanged: teachers see every check for students they
   teach in that course (peer checks included); the checked student sees their own.
4. Agents still have no insert grant on mastery_check (tested again here, and rls.sql still has its test).
5. `current_mastery` gains `checked_by_role` as its last column (`security_invoker` kept).

Why the cap at Proficient (also in the migration comment): a peer holding Extending can fairly
confirm the fundamental (done in front of them, unaided, AI off). Judging that someone has gone
*beyond* the objective is the teacher's call. The cap also stops a chain where each new Extending
student certifies the next, so every Extending in the record, and so every peer checker, traces
back to a teacher.

Also: README rows for 0005 (was missing) and 0008, tests/peer_checkers.sql listed, a status log line in CLAUDE.md.

## Tests

`tests/peer_checkers.sql`, 28 checks. Allowed: Iris (Extending on CSP-01) certifies Ben at Proficient in
AP CSP; it's stored as `peer`; Ben sees it in `current_mastery`; Casey sees it; Iris can't read Ben's
checks. Refused, each matched on its error message: checker only Proficient (Mateo, TF-01); student in
another course (Mateo not in AP CSP); checking themselves; issuing Extending; checked student's
mastery denied; checker's mastery denied; checker dropped the course; a student naming a classmate as
checker; a student recording a teacher check (as themselves or in Casey's name); a dated peer check;
student update; agent insert (as Casey, as Iris, and a teacher check); teacher recording a peer check;
the owner inserting an invalid peer check (trigger). Also: `peer_check_refusal()` is not executable by
tools roles; a teacher still confirms Extending; a student who reaches Extending can then check a classmate.

Commands, run from the worktree:

```
make test     # exit 0
PASS tests/approval_owner.sql          3 checks
PASS tests/consent_gate.sql           28
PASS tests/five_levels.sql             4
PASS tests/peer_checkers.sql          28   (new)
PASS tests/rls.sql                   104
PASS tests/v02_mastery_studentos.sql  22
PASS tests/import_objectives.sh        6
```

Two test-writing bugs I hit and fixed (not schema bugs). First, an `insert ... select from objective`
run as a student who had dropped the course inserted zero rows, because RLS hid the objective, so the
check "passed". The helper now looks up the id first and inserts one VALUES row. Second, two checks in
one transaction share `now()`, so "newest" fell to uuid order. The test now dates the teacher's check
a day later.

## Not done

- No pacifica-tools tool for peer checks (other repo). It must send `checked_by_role = 'peer'` and
  must not use `insert ... returning`: the checker has no select policy on the row they wrote.
- Migrations 0006 and 0007 are on sibling branches. 0008 touches only mastery_check, the
  current_mastery view, the teacher insert policy and new functions. If 0006/0007 also change
  `current_mastery` or `mastery_teacher_insert`, re-run `make test` after merging all three.
  This NIGHT_REPORT.md will conflict with theirs on merge; keep whichever you like.

## Questions for Seno

1. **The cap.** Peers issue at most Proficient, and a teacher confirms Extending. Keep it, or let
   peers issue Extending with a teacher co-sign?
2. **Can a peer lower a level?** As written, a peer check becomes the student's current level, so a
   peer could record Developing for a student a teacher had at Extending. Allow it, refuse a peer
   level below the student's current one, or keep peer checks out of `current_mastery`?
3. **AI-off.** Should peer checks have to be `ai_condition = 'ai_off'` (in person, like Fundamentals)?
   Not enforced yet.
4. **A small consent leak.** A student who holds Extending can learn from a refusal that a classmate in
   the course lacks mastery consent. The message doesn't say whose consent is missing, but the
   checker knows their own. Acceptable, or should every refusal read the same?
5. **Should the checker see the checks they issued** (for example, "checks I gave" in StudentOS)? Not
   allowed now.
6. **Same section or same course?** I used same course (any section). Say if it should be the same section.
7. Pre-existing, not changed: teachers can still set `checked_at` on their own checks (a check could be
   dated ahead of later ones). Restrict to now() as for students?
