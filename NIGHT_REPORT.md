# Night report: 12-salty-peer-checkers (day run, 2026-12-20)

Branch `overnight/2026-12-20-12-salty-peer-checkers`, from salty `main` (bc8dc6c). Not pushed, not
merged. Fictional data only; every test ran in a throwaway database. salty_dev was not touched.
No AI on this path. (This replaces task 05's report on this branch; that one is in git history at 3fffd7b.)

Updated the same day after a privacy review found two blockers (B1, B2). Both are fixed below.
0008 was never applied outside throwaway databases, so I edited it in place.

## The rule (migration 0008)

A student may certify a classmate (a "peer check") only when all of these hold:
- the checker is not the student;
- both are on an active roster (not dropped, section not archived) of the objective's course (any section);
- the checker's current level on the objective (`current_mastery`) is Extending;
- both allow `mastery` (`consent_allows`, so both are also in the record);
- the level is Proficient, and the check is AI-off. Peers certify; they never issue another level.

Why Proficient only (also in the migration comment): a peer holding Extending can fairly confirm the
fundamental. Judging that someone went *beyond* it is the teacher's call. The cap also stops a chain of
students certifying each other up to Extending, so every Extending, and every peer checker, traces back
to a teacher.

## How it is enforced

- `mastery_check.checked_by_role` (`teacher` | `peer`, default `teacher`). The constraint
  `mastery_check_peer_shape` says a peer row is `proficient` and `ai_off` (S1).
- **Students have no INSERT on mastery_check.** The only door is `record_peer_check(student, objective,
  evidence default null)`. It is security definer and granted only to `salty_tools_student`. It fixes
  checked_by = `current_person_id()`, role peer, level proficient, ai_off and `checked_at = now()`, and
  returns the new id. On any failure it raises exactly `peer check refused`.
- **Trigger `require_valid_checker`** (security invoker, replaces 0002's staff-only trigger):
  - Peer rows: any caller that is not `salty_owner` gets `peer check refused` before any rule is
    evaluated. `record_peer_check` runs as the owner.
  - Owner peer rows: checked against `peer_check_refusal()`, which gives detailed reasons to the owner only.
  - Teacher rows: a non-owner naming someone other than themselves gets `mastery check refused`.
    Otherwise the checker must be staff, as before.
- **No oracle (B1):** `peer_may_check()` is removed. `peer_check_refusal()` and `on_course_roster()` are
  owner-only. No tools role can run a function that answers about another person's consent, roster or
  level. The consent refusal no longer has its own message for students.
- **Never lowers (B2):** `current_mastery` counts a peer row only when it is higher than the student's
  latest teacher level at that time; ties go to the teacher. A peer check of someone already at
  Proficient or Extending is stored and accepted but changes nothing. There is no refusal, so no level
  signal. A teacher can still lower a level.
- `mastery_teacher_insert` also requires `checked_by_role = 'teacher'`. Reads are unchanged: teachers see
  peer checks of the students they teach in that course, and the checked student sees their own.
  Agents have no INSERT and can't call `record_peer_check`.
- README tells pacifica-tools to call `record_peer_check()`, never `INSERT ... RETURNING` (S4).

## Tests

`tests/peer_checkers.sql`, 39 checks:
- **No oracle:**
  - students have no INSERT;
  - `peer_may_check` is gone;
  - no tools role can execute `consent_allows`, `peer_check_refusal` or `on_course_roster`;
  - `consent_ok` is false about a classmate;
  - only students can execute `record_peer_check`;
  - a student naming another checker gets only `permission denied`;
  - a teacher naming a student as peer checker gets exactly `peer check refused`, whether that check
    would be valid or not;
  - a teacher naming another teacher gets exactly `mastery check refused`.
- **Allowed:** `record_peer_check` by Iris (Extending, CSP-01) for Ben. It is stored as peer /
  proficient / ai_off / checked by Iris, and raises Ben from Developing to Proficient. Casey sees it;
  Iris can't read Ben's checks.
- **Never lowers:**
  - a teacher's Extending survives a later peer check (seen by Ben and by Casey);
  - a peer check of someone above Proficient is accepted and changes nothing;
  - a teacher can still lower a level.
- **Generic refusals through `record_peer_check`:** checker only Proficient, another course, self, no
  person id, the student's mastery denied, the checker's mastery denied, the checker dropped the
  course. Agents and teachers can't call it, and agents still can't insert peer or teacher checks.
- **As the owner (detailed reasons):** not Extending, another course, self, Extending issued, a lower
  level issued, consent, and AI-on refused by the constraint.
- **A new Extending can certify:** a student who reaches Extending from a teacher can then certify a
  classmate.

```
make test     # exit 0, run from the worktree
PASS tests/approval_owner.sql          3 checks
PASS tests/consent_gate.sql           28
PASS tests/five_levels.sql             4
PASS tests/peer_checkers.sql          39   (new)
PASS tests/rls.sql                   104
PASS tests/v02_mastery_studentos.sql  22
PASS tests/import_objectives.sh        6
```

Bugs I hit along the way, all fixed:
- `insert ... select from objective` as a student who had dropped the course inserted zero rows (RLS hid
  the objective), so the check "passed". The test helpers now use one VALUES row.
- Checks in one transaction share `now()`. The test now dates teacher checks explicitly.
- A security-definer trigger sees `salty_owner` as current_user, so it can't tell who is calling. It is
  now security invoker.

## The signal that remains (for Seno)

`record_peer_check` succeeding or failing still tells a student who holds Extending one bit: whether
*all* the conditions hold for that classmate on that objective. That includes the classmate's mastery
consent and roster. It never says which condition failed, and it never reveals the classmate's level
(peer checks of higher students succeed and change nothing). Each attempt is a real peer check, and
pacifica-tools logs it to `agent_run` and `access_log`, so repeated probing shows up. Removing that bit
would mean accepting a peer check silently and dropping it, which would mislead the students.

## Not done

- No pacifica-tools tool for peer checks yet (other repo). It must call `record_peer_check()` and log the call.
- Migrations 0006 and 0007 are on sibling branches. 0008 changes `mastery_check`, `current_mastery`, the
  mastery trigger and `mastery_teacher_insert`. If either sibling changes those too, re-run `make test`
  after merging all three. This NIGHT_REPORT.md will conflict with theirs on merge.

## Questions for Seno

1. **Proficient only.** Keep it, or let peers issue Extending with a teacher co-sign?
2. **The remaining signal** above: acceptable?
3. **Should a checker see the checks they gave** (for example, "checks I gave" in StudentOS)? Not allowed now.
4. **Same course or same section?** I used same course (any section).
5. Pre-existing, unchanged: teachers can still set `checked_at` on their own checks. Restrict to now()?
