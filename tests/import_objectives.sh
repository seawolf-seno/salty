#!/usr/bin/env bash
# The plan.toml importer updates an existing code, adds a new one, and refuses bad input.
set -euo pipefail
cd "$(dirname "$0")/.."
q() { psql "$DATABASE_URL" -qXtA -c "$1"; }
before=$(q "select count(*) from objective o join course c on c.id = o.course_id where c.code = 'TF'")
python3 -I scripts/import_objectives.py TF=tests/data/plan.toml >/dev/null
after=$(q "select count(*) from objective o join course c on c.id = o.course_id where c.code = 'TF'")
[ "$after" -eq $((before + 2)) ] || { echo "FAILED: expected two new objectives ($before -> $after)"; exit 1; }
echo "  ok: import adds a new code"
[ "$(q "select i_can from objective where code = 'TF-01'")" = "I can use the terminal (updated by the import test)." ] \
  || { echo "FAILED: existing code not updated"; exit 1; }
echo "  ok: import updates an existing code (quotes escaped)"
python3 -I scripts/import_objectives.py TF=tests/data/plan.toml >/dev/null
[ "$(q "select count(*) from objective o join course c on c.id = o.course_id where c.code = 'TF'")" -eq "$after" ] \
  || { echo "FAILED: re-import not idempotent"; exit 1; }
echo "  ok: re-import changes nothing"
if python3 -I scripts/import_objectives.py NOPE=tests/data/plan.toml >/dev/null 2>&1; then
  echo "FAILED: unknown course accepted"; exit 1; fi
echo "  ok: unknown course refused"
[ "$(q "select unit || '|' || array_to_string(tags, ',') || '|' || week || '|' || (levels->>'beginning') from objective where code = 'TF-90'")" \
  = "Testing|Lab skills|2027-01-04|I ran the test once with help." ] || { echo "FAILED: unit, tags, week or levels not loaded"; exit 1; }
echo "  ok: import loads unit, tags, week and five-level descriptors"
[ "$(q "select review::text || '|' || i_can from objective where code = 'fictional-fall-review'")" = "true|A fall objective kept for review" ] \
  || { echo "FAILED: fall review objective not loaded"; exit 1; }
echo "  ok: a fall review objective loads with its id as code"
