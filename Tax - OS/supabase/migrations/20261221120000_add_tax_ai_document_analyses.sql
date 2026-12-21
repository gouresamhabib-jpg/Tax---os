create table if not exists taxos_prototype.tax_ai_document_analyses (
 id uuid primary key default gen_random_uuid(),
 firm_id uuid not null,
 document_id uuid not null references taxos_prototype.tax_knowledge_documents(id) on delete cascade,
 requested_by uuid not null references auth.users(id) on delete restrict,
 provider text not null default 'openai',
 model text not null,
 status text not null default 'completed' check (status in ('completed','failed')),
 result jsonb not null,
 created_at timestamptz not null default now()
);
create index if not exists tax_ai_document_analyses_firm_document_created_idx
 on taxos_prototype.tax_ai_document_analyses (firm_id, document_id, created_at desc);
alter table taxos_prototype.tax_ai_document_analyses enable row level security;
drop policy if exists tax_ai_document_analyses_select_member on taxos_prototype.tax_ai_document_analyses;
create policy tax_ai_document_analyses_select_member
on taxos_prototype.tax_ai_document_analyses for select to authenticated
using (exists (
 select 1 from taxos_prototype.firm_memberships m
 where m.firm_id = tax_ai_document_analyses.firm_id
 and m.user_id = auth.uid() and m.status = 'active'
));
grant select on taxos_prototype.tax_ai_document_analyses to authenticated;
grant all on taxos_prototype.tax_ai_document_analyses to service_role;