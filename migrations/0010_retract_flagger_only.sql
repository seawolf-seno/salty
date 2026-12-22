-- 0010: only the teacher who flagged a peer check may withdraw the strike (decided by Seno, 2026-12-21).
-- 0009 also let any teacher of the checker retract. Everything else about retraction is unchanged:
-- a note is required, the retraction is recorded (never deleted), the voided check stays voided,
-- and if the strike headed an incident the next attached strike takes over the count.
-- Flagging and retracting stay human-only: pacifica-tools never exposes either to a model.

create or replace function retract_peer_check_strike(p_strike uuid, p_note text) returns date
language plpgsql volatile security definer set search_path = public, pg_temp as $$
declare k peer_check_strike;
begin
  if not peer_check_judge_ok() or p_strike is null then
    raise exception 'strike retraction refused';
  end if;
  if p_note is null or btrim(p_note) = '' or length(p_note) > 2000 then
    raise exception 'a note (1 to 2000 characters) saying why is required';
  end if;
  select * into k from peer_check_strike where id = p_strike for update;
  if not found or k.flagged_by is distinct from current_person_id() then
    raise exception 'strike retraction refused';
  end if;
  if k.retracted_at is not null then
    raise exception 'this strike is already retracted';
  end if;
  update peer_check_strike set retracted_at = now(), retracted_by = current_person_id(), retract_note = btrim(p_note)
  where id = p_strike;
  return peer_check_suspended_until(k.checker_person_id, school_today());
end $$;

comment on function retract_peer_check_strike(uuid, text) is
  'Withdraw a strike made in error. Only the teacher who flagged it; a note is required; recorded, never deleted.';
