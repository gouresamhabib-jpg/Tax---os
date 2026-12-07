create or replace function private.notify_work_item_review_event()
returns trigger
language plpgsql
security definer
set search_path to pg_catalog, taxos_prototype, auth
as $function$
declare
  v_task taxos_prototype.work_items%rowtype;
  v_actor_user_id uuid;
  v_client_name text;
  v_notification_type text;
  v_title text;
  v_body text;
begin
  select wi.* into v_task
  from taxos_prototype.work_items wi
  where wi.id = new.work_item_id
    and wi.firm_id = new.firm_id;

  if not found then
    return new;
  end if;

  select fm.user_id into v_actor_user_id
  from taxos_prototype.firm_memberships fm
  where fm.firm_id = new.firm_id
    and fm.id = new.actor_membership_id;

  select c.display_name into v_client_name
  from taxos_prototype.clients c
  where c.firm_id = new.firm_id
    and c.id = v_task.client_id;

  if new.action = 'submitted' then
    v_notification_type := 'task_review_submitted';
    v_title := 'مهمة بانتظار المراجعة: ' || v_task.title;
    v_body := coalesce(v_client_name, '') || ' — تم تسليم المهمة للمراجعة';

    insert into taxos_prototype.notifications (
      firm_id, recipient_membership_id, recipient_user_id,
      notification_type, title, body, entity_id, metadata
    )
    select
      manager.firm_id, manager.id, manager.user_id,
      v_notification_type, v_title, v_body, v_task.id,
      jsonb_build_object(
        'review_event_id', new.id,
        'action', new.action,
        'actor_membership_id', new.actor_membership_id,
        'assignee_membership_id', v_task.assignee_membership_id,
        'reviewer_membership_id', v_task.reviewer_membership_id
      )
    from taxos_prototype.firm_memberships manager
    where manager.firm_id = new.firm_id
      and manager.status = 'active'
      and manager.role in ('owner', 'admin', 'manager')
      and manager.user_id is distinct from v_actor_user_id;

  elsif new.action in ('returned', 'approved') then
    v_notification_type := case
      when new.action = 'returned' then 'task_review_returned'
      else 'task_review_approved'
    end;
    v_title := case
      when new.action = 'returned' then 'تم إرجاع المهمة للتعديل: ' || v_task.title
      else 'تم اعتماد المهمة: ' || v_task.title
    end;
    v_body := case
      when new.action = 'returned' then coalesce(new.comment, 'أعاد المراجع المهمة لاستكمال التعديلات.')
      else 'تم اعتماد المهمة وإغلاقها بنجاح.'
    end;

    insert into taxos_prototype.notifications (
      firm_id, recipient_membership_id, recipient_user_id,
      notification_type, title, body, entity_id, metadata
    )
    select
      assignee.firm_id, assignee.id, assignee.user_id,
      v_notification_type, v_title, v_body, v_task.id,
      jsonb_build_object(
        'review_event_id', new.id,
        'action', new.action,
        'comment', new.comment,
        'actor_membership_id', new.actor_membership_id,
        'reviewer_membership_id', v_task.reviewer_membership_id
      )
    from taxos_prototype.firm_memberships assignee
    where assignee.firm_id = new.firm_id
      and assignee.id = v_task.assignee_membership_id
      and assignee.status = 'active'
      and assignee.user_id is distinct from v_actor_user_id;
  end if;

  return new;
end;
$function$;

drop trigger if exists work_item_review_events_notify on taxos_prototype.work_item_review_events;
create trigger work_item_review_events_notify
  after insert on taxos_prototype.work_item_review_events
  for each row execute function private.notify_work_item_review_event();

revoke all on function private.notify_work_item_review_event() from public, anon, authenticated;
