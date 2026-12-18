#!/usr/bin/env python3
"""Load OmaMastery course maps (plan.toml) into Salty's objective table.

Usage: scripts/import_objectives.py <course-code>=<path/to/plan.toml> [...] [--dry-run]
  e.g. scripts/import_objectives.py TF=../omamastery/drafts/spring-2027/technology-foundations/plan.toml

Each [[objective]] needs code, i_can and in_person_check (sort is optional). Objectives are
upserted on (course, code): an existing code gets the new text, a new code is added, and codes
missing from the file are left alone (archive them by hand). Titles, groups and level descriptors
stay in the plan file for now (an open question in OmaMastery's drafts/spring-2027/NOTES.md).

This is a human-run admin script for the course catalog (no student data). AI never writes here;
AI reaches Salty only through pacifica-tools. Uses psql, so DATABASE_URL works as everywhere else.
"""
import os
import subprocess
import sys
import tomllib

REQUIRED = ("code", "i_can", "in_person_check")


def sql_text(value: str) -> str:
    return "'" + value.replace("'", "''") + "'"


def build_sql(course_code: str, plan: dict) -> str:
    objectives = plan.get("objective", [])
    if not objectives:
        raise ValueError(f"{course_code}: no [[objective]] tables")
    rows = []
    seen = set()
    for i, o in enumerate(objectives, 1):
        missing = [k for k in REQUIRED if not str(o.get(k, "")).strip()]
        if missing:
            raise ValueError(f"{course_code} objective #{i}: missing {', '.join(missing)}")
        if o["code"] in seen:
            raise ValueError(f"{course_code}: duplicate code {o['code']}")
        seen.add(o["code"])
        sort = int(o.get("sort", i))
        rows.append(f"({sql_text(o['code'])}, {sql_text(o['i_can'].strip())}, "
                    f"{sql_text(o['in_person_check'].strip())}, {sort})")
    return f"""
do $$ begin
  if not exists (select 1 from course where code = {sql_text(course_code)}) then
    raise exception 'unknown course code %', {sql_text(course_code)};
  end if;
end $$;
insert into objective (course_id, code, i_can, in_person_check, sort)
select c.id, v.code, v.i_can, v.chk, v.sort
from (values {", ".join(rows)}) as v(code, i_can, chk, sort)
join course c on c.code = {sql_text(course_code)}
on conflict (course_id, code) do update
  set i_can = excluded.i_can, in_person_check = excluded.in_person_check, sort = excluded.sort;
"""


def main(argv: list[str]) -> int:
    dry = "--dry-run" in argv
    pairs = [a for a in argv if a != "--dry-run"]
    if not pairs or any("=" not in p for p in pairs):
        print(__doc__, file=sys.stderr)
        return 2
    parts = ["begin;"]
    for pair in pairs:
        code, path = pair.split("=", 1)
        with open(path, "rb") as f:
            plan = tomllib.load(f)
        parts.append(build_sql(code, plan))
        print(f"{code}: {len(plan.get('objective', []))} objectives from {path}")
    parts.append("commit;")
    sql = "\n".join(parts)
    if dry:
        print(sql)
        return 0
    db = os.environ.get("DATABASE_URL", "postgres://localhost/salty_dev")
    result = subprocess.run(["psql", db, "-qX", "-v", "ON_ERROR_STOP=1"], input=sql, text=True)
    return result.returncode


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
