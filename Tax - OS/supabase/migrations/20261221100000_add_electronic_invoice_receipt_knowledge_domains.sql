-- Add a separate, hierarchical research domain for Egypt's electronic invoice/receipt systems.
-- Existing tax types remain unchanged; documents can be linked to multiple domains and tax types.
create table if not exists taxos_prototype.tax_knowledge_domains (
 id uuid primary key default gen_random_uuid(), firm_id uuid not null, parent_id uuid null,
 code text not null, name_ar text not null, name_en text not null, sort_order integer not null default 0,
 is_active boolean not null default true, created_at timestamptz not null default now(),
 unique (firm_id,id), unique (firm_id,code),
 foreign key (firm_id,parent_id) references taxos_prototype.tax_knowledge_domains(firm_id,id) on delete restrict
);
create table if not exists taxos_prototype.tax_knowledge_document_domains (
 firm_id uuid not null, document_id uuid not null, domain_id uuid not null, created_at timestamptz not null default now(),
 primary key (firm_id,document_id,domain_id),
 foreign key (firm_id,document_id) references taxos_prototype.tax_knowledge_documents(firm_id,id) on delete cascade,
 foreign key (firm_id,domain_id) references taxos_prototype.tax_knowledge_domains(firm_id,id) on delete cascade
);
create index if not exists tax_knowledge_domains_parent_idx on taxos_prototype.tax_knowledge_domains(firm_id,parent_id,sort_order);
create index if not exists tax_knowledge_document_domains_domain_idx on taxos_prototype.tax_knowledge_document_domains(firm_id,domain_id);
alter table taxos_prototype.tax_knowledge_domains enable row level security;
alter table taxos_prototype.tax_knowledge_document_domains enable row level security;
create policy tax_knowledge_domains_select_member on taxos_prototype.tax_knowledge_domains for select to authenticated using (private.is_active_firm_member(firm_id));
create policy tax_knowledge_domains_insert_manager on taxos_prototype.tax_knowledge_domains for insert to authenticated with check (private.is_active_firm_member(firm_id) and private.is_firm_manager(firm_id));
create policy tax_knowledge_domains_update_manager on taxos_prototype.tax_knowledge_domains for update to authenticated using (private.is_active_firm_member(firm_id) and private.is_firm_manager(firm_id)) with check (private.is_active_firm_member(firm_id) and private.is_firm_manager(firm_id));
create policy tax_knowledge_domains_delete_manager on taxos_prototype.tax_knowledge_domains for delete to authenticated using (private.is_firm_manager(firm_id));
create policy tax_knowledge_document_domains_select_member on taxos_prototype.tax_knowledge_document_domains for select to authenticated using (private.is_active_firm_member(firm_id));
create policy tax_knowledge_document_domains_insert_member on taxos_prototype.tax_knowledge_document_domains for insert to authenticated with check (private.is_active_firm_member(firm_id));
create policy tax_knowledge_document_domains_delete_manager on taxos_prototype.tax_knowledge_document_domains for delete to authenticated using (private.is_firm_manager(firm_id));
grant select, insert, update, delete on taxos_prototype.tax_knowledge_domains to authenticated;
grant select, insert, delete on taxos_prototype.tax_knowledge_document_domains to authenticated;
insert into taxos_prototype.tax_knowledge_domains(firm_id,parent_id,code,name_ar,name_en,sort_order)
select distinct firm_id,null::uuid,'electronic_invoice_receipt','الفاتورة والإيصال الإلكتروني','Electronic Invoice & Receipt',80
from taxos_prototype.tax_knowledge_tax_types on conflict (firm_id,code) do update set name_ar=excluded.name_ar,name_en=excluded.name_en,is_active=true;
with parents as (select id,firm_id from taxos_prototype.tax_knowledge_domains where code='electronic_invoice_receipt' and parent_id is null),
children(code,name_ar,name_en,sort_order) as (values
('e_invoice','منظومة الفاتورة الإلكترونية','E-Invoice System',1),
('e_receipt','منظومة الإيصال الإلكتروني','E-Receipt System',2),
('registration','التسجيل والانضمام للمنظومة','Registration & Onboarding',3),
('technical_integration','التكامل الفني وواجهات API','Technical Integration & APIs',4),
('coding','الأكواد والتكويد','Codes & Classification',5),
('digital_signature','التوقيع والختم الإلكتروني','Digital Signature & Seal',6),
('cancellations_notifications','الإلغاءات والإشعارات والتعديلات','Cancellations, Notifications & Amendments',7),
('official_guides','القرارات والتعليمات والأدلة الفنية','Decisions, Instructions & Technical Guides',8))
insert into taxos_prototype.tax_knowledge_domains(firm_id,parent_id,code,name_ar,name_en,sort_order)
select p.firm_id,p.id,c.code,c.name_ar,c.name_en,c.sort_order from parents p cross join children c
on conflict (firm_id,code) do update set parent_id=excluded.parent_id,name_ar=excluded.name_ar,name_en=excluded.name_en,sort_order=excluded.sort_order,is_active=true;
-- Only classify documents whose title/source explicitly identifies the electronic invoice/receipt systems.
-- Link all clear electronic-invoice/receipt records to the parent domain.
insert into taxos_prototype.tax_knowledge_document_domains(firm_id,document_id,domain_id)
select d.firm_id,d.id,dom.id from taxos_prototype.tax_knowledge_documents d
join taxos_prototype.tax_knowledge_domains dom on dom.firm_id=d.firm_id and dom.code='electronic_invoice_receipt'
where (coalesce(d.title,'')||' '||coalesce(d.source_url,'')||' '||coalesce(d.summary,'')) ~* '(الفاتورة الإلكترونية|الايصال الإلكتروني|الإيصال الإلكتروني|e.invoice|e.receipt|electronic invoice|electronic receipt)'
on conflict do nothing;
-- Assign a child topic only when the document text clearly identifies that topic.
insert into taxos_prototype.tax_knowledge_document_domains(firm_id,document_id,domain_id)
select d.firm_id,d.id,dom.id from taxos_prototype.tax_knowledge_documents d
join taxos_prototype.tax_knowledge_domains dom on dom.firm_id=d.firm_id
where (
 (dom.code='registration' and (coalesce(d.title,'')||' '||coalesce(d.summary,'')) ~* '(تسجيل|الانضمام|registration|onboarding)') or
 (dom.code='e_invoice' and (coalesce(d.title,'')||' '||coalesce(d.summary,'')) ~* '(فاتورة إلكترونية|الفاتورة الإلكترونية|e.invoice|electronic invoice)') or
 (dom.code='e_receipt' and (coalesce(d.title,'')||' '||coalesce(d.summary,'')) ~* '(إيصال إلكتروني|الإيصال الإلكتروني|e.receipt|electronic receipt)') or
 (dom.code='technical_integration' and (coalesce(d.title,'')||' '||coalesce(d.summary,'')) ~* '(api|تكامل فني|integration)') or
 (dom.code='coding' and (coalesce(d.title,'')||' '||coalesce(d.summary,'')) ~* '(أكواد|تكويد|codes|classification)') or
 (dom.code='digital_signature' and (coalesce(d.title,'')||' '||coalesce(d.summary,'')) ~* '(توقيع إلكتروني|ختم إلكتروني|digital signature|e.seal)') or
 (dom.code='cancellations_notifications' and (coalesce(d.title,'')||' '||coalesce(d.summary,'')) ~* '(إلغاء|إشعار|تعديل|cancellation|notification|amendment)') or
 (dom.code='official_guides' and (coalesce(d.title,'')||' '||coalesce(d.summary,'')) ~* '(دليل فني|تعليمات|قرار|technical guide|instructions|decision)')
)
on conflict do nothing;
