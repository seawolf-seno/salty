-- Beginning is a mastery level between Not yet and Developing; level descriptors are checked.
begin;
do $$
declare o uuid; s uuid := '5a000000-0000-4000-8000-000000000005'; t uuid := '7a000000-0000-4000-8000-000000000001';
begin
  if not ('not_yet'::mastery_level < 'beginning' and 'beginning'::mastery_level < 'developing') then
    raise exception 'FAILED: beginning is not between not_yet and developing';
  end if;
  raise notice 'ok: beginning sits between not_yet and developing';

  select id into o from objective limit 1;
  insert into mastery_check (student_person_id, objective_id, level, checked_by) values (s, o, 'beginning', t);
  if (select level from current_mastery where student_person_id = s and objective_id = o) <> 'beginning' then
    raise exception 'FAILED: beginning check not current';
  end if;
  raise notice 'ok: a teacher can record beginning';

  begin
    update objective set levels = '{"mastered": "x"}' where id = o;
    raise exception 'FAILED: unknown level key accepted';
  exception when check_violation then raise notice 'ok: unknown level key refused'; end;

  begin
    update objective set week = '2027-01-05' where id = o;
    raise exception 'FAILED: non-Monday week accepted';
  exception when check_violation then raise notice 'ok: week must be a Monday'; end;
end $$;
rollback;
