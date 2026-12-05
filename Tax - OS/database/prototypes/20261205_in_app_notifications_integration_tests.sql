-- End-to-end checks for assignment notifications on disposable local Supabase.
-- Requires two existing Supabase Auth users supplied as psql variables.
\if :{?user_a}
\else
  \echo 'Missing -v user_a=<existing auth.users UUID>'
  \quit
\endif
\if :{?user_b}
\else
  \echo 'Missing -v user_b=<existing auth.users UUID>'
  \quit
\endif

begin;

select set_config('taxos_test.user_a', :'user_a', true);
select set_config('taxos_test.user_b', :'user_b', true);

insert into taxos_prototype.firms (name, created_by)
values ('Notification Test Firm', :'user_a'::uuid)
returning id as test_firm_id \gset

insert into taxos_prototype.firm_memberships (firm_id, user_id, role, status)
values (:'test_firm_id'::uuid, current_setting('taxos_test.user_b')::uuid, 'accountant', 'active');

select id as owner_membership_id
from taxos_prototype.firm_memberships
where firm_id = :'test_firm_id'::uuid and user_id = :'user_a'::uuid
\gset

select id as employee_membership_id
from taxos_prototype.firm_memberships
where firm_id = :'test_firm_id'::uuid and user_id = current_setting('taxos_test.user_b')::uuid
\gset

insert into taxos_prototype.clients (firm_id, client_type, display_name, created_by)
values (:'test_firm_id'::uuid, 'company', 'Notification Test Client', :'user_a'::uuid)
returning id as test_client_id \gset

select set_config('taxos_test.firm_id', :'test_firm_id', true);
select set_config('taxos_test.owner_membership_id', :'owner_membership_id', true);
select set_config('taxos_test.employee_membership_id', :'employee_membership_id', true);
select set_config('taxos_test.client_id', :'test_client_id', true);
-- Owner creates a task for the employee; only the employee should be notified.
set local role authenticated;
select set_config('request.jwt.claim.sub', :'user_a', true);
select set_config('request.jwt.claims', json_build_object('sub', :'user_a')::text, true);

insert into taxos_prototype.work_items (
  firm_id,
  client_id,
  title,
  assignee_membership_id,
  reviewer_membership_id,
  created_by_membership_id,
  updated_by_membership_id
)
values (
  :'test_firm_id'::uuid,
  :'test_client_id'::uuid,
  'Prepare VAT return',
  :'employee_membership_id'::uuid,
  :'owner_membership_id'::uuid,
  :'owner_membership_id'::uuid,
  :'owner_membership_id'::uuid
)
returning id as test_work_item_id \gset

select set_config('taxos_test.work_item_id', :'test_work_item_id', true);

reset role;

do $$
begin
  if (
    select count(*)
    from taxos_prototype.notifications
    where firm_id = current_setting('taxos_test.firm_id')::uuid
      and recipient_user_id = current_setting('taxos_test.user_b')::uuid
      and entity_id = current_setting('taxos_test.work_item_id')::uuid
      and notification_type = 'task_assigned'
  ) <> 1 then
    raise exception 'Task creation must generate exactly one assignee notification';
  end if;
end;
$$;

-- Reassign execution to the owner and assign the employee as reviewer.
-- The employee should receive a separate reviewer notification.
set local role authenticated;
select set_config('request.jwt.claim.sub', :'user_a', true);
select set_config('request.jwt.claims', json_build_object('sub', :'user_a')::text, true);

update taxos_prototype.work_items
set assignee_membership_id = :'owner_membership_id'::uuid,
    reviewer_membership_id = :'employee_membership_id'::uuid,
    updated_by_membership_id = :'owner_membership_id'::uuid
where id = current_setting('taxos_test.work_item_id')::uuid;

reset role;

do $body$
begin
  if (
    select count(*)
    from taxos_prototype.notifications
    where firm_id = current_setting('taxos_test.firm_id')::uuid
      and recipient_user_id = current_setting('taxos_test.user_b')::uuid
      and entity_id = current_setting('taxos_test.work_item_id')::uuid
  ) <> 2 then
    raise exception 'Assignee and reviewer changes must produce two employee notifications';
  end if;

  if not exists (
    select 1 from taxos_prototype.notifications
    where firm_id = current_setting('taxos_test.firm_id')::uuid
      and recipient_user_id = current_setting('taxos_test.user_b')::uuid
      and entity_id = current_setting('taxos_test.work_item_id')::uuid
      and notification_type = 'task_review_reassigned'
  ) then
    raise exception 'Reviewer reassignment notification is missing';
  end if;
end;
$body$;

-- Add one overdue, one due-today, and one due-tomorrow task for the employee.
set local role authenticated;
select set_config('request.jwt.claim.sub', :'user_a', true);
select set_config('request.jwt.claims', json_build_object('sub', :'user_a')::text, true);

insert into taxos_prototype.work_items (
  firm_id,
  client_id,
  title,
  assignee_membership_id,
  reviewer_membership_id,
  due_at,
  created_by_membership_id,
  updated_by_membership_id
)
select
  current_setting('taxos_test.firm_id')::uuid,
  current_setting('taxos_test.client_id')::uuid,
  task_title,
  current_setting('taxos_test.employee_membership_id')::uuid,
  current_setting('taxos_test.owner_membership_id')::uuid,
  (cairo_today + due_offset)::timestamp at time zone 'Africa/Cairo',
  current_setting('taxos_test.owner_membership_id')::uuid,
  current_setting('taxos_test.owner_membership_id')::uuid
from (
  select (now() at time zone 'Africa/Cairo')::date as cairo_today
) as dates
cross join (
  values
    (-1, 'Overdue reminder test'),
    (0, 'Due today reminder test'),
    (1, 'Due tomorrow reminder test')
) as due_tasks(due_offset, task_title);

-- A task waiting for review should route its due reminder to the reviewer, not the preparer.
insert into taxos_prototype.work_items (
  firm_id,
  client_id,
  title,
  status,
  assignee_membership_id,
  reviewer_membership_id,
  due_at,
  created_by_membership_id,
  updated_by_membership_id
)
values (
  current_setting('taxos_test.firm_id')::uuid,
  current_setting('taxos_test.client_id')::uuid,
  'Ready for review reminder test',
  'ready_for_review',
  current_setting('taxos_test.employee_membership_id')::uuid,
  current_setting('taxos_test.owner_membership_id')::uuid,
  (((now() at time zone 'Africa/Cairo')::date + 1)::timestamp at time zone 'Africa/Cairo'),
  current_setting('taxos_test.owner_membership_id')::uuid,
  current_setting('taxos_test.owner_membership_id')::uuid
)
returning id as review_work_item_id \gset

select set_config('taxos_test.review_work_item_id', :'review_work_item_id', true);

reset role;

do $body$
declare
  v_first_run integer;
  v_second_run integer;
begin
  v_first_run := private.enqueue_task_due_notifications(true);
  v_second_run := private.enqueue_task_due_notifications(true);

  if v_first_run <> 4 or v_second_run <> 0 then
    raise exception 'Due reminder idempotency failed: first run %, second run %',
      v_first_run, v_second_run;
  end if;

  if (
    select count(*)
    from taxos_prototype.notifications
    where firm_id = current_setting('taxos_test.firm_id')::uuid
      and recipient_user_id = current_setting('taxos_test.user_b')::uuid
      and notification_type in ('task_due_today', 'task_due_soon', 'task_overdue')
  ) <> 3 then
    raise exception 'Expected three due reminders for the active assignee';
  end if;

  if not exists (
    select 1 from taxos_prototype.notifications
    where firm_id = current_setting('taxos_test.firm_id')::uuid
      and recipient_user_id = current_setting('taxos_test.user_b')::uuid
      and notification_type = 'task_overdue'
  ) or not exists (
    select 1 from taxos_prototype.notifications
    where firm_id = current_setting('taxos_test.firm_id')::uuid
      and recipient_user_id = current_setting('taxos_test.user_b')::uuid
      and notification_type = 'task_due_today'
  ) or not exists (
    select 1 from taxos_prototype.notifications
    where firm_id = current_setting('taxos_test.firm_id')::uuid
      and recipient_user_id = current_setting('taxos_test.user_b')::uuid
      and notification_type = 'task_due_soon'
  ) then
    raise exception 'Overdue, due-today, and due-soon reminders must all be generated';
  end if;

  if not exists (
    select 1
    from taxos_prototype.notifications
    where firm_id = current_setting('taxos_test.firm_id')::uuid
      and recipient_user_id = current_setting('taxos_test.user_a')::uuid
      and entity_id = current_setting('taxos_test.review_work_item_id')::uuid
      and notification_type = 'task_due_soon'
  ) then
    raise exception 'A task ready for review must notify its active reviewer';
  end if;

  if exists (
    select 1
    from taxos_prototype.notifications
    where firm_id = current_setting('taxos_test.firm_id')::uuid
      and recipient_user_id = current_setting('taxos_test.user_b')::uuid
      and entity_id = current_setting('taxos_test.review_work_item_id')::uuid
      and notification_type = 'task_due_soon'
  ) then
    raise exception 'A task ready for review must not send its reminder to the preparer';
  end if;
end;
$body$;

-- The employee can see only their own notifications and update only read_at.
set local role authenticated;
select set_config('request.jwt.claim.sub', :'user_b', true);
select set_config('request.jwt.claims', json_build_object('sub', :'user_b')::text, true);

do $$
begin
  if (select count(*) from taxos_prototype.notifications
      where firm_id = current_setting('taxos_test.firm_id')::uuid) <> 9 then
    raise exception 'Recipient-only notification visibility failed';
  end if;
end;
$$;

update taxos_prototype.notifications
set read_at = now()
where firm_id = current_setting('taxos_test.firm_id')::uuid
  and notification_type = 'task_assigned';

do $$
begin
  if not exists (
    select 1 from taxos_prototype.notifications
    where firm_id = current_setting('taxos_test.firm_id')::uuid
      and notification_type = 'task_assigned'
      and read_at is not null
  ) then
    raise exception 'Recipient could not mark their notification as read';
  end if;

  begin
    update taxos_prototype.notifications
    set title = 'Tampered title'
    where firm_id = current_setting('taxos_test.firm_id')::uuid;
    raise exception 'Recipient was able to edit notification content';
  exception when insufficient_privilege then
    null;
  end;

  begin
    delete from taxos_prototype.notifications
    where firm_id = current_setting('taxos_test.firm_id')::uuid;
    raise exception 'Recipient was able to delete notifications';
  exception when insufficient_privilege then
    null;
  end;
end;
$$;

reset role;
rollback;

\echo 'TaxOS notification integration checks completed; fixture transaction rolled back.'
