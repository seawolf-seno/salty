-- School calendar (migration 0007): school_day(), teaching_week, guards and access.
-- Uses its own invented school year (2030-31) inside a rolled-back transaction; the importer and
-- the fictional schedule.toml are tested in tests/import_calendar.sh.
\set ON_ERROR_STOP on
begin;

create function pg_temp.check(ok boolean, what text) returns void language plpgsql as $$
begin
  if ok is distinct from true then raise exception 'FAILED: %', what; end if;
  raise notice 'ok: %', what;
end $$;

-- One school_day() field as text: meets|letter|off_label|in_year.
create function pg_temp.day(d date) returns text language sql as $$
  select concat_ws('|', meets::text, coalesce(letter, '-'), coalesce(off_label, '-'), (school_year_id is not null)::text)
  from school_day(d)
$$;

-- Invented year: Tue 2030-08-20 to Fri 2031-05-30.
insert into school_year (id, label, starts_on, ends_on)
values ('3a000000-0000-4000-8000-0000000000c1', 'test-2030-31', '2030-08-20', '2031-05-30');
insert into school_block values
  ('3a000000-0000-4000-8000-0000000000c1', 1, '08:00', '09:25'),
  ('3a000000-0000-4000-8000-0000000000c1', 2, '09:35', '11:00');
insert into school_friday values
  ('3a000000-0000-4000-8000-0000000000c1', '2030-08-23', 'A'),
  ('3a000000-0000-4000-8000-0000000000c1', '2030-08-30', 'B');
insert into school_day_off (school_year_id, starts_on, ends_on, label) values
  ('3a000000-0000-4000-8000-0000000000c1', '2030-09-02', '2030-09-02', 'No school: Test Day'),
  ('3a000000-0000-4000-8000-0000000000c1', '2030-11-25', '2030-11-29', 'Test Break');

select pg_temp.check(pg_temp.day('2030-08-21') = 'true|A|-|true', 'a Wednesday is an A day');
select pg_temp.check(pg_temp.day('2030-08-20') = 'true|B|-|true', 'the first day (a Tuesday) is a B day');
select pg_temp.check(pg_temp.day('2030-08-23') = 'true|A|-|true'
                 and pg_temp.day('2030-08-30') = 'true|B|-|true', 'Fridays alternate from school_friday');
select pg_temp.check(pg_temp.day('2030-09-06') = 'true|-|-|true', 'a school Friday with no letter meets, letter unknown');
select pg_temp.check(pg_temp.day('2030-08-24') = 'false|-|-|true', 'a Saturday does not meet');
select pg_temp.check(pg_temp.day('2030-09-02') = 'false|-|No school: Test Day|true', 'a single day off');
select pg_temp.check(pg_temp.day('2030-11-25') = 'false|-|Test Break|true'
                 and pg_temp.day('2030-11-29') = 'false|-|Test Break|true'
                 and pg_temp.day('2030-12-02') = 'true|A|-|true', 'a multi-day break, ends inclusive');
select pg_temp.check(pg_temp.day('2030-08-19') = 'false|-|-|false', 'the day before first_day is outside the year');
select pg_temp.check(pg_temp.day('2031-06-02') = 'false|-|-|false', 'after last_day is outside the year');

select pg_temp.check((select count(*) from teaching_week
                      where school_year_id = '3a000000-0000-4000-8000-0000000000c1' and week_of = '2030-11-25') = 0,
                     'a week-long break is not a teaching week');
select pg_temp.check((select school_days || '|' || monday_meets::text from teaching_week
                      where school_year_id = '3a000000-0000-4000-8000-0000000000c1' and week_of = '2030-09-02') = '4|false',
                     'a week with its Monday off is a teaching week with monday_meets false');
select pg_temp.check((select school_days from teaching_week
                      where school_year_id = '3a000000-0000-4000-8000-0000000000c1' and week_of = '2030-08-19') = 4,
                     'the first week counts from first_day, dated by its Monday');

-- Guards.
do $$ begin
  insert into school_year (label, starts_on, ends_on) values ('test-overlap', '2031-05-01', '2031-07-01');
  raise exception 'FAILED: overlapping school year accepted';
exception when exclusion_violation then raise notice 'ok: overlapping school years refused'; end $$;
do $$ begin
  insert into school_friday values ('3a000000-0000-4000-8000-0000000000c1', '2030-08-22', 'A');
  raise exception 'FAILED: Friday letter on a Thursday accepted';
exception when check_violation then raise notice 'ok: a Friday letter must be on a Friday'; end $$;
do $$ begin
  update school_year set b_days = '{1,2}' where id = '3a000000-0000-4000-8000-0000000000c1';
  raise exception 'FAILED: weekday in both a_days and b_days accepted';
exception when check_violation then raise notice 'ok: a weekday cannot be both A and B'; end $$;
do $$ begin
  insert into school_day_off (school_year_id, starts_on, ends_on, label)
  values ('3a000000-0000-4000-8000-0000000000c1', '2030-10-02', '2030-10-01', 'Backwards');
  raise exception 'FAILED: day off ending before it starts accepted';
exception when check_violation then raise notice 'ok: a day off cannot end before it starts'; end $$;

-- Access: every tools role reads the calendar; none writes it.
do $$
declare r text; n int; l text;
begin
  foreach r in array array['salty_tools_teacher', 'salty_tools_student', 'salty_agent'] loop
    execute format('set local role %I', r);
    perform set_config('salty.person_id', '5a000000-0000-4000-8000-000000000004', true);
    select count(*) into n from school_block where school_year_id = '3a000000-0000-4000-8000-0000000000c1';
    select letter into l from school_day('2030-08-21');
    if n <> 2 or l is distinct from 'A' then raise exception 'FAILED: % cannot read the calendar', r; end if;
    perform count(*) from teaching_week;
    execute 'reset role';
    raise notice 'ok: % reads bells, school_day and teaching_week', r;
    begin
      execute format('set local role %I', r);
      insert into school_day_off (school_year_id, starts_on, ends_on, label)
      values ('3a000000-0000-4000-8000-0000000000c1', '2030-10-01', '2030-10-01', 'Sneaky');
      execute 'reset role';
      raise exception 'FAILED: % wrote a day off', r;
    exception when insufficient_privilege then raise notice 'ok: % cannot write the calendar', r; end;
    begin
      execute format('set local role %I', r);
      update school_year set ends_on = '2031-06-30';
      execute 'reset role';
      raise exception 'FAILED: % changed a school year', r;
    exception when insufficient_privilege then raise notice 'ok: % cannot change a school year', r; end;
  end loop;
end $$;

rollback;
