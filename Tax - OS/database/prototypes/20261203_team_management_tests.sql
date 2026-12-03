-- Structural and privilege checks for persistent team management.
DO $$
DECLARE
  audit_table_oid oid := to_regclass('taxos_prototype.firm_membership_events');
BEGIN
  IF audit_table_oid IS NULL THEN
    RAISE EXCEPTION 'firm_membership_events table is missing';
  END IF;

  IF to_regprocedure('taxos_prototype.list_firm_team(uuid)') IS NOT NULL THEN
    RAISE EXCEPTION 'list_firm_team must not be exposed as a SECURITY DEFINER RPC';
  END IF;

  IF NOT (SELECT relrowsecurity FROM pg_class WHERE oid = audit_table_oid) THEN
    RAISE EXCEPTION 'RLS must be enabled on firm_membership_events';
  END IF;

  IF NOT has_schema_privilege('service_role', 'taxos_prototype', 'USAGE') THEN
    RAISE EXCEPTION 'service_role requires schema usage for the trusted Edge Function';
  END IF;

  IF NOT has_table_privilege('service_role', 'taxos_prototype.firm_memberships', 'SELECT')
     OR NOT has_table_privilege('service_role', 'taxos_prototype.firm_memberships', 'INSERT')
     OR NOT has_table_privilege('service_role', 'taxos_prototype.firm_memberships', 'UPDATE') THEN
    RAISE EXCEPTION 'service_role membership privileges are incomplete';
  END IF;

  IF NOT has_table_privilege('service_role', 'taxos_prototype.firm_membership_events', 'INSERT') THEN
    RAISE EXCEPTION 'service_role must be able to append membership audit events';
  END IF;

  IF has_table_privilege('authenticated', 'taxos_prototype.firm_membership_events', 'INSERT')
     OR has_table_privilege('anon', 'taxos_prototype.firm_membership_events', 'INSERT') THEN
    RAISE EXCEPTION 'Client roles must not be able to insert membership audit events';
  END IF;

  IF NOT EXISTS (
    SELECT 1
    FROM pg_policies
    WHERE schemaname = 'taxos_prototype'
      AND tablename = 'firm_membership_events'
      AND policyname = 'firm_membership_events_select_admins'
      AND cmd = 'SELECT'
  ) THEN
    RAISE EXCEPTION 'Owner/admin audit read policy is missing';
  END IF;
END;
$$;
