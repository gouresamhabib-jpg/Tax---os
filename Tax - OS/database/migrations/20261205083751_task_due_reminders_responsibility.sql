-- Route due reminders to the person currently responsible for the task stage.
-- A task awaiting review belongs to its active reviewer; other active tasks belong to the assignee.
begin;

create or replace function private.enqueue_task_due_notifications(
  p_force boolean default false
)
returns integer
language plpgsql
security definer
set search_path = pg_catalog, taxos_prototype, auth
as $function$
declare
  v_cairo_now timestamp without time zone := timezone('Africa/Cairo', now());
  v_cairo_today date := v_cairo_now::date;
  v_task record;
  v_notification_type text;
  v_dedupe_key text;
  v_inserted integer;
  v_total_inserted integer := 0;
begin
  if not coalesce(p_force, false)
     and extract(hour from v_cairo_now)::integer <> 8 then
    return 0;
  end if;

  for v_task in
    select
      task.id as work_item_id,
      task.firm_id,
      recipient.id as recipient_membership_id,
      recipient.user_id as recipient_user_id,
      task.title,
      client.display_name as client_name,
      task.priority,
      task.due_at,
      (task.due_at at time zone 'Africa/Cairo')::date as due_date
    from taxos_prototype.work_items as task
    join taxos_prototype.clients as client
      on client.firm_id = task.firm_id
     and client.id = task.client_id
     and client.archived_at is null
    join taxos_prototype.firm_memberships as recipient
      on recipient.firm_id = task.firm_id
     and recipient.id = case
       when task.status = 'ready_for_review'
         and exists (
           select 1
           from taxos_prototype.firm_memberships as reviewer
           where reviewer.firm_id = task.firm_id
             and reviewer.id = task.reviewer_membership_id
             and reviewer.status = 'active'
         )
       then task.reviewer_membership_id
       else task.assignee_membership_id
     end
     and recipient.status = 'active'
    where task.archived_at is null
      and task.status not in ('completed', 'cancelled')
      and task.due_at is not null
      and (task.due_at at time zone 'Africa/Cairo')::date <= v_cairo_today + 1
    order by task.firm_id, task.due_at, task.id
  loop
    v_notification_type := case
      when v_task.due_date = v_cairo_today then 'task_due_today'
      when v_task.due_date = v_cairo_today + 1 then 'task_due_soon'
      else 'task_overdue'
    end;

    -- Include the active responsible membership so a reassigned task can notify its new owner.
    v_dedupe_key := 'task:' || v_task.work_item_id::text
      || ':' || v_task.due_date::text
      || ':' || v_notification_type
      || ':' || v_task.recipient_membership_id::text;

    insert into taxos_prototype.notifications (
      firm_id,
      recipient_membership_id,
      recipient_user_id,
      notification_type,
      title,
      body,
      entity_id,
      metadata,
      dedupe_key
    )
    values (
      v_task.firm_id,
      v_task.recipient_membership_id,
      v_task.recipient_user_id,
      v_notification_type,
      v_task.title,
      coalesce(v_task.client_name, ''),
      v_task.work_item_id,
      jsonb_build_object(
        'priority', v_task.priority,
        'due_at', v_task.due_at,
        'due_date', v_task.due_date
      ),
      v_dedupe_key
    )
    on conflict (firm_id, dedupe_key)
      where dedupe_key is not null
      do nothing;

    get diagnostics v_inserted = row_count;
    v_total_inserted := v_total_inserted + v_inserted;
  end loop;

  return v_total_inserted;
end;
$function$;

revoke all on function private.enqueue_task_due_notifications(boolean)
  from public, anon, authenticated;

comment on function private.enqueue_task_due_notifications(boolean) is
  'Creates once-per-due-date reminders at 08:00 Africa/Cairo time for the active assignee, or active reviewer while a task awaits review.';

commit;
