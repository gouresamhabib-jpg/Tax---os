alter table taxos_prototype.notifications
  drop constraint notifications_notification_type_check;
alter table taxos_prototype.notifications
  add constraint notifications_notification_type_check
  check (notification_type = any (array[
    'task_assigned','task_reassigned','task_review_assigned','task_review_reassigned',
    'task_due_today','task_due_soon','task_overdue',
    'task_review_submitted','task_review_returned','task_review_approved'
  ]));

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
  select wi.* into v_task from taxos_prototype.work_items wi
  where wi.id = new.work_item_id and wi.firm_id = new.firm_id;
  if not found then return new; end if;

  select fm.user_id into v_actor_user_id from taxos_prototype.firm_memberships fm
  where fm.firm_id = new.firm_id and fm.id = new.actor_membership_id;
  select c.display_name into v_client_name from taxos_prototype.clients c
  where c.firm_id = new.firm_id and c.id = v_task.client_id;

  if new.action = 'submitted' then
    v_notification_type := 'task_review_submitted';
    v_title := 'مهمة بانتظار المراجعة: ' || v_task.title;
    v_body := coalesce(v_client_name, '') || ' — تم تسليم المهمة للمراجعة';
    insert into taxos_prototype.notifications (
      firm_id, recipient_membership_id, recipient_user_id, notification_type,
      title, body, entity_id, metadata, dedupe_key
    )
    select manager.firm_id, manager.id, manager.user_id, v_notification_type,
      v_title, v_body, v_task.id,
      jsonb_build_object('review_event_id', new.id, 'action', new.action,
        'actor_membership_id', new.actor_membership_id,
        'assignee_membership_id', v_task.assignee_membership_id,
        'reviewer_membership_id', v_task.reviewer_membership_id),
      'review-event:' || new.id::text
    from taxos_prototype.firm_memberships manager
    where manager.firm_id = new.firm_id and manager.status = 'active'
      and manager.role in ('owner','admin','manager')
      and manager.user_id is distinct from v_actor_user_id
    on conflict (firm_id,dedupe_key) where dedupe_key is not null do nothing;

  elsif new.action in ('returned','approved') then
    v_notification_type := case when new.action='returned'
      then 'task_review_returned' else 'task_review_approved' end;
    v_title := case when new.action='returned'
      then 'تم إرجاع المهمة للتعديل: ' || v_task.title
      else 'تم اعتماد المهمة: ' || v_task.title end;
    v_body := case when new.action='returned'
      then coalesce(new.comment,'أعاد المراجع المهمة لاستكمال التعديلات.')
      else 'تم اعتماد المهمة وإغلاقها بنجاح.' end;
    insert into taxos_prototype.notifications (
      firm_id, recipient_membership_id, recipient_user_id, notification_type,
      title, body, entity_id, metadata, dedupe_key
    )
    select assignee.firm_id, assignee.id, assignee.user_id, v_notification_type,
      v_title, v_body, v_task.id,
      jsonb_build_object('review_event_id', new.id, 'action', new.action,
        'comment', new.comment, 'actor_membership_id', new.actor_membership_id,
        'reviewer_membership_id', v_task.reviewer_membership_id),
      'review-event:' || new.id::text
    from taxos_prototype.firm_memberships assignee
    where assignee.firm_id = new.firm_id
      and assignee.id = v_task.assignee_membership_id
      and assignee.status = 'active'
      and assignee.user_id is distinct from v_actor_user_id
    on conflict (firm_id,dedupe_key) where dedupe_key is not null do nothing;
  end if;
  return new;
end;
$function$;

revoke all on function private.notify_work_item_review_event() from public, anon, authenticated;

insert into taxos_prototype.notifications (
  firm_id, recipient_membership_id, recipient_user_id, notification_type,
  title, body, entity_id, metadata, dedupe_key
)
select e.firm_id, manager.id, manager.user_id, 'task_review_submitted',
  'مهمة بانتظار المراجعة: ' || w.title,
  coalesce(c.display_name,'') || ' — تم تسليم المهمة للمراجعة',
  w.id,
  jsonb_build_object('review_event_id',e.id,'action',e.action,
    'actor_membership_id',e.actor_membership_id,
    'assignee_membership_id',w.assignee_membership_id,
    'reviewer_membership_id',w.reviewer_membership_id),
  'review-event:' || e.id::text
from taxos_prototype.work_item_review_events e
join taxos_prototype.work_items w on w.firm_id=e.firm_id and w.id=e.work_item_id
left join taxos_prototype.clients c on c.firm_id=w.firm_id and c.id=w.client_id
join taxos_prototype.firm_memberships actor on actor.firm_id=e.firm_id and actor.id=e.actor_membership_id
join taxos_prototype.firm_memberships manager on manager.firm_id=e.firm_id
where e.action='submitted'
  and e.created_at >= timestamptz '2026-12-07 14:15:00+00'
  and e.created_at < timestamptz '2026-12-07 14:19:37+00'
  and manager.status='active' and manager.role in ('owner','admin','manager')
  and manager.user_id is distinct from actor.user_id
on conflict (firm_id,dedupe_key) where dedupe_key is not null do nothing;

insert into taxos_prototype.notifications (
  firm_id, recipient_membership_id, recipient_user_id, notification_type,
  title, body, entity_id, metadata, dedupe_key
)
select e.firm_id, assignee.id, assignee.user_id, 'task_review_returned',
  'تم إرجاع المهمة للتعديل: ' || w.title,
  coalesce(e.comment,'أعاد المراجع المهمة لاستكمال التعديلات.'),
  w.id,
  jsonb_build_object('review_event_id',e.id,'action',e.action,
    'comment',e.comment,'actor_membership_id',e.actor_membership_id,
    'reviewer_membership_id',w.reviewer_membership_id),
  'review-event:' || e.id::text
from taxos_prototype.work_item_review_events e
join taxos_prototype.work_items w on w.firm_id=e.firm_id and w.id=e.work_item_id
join taxos_prototype.firm_memberships actor on actor.firm_id=e.firm_id and actor.id=e.actor_membership_id
join taxos_prototype.firm_memberships assignee on assignee.firm_id=e.firm_id and assignee.id=w.assignee_membership_id
where e.action='returned'
  and e.created_at >= timestamptz '2026-12-07 14:15:00+00'
  and e.created_at < timestamptz '2026-12-07 14:19:37+00'
  and assignee.status='active'
  and assignee.user_id is distinct from actor.user_id
on conflict (firm_id,dedupe_key) where dedupe_key is not null do nothing;
