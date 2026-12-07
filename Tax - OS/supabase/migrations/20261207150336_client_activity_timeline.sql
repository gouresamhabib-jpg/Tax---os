create table if not exists taxos_prototype.client_activity_events (
  id uuid primary key default gen_random_uuid(),
  firm_id uuid not null,
  client_id uuid not null,
  event_type text not null,
  title_ar text not null,
  title_en text not null,
  description text,
  actor_membership_id uuid,
  entity_table text,
  entity_id uuid,
  metadata jsonb not null default '{}'::jsonb,
  occurred_at timestamptz not null default now(),
  constraint client_activity_events_client_fk foreign key (firm_id, client_id)
    references taxos_prototype.clients (firm_id, id) on delete restrict,
  constraint client_activity_events_actor_fk foreign key (firm_id, actor_membership_id)
    references taxos_prototype.firm_memberships (firm_id, id) on delete restrict
);
create index if not exists client_activity_events_timeline_idx
  on taxos_prototype.client_activity_events (firm_id, client_id, occurred_at desc);
alter table taxos_prototype.client_activity_events enable row level security;
create policy client_activity_events_select_member on taxos_prototype.client_activity_events
  for select to authenticated using (private.is_active_firm_member(firm_id));
revoke all on taxos_prototype.client_activity_events from anon, authenticated;
grant select on taxos_prototype.client_activity_events to authenticated;

create or replace function private.insert_client_activity(
  p_firm_id uuid,p_client_id uuid,p_event_type text,p_title_ar text,p_title_en text,
  p_description text default null,p_actor_membership_id uuid default null,
  p_entity_table text default null,p_entity_id uuid default null,
  p_metadata jsonb default '{}'::jsonb,p_occurred_at timestamptz default now()
) returns void language plpgsql security definer
set search_path = pg_catalog, taxos_prototype, private as $$
begin
  if p_client_id is null or not exists (
    select 1 from taxos_prototype.clients c where c.id=p_client_id and c.firm_id=p_firm_id
  ) then return; end if;
  insert into taxos_prototype.client_activity_events
    (firm_id,client_id,event_type,title_ar,title_en,description,actor_membership_id,
     entity_table,entity_id,metadata,occurred_at)
  values (p_firm_id,p_client_id,p_event_type,p_title_ar,p_title_en,p_description,
    case when exists (select 1 from taxos_prototype.firm_memberships m
      where m.firm_id=p_firm_id and m.id=p_actor_membership_id)
      then p_actor_membership_id else null end,
    p_entity_table,p_entity_id,coalesce(p_metadata,'{}'::jsonb),coalesce(p_occurred_at,now()));
end; $$;
revoke all on function private.insert_client_activity(uuid,uuid,text,text,text,text,uuid,text,uuid,jsonb,timestamptz)
  from public,anon,authenticated;

create or replace function private.audit_client_activity()
returns trigger language plpgsql security definer
set search_path = pg_catalog, taxos_prototype, private, auth as $$
declare v_actor uuid;
begin
  if tg_table_name='clients' then
    select m.id into v_actor from taxos_prototype.firm_memberships m
    where m.firm_id=new.firm_id and m.user_id=auth.uid() and m.status='active' limit 1;
    if tg_op='INSERT' then
      perform private.insert_client_activity(new.firm_id,new.id,'client_created',
        'تم إنشاء ملف العميل','Client profile created',null,v_actor,'clients',new.id,
        jsonb_build_object('display_name',new.display_name),new.created_at);
    elsif row(new.display_name,new.legal_name,new.client_type,new.legal_form,
      new.investment_authority,new.commercial_register_number,new.business_activity,
      new.address,new.email,new.phone,new.notes)
      is distinct from row(old.display_name,old.legal_name,old.client_type,old.legal_form,
      old.investment_authority,old.commercial_register_number,old.business_activity,
      old.address,old.email,old.phone,old.notes) then
      perform private.insert_client_activity(new.firm_id,new.id,'client_updated',
        'تم تعديل بيانات العميل','Client details updated',null,v_actor,'clients',new.id,
        jsonb_build_object('updated_fields',jsonb_strip_nulls(jsonb_build_object(
          'name',case when old.display_name is distinct from new.display_name then true end,
          'legal_details',case when row(old.legal_name,old.legal_form,old.client_type)
            is distinct from row(new.legal_name,new.legal_form,new.client_type) then true end,
          'tax_and_registry',case when row(old.commercial_register_number,old.investment_authority)
            is distinct from row(new.commercial_register_number,new.investment_authority) then true end,
          'contact',case when row(old.email,old.phone,old.address)
            is distinct from row(new.email,new.phone,new.address) then true end,
          'activity_or_notes',case when row(old.business_activity,old.notes)
            is distinct from row(new.business_activity,new.notes) then true end
        ))),new.updated_at);
    end if;
    return new;
  elsif tg_table_name='client_documents' then
    if tg_op='INSERT' then
      perform private.insert_client_activity(new.firm_id,new.client_id,'document_uploaded',
        'تم رفع مستند','Document uploaded',coalesce(new.title,new.original_file_name),
        new.uploaded_by_membership_id,'client_documents',new.id,
        jsonb_build_object('category',new.category),new.created_at);
    elsif old.archived_at is distinct from new.archived_at then
      select m.id into v_actor from taxos_prototype.firm_memberships m
      where m.firm_id=new.firm_id and m.user_id=auth.uid() and m.status='active' limit 1;
      perform private.insert_client_activity(new.firm_id,new.client_id,
        case when new.archived_at is null then 'document_restored' else 'document_archived' end,
        case when new.archived_at is null then 'تم استعادة مستند' else 'تمت أرشفة مستند' end,
        case when new.archived_at is null then 'Document restored' else 'Document archived' end,
        coalesce(new.title,new.original_file_name),v_actor,'client_documents',new.id,
        jsonb_build_object('category',new.category),now());
    elsif row(old.title,old.description,old.category,old.document_date,old.expires_on)
      is distinct from row(new.title,new.description,new.category,new.document_date,new.expires_on) then
      select m.id into v_actor from taxos_prototype.firm_memberships m
      where m.firm_id=new.firm_id and m.user_id=auth.uid() and m.status='active' limit 1;
      perform private.insert_client_activity(new.firm_id,new.client_id,'document_updated',
        'تم تعديل بيانات مستند','Document details updated',coalesce(new.title,new.original_file_name),
        v_actor,'client_documents',new.id,jsonb_build_object('category',new.category),new.updated_at);
    end if;
    return new;
  elsif tg_table_name='client_tax_obligations' then
    if tg_op='INSERT' then
      perform private.insert_client_activity(new.firm_id,new.client_id,'obligation_added',
        'تم إضافة التزام ضريبي','Tax obligation added',new.notes,new.created_by_membership_id,
        'client_tax_obligations',new.id,
        jsonb_build_object('obligation_id',new.obligation_id,'effective_from',new.effective_from),new.created_at);
    elsif row(old.obligation_id,old.effective_from,old.effective_to,old.is_active,old.notes)
      is distinct from row(new.obligation_id,new.effective_from,new.effective_to,new.is_active,new.notes) then
      select m.id into v_actor from taxos_prototype.firm_memberships m
      where m.firm_id=new.firm_id and m.user_id=auth.uid() and m.status='active' limit 1;
      perform private.insert_client_activity(new.firm_id,new.client_id,
        case when old.is_active and not new.is_active then 'obligation_deactivated' else 'obligation_updated' end,
        case when old.is_active and not new.is_active then 'تم إيقاف التزام ضريبي' else 'تم تعديل التزام ضريبي' end,
        case when old.is_active and not new.is_active then 'Tax obligation deactivated' else 'Tax obligation updated' end,
        new.notes,v_actor,'client_tax_obligations',new.id,
        jsonb_build_object('obligation_id',new.obligation_id,'effective_from',new.effective_from,'is_active',new.is_active),new.updated_at);
    end if;
    return new;
  elsif tg_table_name='work_items' then
    if tg_op='INSERT' then
      perform private.insert_client_activity(new.firm_id,new.client_id,'task_created',
        'تم إنشاء مهمة','Task created',new.title,new.created_by_membership_id,
        'work_items',new.id,jsonb_build_object('status',new.status,'due_at',new.due_at),new.created_at);
    else
      if old.status is distinct from new.status then
        perform private.insert_client_activity(new.firm_id,new.client_id,'task_status_changed',
          'تم تغيير حالة مهمة','Task status changed',new.title,new.updated_by_membership_id,
          'work_items',new.id,jsonb_build_object('from',old.status,'to',new.status),new.updated_at);
      end if;
      if row(old.title,old.description,old.priority,old.due_at)
        is distinct from row(new.title,new.description,new.priority,new.due_at) then
        perform private.insert_client_activity(new.firm_id,new.client_id,'task_updated',
          'تم تعديل تفاصيل مهمة','Task details updated',new.title,new.updated_by_membership_id,
          'work_items',new.id,jsonb_build_object('priority',new.priority,'due_at',new.due_at),new.updated_at);
      end if;
    end if;
    return new;
  end if;
  return new;
end; $$;

create trigger clients_audit_activity after insert or update on taxos_prototype.clients
for each row execute function private.audit_client_activity();
create trigger client_documents_audit_activity after insert or update on taxos_prototype.client_documents
for each row execute function private.audit_client_activity();
create trigger client_tax_obligations_audit_activity after insert or update on taxos_prototype.client_tax_obligations
for each row execute function private.audit_client_activity();
create trigger work_items_audit_activity after insert or update on taxos_prototype.work_items
for each row execute function private.audit_client_activity();

create or replace function private.audit_client_assignment_activity()
returns trigger language plpgsql security definer
set search_path = pg_catalog, taxos_prototype, private as $$
declare v_name text;
begin
  select m.display_name into v_name from taxos_prototype.firm_memberships m
  where m.firm_id=new.firm_id and m.id=new.member_id;
  perform private.insert_client_activity(new.firm_id,new.client_id,
    case when new.event_type='assigned' then 'client_assigned' else 'client_assignment_ended' end,
    case when new.event_type='assigned' then 'تم تعيين مسؤول للعميل' else 'تم إنهاء تكليف مسؤول عن العميل' end,
    case when new.event_type='assigned' then 'Client team member assigned' else 'Client team member assignment ended' end,
    concat_ws(' — ',v_name,new.reason),new.performed_by_membership_id,
    'client_assignments',new.assignment_id,
    jsonb_build_object('assignment_event',new.event_type,'member_id',new.member_id),new.event_at);
  return new;
end; $$;
create trigger client_assignment_events_audit_activity after insert on taxos_prototype.client_assignment_events
for each row execute function private.audit_client_assignment_activity();

create or replace function private.audit_work_item_assignment_activity()
returns trigger language plpgsql security definer
set search_path = pg_catalog, taxos_prototype, private as $$
declare v_task_title text; v_old_name text; v_new_name text; v_desc text;
begin
  select wi.title into v_task_title from taxos_prototype.work_items wi
  where wi.id=new.work_item_id and wi.firm_id=new.firm_id;
  select m.display_name into v_old_name from taxos_prototype.firm_memberships m
  where m.firm_id=new.firm_id and m.id=new.previous_assignee_membership_id;
  select m.display_name into v_new_name from taxos_prototype.firm_memberships m
  where m.firm_id=new.firm_id and m.id=new.new_assignee_membership_id;
  v_desc := case when new.event_type='created' then coalesce(v_new_name,'')
    when new.event_type='reviewer_changed' then 'المراجع: '||coalesce(
      (select m.display_name from taxos_prototype.firm_memberships m where m.id=new.new_reviewer_membership_id),'')
    else concat_ws(' ← ',v_old_name,v_new_name) end;
  perform private.insert_client_activity(new.firm_id,
    (select wi.client_id from taxos_prototype.work_items wi where wi.id=new.work_item_id and wi.firm_id=new.firm_id),
    'task_assignment_changed','تم تغيير تكليف مهمة','Task assignment changed',
    concat_ws(' — ',v_task_title,v_desc,new.reason),new.performed_by_membership_id,
    'work_items',new.work_item_id,
    jsonb_build_object('assignment_event',new.event_type,'previous_assignee',new.previous_assignee_membership_id,
      'new_assignee',new.new_assignee_membership_id,'previous_reviewer',new.previous_reviewer_membership_id,
      'new_reviewer',new.new_reviewer_membership_id),new.event_at);
  return new;
end; $$;
create trigger work_item_assignment_events_audit_activity after insert on taxos_prototype.work_item_assignment_events
for each row execute function private.audit_work_item_assignment_activity();

create or replace function private.audit_work_item_review_activity()
returns trigger language plpgsql security definer
set search_path = pg_catalog, taxos_prototype, private as $$
declare v_task record;
begin
  select wi.client_id,wi.title into v_task from taxos_prototype.work_items wi
  where wi.id=new.work_item_id and wi.firm_id=new.firm_id;
  perform private.insert_client_activity(new.firm_id,v_task.client_id,
    'task_review_'||new.action,
    case new.action when 'submitted' then 'تم إرسال المهمة للمراجعة'
      when 'approved' then 'تم اعتماد المهمة' when 'returned' then 'تم إرجاع المهمة للتعديل'
      else 'تم تحديث مراجعة المهمة' end,
    case new.action when 'submitted' then 'Task submitted for review'
      when 'approved' then 'Task approved' when 'returned' then 'Task returned for changes'
      else 'Task review updated' end,
    concat_ws(' — ',v_task.title,new.comment),new.actor_membership_id,
    'work_items',new.work_item_id,
    jsonb_build_object('review_action',new.action,'comment',new.comment),new.created_at);
  return new;
end; $$;
create trigger work_item_review_events_audit_activity after insert on taxos_prototype.work_item_review_events
for each row execute function private.audit_work_item_review_activity();

revoke all on function private.audit_client_activity() from public,anon,authenticated;
revoke all on function private.audit_client_assignment_activity() from public,anon,authenticated;
revoke all on function private.audit_work_item_assignment_activity() from public,anon,authenticated;
revoke all on function private.audit_work_item_review_activity() from public,anon,authenticated;
