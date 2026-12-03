-- Keep auth.users directory data behind the authenticated team-management Edge Function.
drop function if exists taxos_prototype.list_firm_team(uuid);
