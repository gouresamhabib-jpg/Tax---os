-- Persistent office team management and auditable membership changes.
begin;

create table if not exists taxos_prototype.firm_membership_events (
  id uuid primary key default gen_random_uuid(),
  firm_id uuid not null references taxos_prototype.firms(id) on delete cascade,
  membership_id uuid references taxos_prototype.firm_memberships(id) on delete set null,
  actor_user_id uuid references auth.users(id) on delete set null,
  event_type text not null check (
    event_type in (
      'invited',
      'accepted',
      'role_changed',
      'suspended',
      'reactivated',
      'revoked',
      'invitation_cancelled'
    )
  ),
  email text,
  old_role text,
  new_role text,
  old_status text,
  new_status text,
  created_at timestamptz not null default now()
);

create index if not exists firm_membership_events_firm_created_idx
  on taxos_prototype.firm_membership_events (firm_id, created_at desc);

alter table taxos_prototype.firm_membership_events enable row level security;

revoke all on table taxos_prototype.firm_membership_events from public, anon, authenticated;
grant select on table taxos_prototype.firm_membership_events to authenticated;

drop policy if exists firm_membership_events_select_admins
  on taxos_prototype.firm_membership_events;

create policy firm_membership_events_select_admins
  on taxos_prototype.firm_membership_events
  for select
  to authenticated
  using (
    private.has_firm_role(firm_id, array['owner', 'admin'])
  );

create or replace function taxos_prototype.list_firm_team(p_firm_id uuid)
returns table (
  membership_id uuid,
  user_id uuid,
  display_name text,
  email text,
  role text,
  status text,
  created_at timestamptz
)
language plpgsql
stable
security definer
set search_path = pg_catalog, auth, taxos_prototype, private
as $function$
begin
  if auth.uid() is null then
    raise exception 'Authentication required' using errcode = '42501';
  end if;

  if not private.has_firm_role(
    p_firm_id,
    array['owner', 'admin', 'manager']
  ) then
    raise exception 'Office management permission required' using errcode = '42501';
  end if;

  return query
  select
    membership.id,
    membership.user_id,
    coalesce(
      nullif(btrim(auth_user.raw_user_meta_data ->> 'full_name'), ''),
      nullif(btrim(auth_user.raw_user_meta_data ->> 'name'), ''),
      auth_user.email
    )::text,
    auth_user.email::text,
    membership.role,
    membership.status,
    membership.created_at
  from taxos_prototype.firm_memberships as membership
  join auth.users as auth_user on auth_user.id = membership.user_id
  where membership.firm_id = p_firm_id
  order by
    case membership.status
      when 'active' then 0
      when 'invited' then 1
      when 'suspended' then 2
      else 3
    end,
    case membership.role
      when 'owner' then 0
      when 'admin' then 1
      when 'manager' then 2
      else 3
    end,
    lower(auth_user.email);
end;
$function$;

revoke all on function taxos_prototype.list_firm_team(uuid) from public, anon;
grant execute on function taxos_prototype.list_firm_team(uuid) to authenticated;

comment on table taxos_prototype.firm_membership_events is
  'Append-only audit trail for office membership invitations and access changes.';
comment on function taxos_prototype.list_firm_team(uuid) is
  'Returns office memberships to active owner/admin/manager users only.';

commit;
