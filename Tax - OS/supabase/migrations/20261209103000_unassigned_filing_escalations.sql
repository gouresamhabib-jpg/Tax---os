-- Escalate filing periods that are due soon or overdue but have no assignee.
begin;

alter table taxos_prototype.notifications
  drop constraint if exists notifications_notification_type_check;

alter table taxos_prototype.notifications
  add constraint notifications_notification_type_check
  check (notification_type = any (array[
    'task_assigned','task_reassigned','task_review_assigned','task_review_reassigned',
    'task_due_today','task_due_soon','task_overdue',
    'task_review_submitted','task_review_returned','task_review_approved',
    'filing_due_today','filing_due_soon','filing_overdue',
    'filing_unassigned_due_today','filing_unassigned_due_soon','filing_unassigned_overdue'
  ]));

create or replace function private.enqueue_unassigned_filing_escalations(
  p_force boolean default false
)
returns integer
language plpgsql
security definer
set search_path = pg_catalog, taxos_prototype, auth
as $function$
declare
  v_cairo_now timestamp without time zone := timezone('Africa/Cairo', now());
  v_today date := v_cairo_now::date;
  v_row record;
  v_type text;
  v_key text;
  v_inserted integer;
  v_total integer := 0;
begin
  if not coalesce(p_force, false)
     and extract(hour from v_cairo_now)::integer <> 8 then
    return 0;
  end if;

  for v_row in
    select
      p.id as period_id,
      p.firm_id,
      p.period_start,
      p.period_end,
      p.due_date,
      c.display_name as client_name,
      coalesce(o.name_ar, o.name_en, 'التزام ضريبي') as obligation_name,
      manager.id as recipient_membership_id,
      manager.user_id as recipient_user_id
    from taxos_prototype.tax_filing_periods p
    join taxos_prototype.clients c
      on c.firm_id = p.firm_id and c.id = p.client_id
      and c.archived_at is null
    join taxos_prototype.client_tax_obligations co
      on co.firm_id = p.firm_id and co.id = p.client_tax_obligation_id
      and co.is_active = true
    join taxos_prototype.tax_obligation_catalog o
      on o.id = co.obligation_id
    join taxos_prototype.firm_memberships manager
      on manager.firm_id = p.firm_id
      and manager.status = 'active'
      and manager.role in ('owner','admin','manager')
    where p.assignee_membership_id is null
      and p.status not in ('filed','paid','closed')
      and p.due_date is not null
      and p.due_date <= v_today + 1
    order by p.firm_id, p.due_date, p.id, manager.id
  loop
    v_type := case
      when v_row.due_date = v_today then 'filing_unassigned_due_today'
      when v_row.due_date = v_today + 1 then 'filing_unassigned_due_soon'
      else 'filing_unassigned_overdue'
    end;

    v_key := 'unassigned-filing:' || v_row.period_id::text
      || ':' || v_row.due_date::text
      || ':' || v_type
      || ':' || v_row.recipient_membership_id::text;

    insert into taxos_prototype.notifications (
      firm_id, recipient_membership_id, recipient_user_id,
      notification_type, title, body, entity_type, entity_id, metadata, dedupe_key
    ) values (
      v_row.firm_id, v_row.recipient_membership_id, v_row.recipient_user_id,
      v_type, v_row.obligation_name, v_row.client_name,
      'tax_filing_period', v_row.period_id,
      jsonb_build_object(
        'period_start', v_row.period_start,
        'period_end', v_row.period_end,
        'due_date', v_row.due_date,
        'client_name', v_row.client_name,
        'requires_assignment', true
      ),
      v_key
    )
    on conflict (firm_id, dedupe_key)
      where dedupe_key is not null
      do nothing;

    get diagnostics v_inserted = row_count;
    v_total := v_total + v_inserted;
  end loop;

  return v_total;
end;
$function$;

revoke all on function private.enqueue_unassigned_filing_escalations(boolean)
  from public, anon, authenticated;

select cron.schedule(
  'taxos-unassigned-filing-escalations',
  '0 * * * *',
  'select private.enqueue_unassigned_filing_escalations();'
);

comment on function private.enqueue_unassigned_filing_escalations(boolean) is
  'At 08:00 Africa/Cairo, alerts active office owners/admins/managers about open filing periods due today, tomorrow or overdue that have no assignee.';

commit;
