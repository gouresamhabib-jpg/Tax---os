-- Allow client profile edits through the authenticated Data API while retaining firm-scoped RLS.
grant usage on schema taxos_prototype to authenticated;
grant update on table taxos_prototype.clients to authenticated;

-- Link one setup task to each client tax obligation.
alter table taxos_prototype.work_items
  add column if not exists client_tax_obligation_id uuid;

do $$
begin
  if not exists (
    select 1 from pg_constraint
    where conname = 'work_items_client_tax_obligation_fk'
      and conrelid = 'taxos_prototype.work_items'::regclass
  ) then
    alter table taxos_prototype.work_items
      add constraint work_items_client_tax_obligation_fk
      foreign key (client_tax_obligation_id)
      references taxos_prototype.client_tax_obligations(id)
      on delete restrict;
  end if;
end $$;

create unique index if not exists work_items_one_task_per_client_obligation
  on taxos_prototype.work_items (firm_id, client_tax_obligation_id)
  where client_tax_obligation_id is not null;

create or replace function taxos_prototype.create_obligation_work_item()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog, taxos_prototype, private, auth
as $function$
declare
  v_client_name text;
  v_obligation_name text;
  v_assignee_id uuid;
begin
  if not new.is_active then
    return new;
  end if;

  if tg_op = 'UPDATE' and old.is_active then
    return new;
  end if;

  select c.display_name, o.name_ar
    into v_client_name, v_obligation_name
  from taxos_prototype.clients c
  join taxos_prototype.tax_obligation_catalog o on o.id = new.obligation_id
  where c.firm_id = new.firm_id and c.id = new.client_id;

  select a.member_id
    into v_assignee_id
  from taxos_prototype.client_assignments a
  join taxos_prototype.firm_memberships m
    on m.firm_id = a.firm_id and m.id = a.member_id and m.status = 'active'
  where a.firm_id = new.firm_id
    and a.client_id = new.client_id
    and a.ended_at is null
  order by case a.assignment_role when 'primary' then 0 else 1 end, a.assigned_at
  limit 1;

  -- If the client has no active responsible member yet, the person who added
  -- the obligation receives the setup task rather than leaving it unassigned.
  v_assignee_id := coalesce(v_assignee_id, new.created_by_membership_id);

  insert into taxos_prototype.work_items (
    firm_id, client_id, client_tax_obligation_id,
    title, description, status, priority,
    assignee_membership_id, reviewer_membership_id,
    created_by_membership_id, updated_by_membership_id, due_at
  )
  values (
    new.firm_id, new.client_id, new.id,
    format('بدء متابعة الالتزام: %s', coalesce(v_obligation_name, 'التزام ضريبي')),
    format('تم إنشاء هذه المهمة تلقائيًا عند ربط الالتزام بالعميل "%s". أنشئ فترة إقرار مستقلة لكل فترة ضريبية وحدد تاريخ الاستحقاق بعد التحقق منه.', coalesce(v_client_name, '')),
    'todo', 'normal',
    v_assignee_id, null,
    new.created_by_membership_id, new.created_by_membership_id, null
  )
  on conflict (firm_id, client_tax_obligation_id)
    where client_tax_obligation_id is not null
  do nothing;

  return new;
end;
$function$;

revoke all on function taxos_prototype.create_obligation_work_item() from public, anon, authenticated;

drop trigger if exists client_tax_obligations_create_work_item on taxos_prototype.client_tax_obligations;
create trigger client_tax_obligations_create_work_item
after insert or update of is_active on taxos_prototype.client_tax_obligations
for each row execute function taxos_prototype.create_obligation_work_item();
