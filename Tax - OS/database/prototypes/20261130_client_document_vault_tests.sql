-- Client document vault tenancy and filing-period linkage tests.
-- Run after all TaxOS migrations on a disposable local Supabase instance.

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

insert into taxos_prototype.firms (name, created_by)
values ('Document Vault Firm A', :'user_a'::uuid)
returning id as firm_a_id \gset

select id as owner_a_membership_id
from taxos_prototype.firm_memberships
where firm_id = :'firm_a_id'::uuid and user_id = :'user_a'::uuid
\gset

insert into taxos_prototype.clients (firm_id, client_type, display_name, created_by)
values (:'firm_a_id'::uuid, 'company', 'Document Client A', :'user_a'::uuid)
returning id as client_a_id \gset

insert into taxos_prototype.client_tax_obligations (
  firm_id, client_id, obligation_id, created_by_membership_id
)
select :'firm_a_id'::uuid, :'client_a_id'::uuid, id, :'owner_a_membership_id'::uuid
from taxos_prototype.tax_obligation_catalog
where code = 'VAT_RETURN'
returning id as client_obligation_a_id \gset

set local role authenticated;
select set_config('request.jwt.claim.sub', :'user_a', true);
select set_config('request.jwt.claims', json_build_object('sub', :'user_a')::text, true);

insert into taxos_prototype.tax_filing_periods (
  firm_id, client_id, client_tax_obligation_id,
  period_start, period_end, due_date, status,
  assignee_membership_id, reviewer_membership_id,
  created_by_membership_id, updated_by_membership_id
)
values (
  :'firm_a_id'::uuid, :'client_a_id'::uuid, :'client_obligation_a_id'::uuid,
  date '2026-10-01', date '2026-10-31', date '2026-11-15', 'not_started',
  :'owner_a_membership_id'::uuid, null,
  :'owner_a_membership_id'::uuid, :'owner_a_membership_id'::uuid
)
returning id as filing_period_a_id \gset

insert into taxos_prototype.client_documents (
  firm_id, client_id, filing_period_id, category, title,
  original_file_name, mime_type, file_size_bytes,
  document_date, expires_on, uploaded_by_membership_id
)
values (
  :'firm_a_id'::uuid, :'client_a_id'::uuid, :'filing_period_a_id'::uuid,
  'tax_return', 'VAT return support', 'vat-support.pdf',
  'application/pdf', 1024, date '2026-11-01', date '2027-11-01',
  :'owner_a_membership_id'::uuid
)
returning id as document_a_id \gset

select set_config('taxos_test.firm_a_id', :'firm_a_id', true);
select set_config('taxos_test.document_a_id', :'document_a_id', true);

do $$
begin
  if (select count(*) from taxos_prototype.client_documents
      where id = current_setting('taxos_test.document_a_id')::uuid) <> 1 then
    raise exception 'Uploader must be able to read the new document metadata';
  end if;
  if not exists (
    select 1 from taxos_prototype.client_documents d
    join taxos_prototype.tax_filing_periods p
      on p.firm_id = d.firm_id
     and p.client_id = d.client_id
     and p.id = d.filing_period_id
    where d.id = current_setting('taxos_test.document_a_id')::uuid
  ) then
    raise exception 'Document must remain linked to a filing period for the same client';
  end if;
end;
$$;

reset role;

insert into taxos_prototype.firms (name, created_by)
values ('Document Vault Firm B', :'user_b'::uuid)
returning id as firm_b_id \gset

set local role authenticated;
select set_config('request.jwt.claim.sub', :'user_b', true);
select set_config('request.jwt.claims', json_build_object('sub', :'user_b')::text, true);

do $$
begin
  if (select count(*) from taxos_prototype.client_documents
      where id = current_setting('taxos_test.document_a_id')::uuid) <> 0 then
    raise exception 'A user from another firm must not see the document';
  end if;
end;
$$;

update taxos_prototype.client_documents
set title = 'Cross-tenant modification'
where id = current_setting('taxos_test.document_a_id')::uuid;

reset role;

do $$
begin
  if not exists (
    select 1 from pg_policies
    where schemaname = 'storage'
      and tablename = 'objects'
      and policyname = 'taxos_client_documents_insert'
  ) then
    raise exception 'Private document upload Storage policy is missing';
  end if;
  if not exists (
    select 1 from pg_policies
    where schemaname = 'storage'
      and tablename = 'objects'
      and policyname = 'taxos_client_documents_select'
  ) then
    raise exception 'Private document download Storage policy is missing';
  end if;
end;
$$;

rollback;

\echo 'Client document vault tenancy tests passed; fixture data rolled back.'
