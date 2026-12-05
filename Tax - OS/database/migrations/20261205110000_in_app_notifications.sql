-- Per-member in-app notifications for the TaxOS office workspace.
-- Notifications are created only by the database when task assignees/reviewers change.
begin;

create table taxos_prototype.notifications (
  id uuid primary key default gen_random_uuid(),
  firm_id uuid not null references taxos_prototype.firms(id) on delete cascade,
  recipient_membership_id uuid not null,
  recipient_user_id uuid not null references auth.users(id) on delete restrict,
  notification_type text not null check (
    notification_type in (
      'task_assigned',
      'task_reassigned',
      'task_review_assigned',
      'task_review_reassigned'
    )
  ),
  title text not null,
  body text not null default '',
  entity_type text not null default 'work_item'
    check (entity_type = 'work_item'),
  entity_id uuid not null,
  metadata jsonb not null default '{}'::jsonb,
  read_at timestamptz,
  created_at timestamptz not null default now(),
  constraint notifications_recipient_membership_fk
    foreign key (firm_id, recipient_membership_id)
    references taxos_prototype.firm_memberships(firm_id, id)
    on delete restrict
);

create index notifications_recipient_created_idx
  on taxos_prototype.notifications (firm_id, recipient_user_id, created_at desc);

create index notifications_unread_recipient_idx
  on taxos_prototype.notifications (firm_id, recipient_user_id, created_at desc)
  where read_at is null;

alter table taxos_prototype.notifications enable row level security;

revoke all on table taxos_prototype.notifications from public, anon, authenticated;
grant select on table taxos_prototype.notifications to authenticated;
grant update (read_at) on table taxos_prototype.notifications to authenticated;

create policy notifications_select_recipient
  on taxos_prototype.notifications
  for select
  to authenticated
  using (
    recipient_user_id = (select auth.uid())
    and private.is_active_firm_member(firm_id)
  );

create policy notifications_update_recipient_read_state
  on taxos_prototype.notifications
  for update
  to authenticated
  using (
    recipient_user_id = (select auth.uid())
    and private.is_active_firm_member(firm_id)
  )
  with check (
    recipient_user_id = (select auth.uid())
    and private.is_active_firm_member(firm_id)
  );

create or replace function private.notify_work_item_assignees()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog, taxos_prototype, auth
as $function$
declare
  v_actor_user_id uuid;
  v_client_name text;
  v_recipient_membership_id uuid;
  v_recipient_user_id uuid;
  v_assignee_changed boolean := false;
  v_reviewer_changed boolean := false;
  v_notification_type text;
begin
  if tg_op = 'INSERT' then
    v_assignee_changed := true;
    v_reviewer_changed := new.reviewer_membership_id is not null;
  else
    v_assignee_changed :=
      old.assignee_membership_id is distinct from new.assignee_membership_id;
    v_reviewer_changed :=
      old.reviewer_membership_id is distinct from new.reviewer_membership_id;
  end if;

  if not v_assignee_changed and not v_reviewer_changed then
    return new;
  end if;

  select membership.user_id
    into v_actor_user_id
  from taxos_prototype.firm_memberships as membership
  where membership.firm_id = new.firm_id
    and membership.id = new.updated_by_membership_id;

  select client.display_name
    into v_client_name
  from taxos_prototype.clients as client
  where client.firm_id = new.firm_id
    and client.id = new.client_id;

  if v_assignee_changed then
    select membership.id, membership.user_id
      into v_recipient_membership_id, v_recipient_user_id
    from taxos_prototype.firm_memberships as membership
    where membership.firm_id = new.firm_id
      and membership.id = new.assignee_membership_id
      and membership.status = 'active';

    if v_recipient_user_id is not null
       and v_recipient_user_id is distinct from v_actor_user_id then
      v_notification_type := case
        when tg_op = 'INSERT' then 'task_assigned'
        else 'task_reassigned'
      end;

      insert into taxos_prototype.notifications (
        firm_id,
        recipient_membership_id,
        recipient_user_id,
        notification_type,
        title,
        body,
        entity_id,
        metadata
      )
      values (
        new.firm_id,
        v_recipient_membership_id,
        v_recipient_user_id,
        v_notification_type,
        new.title,
        coalesce(v_client_name, ''),
        new.id,
        jsonb_build_object('priority', new.priority, 'due_at', new.due_at)
      );
    end if;
  end if;

  if v_reviewer_changed and new.reviewer_membership_id is not null then
    select membership.id, membership.user_id
      into v_recipient_membership_id, v_recipient_user_id
    from taxos_prototype.firm_memberships as membership
    where membership.firm_id = new.firm_id
      and membership.id = new.reviewer_membership_id
      and membership.status = 'active';

    if v_recipient_user_id is not null
       and v_recipient_user_id is distinct from v_actor_user_id then
      v_notification_type := case
        when tg_op = 'INSERT' then 'task_review_assigned'
        else 'task_review_reassigned'
      end;

      insert into taxos_prototype.notifications (
        firm_id,
        recipient_membership_id,
        recipient_user_id,
        notification_type,
        title,
        body,
        entity_id,
        metadata
      )
      values (
        new.firm_id,
        v_recipient_membership_id,
        v_recipient_user_id,
        v_notification_type,
        new.title,
        coalesce(v_client_name, ''),
        new.id,
        jsonb_build_object('priority', new.priority, 'due_at', new.due_at)
      );
    end if;
  end if;

  return new;
end;
$function$;

revoke all on function private.notify_work_item_assignees() from public, anon, authenticated;

create trigger work_items_z_create_notifications
  after insert or update on taxos_prototype.work_items
  for each row
  execute function private.notify_work_item_assignees();

comment on table taxos_prototype.notifications is
  'Private, per-member in-app notifications generated from office task assignment events.';
comment on function private.notify_work_item_assignees() is
  'Creates recipient-scoped notifications when a work item assignee or reviewer is assigned or changed.';

commit;
