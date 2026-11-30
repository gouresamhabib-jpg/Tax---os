-- Link each filing period to one canonical office task.
-- The filing workflow remains the source of truth for filing status.
-- Linked work items are generated/updated by a database trigger.

begin;

alter table taxos_prototype.tax_filing_periods
  add constraint tax_filing_periods_firm_id_id_unique unique (firm_id, id),
  add constraint tax_filing_periods_assignee_required
    check (assignee_membership_id is not null);

alter table taxos_prototype.work_items
  add column tax_filing_period_id uuid,
  add constraint work_items_filing_period_fk
    foreign key (firm_id, tax_filing_period_id)
    references taxos_prototype.tax_filing_periods (firm_id, id)
    on delete restrict,
  add constraint work_items_one_task_per_filing_period
    unique (firm_id, tax_filing_period_id);

alter table taxos_prototype.work_items
  drop constraint work_items_status_check,
  add constraint work_items_status_check
    check (status in ('todo', 'in_progress', 'ready_for_review', 'blocked', 'completed', 'cancelled'));

-- Preserve historical filing periods whose assignee and reviewer were set to
-- the same member before the stricter filing dialog was introduced. New filing
-- periods are checked by the trigger below; linked legacy tasks remain valid.
alter table taxos_prototype.work_items
  drop constraint work_items_distinct_assignee_reviewer_check,
  add constraint work_items_distinct_assignee_reviewer_check
    check (reviewer_membership_id is null
      or reviewer_membership_id <> assignee_membership_id
      or tax_filing_period_id is not null);

create index work_items_filing_period_idx
  on taxos_prototype.work_items (firm_id, tax_filing_period_id)
  where tax_filing_period_id is not null;

create or replace function taxos_prototype.sync_filing_period_work_item()
returns trigger
language plpgsql
security invoker
set search_path = pg_catalog, taxos_prototype, auth
as $$
declare
  v_client_name text;
  v_obligation_name text;
  v_title text;
  v_task_status text;
  v_due_at timestamptz;
  v_work_item_id uuid;
  v_previous_sync_flag text;
begin
  if new.assignee_membership_id is null then
    raise exception 'A filing period must have an assigned accountant before it can be saved'
      using errcode = '23514';
  end if;

  if new.reviewer_membership_id is not null
     and new.reviewer_membership_id = new.assignee_membership_id then
    if tg_op = 'INSERT' then
      raise exception 'The reviewer must be different from the assigned accountant'
        using errcode = '23514';
    elsif old.reviewer_membership_id is distinct from new.reviewer_membership_id
       or old.assignee_membership_id is distinct from new.assignee_membership_id then
      raise exception 'The reviewer must be different from the assigned accountant'
        using errcode = '23514';
    end if;
  end if;

  select c.display_name, o.name_ar
    into v_client_name, v_obligation_name
  from taxos_prototype.clients c
  join taxos_prototype.client_tax_obligations co
    on co.firm_id = c.firm_id and co.client_id = c.id
  join taxos_prototype.tax_obligation_catalog o
    on o.id = co.obligation_id
  where c.firm_id = new.firm_id
    and c.id = new.client_id
    and co.id = new.client_tax_obligation_id;

  v_title := format(
    'إعداد %s — %s إلى %s',
    coalesce(v_obligation_name, 'الإقرار الضريبي'),
    to_char(new.period_start, 'YYYY-MM-DD'),
    to_char(new.period_end, 'YYYY-MM-DD')
  );

  v_task_status := case new.status
    when 'not_started' then 'todo'
    when 'in_progress' then 'in_progress'
    when 'ready_for_review' then 'ready_for_review'
    when 'filed' then 'completed'
    when 'paid' then 'completed'
    when 'closed' then 'completed'
    else 'in_progress'
  end;

  v_due_at := case
    when new.due_date is null then null
    else new.due_date::timestamp at time zone 'UTC'
  end;

  -- Serialize creation/update for this filing period. Avoid INSERT .. ON CONFLICT
  -- here because PostgreSQL runs BEFORE INSERT validation triggers even on conflict,
  -- which would incorrectly re-check the original creator on later assignee updates.
  perform pg_advisory_xact_lock(
    hashtextextended(new.firm_id::text || ':' || new.id::text, 0)
  );

  select wi.id
    into v_work_item_id
  from taxos_prototype.work_items wi
  where wi.firm_id = new.firm_id
    and wi.tax_filing_period_id = new.id;

  if v_work_item_id is null then
    insert into taxos_prototype.work_items (
      firm_id, client_id, title, description, status, priority,
      assignee_membership_id, reviewer_membership_id,
      created_by_membership_id, updated_by_membership_id,
      due_at, tax_filing_period_id
    )
    values (
      new.firm_id, new.client_id, v_title,
      format('مهمة مرتبطة بفترة الإقرار من %s إلى %s.', new.period_start, new.period_end),
      v_task_status, 'normal',
      new.assignee_membership_id, new.reviewer_membership_id,
      new.created_by_membership_id, new.updated_by_membership_id,
      v_due_at, new.id
    );
  else
    v_previous_sync_flag := current_setting('taxos.syncing_filing_period', true);
    perform set_config('taxos.syncing_filing_period', 'on', true);
    update taxos_prototype.work_items
    set
      title = v_title,
      description = format('مهمة مرتبطة بفترة الإقرار من %s إلى %s.', new.period_start, new.period_end),
      status = v_task_status,
      assignee_membership_id = new.assignee_membership_id,
      reviewer_membership_id = new.reviewer_membership_id,
      due_at = v_due_at,
      updated_by_membership_id = new.updated_by_membership_id
    where firm_id = new.firm_id
      and id = v_work_item_id;
    perform set_config('taxos.syncing_filing_period', coalesce(v_previous_sync_flag, ''), true);
  end if;

  return new;
end;
$$;

create or replace function taxos_prototype.guard_linked_work_item_changes()
returns trigger
language plpgsql
security invoker
set search_path = pg_catalog, taxos_prototype
as $$
begin
  if old.tax_filing_period_id is not null
     and current_setting('taxos.syncing_filing_period', true) is distinct from 'on'
     and (
       new.title is distinct from old.title
       or new.description is distinct from old.description
       or new.status is distinct from old.status
       or new.assignee_membership_id is distinct from old.assignee_membership_id
       or new.reviewer_membership_id is distinct from old.reviewer_membership_id
       or new.due_at is distinct from old.due_at
       or new.archived_at is distinct from old.archived_at
     ) then
    raise exception 'Update a filing-linked task through the filing workflow'
      using errcode = '23514';
  end if;

  return new;
end;
$$;

revoke all on function taxos_prototype.guard_linked_work_item_changes() from public, anon, authenticated;

create trigger work_items_guard_linked_filing_changes
before update of title, description, status, assignee_membership_id,
  reviewer_membership_id, due_at, archived_at
on taxos_prototype.work_items
for each row
execute function taxos_prototype.guard_linked_work_item_changes();

revoke all on function taxos_prototype.sync_filing_period_work_item() from public, anon, authenticated;

create trigger tax_filing_periods_sync_work_item
after insert or update of
  client_id, client_tax_obligation_id, period_start, period_end, due_date,
  status, assignee_membership_id, reviewer_membership_id, updated_by_membership_id
on taxos_prototype.tax_filing_periods
for each row
execute function taxos_prototype.sync_filing_period_work_item();

comment on column taxos_prototype.work_items.tax_filing_period_id is
  'Unique link to the filing period that generated this work item; filing workflow owns its status.';

commit;
