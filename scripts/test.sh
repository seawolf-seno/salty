#!/usr/bin/env bash
# Build a throwaway database, migrate, load fixtures, run tests/*.sql, drop it.
set -euo pipefail
cd "$(dirname "$0")/.."
HOST_URL="${TEST_SERVER_URL:-postgres://localhost/postgres}"
TEST_DB="salty_test_$$"
psql "$HOST_URL" -qX -c "create database $TEST_DB"
trap 'psql "$HOST_URL" -qX -c "drop database if exists $TEST_DB with (force)"' EXIT
URL="${HOST_URL%/*}/$TEST_DB"
DATABASE_URL="$URL" scripts/migrate.sh >/dev/null
for f in fixtures/[0-9]*.sql; do psql "$URL" -qX -v ON_ERROR_STOP=1 -f "$f"; done
fail=0
for t in tests/*.sql; do
  if psql "$URL" -qX -v ON_ERROR_STOP=1 -o /dev/null -f "$t" 2>&1 | sed "s/^psql:[^ ]* NOTICE:  /  /" | grep -v "truncate cascades"; [ "${PIPESTATUS[0]}" -eq 0 ]; then echo "PASS $t"; else echo "FAIL $t"; fail=1; fi
done
for t in tests/*.sh; do
  if DATABASE_URL="$URL" "$t"; then echo "PASS $t"; else echo "FAIL $t"; fail=1; fi
done
exit $fail
