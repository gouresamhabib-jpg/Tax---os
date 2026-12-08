-- Allow active staff assigned to a client to view that client's encrypted
-- portal credentials. Editing remains restricted to firm managers.
create or replace function private.is_assigned_client_member(
  p_firm_id uuid,
  p_client_id uuid
)
returns boolean
language sql
stable
security definer
set search_path = pg_catalog, taxos_prototype, private, auth
as $$
  select
    auth.uid() is not null
    and private.is_active_firm_member(p_firm_id)
    and exists (
      select 1
      from taxos_prototype.client_assignments assignment
      join taxos_prototype.firm_memberships membership
        on membership.id = assignment.member_id
       and membership.firm_id = assignment.firm_id
       and membership.status = 'active'
      where assignment.firm_id = p_firm_id
        and assignment.client_id = p_client_id
        and assignment.ended_at is null
        and membership.user_id = auth.uid()
    );
$$;

revoke all on function private.is_assigned_client_member(uuid, uuid)
  from public, anon, authenticated;

create or replace function private.get_client_portal_credentials(
  p_firm_id uuid,
  p_client_id uuid
)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, taxos_prototype, private, vault, auth
as $$
declare
  v_credential_id uuid;
  v_secret_id uuid;
  v_secret text;
  v_membership_id uuid;
begin
  if auth.uid() is null then
    raise exception 'Authentication required' using errcode = '42501';
  end if;
  if not (
    private.is_firm_manager(p_firm_id)
    or private.is_assigned_client_member(p_firm_id, p_client_id)
  ) then
    raise exception 'Only managers or currently assigned client members can view portal credentials'
      using errcode = '42501';
  end if;

  select credentials.id, credentials.vault_secret_id
    into v_credential_id, v_secret_id
  from taxos_prototype.client_portal_credentials credentials
  where credentials.firm_id = p_firm_id
    and credentials.client_id = p_client_id;

  if v_secret_id is null then return '{}'::jsonb; end if;

  select decrypted.decrypted_secret into v_secret
  from vault.decrypted_secrets decrypted
  where decrypted.id = v_secret_id;

  if v_secret is null then return '{}'::jsonb; end if;

  select membership.id into v_membership_id
  from taxos_prototype.firm_memberships membership
  where membership.firm_id = p_firm_id
    and membership.user_id = auth.uid()
    and membership.status = 'active'
  limit 1;

  if v_membership_id is null then
    raise exception 'Active firm membership required' using errcode = '42501';
  end if;

  insert into taxos_prototype.client_activity_events (
    firm_id, client_id, event_type, title_ar, title_en,
    description, actor_membership_id, entity_table, entity_id, metadata
  ) values (
    p_firm_id, p_client_id, 'portal_credentials_viewed',
    'عرض بيانات دخول البوابات الإلكترونية',
    'Electronic portal credentials viewed',
    'تم عرض بيانات الدخول المشفرة للبوابات الإلكترونية.',
    v_membership_id, 'client_portal_credentials', v_credential_id,
    jsonb_build_object('portals', jsonb_build_array('e_invoice', 'old_tax_portal', 'new_tax_portal'))
  );

  return v_secret::jsonb;
end;
$$;

revoke all on function private.get_client_portal_credentials(uuid, uuid)
  from public, anon;
grant execute on function private.get_client_portal_credentials(uuid, uuid)
  to authenticated;

notify pgrst, 'reload schema';
