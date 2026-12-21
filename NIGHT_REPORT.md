# Night report: 19-salty-peer-suspension (2026-12-21)

Branch `overnight/2026-12-21-19-salty-peer-suspension`, from salty `main` (cc21524, migrations 0001–0008).
Not pushed, not merged. Fictional data only; every test ran in a throwaway database. salty_dev was not
touched. No AI on this path. (This replaces the 0008 report; that one is in git history at cc21524.)

## The decision (Seno, 2026-12-21)

Peer checks may still raise a classmate to Proficient (0008 unchanged). A student who abuses the privilege
loses it: a week the first time, a month the second time, the rest of the school year the third time.
Seno also answered during the run: the student sees the teacher's note **and** which teacher flagged them,
and strikes reset each school year.

## Privacy review (BLOCKED, fixed the same night)

0009 was never applied anywhere, so I edited it in place. Each fix has tests.

- **B1. Voids visible to the classmate.** `mastery_student` now also requires `voided_at is null`, so the
  classmate can't learn from a void that the checker got a strike. Their level still falls back.
- **B2. Voids visible to agents.** `mastery_agent_read` now also requires `voided_at is null`. Tested with the
  classmate allowing ai_processing.
- **B3. Strike reads skipped consent.**
  - `strike_teacher` is now `teaches_student(checker) and consent_ok(checker, 'mastery')`. Teachers of only
    the classmate no longer read strikes; they still see the void through `mastery_teacher_read`.
  - `strike_student` and `my_peer_check_strikes` also require the checker's own mastery consent.
  - `peer_check_suspended_until(uuid)` is self, or a teacher of the student with mastery consent.
  - Without consent the student can still ask her own suspension date (tested).
- **S1. Today was the session's date.** New `school_today()`, `(now() at time zone 'America/Los_Angeles')::date`,
  is used for every 0009 date. Tested under UTC+14, UTC-12, UTC and Los Angeles.
  - 0008's roster checks (`on_course_roster`) still use `current_date`. I didn't change them; that's a small
    follow-up.
- **S2. Agent refusal overstated.** The comment and README now say the database refuses only `salty_agent`
  logins. pacifica-tools must never expose flag or retract as MCP tools a model can call: only a human-only
  CLI, or an `approval_item` a human decides.
- **S3. One incident shouldn't escalate in one sitting.** Default (Seno can change it): a flag on a check
  recorded before the checker's current suspension began attaches to the strike behind that suspension.
  - It gets a `peer_check_strike` row with `attached_to` set: recorded and linked, no number, no extra time.
  - Its check is still voided.
  - Flags on one checker are serialized with an advisory lock, so two at once can't both count.
- **S4. Who may void.** The trigger now lets a check be voided only by staff, and only when a
  `peer_check_strike` exists for that check. `flag_peer_check_abuse` inserts the strike first, then the void.
  The owner can't void without a strike either.
- **N2. Flags fail closed.** If the classmate has left the course or the family withdrew mastery consent, the
  teacher can't see the check, and the flag is refused. This is now documented.

## Re-review (privacy CLEAR) and four pre-merge fixes

- **R1. Retracting an incident's first strike erased what was attached to it.** An incident (the first strike
  and those attached to it) now counts once, as its earliest unretracted strike: the first strike while it
  stands, otherwise the earliest attached one by flag time. Tests:
  - flag A, B attaches, retract A: B is strike 1, and Iris is still suspended;
  - A with B and C attached, A retracted: exactly one strike, B, 7 days from B's flag.
- **R2. One incident found after its suspension ended still escalated.** A flag attaches to the most recent
  counted strike that year flagged after the check was made, whether or not that suspension is running.
  `attached_to` always points at the incident's first strike. Tests:
  - a check made before strike S, flagged on day 8: it attaches, no strike 2, no new suspension;
  - a check made after S was flagged: strike 2, 30 days.
- **R3.** `flag_peer_check_abuse` raises unless `transaction_isolation` is read committed (the advisory lock
  needs it). Tested at repeatable read. Noted in the README.
- **R4.** An insert trigger requires `attached_to` to name the first strike of an incident by the same checker
  in the same school year. Tests: another checker's strike, an attached (non-first) strike, another year;
  each is refused, even for the owner.
- I also found and fixed an ordering bug. With two strikes flagged in the same transaction (same timestamp),
  the counted one was picked by id. Now the incident's first strike always wins ties. The suite ran 4 times in
  a row, green each time.

## What migration 0009 does (original design; the review section above overrides where they differ)

- **Flagging is a teacher's judgment.** `flag_peer_check_abuse(check, note)` is security definer, EXECUTE
  for `salty_tools_teacher` only.
  - The caller must be staff, and must teach the checked student in the objective's course with mastery
    consent: the same test as `mastery_teacher_read`, so a teacher can flag only a check they can see.
    This is stricter than `teaches_student` (any course); I chose it so nobody flags a check they can't read.
  - Agents can't flag: no grant, and a login that is a member of `salty_agent` is refused even if it also
    holds the teacher role (checked on `session_user`; superusers are skipped because they bypass grants).
  - Any other check id (unknown, a teacher check, a student the caller doesn't teach) gets the same
    `peer check flag refused`. A note (1–2000 characters) is required.
  - It voids the check (`voided_at`, `voided_by`, `void_reason = 'peer_check_abuse'`) and inserts a strike.
    It returns `strike_id, strike_number, suspended_through`.
- **Voided checks don't count.** `current_mastery` skips voided rows, so the classmate falls back to the level
  they had without it. A void is permanent (trigger, owner included). Only peer checks can be voided
  (constraint). The trigger now skips the 0008 rule on an update that only voids, since the checker may have
  left the course or been suspended since.
- **Strikes** (`peer_check_strike`): checker, classmate, check (one strike per check), school year, flagged
  on/at/by, note, and a one-time retraction (at, by, note). Never deleted, never edited except the
  retraction, never truncated, owner included.
- **Durations, counted per school year** (the `school_year` containing the flag date). A strike's number is
  its place among the checker's unretracted strikes that year. It is computed, not stored.
  - Strike 1: 7 days, counting the flag day. Flagged Monday, the student is back the next Monday.
  - Strike 2: 30 days, counting the flag day.
  - Strike 3 or more: through the school year's last day.
  - `peer_check_suspended_until(person)` returns the **last day** of the suspension (inclusive), or null
    when the person is not suspended. You may ask about yourself, or about a student you teach; anyone else
    gets an error.
  - The dated form `peer_check_suspended_until(person, date)` is owner-only, so nobody can pick their own
    "today". The tests use it.
- **Refusal while suspended.** The suspension is the first rule in `peer_check_refusal`, so
  `record_peer_check` itself didn't change. It returns null and logs the attempt in `peer_check_attempt`,
  which matches 0008. I didn't raise an error: that would roll back the log row.
  - The refusal is about the student themselves, so StudentOS may say so plainly. On null, pacifica-tools
    calls `peer_check_suspended_until(self)`. If that isn't null, it says "You can record peer checks again
    on <date + 1>", and shows `my_peer_check_strikes()`. That function returns the number, date,
    suspension, the teacher's note, and the flagging teacher's id and name. The README says how.
  - The trigger also refuses a suspended checker for every writer.
- **Retraction.** `retract_peer_check_strike(strike, note)` can be called by the flagging teacher or by any
  teacher of the checker, with a required note. It is recorded and never deleted. The suspension recomputes,
  and later strikes that year renumber. The function returns the checker's new suspension date (or null).
  **It does not restore the voided check** (my default, kept): the teacher re-checks the classmate in person.
- **Reads (RLS).**
  - The checker reads their own strikes, all columns, including `flagged_by` and the note (Seno's answer).
  - Teachers of the checker, or of the classmate, read the strike.
  - Other staff read nothing. Agents get no grant on the table or the functions.
  - The classmate doesn't read strikes. The voided check they *can* read carries only the fixed reason, not
    the note, because the note is about someone else's conduct.
  - No INSERT, UPDATE or DELETE grant for any tools role. salty_owner has everything.

## Commands and results

```
make test     # exit 0, from the worktree (throwaway DB)
PASS tests/approval_owner.sql          3 checks
PASS tests/calendar.sql               25
PASS tests/consent_gate.sql           28
PASS tests/five_levels.sql             4
PASS tests/peer_checkers.sql          48   (0008, unchanged, still passes)
PASS tests/peer_suspension.sql        94   (new; 65 at first, 81 after the privacy fixes)
PASS tests/rls_followups.sql          49   (catalog check: RLS on every table incl. peer_check_strike, owner, no PUBLIC execute)
PASS tests/rls.sql                   104
PASS tests/v02_mastery_studentos.sql  22
PASS tests/import_calendar.sh         12
PASS tests/import_objectives.sh        6
```

What `tests/peer_suspension.sql` covers:
- **Durations, on fixed dates in two fictional years (2040-41, 2041-42):** strike 1 is 7 days, strike 2 is
  30 days, strikes 3 and 4 run through the last day, and the first and last suspended day are both checked.
- **Year reset:** the first strike in 2041-42 is strike 1 again.
- **Retraction recomputes:** retracting strike 1 turns strike 2 into a 7-day strike 1, and so on.
- **Today's paths:**
  - a flag returns strike 1 through today + 6;
  - while suspended, `record_peer_check` returns null and logs the attempt, and the owner's insert is refused;
  - after retraction the checker certifies again.
- **Voiding:** the classmate's level drops from peer:Proficient to the teacher's Developing; a check is
  flagged only once; a void can't be undone; retraction doesn't restore the check.
- **Who may flag:**
  - agents, agent logins and students are refused;
  - a teacher who doesn't teach the classmate is refused, and so is one who teaches only the checker;
  - teacher checks and unknown ids get the same generic error;
  - blank notes and calls with no person id are refused.
- **Who may retract:** the teacher of the checker and the flagger can; other staff can't; a strike is
  retracted once.
- **Reads:**
  - the checker sees the note, the flagging teacher's id and name ("Casey Morgan", fictional), and the
    date; the classmate sees no strikes;
  - teachers of either student read the strike, and other staff don't; agents read nothing;
  - no direct writes; not even the owner edits or deletes a strike.

The agent-login test creates a role inside the test transaction (rolled back with it). The suite adds a
one-day school year only if no fixture year contains the run date, so it keeps passing after June 2027.

One test bug I hit and fixed: a count in the same statement as the function call didn't see the function's
insert (statement snapshot). The check is now two statements.

## Assumptions (please confirm)

1. **Strikes reset each school year.** They count within the school_year that contains the flag date (Seno
   confirmed). A flag made when no school year contains today (summer) is refused with "load the school
   calendar before flagging".
2. **"7 days" and "30 days" include the flag day.** `suspended_until` is the last suspended day.
3. **A suspension can run past the year's last day.** Strikes 1 and 2 are not cut off at the year end
   (strike 2 in late May runs into summer). It doesn't count toward next year.
4. **A flag counts in the year it is made**, even if the check was from an earlier date.

## Not done

- No pacifica-tools tools for flag, retract, or the student's suspension message (other repo). The README
  lists the calls and the wording.
- Nothing notifies the student or family when a strike is made. Nothing sends without human approval.
- No teacher view of strikes yet.

## Questions for Seno

0. **One incident counts once (S3/R2 default).** A check made before the latest strike that year was flagged
   attaches to that strike's incident, even after the suspension ended. Keep it? The other choice is that
   each flag counts. Attaching stays within one school year.

1. **The classmate's view.** When a check is voided, the classmate sees only "peer_check_abuse" on the voided
   row, not the teacher's note. Is that right, or should they get a short note too?
2. ~~Teachers who teach only the classmate read strikes~~: no longer (B3). They see only the void.
3. **Flagging needs the teacher of the classmate in that course.** A teacher who teaches only the checker
   can't flag (they can't see the check). Is that right?
4. **Void without a strike?** An honest mistake isn't abuse, but today the only way to void a peer check is
   to strike the checker. Do you want `void_peer_check` without a strike?
5. **Mark suspended attempts in the log?** `peer_check_attempt` doesn't say that an attempt was made while
   suspended. Teachers can tell by joining with strikes.
6. **Should a strike notify the family** through pim (with approval)?
