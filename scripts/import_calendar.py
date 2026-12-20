#!/usr/bin/env python3
"""Load OmaMastery's school calendar (schedule.toml) into Salty.

Usage: scripts/import_calendar.py <schedule.toml> [--dry-run]
  e.g. scripts/import_calendar.py ~/Classes/schedule.toml    (or: make import-calendar)

Reads first_day, last_day, a_days, b_days, blocks (the bell schedule), [fridays] (date = "A"/"B")
and [[off]] (from, optional to, label). Other tables, such as [score_levels], are ignored.

The school year is the one whose dates overlap first_day..last_day (its dates are updated), or a
new one labelled like "2026-27". Its bells, days off and Friday letters are replaced in one
transaction, so a re-import of the same file changes nothing.

This is a human-run admin script for the school calendar (no student data). AI never writes here;
AI reaches Salty only through pacifica-tools. Uses psql, so DATABASE_URL works as everywhere else.
"""
import datetime as dt
import os
import subprocess
import sys
import tomllib

WEEKDAYS = {"Mon": 1, "Tue": 2, "Wed": 3, "Thu": 4, "Fri": 5}


def sql_text(value: str) -> str:
    return "'" + value.replace("'", "''") + "'"


def as_date(value, what: str) -> dt.date:
    if isinstance(value, dt.datetime):
        raise ValueError(f"{what}: expected a date, got a date-time")
    if isinstance(value, dt.date):
        return value
    try:
        return dt.date.fromisoformat(str(value).strip())
    except ValueError:
        raise ValueError(f"{what}: not a YYYY-MM-DD date: {value!r}") from None


def as_time(value, what: str) -> dt.time:
    if isinstance(value, dt.time):
        return value
    try:
        return dt.time.fromisoformat(str(value).strip())
    except ValueError:
        raise ValueError(f"{what}: not an HH:MM time: {value!r}") from None


def weekdays(names, what: str) -> list[int]:
    if not isinstance(names, list) or not names:
        raise ValueError(f"{what}: expected a list such as [\"Mon\", \"Wed\"]")
    bad = [n for n in names if n not in WEEKDAYS]
    if bad:
        raise ValueError(f"{what}: unknown weekday {', '.join(map(str, bad))} (use Mon..Fri)")
    return sorted({WEEKDAYS[n] for n in names})


def parse(cal: dict) -> dict:
    """Check the file and return the calendar; raise ValueError naming the first problem."""
    for key in ("first_day", "last_day"):
        if key not in cal:
            raise ValueError(f"missing {key}")
    first = as_date(cal["first_day"], "first_day")
    last = as_date(cal["last_day"], "last_day")
    if last < first:
        raise ValueError(f"last_day {last} is before first_day {first}")
    a_days = weekdays(cal.get("a_days", ["Mon", "Wed"]), "a_days")
    b_days = weekdays(cal.get("b_days", ["Tue", "Thu"]), "b_days")
    if set(a_days) & set(b_days):
        raise ValueError("a_days and b_days share a weekday")

    blocks = []
    for i, b in enumerate(cal.get("blocks", []), 1):
        try:
            number = int(b["number"])
            start, end = as_time(b["start"], f"block #{i} start"), as_time(b["end"], f"block #{i} end")
        except KeyError as e:
            raise ValueError(f"block #{i}: missing {e.args[0]}") from None
        if number < 1 or end <= start:
            raise ValueError(f"block {number}: needs a positive number and end after start")
        if number in (x[0] for x in blocks):
            raise ValueError(f"duplicate block {number}")
        blocks.append((number, start, end))

    fridays = []
    for key, letter in cal.get("fridays", {}).items():
        day = as_date(key, f"fridays {key}")
        if day.isoweekday() != 5:
            raise ValueError(f"fridays: {day} is not a Friday")
        if letter not in ("A", "B"):
            raise ValueError(f"fridays: {day} = {letter!r}, expected \"A\" or \"B\"")
        fridays.append((day, letter))

    offs = []
    for i, o in enumerate(cal.get("off", []), 1):
        if "from" not in o or not str(o.get("label", "")).strip():
            raise ValueError(f"off #{i}: needs from and label")
        start = as_date(o["from"], f"off #{i} from")
        end = as_date(o.get("to", o["from"]), f"off #{i} to")
        if end < start:
            raise ValueError(f"off #{i} ({o['label']}): to is before from")
        offs.append((start, end, str(o["label"]).strip()))

    label = str(cal.get("label") or f"{first.year}-{str(last.year)[-2:]}")
    return {"label": label, "first": first, "last": last, "a_days": a_days, "b_days": b_days,
            "blocks": blocks, "fridays": sorted(fridays), "offs": sorted(offs)}


def warnings(c: dict) -> list[str]:
    """School Fridays with no letter, and Friday letters on days off or outside the year."""
    out = []
    off = lambda d: any(s <= d <= e for s, e, _ in c["offs"])
    lettered = {d for d, _ in c["fridays"]}
    d = c["first"] + dt.timedelta(days=(4 - c["first"].weekday()) % 7)
    while d <= c["last"]:
        if not off(d) and d not in lettered:
            out.append(f"warning: school Friday {d} has no A/B letter")
        d += dt.timedelta(days=7)
    for d, _ in c["fridays"]:
        if not (c["first"] <= d <= c["last"]):
            out.append(f"warning: Friday letter on {d} is outside the school year")
        elif off(d):
            out.append(f"warning: Friday letter on {d}, which is a day off")
    return out


def build_sql(c: dict) -> str:
    first, last = sql_text(c["first"].isoformat()), sql_text(c["last"].isoformat())
    arr = lambda xs: "'{" + ",".join(map(str, xs)) + "}'::smallint[]"
    parts = [f"""
do $$
declare y uuid; n int;
begin
  select count(*) into n from school_year where starts_on <= {last}::date and ends_on >= {first}::date;
  if n > 1 then
    raise exception 'the calendar % to % overlaps % school years; fix them by hand', {first}, {last}, n;
  end if;
  select id into y from school_year where starts_on <= {last}::date and ends_on >= {first}::date;
  if y is null then
    insert into school_year (label, starts_on, ends_on, a_days, b_days)
    values ({sql_text(c['label'])}, {first}, {last}, {arr(c['a_days'])}, {arr(c['b_days'])}) returning id into y;
  else
    update school_year set starts_on = {first}, ends_on = {last}, a_days = {arr(c['a_days'])},
                           b_days = {arr(c['b_days'])} where id = y;
  end if;
  perform set_config('salty.import_school_year', y::text, true);
end $$;
delete from school_block where school_year_id = current_setting('salty.import_school_year')::uuid;
delete from school_day_off where school_year_id = current_setting('salty.import_school_year')::uuid;
delete from school_friday where school_year_id = current_setting('salty.import_school_year')::uuid;
"""]
    if c["blocks"]:
        rows = ", ".join(f"({n}, {sql_text(s.isoformat('minutes'))}::time, {sql_text(e.isoformat('minutes'))}::time)"
                         for n, s, e in c["blocks"])
        parts.append(f"insert into school_block (school_year_id, number, starts_at, ends_at)\n"
                     f"select current_setting('salty.import_school_year')::uuid, v.* from (values {rows}) v;")
    if c["offs"]:
        rows = ", ".join(f"({sql_text(s.isoformat())}::date, {sql_text(e.isoformat())}::date, {sql_text(l)})"
                         for s, e, l in c["offs"])
        parts.append(f"insert into school_day_off (school_year_id, starts_on, ends_on, label)\n"
                     f"select current_setting('salty.import_school_year')::uuid, v.* from (values {rows}) v;")
    if c["fridays"]:
        rows = ", ".join(f"({sql_text(d.isoformat())}::date, {sql_text(l)})" for d, l in c["fridays"])
        parts.append(f"insert into school_friday (school_year_id, day, letter)\n"
                     f"select current_setting('salty.import_school_year')::uuid, v.* from (values {rows}) v;")
    return "\n".join(parts)


def main(argv: list[str]) -> int:
    dry = "--dry-run" in argv
    paths = [a for a in argv if a != "--dry-run"]
    if len(paths) != 1:
        print(__doc__, file=sys.stderr)
        return 2
    try:
        with open(paths[0], "rb") as f:
            cal = parse(tomllib.load(f))
    except (OSError, tomllib.TOMLDecodeError, ValueError) as e:
        print(f"{paths[0]}: {e}", file=sys.stderr)
        return 1
    for w in warnings(cal):
        print(w, file=sys.stderr)
    print(f"{cal['label']}: {cal['first']} to {cal['last']}, {len(cal['blocks'])} blocks, "
          f"{len(cal['offs'])} days off, {len(cal['fridays'])} Friday letters from {paths[0]}")
    sql = "begin;\n" + build_sql(cal) + "\ncommit;\n"
    if dry:
        print(sql)
        return 0
    db = os.environ.get("DATABASE_URL", "postgres://localhost/salty_dev")
    result = subprocess.run(["psql", db, "-qX", "-v", "ON_ERROR_STOP=1"], input=sql, text=True)
    return result.returncode


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
