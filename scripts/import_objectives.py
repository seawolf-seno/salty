#!/usr/bin/env python3
"""Load OmaMastery course maps (plan.toml) into Salty's objective table.

Usage: scripts/import_objectives.py <course-code>=<path/to/plan.toml> [...] [--dry-run]
  e.g. scripts/import_objectives.py TF=../omamastery/drafts/spring-2027/technology-foundations/plan.toml

Each [[objective]] needs code, i_can and in_person_check (sort is optional). A fall review
objective (review = true) may leave them out: its code is its id, its "I can" is its title, and
its check is a short review assessment. Also loaded when present: title, group (-> unit),
also (-> tags), week, idea and [objective.levels] (-> levels jsonb). Objectives are upserted on
(course, code): an existing code gets the new text, a new code is added, and codes missing from
the file are left alone (archive them by hand).

This is a human-run admin script for the course catalog (no student data). AI never writes here;
AI reaches Salty only through pacifica-tools. Uses psql, so DATABASE_URL works as everywhere else.
"""
import json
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
        review = bool(o.get("review", False))
        if review:
            o = {"code": o.get("code") or o.get("id", ""), "i_can": o.get("i_can") or o.get("title", ""),
                 "in_person_check": o.get("in_person_check")
                 or "Short review assessment of a fall 2026 objective, AI off.", **{
                     k: v for k, v in o.items() if k not in ("code", "i_can", "in_person_check")}}
        missing = [k for k in REQUIRED if not str(o.get(k, "")).strip()]
        if missing:
            raise ValueError(f"{course_code} objective #{i}: missing {', '.join(missing)}")
        if o["code"] in seen:
            raise ValueError(f"{course_code}: duplicate code {o['code']}")
        seen.add(o["code"])
        sort = int(o.get("sort", i))
        levels = {k: str(v).strip() for k, v in o.get("levels", {}).items()}
        tags = "array[" + ", ".join(sql_text(t) for t in o.get("also", [])) + "]::text[]"
        week = f"{sql_text(str(o['week']))}::date" if o.get("week") else "null::date"
        rows.append("(" + ", ".join([
            sql_text(o["code"]), sql_text(o["i_can"].strip()), sql_text(o["in_person_check"].strip()),
            str(sort), sql_text(o.get("title", "")), sql_text(o.get("group", "")), tags, week,
            sql_text(o.get("idea", "")), "true" if review else "false",
            sql_text(json.dumps(levels)) + "::jsonb"]) + ")")
    return f"""
do $$ begin
  if not exists (select 1 from course where code = {sql_text(course_code)}) then
    raise exception 'unknown course code %', {sql_text(course_code)};
  end if;
end $$;
insert into objective (course_id, code, i_can, in_person_check, sort, title, unit, tags, week, idea,
                       review, levels)
select c.id, v.code, v.i_can, v.chk, v.sort, nullif(v.title, ''), nullif(v.unit, ''), v.tags, v.week,
       nullif(v.idea, ''), v.review, v.levels
from (values {", ".join(rows)})
  as v(code, i_can, chk, sort, title, unit, tags, week, idea, review, levels)
join course c on c.code = {sql_text(course_code)}
on conflict (course_id, code) do update
  set i_can = excluded.i_can, in_person_check = excluded.in_person_check, sort = excluded.sort,
      title = excluded.title, unit = excluded.unit, tags = excluded.tags, week = excluded.week,
      idea = excluded.idea, review = excluded.review, levels = excluded.levels;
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
