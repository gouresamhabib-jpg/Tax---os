-- Grant only the database privileges required by the trusted team-management Edge Function.
-- The secret key is never shipped to the Flutter client.
grant usage on schema taxos_prototype to service_role;

grant select, insert, update
  on table taxos_prototype.firm_memberships
  to service_role;

grant insert
  on table taxos_prototype.firm_membership_events
  to service_role;
