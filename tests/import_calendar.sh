#!/usr/bin/env bash
# The schedule.toml importer loads the fictional calendar, replaces it on re-import, and refuses bad input.
set -euo pipefail
cd "$(dirname "$0")/.."
q() { psql "$DATABASE_URL" -qXtA -c "$1"; }
fail() { echo "FAILED: $1"; exit 1; }
day() { q "select concat_ws('|', meets::text, coalesce(letter, '-'), coalesce(off_label, '-')) from school_day('$1')"; }
snapshot() { q "select md5(string_agg(t, ';' order by t)) from (
  select concat_ws(',', label, starts_on, ends_on, a_days, b_days) t from school_year
  union all select concat_ws(',', number, starts_at, ends_at) from school_block
  union all select concat_ws(',', starts_on, ends_on, label) from school_day_off
  union all select concat_ws(',', day, letter) from school_friday) s"; }
CAL=tests/data/schedule.toml

before=$(snapshot)
python3 -I scripts/import_calendar.py "$CAL" --dry-run >/dev/null 2>&1
[ "$(snapshot)" = "$before" ] || fail "--dry-run wrote to the database"
echo "  ok: --dry-run writes nothing"

python3 -I scripts/import_calendar.py "$CAL" >/dev/null
[ "$(q "select count(*) from school_year")" -eq 1 ] || fail "import added a second year instead of updating 2026-27"
[ "$(q "select label || '|' || starts_on || '|' || ends_on from school_year")" = "2026-27|2026-08-20|2027-06-04" ] \
  || fail "school year dates not updated"
echo "  ok: import updates the overlapping school year's dates"
[ "$(q "select count(*) || '|' || min(starts_at) || '|' || max(ends_at) from school_block")" = "4|08:00:00|14:40:00" ] \
  || fail "bell schedule not loaded"
echo "  ok: bell schedule loaded"
[ "$(day 2027-01-06)" = "true|A|-" ] && [ "$(day 2027-01-05)" = "true|B|-" ] || fail "A/B days wrong"
echo "  ok: Wednesday is A, Tuesday is B"
[ "$(day 2027-01-08)" = "true|A|-" ] && [ "$(day 2027-01-15)" = "true|B|-" ] || fail "Friday letters wrong"
echo "  ok: Fridays alternate A and B"
[ "$(day 2026-10-09)" = "false|-|No school: Founders Day" ] || fail "single day off wrong"
echo "  ok: a single day off"
[ "$(day 2027-03-15)" = "false|-|Spring Break" ] && [ "$(day 2027-03-19)" = "false|-|Spring Break" ] \
  && [ "$(day 2027-03-22)" = "true|A|-" ] || fail "multi-day break wrong"
echo "  ok: a multi-day break (inclusive), school again after it"
[ "$(day 2026-08-19)" = "false|-|-" ] && [ "$(q "select school_year_id is null from school_day('2026-08-19')")" = t ] \
  && [ "$(day 2026-08-20)" = "true|B|-" ] || fail "day before first_day wrong"
echo "  ok: the day before first_day is not a school day; first_day is"
[ "$(q "select school_days || '|' || monday_meets::text from teaching_week where week_of = '2027-01-18'")" = "4|false" ] \
  && [ "$(q "select count(*) from teaching_week where week_of in ('2026-12-21', '2026-12-28')")" -eq 0 ] \
  || fail "teaching weeks wrong"
echo "  ok: teaching weeks skip Winter Break and flag a Monday off"

after=$(snapshot)
python3 -I scripts/import_calendar.py "$CAL" >/dev/null
[ "$(snapshot)" = "$after" ] || fail "re-import not idempotent"
echo "  ok: re-import changes nothing"

# A changed file replaces the year's calendar rather than adding to it.
# (edited copies go through process substitution: no temp files)
python3 -I scripts/import_calendar.py <(sed -e 's/label = "Spring Break"/label = "Spring Recess"/' -e '/number = 4/d' "$CAL") >/dev/null
[ "$(day 2027-03-17)" = "false|-|Spring Recess" ] && [ "$(q "select count(*) from school_block")" -eq 3 ] \
  && [ "$(q "select count(*) from school_day_off where label = 'Spring Break'")" -eq 0 ] \
  || fail "re-import with changes did not replace the calendar"
echo "  ok: a changed file replaces bells and days off"
python3 -I scripts/import_calendar.py "$CAL" >/dev/null
[ "$(snapshot)" = "$after" ] || fail "importing the original again did not restore it"

for bad in 's/^b_days = .*/b_days = ["Tue", "Wed"]/' 's/^"2027-01-08" = "A"/"2027-01-07" = "A"/' \
           's/^last_day = .*/last_day = "2026-01-01"/' 's/^"2027-01-08" = "A"/"2027-01-08" = "C"/'; do
  if python3 -I scripts/import_calendar.py <(sed -e "$bad" "$CAL") >/dev/null 2>&1; then fail "bad file accepted ($bad)"; fi
done
[ "$(snapshot)" = "$after" ] || fail "a refused file changed the calendar"
echo "  ok: bad weekdays, a non-Friday letter, last_day before first_day and letter C are refused"
