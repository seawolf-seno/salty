#!/usr/bin/env bash
# Apply migrations/NNNN_*.sql in order, each once, each in its own transaction.
set -euo pipefail
DB="${DATABASE_URL:-postgres://localhost/salty_dev}"
cd "$(dirname "$0")/.."
psql "$DB" -qX -v ON_ERROR_STOP=1 -c "create table if not exists schema_migrations (
  version text primary key, applied_at timestamptz not null default now())"
for f in migrations/[0-9]*.sql; do
  v="$(basename "$f" .sql)"
  if [ "$(psql "$DB" -qXtA -c "select 1 from schema_migrations where version = '$v'")" = 1 ]; then continue; fi
  echo "applying $v"
  psql "$DB" -qX -v ON_ERROR_STOP=1 --single-transaction \
    -f "$f" -c "insert into schema_migrations (version) values ('$v')"
done
echo "migrations up to date"
