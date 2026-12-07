create or replace function private.audit_client_assignment_activity()
returns trigger language plpgsql security definer
set search_path = pg_catalog, taxos_prototype, private as $$
begin
  perform private.insert_client_activity(new.firm_id,new.client_id,
    case when new.event_type='assigned' then 'client_assigned' else 'client_assignment_ended' end,
    case when new.event_type='assigned' then 'تم تعيين مسؤول للعميل' else 'تم إنهاء تكليف مسؤول عن العميل' end,
    case when new.event_type='assigned' then 'Client team member assigned' else 'Client team member assignment ended' end,
    new.reason,new.performed_by_membership_id,'client_assignments',new.assignment_id,
    jsonb_build_object('assignment_event',new.event_type,'member_id',new.member_id),new.event_at);
  return new;
end; $$;

create or replace function private.audit_work_item_assignment_activity()
returns trigger language plpgsql security definer
set search_path = pg_catalog, taxos_prototype, private as $$
declare v_task_title text;
begin
  select wi.title into v_task_title from taxos_prototype.work_items wi
  where wi.id=new.work_item_id and wi.firm_id=new.firm_id;
  perform private.insert_client_activity(new.firm_id,
    (select wi.client_id from taxos_prototype.work_items wi
      where wi.id=new.work_item_id and wi.firm_id=new.firm_id),
    'task_assignment_changed','تم تغيير تكليف مهمة','Task assignment changed',
    concat_ws(' — ',v_task_title,new.event_type,new.reason),
    new.performed_by_membership_id,'work_items',new.work_item_id,
    jsonb_build_object('assignment_event',new.event_type,
      'previous_assignee',new.previous_assignee_membership_id,
      'new_assignee',new.new_assignee_membership_id,
      'previous_reviewer',new.previous_reviewer_membership_id,
      'new_reviewer',new.new_reviewer_membership_id),new.event_at);
  return new;
end; $$;

revoke all on function private.audit_client_assignment_activity() from public,anon,authenticated;
revoke all on function private.audit_work_item_assignment_activity() from public,anon,authenticated;
