-- Official-source discovery and human approval queue for TaxOS.
create table if not exists taxos_prototype.tax_import_sources (
  id uuid primary key default gen_random_uuid(),
  firm_id uuid not null references taxos_prototype.firms(id) on delete cascade,
  source_name text not null,
  base_url text not null,
  source_kind text not null default 'tax_authority',
  is_active boolean not null default true,
  last_scanned_at timestamptz,
  last_scan_status text,
  created_at timestamptz not null default now(),
  unique (firm_id, base_url),
  unique (firm_id, id)
);

create table if not exists taxos_prototype.tax_import_candidates (
  id uuid primary key default gen_random_uuid(),
  firm_id uuid not null references taxos_prototype.firms(id) on delete cascade,
  source_id uuid not null,
  title text not null,
  source_url text not null,
  discovered_from_url text not null,
  detected_document_type text not null default 'other'
    check (detected_document_type in ('law','executive_regulation','ministerial_decree','executive_instruction','circular','periodical_book','official_guidance','court_ruling','other')),
  content_type text,
  published_at date,
  status text not null default 'pending'
    check (status in ('pending','approved','rejected','imported')),
  review_notes text,
  reviewed_by_membership_id uuid,
  reviewed_at timestamptz,
  imported_document_id uuid,
  discovered_at timestamptz not null default now(),
  unique (firm_id, source_url),
  foreign key (firm_id, source_id) references taxos_prototype.tax_import_sources(firm_id, id) on delete cascade,
  foreign key (firm_id, reviewed_by_membership_id) references taxos_prototype.firm_memberships(firm_id, id),
  foreign key (firm_id, imported_document_id) references taxos_prototype.tax_knowledge_documents(firm_id, id)
);

create index if not exists tax_import_candidates_review_idx
  on taxos_prototype.tax_import_candidates(firm_id, status, discovered_at desc);

alter table taxos_prototype.tax_import_sources enable row level security;
alter table taxos_prototype.tax_import_candidates enable row level security;

create policy tax_import_sources_select_member on taxos_prototype.tax_import_sources for select using (private.is_active_firm_member(firm_id));
create policy tax_import_sources_insert_manager on taxos_prototype.tax_import_sources for insert with check (private.is_active_firm_member(firm_id) and private.is_firm_manager(firm_id));
create policy tax_import_sources_update_manager on taxos_prototype.tax_import_sources for update using (private.is_firm_manager(firm_id)) with check (private.is_firm_manager(firm_id));
create policy tax_import_sources_delete_manager on taxos_prototype.tax_import_sources for delete using (private.is_firm_manager(firm_id));

create policy tax_import_candidates_select_member on taxos_prototype.tax_import_candidates for select using (private.is_active_firm_member(firm_id));
create policy tax_import_candidates_insert_member on taxos_prototype.tax_import_candidates for insert with check (private.is_active_firm_member(firm_id));
create policy tax_import_candidates_update_manager on taxos_prototype.tax_import_candidates for update using (private.is_firm_manager(firm_id)) with check (private.is_firm_manager(firm_id));
create policy tax_import_candidates_delete_manager on taxos_prototype.tax_import_candidates for delete using (private.is_firm_manager(firm_id));

grant usage on schema taxos_prototype to authenticated;
grant select, insert, update, delete on taxos_prototype.tax_import_sources to authenticated;
grant select, insert, update, delete on taxos_prototype.tax_import_candidates to authenticated;

insert into taxos_prototype.tax_import_sources (firm_id, source_name, base_url, source_kind)
select f.id, v.source_name, v.base_url, v.source_kind
from taxos_prototype.firms f
cross join (values
  ('مصلحة الضرائب المصرية - الموقع الرئيسي','https://eta.gov.eg/ar/home','tax_authority'),
  ('مصلحة الضرائب المصرية - الأخبار','https://eta.gov.eg/ar/news','news')
) as v(source_name,base_url,source_kind)
on conflict (firm_id, base_url) do nothing;
