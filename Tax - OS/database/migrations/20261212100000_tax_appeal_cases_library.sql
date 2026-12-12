create table if not exists taxos_prototype.tax_appeal_cases (
  id uuid primary key default gen_random_uuid(),
  firm_id uuid not null references taxos_prototype.firms(id) on delete restrict,
  title text not null check (length(btrim(title)) > 0),
  tax_type text not null check (length(btrim(tax_type)) > 0),
  tax_office text,
  reference_number text,
  case_date date,
  facts text,
  legal_basis text,
  legal_articles text,
  committee_decision text,
  outcome text check (outcome is null or outcome in ('accepted','partially_accepted','rejected','settled','pending','other')),
  appeal_memo text,
  keywords text[] not null default '{}',
  created_by_membership_id uuid not null,
  updated_by_membership_id uuid,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint tax_appeal_cases_creator_fk foreign key (firm_id, created_by_membership_id)
    references taxos_prototype.firm_memberships(firm_id,id) on delete restrict,
  constraint tax_appeal_cases_updater_fk foreign key (firm_id, updated_by_membership_id)
    references taxos_prototype.firm_memberships(firm_id,id) on delete restrict
);
create index if not exists tax_appeal_cases_firm_date_idx
  on taxos_prototype.tax_appeal_cases(firm_id, case_date desc nulls last);
create index if not exists tax_appeal_cases_firm_tax_type_idx
  on taxos_prototype.tax_appeal_cases(firm_id, tax_type);
alter table taxos_prototype.tax_appeal_cases enable row level security;
create policy tax_appeal_cases_select_member on taxos_prototype.tax_appeal_cases
  for select to authenticated using (private.is_active_firm_member(firm_id));
create policy tax_appeal_cases_insert_member on taxos_prototype.tax_appeal_cases
  for insert to authenticated with check (
    private.is_active_firm_membership(firm_id, created_by_membership_id)
    and exists (select 1 from taxos_prototype.firm_memberships m
      where m.firm_id=tax_appeal_cases.firm_id
        and m.id=tax_appeal_cases.created_by_membership_id
        and m.user_id=auth.uid() and m.status='active')
  );
create policy tax_appeal_cases_update_author_or_manager on taxos_prototype.tax_appeal_cases
  for update to authenticated using (
    private.is_active_firm_member(firm_id)
    and (private.is_firm_manager(firm_id)
      or exists (select 1 from taxos_prototype.firm_memberships m
        where m.firm_id=tax_appeal_cases.firm_id
          and m.id=tax_appeal_cases.created_by_membership_id
          and m.user_id=auth.uid() and m.status='active'))
  ) with check (
    private.is_active_firm_membership(firm_id, created_by_membership_id)
    and (private.is_firm_manager(firm_id)
      or exists (select 1 from taxos_prototype.firm_memberships m
        where m.firm_id=tax_appeal_cases.firm_id
          and m.id=tax_appeal_cases.created_by_membership_id
          and m.user_id=auth.uid() and m.status='active'))
    and (updated_by_membership_id is null or private.is_active_firm_membership(firm_id, updated_by_membership_id))
  );
revoke all on taxos_prototype.tax_appeal_cases from anon, authenticated;
grant select, insert, update on taxos_prototype.tax_appeal_cases to authenticated;
create or replace function private.set_tax_appeal_case_updated_at()
returns trigger language plpgsql security invoker
set search_path = pg_catalog, taxos_prototype as $$
begin
  new.updated_at := now();
  return new;
end; $$;
revoke all on function private.set_tax_appeal_case_updated_at() from public, anon, authenticated;
create trigger tax_appeal_cases_updated_at before update on taxos_prototype.tax_appeal_cases
for each row execute function private.set_tax_appeal_case_updated_at();