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
revoke all on function private.audit_work_item_review_activity() from public,anon,authenticated;
