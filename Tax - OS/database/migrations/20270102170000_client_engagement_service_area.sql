-- Give every client engagement an owning TaxOS workspace.
-- Existing company formation files remain intact and are classified as Corporate;
-- all other pre-existing engagement types remain Tax by default.

begin;

alter table taxos_prototype.client_engagements
  add column service_area text not null default 'tax';

update taxos_prototype.client_engagements
set service_area = 'corporate'
where engagement_type = 'company_formation';

alter table taxos_prototype.client_engagements
  add constraint client_engagements_service_area_check
  check (service_area in ('accounting', 'audit', 'tax', 'corporate'));

alter table taxos_prototype.client_engagements
  drop constraint client_engagements_engagement_type_check;

alter table taxos_prototype.client_engagements
  add constraint client_engagements_engagement_type_check
  check (engagement_type in (
    'bookkeeping',
    'financial_statements',
    'accounting_advisory',
    'accounting_other',
    'financial_statement_audit',
    'limited_review',
    'agreed_upon_procedures',
    'assurance_other',
    'tax_audit',
    'tax_registration',
    'appeal',
    'inspection',
    'tax_advisory',
    'other',
    'company_formation',
    'corporate_amendment',
    'commercial_registration',
    'investment_services',
    'liquidation',
    'corporate_other'
  ));

alter table taxos_prototype.client_engagements
  add constraint client_engagements_area_type_check
  check (
    (service_area = 'accounting' and engagement_type in (
      'bookkeeping', 'financial_statements', 'accounting_advisory', 'accounting_other'
    ))
    or
    (service_area = 'audit' and engagement_type in (
      'financial_statement_audit', 'limited_review', 'agreed_upon_procedures', 'assurance_other'
    ))
    or
    (service_area = 'tax' and engagement_type in (
      'tax_audit', 'tax_registration', 'appeal', 'inspection', 'tax_advisory', 'other'
    ))
    or
    (service_area = 'corporate' and engagement_type in (
      'company_formation', 'corporate_amendment', 'commercial_registration',
      'investment_services', 'liquidation', 'corporate_other'
    ))
  );

create index client_engagements_firm_area_status_due_idx
  on taxos_prototype.client_engagements (firm_id, service_area, status, due_date);

comment on column taxos_prototype.client_engagements.service_area is
  'Owning TaxOS workspace: accounting, audit, tax, or corporate. Existing engagements default to Tax except company formation.';

commit;
