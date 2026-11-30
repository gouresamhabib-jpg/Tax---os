-- Repair trigger functions after the firm authorization helpers were moved
-- from the exposed taxos_prototype schema into the private schema.
-- Do not recreate public RPC wrappers for these internal authorization helpers.

begin;

create or replace function taxos_prototype.validate_client_assignment()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog, taxos_prototype, auth
as $function$
begin
  if not private.is_active_firm_member(new.firm_id) then
    raise exception 'Caller is not an active member of this firm'
      using errcode = '42501';
  end if;

  if not private.is_firm_manager(new.firm_id) then
    raise exception 'Only owner, admin, or manager may change client assignments'
      using errcode = '42501';
  end if;

  if tg_op = 'INSERT' then
    if new.ended_at is not null or new.ended_by_membership_id is not null then
      raise exception 'A new assignment cannot start in an ended state'
        using errcode = '23514';
    end if;
    if not private.is_active_firm_membership(new.firm_id, new.member_id)
       or not private.is_active_firm_membership(new.firm_id, new.assigned_by_membership_id)
       or not exists (
         select 1 from taxos_prototype.firm_memberships as actor
         where actor.firm_id = new.firm_id
           and actor.id = new.assigned_by_membership_id
           and actor.user_id = auth.uid()
           and actor.status = 'active'
       ) then
      raise exception 'Assignee and assigning actor must be active members; actor must be the caller'
        using errcode = '23514';
    end if;
  else
    if new.ended_by_membership_id is not null
       and (
         not private.is_active_firm_membership(new.firm_id, new.ended_by_membership_id)
         or not exists (
           select 1 from taxos_prototype.firm_memberships as actor
           where actor.firm_id = new.firm_id
             and actor.id = new.ended_by_membership_id
             and actor.user_id = auth.uid()
             and actor.status = 'active'
         )
       ) then
      raise exception 'Ending actor must be the current active caller'
        using errcode = '23514';
    end if;
  end if;

  if tg_op = 'INSERT' and exists (
    select 1 from taxos_prototype.clients as client
    where client.firm_id = new.firm_id
      and client.id = new.client_id
      and client.archived_at is not null
  ) then
    raise exception 'Archived clients cannot receive new assignments'
      using errcode = '23514';
  end if;

  if tg_op = 'UPDATE' then
    if old.firm_id <> new.firm_id
       or old.client_id <> new.client_id
       or old.member_id <> new.member_id
       or old.assignment_role <> new.assignment_role
       or old.assigned_by_membership_id <> new.assigned_by_membership_id
       or old.assigned_at <> new.assigned_at then
      raise exception 'Assignment identity is immutable; close it and create a new assignment'
        using errcode = '23514';
    end if;
    if old.ended_at is not null then
      raise exception 'A closed assignment cannot be changed'
        using errcode = '23514';
    end if;
    if new.ended_at is not null then
      new.ended_at := now();
    end if;
  else
    new.assigned_at := now();
    new.created_at := now();
  end if;

  return new;
end;
$function$;

create or replace function taxos_prototype.validate_work_item()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog, taxos_prototype, auth
as $function$
declare
  assignment_changed boolean;
begin
  if not private.is_active_firm_member(new.firm_id) then
    raise exception 'Caller is not an active member of this firm'
      using errcode = '42501';
  end if;

  if tg_op = 'INSERT' then
    new.created_at := now();
    new.updated_at := now();
    if new.status = 'completed' then
      new.completed_at := now();
    else
      new.completed_at := null;
    end if;
    if not private.is_active_firm_membership(new.firm_id, new.assignee_membership_id)
       or not private.is_active_firm_membership(new.firm_id, new.created_by_membership_id)
       or not exists (
         select 1 from taxos_prototype.firm_memberships as actor
         where actor.firm_id = new.firm_id
           and actor.id = new.created_by_membership_id
           and actor.user_id = auth.uid()
           and actor.status = 'active'
       ) then
      raise exception 'Assignee must be active and creator must be the current active caller'
        using errcode = '23514';
    end if;
  else
    if not private.is_active_firm_membership(new.firm_id, new.assignee_membership_id) then
      raise exception 'New assignee must be an active member of this firm'
        using errcode = '23514';
    end if;
  end if;

  if new.updated_by_membership_id is null or not exists (
    select 1 from taxos_prototype.firm_memberships as actor
    where actor.firm_id = new.firm_id
      and actor.id = new.updated_by_membership_id
      and actor.user_id = auth.uid()
      and actor.status = 'active'
  ) then
    raise exception 'Updater must be the current active caller'
      using errcode = '23514';
  end if;

  if new.reviewer_membership_id is not null
     and not private.is_active_firm_membership(new.firm_id, new.reviewer_membership_id) then
    raise exception 'Reviewer must be an active member of this firm'
      using errcode = '23514';
  end if;

  if tg_op = 'INSERT' and exists (
    select 1 from taxos_prototype.clients as client
    where client.firm_id = new.firm_id
      and client.id = new.client_id
      and client.archived_at is not null
  ) then
    raise exception 'Archived clients cannot receive new work items'
      using errcode = '23514';
  end if;

  if tg_op = 'INSERT' then
    if not private.is_firm_manager(new.firm_id) then
      raise exception 'Only owner, admin, or manager may create and assign work items'
        using errcode = '42501';
    end if;
    return new;
  end if;

  if old.firm_id <> new.firm_id or old.client_id <> new.client_id
     or old.created_by_membership_id <> new.created_by_membership_id
     or old.created_at <> new.created_at then
    raise exception 'Work item tenant, client, creator, and creation time are immutable'
      using errcode = '23514';
  end if;

  assignment_changed :=
    old.assignee_membership_id is distinct from new.assignee_membership_id
    or old.reviewer_membership_id is distinct from new.reviewer_membership_id;

  if not private.is_firm_manager(new.firm_id)
     and (
       old.title is distinct from new.title
       or old.description is distinct from new.description
       or old.priority is distinct from new.priority
       or old.due_at is distinct from new.due_at
       or old.archived_at is distinct from new.archived_at
       or old.assignment_change_reason is distinct from new.assignment_change_reason
     ) then
    raise exception 'Only owner, admin, or manager may change task details, due date, priority, archive state, or assignment reason'
      using errcode = '42501';
  end if;

  if assignment_changed and not private.is_firm_manager(new.firm_id) then
    raise exception 'Only owner, admin, or manager may change task assignments'
      using errcode = '42501';
  end if;

  if new.status = 'completed' then
    if old.status is distinct from 'completed' then
      new.completed_at := now();
    else
      new.completed_at := old.completed_at;
    end if;
  else
    new.completed_at := null;
  end if;

  if not private.is_firm_manager(new.firm_id)
     and old.assignee_membership_id <> (
       select membership.id
       from taxos_prototype.firm_memberships as membership
       where membership.firm_id = new.firm_id
         and membership.user_id = auth.uid()
         and membership.status = 'active'
     )
     and old.reviewer_membership_id is distinct from (
       select membership.id
       from taxos_prototype.firm_memberships as membership
       where membership.firm_id = new.firm_id
         and membership.user_id = auth.uid()
         and membership.status = 'active'
     ) then
    raise exception 'Only the assignee, reviewer, or a manager may update this work item'
      using errcode = '42501';
  end if;

  return new;
end;
$function$;

commit;
