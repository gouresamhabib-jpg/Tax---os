alter table taxos_prototype.tax_appeal_cases
  add constraint tax_appeal_cases_firm_id_id_unique unique (firm_id, id);

create table taxos_prototype.tax_appeal_case_documents (
  id uuid primary key default gen_random_uuid(),
  firm_id uuid not null references taxos_prototype.firms(id) on delete cascade,
  case_id uuid not null,
  file_name text not null,
  storage_path text not null unique,
  content_type text,
  file_size bigint not null check (file_size > 0 and file_size <= 20971520),
  uploaded_by_membership_id uuid not null,
  created_at timestamptz not null default now(),
  constraint tax_appeal_case_documents_case_fk
    foreign key (firm_id, case_id)
    references taxos_prototype.tax_appeal_cases (firm_id, id)
    on delete cascade,
  constraint tax_appeal_case_documents_uploader_fk
    foreign key (firm_id, uploaded_by_membership_id)
    references taxos_prototype.firm_memberships (firm_id, id),
  constraint tax_appeal_case_documents_path_matches
    check (storage_path = 'appeals/' || firm_id::text || '/' || case_id::text || '/' || id::text || '/' || file_name)
);

create index tax_appeal_case_documents_case_idx
  on taxos_prototype.tax_appeal_case_documents (firm_id, case_id, created_at desc);

alter table taxos_prototype.tax_appeal_case_documents enable row level security;
grant select, insert, delete on taxos_prototype.tax_appeal_case_documents to authenticated;

create policy tax_appeal_case_documents_select_member
on taxos_prototype.tax_appeal_case_documents
for select to authenticated
using (private.is_active_firm_member(firm_id));

create policy tax_appeal_case_documents_insert_uploader
on taxos_prototype.tax_appeal_case_documents
for insert to authenticated
with check (
  private.is_active_firm_membership(firm_id, uploaded_by_membership_id)
  and exists (
    select 1 from taxos_prototype.firm_memberships m
    where m.firm_id = tax_appeal_case_documents.firm_id
      and m.id = taxos_prototype.tax_appeal_case_documents.uploaded_by_membership_id
      and m.user_id = auth.uid() and m.status = 'active'
  )
);

create policy tax_appeal_case_documents_delete_uploader_or_manager
on taxos_prototype.tax_appeal_case_documents
for delete to authenticated
using (
  private.is_active_firm_member(firm_id)
  and (
    private.is_firm_manager(firm_id)
    or exists (
      select 1 from taxos_prototype.firm_memberships m
      where m.firm_id = taxos_prototype.tax_appeal_case_documents.firm_id
        and m.id = taxos_prototype.tax_appeal_case_documents.uploaded_by_membership_id
        and m.user_id = auth.uid() and m.status = 'active'
    )
  )
);

create policy tax_appeal_documents_storage_insert
on storage.objects for insert to authenticated
with check (
  bucket_id = 'taxos-client-documents'
  and split_part(name, '/', 1) = 'appeals'
  and exists (
    select 1 from taxos_prototype.tax_appeal_case_documents d
    join taxos_prototype.firm_memberships m on m.firm_id = d.firm_id and m.id = d.uploaded_by_membership_id
    where d.storage_path = objects.name and m.user_id = auth.uid()
      and m.status = 'active' and private.is_active_firm_member(d.firm_id)
  )
);

create policy tax_appeal_documents_storage_select
on storage.objects for select to authenticated
using (
  bucket_id = 'taxos-client-documents'
  and split_part(name, '/', 1) = 'appeals'
  and exists (
    select 1 from taxos_prototype.tax_appeal_case_documents d
    where d.storage_path = objects.name and private.is_active_firm_member(d.firm_id)
  )
);

create policy tax_appeal_documents_storage_delete
on storage.objects for delete to authenticated
using (
  bucket_id = 'taxos-client-documents'
  and split_part(name, '/', 1) = 'appeals'
  and exists (
    select 1 from taxos_prototype.tax_appeal_case_documents d
    where d.storage_path = objects.name and private.is_active_firm_member(d.firm_id)
      and (
        private.is_firm_manager(d.firm_id)
        or exists (
          select 1 from taxos_prototype.firm_memberships m
          where m.firm_id = d.firm_id and m.id = d.uploaded_by_membership_id
            and m.user_id = auth.uid() and m.status = 'active'
        )
      )
  )
);
