-- Scheduled, deduplicated reminders for tax filing periods.
begin;

alter table taxos_prototype.notifications
  drop constraint if exists notifications_notification_type_check;

alter table taxos_prototype.notifications
  add constraint notifications_notification_type_check
  check (notification_type = any (array[
    'task_assigned','task_reassigned','task_review_assigned','task_review_reassigned',
    'task_due_today','task_due_soon','task_overdue',
    'task_review_submitted','task_review_returned','task_review_approved',
    'filing_due_today','filing_due_soon','filing_overdue'
  ]));

create or replace function private.enqueue_tax_filing_due_notifications(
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
  v_period record;
  v_notification_type text;
  v_dedupe_key text;
  v_inserted integer;
  v_total_inserted integer := 0;
begin
  -- The hourly scheduler runs once daily at 08:00 Cairo time, including DST changes.
  if not coalesce(p_force, false)
     and extract(hour from v_cairo_now)::integer <> 8 then
    return 0;
  end if;

  for v_period in
    select
      period.id as filing_period_id,
      period.firm_id,
      recipient.id as recipient_membership_id,
      recipient.user_id as recipient_user_id,
      client.display_name as client_name,
      coalesce(obligation.name_ar, obligation.name_en, 'التزام ضريبي') as obligation_name,
      period.period_start,
      period.period_end,
      period.due_date
    from taxos_prototype.tax_filing_periods as period
    join taxos_prototype.clients as client
      on client.firm_id = period.firm_id
     and client.id = period.client_id
     and client.archived_at is null
    join taxos_prototype.client_tax_obligations as client_obligation
      on client_obligation.firm_id = period.firm_id
     and client_obligation.id = period.client_tax_obligation_id
    join taxos_prototype.tax_obligation_catalog as obligation
      on obligation.id = client_obligation.obligation_id
    join taxos_prototype.firm_memberships as recipient
      on recipient.firm_id = period.firm_id
     and recipient.id = case
       when period.status = 'ready_for_review'
         and exists (
           select 1
           from taxos_prototype.firm_memberships as reviewer
           where reviewer.firm_id = period.firm_id
             and reviewer.id = period.reviewer_membership_id
             and reviewer.status = 'active'
         )
       then period.reviewer_membership_id
       else period.assignee_membership_id
     end
     and recipient.status = 'active'
    where period.status not in ('filed', 'paid', 'closed')
      and period.due_date is not null
      and period.due_date <= v_cairo_today + 1
    order by period.firm_id, period.due_date, period.id
  loop
    v_notification_type := case
      when v_period.due_date = v_cairo_today then 'filing_due_today'
      when v_period.due_date = v_cairo_today + 1 then 'filing_due_soon'
      else 'filing_overdue'
    end;

    v_dedupe_key := 'filing:' || v_period.filing_period_id::text
      || ':' || v_period.due_date::text
      || ':' || v_notification_type
      || ':' || v_period.recipient_membership_id::text;

    insert into taxos_prototype.notifications (
      firm_id,
      recipient_membership_id,
      recipient_user_id,
      notification_type,
      title,
      body,
      entity_type,
      entity_id,
      metadata,
      dedupe_key
    )
    values (
      v_period.firm_id,
      v_period.recipient_membership_id,
      v_period.recipient_user_id,
      v_notification_type,
      v_period.obligation_name,
      v_period.client_name,
      'tax_filing_period',
      v_period.filing_period_id,
      jsonb_build_object(
        'period_start', v_period.period_start,
        'period_end', v_period.period_end,
        'due_date', v_period.due_date,
        'client_name', v_period.client_name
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

revoke all on function private.enqueue_tax_filing_due_notifications(boolean)
  from public, anon, authenticated;

select cron.schedule(
  'taxos-filing-due-notifications',
  '0 * * * *',
  'select private.enqueue_tax_filing_due_notifications();'
);

comment on function private.enqueue_tax_filing_due_notifications(boolean) is
  'Creates once-per-due-date filing reminders at 08:00 Africa/Cairo time for the active assignee, or active reviewer while a filing period awaits review.';

commit;
