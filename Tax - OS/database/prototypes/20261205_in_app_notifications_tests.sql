-- Structural and privilege checks for per-member in-app notifications.
do $$
declare
  v_table oid := to_regclass('taxos_prototype.notifications');
  v_function oid := to_regprocedure('private.notify_work_item_assignees()');
  v_due_function oid := to_regprocedure('private.enqueue_task_due_notifications(boolean)');
begin
  if v_table is null then
    raise exception 'taxos_prototype.notifications table is missing';
  end if;

  if not (select relrowsecurity from pg_class where oid = v_table) then
    raise exception 'RLS must be enabled on notifications';
  end if;

  if v_function is null then
    raise exception 'Private task notification trigger function is missing';
  end if;

  if v_due_function is null then
    raise exception 'Private scheduled due notification function is missing';
  end if;

  if has_function_privilege('anon', v_due_function, 'EXECUTE')
     or has_function_privilege('authenticated', v_due_function, 'EXECUTE') then
    raise exception 'Scheduled due notification function must not be callable by client roles';
  end if;

  if not exists (
    select 1 from cron.job
    where jobname = 'taxos-task-due-notifications'
      and schedule = '0 * * * *'
      and active = true
      and username = 'postgres'
  ) then
    raise exception 'Hourly Cairo-time due reminder cron job is missing or inactive';
  end if;

  if not exists (
    select 1 from pg_publication_tables
    where pubname = 'supabase_realtime'
      and schemaname = 'taxos_prototype'
      and tablename = 'notifications'
  ) then
    raise exception 'Notifications table is not included in Supabase Realtime publication';
  end if;

  if not exists (
    select 1 from pg_indexes
    where schemaname = 'taxos_prototype'
      and tablename = 'notifications'
      and indexname = 'notifications_firm_dedupe_key_uidx'
  ) then
    raise exception 'Firm-scoped notification deduplication index is missing';
  end if;

  if has_column_privilege('authenticated', v_table, 'dedupe_key', 'UPDATE') then
    raise exception 'Recipients must not edit notification deduplication keys';
  end if;

  if has_function_privilege('anon', v_function, 'EXECUTE')
     or has_function_privilege('authenticated', v_function, 'EXECUTE') then
    raise exception 'Notification trigger function must not be callable by client roles';
  end if;

  if not has_table_privilege('authenticated', v_table, 'SELECT') then
    raise exception 'Authenticated users need SELECT on notifications';
  end if;

  if has_table_privilege('authenticated', v_table, 'INSERT')
     or has_table_privilege('authenticated', v_table, 'DELETE') then
    raise exception 'Client roles must not insert or delete notifications';
  end if;

  if not has_column_privilege('authenticated', v_table, 'read_at', 'UPDATE') then
    raise exception 'Recipients need column-level UPDATE on read_at';
  end if;

  if has_column_privilege('authenticated', v_table, 'title', 'UPDATE')
     or has_column_privilege('authenticated', v_table, 'recipient_user_id', 'UPDATE') then
    raise exception 'Recipients must not edit notification content or ownership';
  end if;

  if not exists (
    select 1 from pg_policies
    where schemaname = 'taxos_prototype'
      and tablename = 'notifications'
      and policyname = 'notifications_select_recipient'
      and cmd = 'SELECT'
  ) then
    raise exception 'Recipient-only SELECT policy is missing';
  end if;

  if not exists (
    select 1 from pg_policies
    where schemaname = 'taxos_prototype'
      and tablename = 'notifications'
      and policyname = 'notifications_update_recipient_read_state'
      and cmd = 'UPDATE'
  ) then
    raise exception 'Recipient-only read-state UPDATE policy is missing';
  end if;

  if not exists (
    select 1
    from pg_trigger
    where tgrelid = 'taxos_prototype.work_items'::regclass
      and tgname = 'work_items_z_create_notifications'
      and not tgisinternal
  ) then
    raise exception 'Work item notification trigger is missing';
  end if;

  if pg_get_functiondef('taxos_prototype.validate_work_item()'::regprocedure)
       ilike '%taxos_prototype.is_active_firm_member%'
     or pg_get_functiondef('taxos_prototype.validate_work_item()'::regprocedure)
       ilike '%taxos_prototype.is_firm_manager%'
     or pg_get_functiondef('taxos_prototype.validate_work_item()'::regprocedure)
       ilike '%taxos_prototype.is_active_firm_membership%' then
    raise exception 'Work item validator still references helpers in the old schema';
  end if;

  if pg_get_functiondef('taxos_prototype.validate_client_assignment()'::regprocedure)
       ilike '%taxos_prototype.is_active_firm_member%'
     or pg_get_functiondef('taxos_prototype.validate_client_assignment()'::regprocedure)
       ilike '%taxos_prototype.is_firm_manager%'
     or pg_get_functiondef('taxos_prototype.validate_client_assignment()'::regprocedure)
       ilike '%taxos_prototype.is_active_firm_membership%' then
    raise exception 'Client assignment validator still references helpers in the old schema';
  end if;
end;
$$;
