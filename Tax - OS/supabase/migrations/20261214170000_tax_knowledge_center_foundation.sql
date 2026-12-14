-- TaxOS tax research center: firm-scoped tax taxonomy, legislation, instructions,
-- article-level references, and links from appeal precedents to legal sources.

create table if not exists taxos_prototype.tax_knowledge_tax_types (
  id uuid primary key default gen_random_uuid(),
  firm_id uuid not null references taxos_prototype.firms(id) on delete cascade,
  code text not null,
  name_ar text not null,
  name_en text not null,
  sort_order integer not null default 100,
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  unique (firm_id, code),
  unique (firm_id, id)
);

create table if not exists taxos_prototype.tax_knowledge_documents (
  id uuid primary key default gen_random_uuid(),
  firm_id uuid not null references taxos_prototype.firms(id) on delete cascade,
  document_type text not null check (document_type in ('law','executive_regulation','ministerial_decree','executive_instruction','circular','periodical_book','official_guidance','court_ruling','other')),
  title text not null,
  document_number text,
  document_year integer,
  issuing_authority text,
  issued_at date,
  effective_from date,
  effective_to date,
  legal_status text not null default 'unknown' check (legal_status in ('in_force','amended','repealed','superseded','unknown')),
  source_url text,
  storage_path text,
  extracted_text text,
  summary text,
  verification_status text not null default 'unverified' check (verification_status in ('official_source','verified_copy','unverified')),
  created_by_membership_id uuid not null,
  updated_by_membership_id uuid,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (firm_id, id),
  foreign key (firm_id, created_by_membership_id) references taxos_prototype.firm_memberships(firm_id, id),
  foreign key (firm_id, updated_by_membership_id) references taxos_prototype.firm_memberships(firm_id, id)
);

create table if not exists taxos_prototype.tax_knowledge_document_tax_types (
  firm_id uuid not null,
  document_id uuid not null,
  tax_type_id uuid not null,
  created_at timestamptz not null default now(),
  primary key (firm_id, document_id, tax_type_id),
  foreign key (firm_id, document_id) references taxos_prototype.tax_knowledge_documents(firm_id, id) on delete cascade,
  foreign key (firm_id, tax_type_id) references taxos_prototype.tax_knowledge_tax_types(firm_id, id) on delete cascade
);

create table if not exists taxos_prototype.tax_knowledge_articles (
  id uuid primary key default gen_random_uuid(),
  firm_id uuid not null,
  document_id uuid not null,
  article_number text not null,
  article_title text,
  article_text text,
  effective_from date,
  effective_to date,
  version_label text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (firm_id, id),
  foreign key (firm_id, document_id) references taxos_prototype.tax_knowledge_documents(firm_id, id) on delete cascade
);

create table if not exists taxos_prototype.tax_appeal_case_knowledge_links (
  id uuid primary key default gen_random_uuid(),
  firm_id uuid not null,
  appeal_case_id uuid not null,
  knowledge_document_id uuid,
  knowledge_article_id uuid,
  relation_type text not null default 'legal_basis' check (relation_type in ('legal_basis','interpretation','procedure','similar_reference','contrary_reference')),
  notes text,
  created_by_membership_id uuid not null,
  created_at timestamptz not null default now(),
  check (knowledge_document_id is not null or knowledge_article_id is not null),
  foreign key (firm_id, appeal_case_id) references taxos_prototype.tax_appeal_cases(firm_id, id) on delete cascade,
  foreign key (firm_id, knowledge_document_id) references taxos_prototype.tax_knowledge_documents(firm_id, id) on delete cascade,
  foreign key (firm_id, knowledge_article_id) references taxos_prototype.tax_knowledge_articles(firm_id, id) on delete cascade,
  foreign key (firm_id, created_by_membership_id) references taxos_prototype.firm_memberships(firm_id, id)
);

create index if not exists tax_knowledge_documents_firm_type_idx on taxos_prototype.tax_knowledge_documents(firm_id, document_type, document_year desc);
create index if not exists tax_knowledge_documents_firm_effective_idx on taxos_prototype.tax_knowledge_documents(firm_id, effective_from, effective_to);
create index if not exists tax_knowledge_articles_firm_document_idx on taxos_prototype.tax_knowledge_articles(firm_id, document_id, article_number);
create index if not exists tax_knowledge_documents_search_idx on taxos_prototype.tax_knowledge_documents using gin (to_tsvector('simple', coalesce(title,'') || ' ' || coalesce(extracted_text,'') || ' ' || coalesce(summary,'')));
create index if not exists tax_knowledge_articles_search_idx on taxos_prototype.tax_knowledge_articles using gin (to_tsvector('simple', coalesce(article_number,'') || ' ' || coalesce(article_title,'') || ' ' || coalesce(article_text,'')));

alter table taxos_prototype.tax_knowledge_tax_types enable row level security;
alter table taxos_prototype.tax_knowledge_documents enable row level security;
alter table taxos_prototype.tax_knowledge_document_tax_types enable row level security;
alter table taxos_prototype.tax_knowledge_articles enable row level security;
alter table taxos_prototype.tax_appeal_case_knowledge_links enable row level security;

create policy tax_knowledge_tax_types_select_member on taxos_prototype.tax_knowledge_tax_types for select using (private.is_active_firm_member(firm_id));
create policy tax_knowledge_tax_types_insert_manager on taxos_prototype.tax_knowledge_tax_types for insert with check (private.is_active_firm_member(firm_id) and private.is_firm_manager(firm_id));
create policy tax_knowledge_tax_types_update_manager on taxos_prototype.tax_knowledge_tax_types for update using (private.is_firm_manager(firm_id)) with check (private.is_firm_manager(firm_id));
create policy tax_knowledge_tax_types_delete_manager on taxos_prototype.tax_knowledge_tax_types for delete using (private.is_firm_manager(firm_id));

create policy tax_knowledge_documents_select_member on taxos_prototype.tax_knowledge_documents for select using (private.is_active_firm_member(firm_id));
create policy tax_knowledge_documents_insert_member on taxos_prototype.tax_knowledge_documents for insert with check (private.is_active_firm_membership(firm_id, created_by_membership_id));
create policy tax_knowledge_documents_update_author_or_manager on taxos_prototype.tax_knowledge_documents for update using (
  private.is_active_firm_member(firm_id) and (private.is_firm_manager(firm_id) or exists (
    select 1 from taxos_prototype.firm_memberships m
    where m.firm_id = tax_knowledge_documents.firm_id
      and m.id = tax_knowledge_documents.created_by_membership_id
      and m.user_id = auth.uid() and m.status = 'active'
  ))
) with check (
  private.is_active_firm_member(firm_id)
  and (updated_by_membership_id is null or private.is_active_firm_membership(firm_id, updated_by_membership_id))
);
create policy tax_knowledge_documents_delete_manager on taxos_prototype.tax_knowledge_documents for delete using (private.is_firm_manager(firm_id));

create policy tax_knowledge_document_tax_types_select_member on taxos_prototype.tax_knowledge_document_tax_types for select using (private.is_active_firm_member(firm_id));
create policy tax_knowledge_document_tax_types_insert_member on taxos_prototype.tax_knowledge_document_tax_types for insert with check (private.is_active_firm_member(firm_id));
create policy tax_knowledge_document_tax_types_delete_manager on taxos_prototype.tax_knowledge_document_tax_types for delete using (private.is_firm_manager(firm_id));

create policy tax_knowledge_articles_select_member on taxos_prototype.tax_knowledge_articles for select using (private.is_active_firm_member(firm_id));
create policy tax_knowledge_articles_insert_member on taxos_prototype.tax_knowledge_articles for insert with check (private.is_active_firm_member(firm_id));
create policy tax_knowledge_articles_update_member on taxos_prototype.tax_knowledge_articles for update using (private.is_active_firm_member(firm_id)) with check (private.is_active_firm_member(firm_id));
create policy tax_knowledge_articles_delete_manager on taxos_prototype.tax_knowledge_articles for delete using (private.is_firm_manager(firm_id));

create policy tax_appeal_case_knowledge_links_select_member on taxos_prototype.tax_appeal_case_knowledge_links for select using (private.is_active_firm_member(firm_id));
create policy tax_appeal_case_knowledge_links_insert_member on taxos_prototype.tax_appeal_case_knowledge_links for insert with check (private.is_active_firm_membership(firm_id, created_by_membership_id));
create policy tax_appeal_case_knowledge_links_delete_manager on taxos_prototype.tax_appeal_case_knowledge_links for delete using (private.is_firm_manager(firm_id));

insert into taxos_prototype.tax_knowledge_tax_types (firm_id, code, name_ar, name_en, sort_order)
select f.id, v.code, v.name_ar, v.name_en, v.sort_order
from taxos_prototype.firms f
cross join (values
  ('income_tax','ضريبة الدخل','Income Tax',10),
  ('vat','ضريبة القيمة المضافة','Value Added Tax',20),
  ('payroll','كسب العمل والمرتبات','Payroll Tax',30),
  ('withholding','الخصم والتحصيل تحت حساب الضريبة','Withholding Tax',40),
  ('stamp','ضريبة الدمغة','Stamp Tax',50),
  ('real_estate','الضريبة العقارية','Real Estate Tax',60),
  ('other','ضرائب أخرى','Other Taxes',100)
) as v(code,name_ar,name_en,sort_order)
on conflict (firm_id, code) do nothing;
