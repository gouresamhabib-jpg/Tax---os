-- Enable tenant-scoped Postgres Changes for workspace data.
-- Realtime still evaluates each subscriber's SELECT RLS policies.
DO $$
DECLARE
  v_table text;
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_publication WHERE pubname = 'supabase_realtime'
  ) THEN
    RAISE EXCEPTION 'Required publication supabase_realtime does not exist';
  END IF;

  FOREACH v_table IN ARRAY ARRAY[
    'clients',
    'client_assignments',
    'client_identifiers',
    'work_items',
    'firm_memberships'
  ] LOOP
    IF NOT EXISTS (
      SELECT 1
      FROM pg_publication_tables
      WHERE pubname = 'supabase_realtime'
        AND schemaname = 'taxos_prototype'
        AND tablename = v_table
    ) THEN
      EXECUTE format(
        'ALTER PUBLICATION supabase_realtime ADD TABLE %I.%I',
        'taxos_prototype',
        v_table
      );
    END IF;
  END LOOP;
END
$$;
