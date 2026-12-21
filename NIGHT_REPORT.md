# Night report: 12-salty-peer-checkers (day run, 2026-12-20)

Branch `overnight/2026-12-20-12-salty-peer-checkers`, from salty `main` (bc8dc6c). salty `main` (0006 RLS
follow-ups, 0007 school calendar) is merged in at 6650621. Not pushed; not merged into main. Fictional data
only; every test ran in a throwaway database. salty_dev was not touched. No AI on this path.
(This replaces task 05's report on this branch; that one is in git history at 3fffd7b.)

Two privacy reviews ran the same day. The first found B1 (oracle) and B2 (lowering). The second found
three more: make probing visible, state the residual signal plainly, and limit evidence. All are fixed
below. 0008 was never applied outside throwaway databases, so I edited it in place.

## The rule (migration 0008)

A student may certify a classmate (a "peer check") only when all of these hold:
- the checker is not the student;
- both are on an active roster (not dropped, section not archived) of the objective's course (any section);
- the checker's current level on the objective (`current_mastery`) is Extending;
- both allow `mastery` (`consent_allows`, so both are also in the record);
- the level is Proficient, the check is AI-off, and the evidence is at most 2000 characters.
  Peers certify; they never issue another level.

Why Proficient only (also in the migration comment): a peer holding Extending can fairly confirm the
fundamental. Judging that someone went *beyond* it is the teacher's call. The cap also stops a chain of
students certifying each other up to Extending, so every Extending, and every peer checker, traces back
to a teacher.

## How it is enforced

- **The column:** `mastery_check.checked_by_role` is `teacher` or `peer`, default `teacher`.
- **Constraints:** `mastery_check_peer_shape` says a peer row is `proficient` and `ai_off`.
  `mastery_check_peer_evidence` says peer evidence is at most 2000 characters.
- **The only door for students:** students have no INSERT on mastery_check. They call
  `record_peer_check(student, objective, evidence default null)`, which is security definer and granted
  only to `salty_tools_student`.
  - It fixes checked_by = `current_person_id()`, role peer, level proficient, ai_off and `checked_at = now()`.
  - Allowed: it returns the new id.
  - Refused: it returns null with no reason and no error, and writes a row to `peer_check_attempt`.
  - It raises an error only for input that says nothing about the classmate: no caller, a missing
    argument, evidence over 2000 characters, or ids not in the record (`peer check refused`).
- **The refusal log, `peer_check_attempt`:** id, checker, student, objective, attempted_at. There is no
  reason column. It is owned by `salty_owner` with RLS on. Only teachers of the student
  (`teaches_student`) can read it, and the owner. Students and agents have no grant, and teachers
  can't write it.
- **The trigger, `require_valid_checker`** (security invoker, replaces 0002's staff-only trigger):
  - Peer rows from any caller that is not `salty_owner` get `peer check refused` before any rule is
    evaluated. `record_peer_check` writes as the owner.
  - Owner peer rows are checked against the owner-only `peer_check_refusal()`, with detailed reasons.
  - A caller other than the owner naming someone else on a teacher check gets `mastery check refused`.
    Otherwise teacher checks need a staff checker, as before.
- **No oracle function:** `peer_may_check()` is removed. `peer_check_refusal()` and `on_course_roster()`
  are owner-only. No tools role can run a function that answers about another person's consent, roster
  or level.
- **Never lowers:** `current_mastery` counts a peer row only when it is higher than the student's latest
  teacher level at that time; ties go to the teacher. A peer check of someone already at Proficient or
  Extending succeeds and changes nothing. There is no refusal, so no level signal.
- **Teacher inserts:** `mastery_teacher_insert` also requires `checked_by_role = 'teacher'`.
- **Reads are unchanged:** teachers see peer checks of the students they teach in that course, and the
  checked student sees their own.
- **Docs:** the README tells pacifica-tools to call `record_peer_check()`, never `INSERT ... RETURNING`.
  On null it should tell the student "not recorded; ask your teacher".

## What a refusal still tells the checker (for Seno)

Whether a peer check works is one bit: all conditions hold, or one doesn't. A student who holds Extending,
and knows the classmate is in the course, can infer by elimination that the classmate's family declined
mastery consent. The paths also take slightly different times (the reviewer measured about 21 vs 42 µs).
The bit can't be hidden without telling students a check counted when it didn't. So the probing is made
visible instead: every refusal is logged in `peer_check_attempt`, where the student's teachers see who
tried whom, on what, and when. The migration comment now says this plainly. It no longer claims a
refusal says nothing.

## Tests

`tests/peer_checkers.sql`, 48 checks:
- **No oracle:**
  - students have no INSERT, and `peer_may_check` is gone;
  - no tools role can execute `consent_allows`, `peer_check_refusal` or `on_course_roster`;
  - only students can execute `record_peer_check`;
  - a student naming another checker gets only `permission denied`;
  - a teacher naming a student as peer checker gets exactly `peer check refused`, whether or not the
    check would be valid;
  - a teacher naming another teacher gets exactly `mastery check refused`.
- **Allowed:**
  - Iris (Extending, CSP-01) certifies Ben: stored as peer / proficient / ai_off;
  - it raises Ben from Developing to Proficient;
  - Casey sees it, and Iris can't read Ben's checks.
- **Never lowers:**
  - a teacher's Extending survives a later peer check;
  - a peer check of someone above Proficient succeeds and changes nothing;
  - a teacher can still lower a level.
- **Refusals:** each returns null and logs one attempt. The cases: checker only Proficient, another
  course, self, the student's mastery denied, the checker's mastery denied, the checker dropped the
  course.
- **The log:**
  - it has only checker, student, objective and time;
  - students and agents can't read it, and teachers can't write it;
  - Casey reads it, and Dana (who doesn't teach Ben) reads nothing.
- **Errors without a log row:** no person id is an error; evidence of 2001 characters is refused and
  2000 is accepted.
- **Roles:** agents and teachers can't call `record_peer_check`, and agents still can't insert peer or
  teacher checks.
- **As the owner (detailed reasons):** not Extending, another course, self, Extending issued, a lower
  level issued, consent, AI-on (constraint), long evidence (constraint).
- **A new Extending can certify:** a student who reaches Extending from a teacher can then certify a
  classmate.

On the merged branch:

```
make test     # exit 0, run from the worktree
PASS tests/approval_owner.sql          3 checks
PASS tests/calendar.sql               25
PASS tests/consent_gate.sql           28
PASS tests/five_levels.sql             4
PASS tests/peer_checkers.sql          48   (new)
PASS tests/rls_followups.sql          49   (includes the catalog check: RLS on, owner, no PUBLIC execute)
PASS tests/rls.sql                   104
PASS tests/v02_mastery_studentos.sql  22
PASS tests/import_calendar.sh         12
PASS tests/import_objectives.sh        6
```

Merge conflicts: CLAUDE.md and README.md keep both sides, in migration order. NIGHT_REPORT.md keeps this
branch's report.

Bugs I hit along the way, all fixed:
- An `insert ... select` under RLS inserted nothing and "passed". The test helpers now use one VALUES row.
- Checks in one transaction share `now()`. The tests now date teacher checks explicitly.
- A security-definer trigger can't tell who is calling. It is now security invoker.

## Not done

- No pacifica-tools tool for peer checks yet (other repo). It must call `record_peer_check()`, handle
  null, and log the call.
- Nothing shows teachers the refusal log yet. A teacher digest or a pacifica-tools read would.

## Questions for Seno

1. **Should a teacher's lowering stick?** If a teacher deliberately lowers a student to Developing, a later
   peer check raises them back to Proficient. Should a teacher's lowering stick until the teacher
   re-checks? The fix would ignore peer checks after any teacher check that lowered the level.
2. **Proficient only.** Keep it, or let peers issue Extending with a teacher co-sign?
3. **The remaining signal** (success vs failure, and timing), now logged for teachers: acceptable?
4. **Should a checker see the checks they gave** (for example, "checks I gave" in StudentOS)? Not allowed now.
5. **Same course or same section?** I used same course (any section).
6. Pre-existing, unchanged: teachers can still set `checked_at` on their own checks. Restrict to now()?
