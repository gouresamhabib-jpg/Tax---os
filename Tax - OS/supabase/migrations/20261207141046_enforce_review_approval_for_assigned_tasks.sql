create or replace function private.guard_work_item_review_completion()
returns trigger
language plpgsql
security invoker
set search_path to pg_catalog, taxos_prototype, private, auth
as $function$
begin
  if old.status is distinct from 'completed'
     and new.status = 'completed'
     and new.reviewer_membership_id is not null
     and not private.is_firm_manager(new.firm_id)
     and current_setting('taxos.review_work_item_decision', true) is distinct from 'on' then
    raise exception 'Tasks with an assigned reviewer must be approved through the review action'
      using errcode = '42501';
  end if;
  return new;
end;
$function$;

create trigger a_work_items_require_review_approval
  before update of status on taxos_prototype.work_items
  for each row
  execute function private.guard_work_item_review_completion();

create or replace function taxos_prototype.review_work_item(
  p_work_item_id uuid,
  p_decision text,
  p_comment text default null
)
returns void
language plpgsql
security definer
set search_path to pg_catalog, taxos_prototype, private, auth
as $function$
declare
  v_actor_membership_id uuid;
  v_task taxos_prototype.work_items%rowtype;
  v_comment text := nullif(btrim(coalesce(p_comment, '')), '');
begin
  if auth.uid() is null then
    raise exception 'Authentication required' using errcode = '42501';
  end if;

  if p_decision not in ('approved', 'returned') then
    raise exception 'Decision must be approved or returned' using errcode = '22023';
  end if;

  if p_decision = 'returned' and v_comment is null then
    raise exception 'A return reason is required' using errcode = '22023';
  end if;

  select m.id into v_actor_membership_id
  from taxos_prototype.firm_memberships m
  where m.user_id = auth.uid()
    and m.status = 'active'
    and exists (
      select 1 from taxos_prototype.work_items wi
      where wi.id = p_work_item_id and wi.firm_id = m.firm_id
    )
  limit 1;

  if v_actor_membership_id is null then
    raise exception 'Active firm membership not found for this task' using errcode = '42501';
  end if;

  select wi.* into v_task
  from taxos_prototype.work_items wi
  where wi.id = p_work_item_id
    and wi.firm_id = (
      select m.firm_id from taxos_prototype.firm_memberships m
      where m.id = v_actor_membership_id
    )
  for update;

  if not found then
    raise exception 'Task not found' using errcode = 'P0002';
  end if;

  if v_task.status <> 'ready_for_review' then
    raise exception 'Only tasks waiting for review can be approved or returned' using errcode = '22023';
  end if;

  if not private.is_firm_manager(v_task.firm_id)
     and v_task.reviewer_membership_id is distinct from v_actor_membership_id then
    raise exception 'Only the assigned reviewer or a manager can review this task' using errcode = '42501';
  end if;

  perform pg_catalog.set_config('taxos.review_work_item_decision', 'on', true);

  update taxos_prototype.work_items
  set status = case when p_decision = 'approved' then 'completed' else 'in_progress' end,
      updated_by_membership_id = v_actor_membership_id
  where id = p_work_item_id and firm_id = v_task.firm_id;

  insert into taxos_prototype.work_item_review_events
    (firm_id, work_item_id, action, comment, actor_membership_id)
  values
    (v_task.firm_id, v_task.id, p_decision, v_comment, v_actor_membership_id);
end;
$function$;

revoke all on function taxos_prototype.review_work_item(uuid, text, text) from public, anon;
grant execute on function taxos_prototype.review_work_item(uuid, text, text) to authenticated;
