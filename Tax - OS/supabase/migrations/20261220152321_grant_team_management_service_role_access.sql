-- The team-management Edge Function uses the service-role client for
-- membership administration and appends immutable membership audit events.
-- Keep the grant surface limited to the operations performed by that function.

GRANT SELECT, INSERT, UPDATE
ON TABLE taxos_prototype.firm_memberships
TO service_role;

GRANT INSERT
ON TABLE taxos_prototype.firm_membership_events
TO service_role;

NOTIFY pgrst, 'reload schema';
