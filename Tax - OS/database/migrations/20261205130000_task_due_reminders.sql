-- Scheduled, deduplicated due-today, due-soon, and overdue task reminders.
begin;

create extension if not exists pg_cron with schema pg_catalog;

grant usage on schema cron to postgres;
grant all privileges on all tables in schema cron to postgres;

alter table taxos_prototype.notifications
  add column if not exists dedupe_key text;

create unique index if not exists notifications_firm_dedupe_key_uidx
  on taxos_prototype.notifications (firm_id, dedupe_key)
  where dedupe_key is not null;

alter table taxos_prototype.notifications
  drop constraint if exists notifications_notification_type_check;

alter table taxos_prototype.notifications
  add constraint notifications_notification_type_check
  check (
    notification_type in (
      'task_assigned',
      'task_reassigned',
      'task_review_assigned',
      'task_review_reassigned',
      'task_due_today',
      'task_due_soon',
      'task_overdue'
    )
  );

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
  -- The scheduler runs hourly in UTC; this guard makes reminders fire at 08:00 Cairo time,
  -- including when Egypt changes its daylight-saving offset.
  if not coalesce(p_force, false)
     and extract(hour from v_cairo_now)::integer <> 8 then
    return 0;
  end if;

  for v_task in
    select
      task.id as work_item_id,
      task.firm_id,
      task.assignee_membership_id,
      membership.user_id as recipient_user_id,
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
    join taxos_prototype.firm_memberships as membership
      on membership.firm_id = task.firm_id
     and membership.id = task.assignee_membership_id
     and membership.status = 'active'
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

    v_dedupe_key := 'task:' || v_task.work_item_id::text
      || ':' || v_task.due_date::text
      || ':' || v_notification_type;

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
      v_task.assignee_membership_id,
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

select cron.schedule(
  'taxos-task-due-notifications',
  '0 * * * *',
  'select private.enqueue_task_due_notifications();'
);

comment on column taxos_prototype.notifications.dedupe_key is
  'Optional firm-scoped idempotency key for scheduled notifications.';
comment on function private.enqueue_task_due_notifications(boolean) is
  'Creates once-per-due-date reminders for active assignees at 08:00 Africa/Cairo time.';

commit;
