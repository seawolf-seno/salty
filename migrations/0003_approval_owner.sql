-- Who each approval item and agent run belongs to (privacy review of pacifica-tools, 2026-12-18).
-- Without an owner, any staff member could list or decide another teacher's drafts.

alter table agent_run add column acting_for_person_id uuid references person(id);  -- the human the run acts for
alter table approval_item add column owner_person_id uuid references person(id);   -- only this person may see or decide it

-- Existing rows (fixtures, dev runs) have no owner; new items must have one.
alter table approval_item add constraint approval_item_owner_required
  check (owner_person_id is not null) not valid;

-- Only the owner decides their item.
create function check_approval_decider() returns trigger language plpgsql as $$
begin
  if new.status <> 'pending' and new.decided_by is distinct from new.owner_person_id then
    raise exception 'only the owner of an approval item may decide it';
  end if;
  return new;
end $$;
create trigger approval_item_decider before insert or update on approval_item
  for each row execute function check_approval_decider();

create index on approval_item (owner_person_id, status);
