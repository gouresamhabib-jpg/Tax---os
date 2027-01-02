-- TaxOS Audit & Assurance Foundation
-- Source framework: Egyptian PM Decree 3725/2025, as amended by Decree 1274/2026.
-- This migration creates the extensible engagement/workpaper/compliance data model.
-- Standard paragraph content is intentionally loaded only after source-level verification.

create table if not exists taxos_prototype.audit_standard_catalog (
  id uuid primary key default gen_random_uuid(),
  standard_code text not null unique,
  title_ar text not null,
  title_en text,
  standard_family text not null check (standard_family in
    ('quality_management','audit','review','assurance','related_services','framework')),
  applies_to text[] not null default '{}',
  effective_from date not null default date '2027-01-01',
  source_reference text not null default 'PM Decree 3725/2025 (as amended)',
  source_url text,
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists taxos_prototype.audit_standard_requirements (
  id uuid primary key default gen_random_uuid(),
  standard_id uuid not null references taxos_prototype.audit_standard_catalog(id) on delete restrict,
  paragraph_ref text not null,
  requirement_title_ar text not null,
  requirement_summary_ar text not null,
  requirement_class text not null check (requirement_class in
    ('mandatory','conditional','application_guidance','definition','objective')),
  applicability_rule jsonb not null default '{}'::jsonb,
  source_page integer,
  source_verified boolean not null default false,
  source_version text not null default '2025 Gazette edition',
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (standard_id, paragraph_ref)
);

create table if not exists taxos_prototype.audit_engagements (
  id uuid primary key default gen_random_uuid(),
  firm_id uuid not null references taxos_prototype.firms(id) on delete restrict,
  client_id uuid not null,
  engagement_code text not null,
  title text not null check (length(btrim(title)) > 0),
  engagement_type text not null check (engagement_type in
    ('financial_statement_audit','limited_review','other_assurance','agreed_upon_procedures','compilation','other_related_service')),
  period_start date not null,
  period_end date not null,
  framework text not null default 'egyptian_accounting_standards',
  entity_size text check (entity_size in ('micro','small','medium','large','unknown')),
  public_interest_entity boolean not null default false,
  group_engagement boolean not null default false,
  status text not null default 'acceptance' check (status in
    ('acceptance','planning','fieldwork','completion','report_issued','file_closed','on_hold','withdrawn')),
  engagement_partner_membership_id uuid,
  manager_membership_id uuid,
  quality_reviewer_membership_id uuid,
  acceptance_decision text not null default 'pending' check (acceptance_decision in ('pending','accepted','rejected','continuance')),
  acceptance_rationale text,
  report_date date,
  file_closure_date date,
  created_by_membership_id uuid not null,
  updated_by_membership_id uuid,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint audit_engagements_firm_id_id_key unique (firm_id,id),
  constraint audit_engagements_code_key unique (firm_id,engagement_code),
  constraint audit_engagements_client_fk foreign key (firm_id,client_id)
    references taxos_prototype.clients(firm_id,id) on delete restrict,
  constraint audit_engagements_partner_fk foreign key (firm_id,engagement_partner_membership_id)
    references taxos_prototype.firm_memberships(firm_id,id) on delete restrict,
  constraint audit_engagements_manager_fk foreign key (firm_id,manager_membership_id)
    references taxos_prototype.firm_memberships(firm_id,id) on delete restrict,
  constraint audit_engagements_quality_reviewer_fk foreign key (firm_id,quality_reviewer_membership_id)
    references taxos_prototype.firm_memberships(firm_id,id) on delete restrict,
  constraint audit_engagements_creator_fk foreign key (firm_id,created_by_membership_id)
    references taxos_prototype.firm_memberships(firm_id,id) on delete restrict,
  constraint audit_engagements_updater_fk foreign key (firm_id,updated_by_membership_id)
    references taxos_prototype.firm_memberships(firm_id,id) on delete restrict,
  constraint audit_engagements_period_check check (period_end >= period_start),
  constraint audit_engagements_report_date_check check (report_date is null or report_date >= period_end),
  constraint audit_engagements_closure_check check (file_closure_date is null or (report_date is not null and file_closure_date >= report_date))
);

create table if not exists taxos_prototype.audit_workpapers (
  id uuid primary key default gen_random_uuid(),
  firm_id uuid not null,
  engagement_id uuid not null,
  workpaper_code text not null,
  title text not null check (length(btrim(title)) > 0),
  workpaper_category text not null check (workpaper_category in
    ('acceptance','independence','planning','materiality','risk_assessment','internal_control','audit_program',
     'sampling','substantive_testing','confirmation','analytics','estimates','going_concern','subsequent_events',
     'misstatements','financial_statements','representation_letter','reporting','completion','quality_review','other')),
  status text not null default 'not_started' check (status in
    ('not_started','in_progress','prepared','under_review','review_notes_open','approved','not_applicable')),
  preparer_membership_id uuid,
  reviewer_membership_id uuid,
  objective text,
  procedures_performed text,
  results text,
  conclusion text,
  not_applicable_reason text,
  prepared_at timestamptz,
  reviewed_at timestamptz,
  approved_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint audit_workpapers_firm_id_id_key unique (firm_id,id),
  constraint audit_workpapers_engagement_fk foreign key (firm_id,engagement_id)
    references taxos_prototype.audit_engagements(firm_id,id) on delete restrict,
  constraint audit_workpapers_preparer_fk foreign key (firm_id,preparer_membership_id)
    references taxos_prototype.firm_memberships(firm_id,id) on delete restrict,
  constraint audit_workpapers_reviewer_fk foreign key (firm_id,reviewer_membership_id)
    references taxos_prototype.firm_memberships(firm_id,id) on delete restrict,
  unique (firm_id,engagement_id,workpaper_code)
);

create table if not exists taxos_prototype.audit_risk_assessments (
  id uuid primary key default gen_random_uuid(),
  firm_id uuid not null,
  engagement_id uuid not null,
  workpaper_id uuid,
  area text not null,
  account_or_disclosure text,
  assertion text,
  risk_description text not null,
  fraud_risk boolean not null default false,
  inherent_risk text not null default 'not_assessed' check (inherent_risk in ('low','medium','high','not_assessed')),
  control_risk text not null default 'not_assessed' check (control_risk in ('low','medium','high','not_assessed')),
  risk_of_material_misstatement text not null default 'not_assessed' check (risk_of_material_misstatement in ('low','medium','high','not_assessed')),
  significant_risk boolean not null default false,
  planned_response text,
  actual_response text,
  conclusion text,
  status text not null default 'identified' check (status in ('identified','assessed','response_designed','tested','closed')),
  assessed_by_membership_id uuid,
  assessed_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint audit_risk_engagement_fk foreign key (firm_id,engagement_id)
    references taxos_prototype.audit_engagements(firm_id,id) on delete restrict,
  constraint audit_risk_workpaper_fk foreign key (firm_id,workpaper_id)
    references taxos_prototype.audit_workpapers(firm_id,id) on delete restrict,
  constraint audit_risk_assessor_fk foreign key (firm_id,assessed_by_membership_id)
    references taxos_prototype.firm_memberships(firm_id,id) on delete restrict
);

create table if not exists taxos_prototype.audit_requirement_evaluations (
  id uuid primary key default gen_random_uuid(),
  firm_id uuid not null,
  engagement_id uuid not null,
  requirement_id uuid not null references taxos_prototype.audit_standard_requirements(id) on delete restrict,
  applicability_status text not null default 'to_be_assessed' check (applicability_status in
    ('applicable','not_applicable','to_be_assessed')),
  compliance_status text not null default 'not_started' check (compliance_status in
    ('not_started','in_progress','complied','exception','not_applicable','not_reviewed')),
  rationale text,
  exception_description text,
  evaluated_by_membership_id uuid,
  reviewed_by_membership_id uuid,
  evaluated_at timestamptz,
  reviewed_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint audit_requirement_engagement_fk foreign key (firm_id,engagement_id)
    references taxos_prototype.audit_engagements(firm_id,id) on delete restrict,
  constraint audit_requirement_evaluator_fk foreign key (firm_id,evaluated_by_membership_id)
    references taxos_prototype.firm_memberships(firm_id,id) on delete restrict,
  constraint audit_requirement_reviewer_fk foreign key (firm_id,reviewed_by_membership_id)
    references taxos_prototype.firm_memberships(firm_id,id) on delete restrict,
  unique (firm_id,engagement_id,requirement_id),
  unique (firm_id,engagement_id,id)
);

create table if not exists taxos_prototype.audit_evidence_items (
  id uuid primary key default gen_random_uuid(),
  firm_id uuid not null,
  engagement_id uuid not null,
  workpaper_id uuid,
  requirement_evaluation_id uuid,
  evidence_type text not null check (evidence_type in
    ('client_document','external_confirmation','system_export','observation','inquiry','recalculation','inspection','analytics','other')),
  title text not null,
  description text,
  storage_bucket text,
  storage_path text,
  source_url text,
  source_reference text,
  evidence_date date,
  uploaded_by_membership_id uuid,
  created_at timestamptz not null default now(),
  constraint audit_evidence_engagement_fk foreign key (firm_id,engagement_id)
    references taxos_prototype.audit_engagements(firm_id,id) on delete restrict,
  constraint audit_evidence_workpaper_fk foreign key (firm_id,workpaper_id)
    references taxos_prototype.audit_workpapers(firm_id,id) on delete restrict,
  constraint audit_evidence_requirement_fk foreign key (firm_id,engagement_id,requirement_evaluation_id)
    references taxos_prototype.audit_requirement_evaluations(firm_id,engagement_id,id) on delete restrict,
  constraint audit_evidence_uploader_fk foreign key (firm_id,uploaded_by_membership_id)
    references taxos_prototype.firm_memberships(firm_id,id) on delete restrict,
  constraint audit_evidence_storage_check check ((storage_bucket is null) = (storage_path is null))
);

create index if not exists audit_engagements_firm_status_period_idx
  on taxos_prototype.audit_engagements(firm_id,status,period_end desc);
create index if not exists audit_workpapers_engagement_status_idx
  on taxos_prototype.audit_workpapers(firm_id,engagement_id,status);
create index if not exists audit_risks_engagement_level_idx
  on taxos_prototype.audit_risk_assessments(firm_id,engagement_id,risk_of_material_misstatement,status);
create index if not exists audit_requirement_eval_status_idx
  on taxos_prototype.audit_requirement_evaluations(firm_id,engagement_id,compliance_status);
create index if not exists audit_evidence_engagement_idx
  on taxos_prototype.audit_evidence_items(firm_id,engagement_id,created_at desc);
create index if not exists audit_standard_requirements_standard_idx
  on taxos_prototype.audit_standard_requirements(standard_id,paragraph_ref);

alter table taxos_prototype.audit_engagements enable row level security;
alter table taxos_prototype.audit_workpapers enable row level security;
alter table taxos_prototype.audit_risk_assessments enable row level security;
alter table taxos_prototype.audit_requirement_evaluations enable row level security;
alter table taxos_prototype.audit_evidence_items enable row level security;
alter table taxos_prototype.audit_standard_catalog enable row level security;
alter table taxos_prototype.audit_standard_requirements enable row level security;

create policy audit_standards_read_authenticated on taxos_prototype.audit_standard_catalog
  for select to authenticated using (true);
create policy audit_requirements_read_authenticated on taxos_prototype.audit_standard_requirements
  for select to authenticated using (true);

create policy audit_engagements_select_member on taxos_prototype.audit_engagements
  for select to authenticated using (private.is_active_firm_member(firm_id));
create policy audit_engagements_insert_member on taxos_prototype.audit_engagements
  for insert to authenticated with check (
    private.is_active_firm_membership(firm_id,created_by_membership_id)
    and exists (select 1 from taxos_prototype.firm_memberships m
      where m.firm_id=audit_engagements.firm_id and m.id=audit_engagements.created_by_membership_id
      and m.user_id=auth.uid() and m.status='active')
    and exists (select 1 from taxos_prototype.clients c
      where c.firm_id=audit_engagements.firm_id and c.id=audit_engagements.client_id and c.archived_at is null)
  );
create policy audit_engagements_update_member on taxos_prototype.audit_engagements
  for update to authenticated using (private.is_active_firm_member(firm_id))
  with check (private.is_active_firm_member(firm_id));

create policy audit_workpapers_member_all on taxos_prototype.audit_workpapers
  for all to authenticated
  using (private.is_active_firm_member(firm_id))
  with check (private.is_active_firm_member(firm_id));
create policy audit_risks_member_all on taxos_prototype.audit_risk_assessments
  for all to authenticated
  using (private.is_active_firm_member(firm_id))
  with check (private.is_active_firm_member(firm_id));
create policy audit_requirement_evaluations_member_all on taxos_prototype.audit_requirement_evaluations
  for all to authenticated
  using (private.is_active_firm_member(firm_id))
  with check (private.is_active_firm_member(firm_id));
create policy audit_evidence_member_all on taxos_prototype.audit_evidence_items
  for all to authenticated
  using (private.is_active_firm_member(firm_id))
  with check (private.is_active_firm_member(firm_id));

revoke all on taxos_prototype.audit_standard_catalog,taxos_prototype.audit_standard_requirements,
  taxos_prototype.audit_engagements,taxos_prototype.audit_workpapers,
  taxos_prototype.audit_risk_assessments,taxos_prototype.audit_requirement_evaluations,
  taxos_prototype.audit_evidence_items from anon,authenticated;
grant select on taxos_prototype.audit_standard_catalog,taxos_prototype.audit_standard_requirements to authenticated;
grant select,insert,update on taxos_prototype.audit_engagements to authenticated;
grant select,insert,update,delete on taxos_prototype.audit_workpapers,
  taxos_prototype.audit_risk_assessments,taxos_prototype.audit_requirement_evaluations,
  taxos_prototype.audit_evidence_items to authenticated;

create or replace function private.set_audit_updated_at()
returns trigger language plpgsql security invoker
set search_path=pg_catalog,taxos_prototype as $$
begin
  new.updated_at := now();
  return new;
end;
$$;
revoke all on function private.set_audit_updated_at() from public,anon,authenticated;

do $$
declare t text;
begin
  foreach t in array array[
    'audit_standard_catalog','audit_standard_requirements','audit_engagements',
    'audit_workpapers','audit_risk_assessments','audit_requirement_evaluations'
  ] loop
    execute format('drop trigger if exists %I on taxos_prototype.%I',t || '_updated_at',t);
    execute format('create trigger %I before update on taxos_prototype.%I for each row execute function private.set_audit_updated_at()',t || '_updated_at',t);
  end loop;
end $$;
