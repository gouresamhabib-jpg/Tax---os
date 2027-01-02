-- TaxOS four-workspace vertical-slice foundations.
-- Adds tenant-scoped accounting, tax-return workflow, and corporate-change records.
-- No live ETA credentials, automated filing, or autonomous posting are introduced.

begin;

create table if not exists taxos_prototype.accounting_accounts (
  id uuid primary key default gen_random_uuid(),
  firm_id uuid not null references taxos_prototype.firms(id) on delete restrict,
  account_code text not null check (length(btrim(account_code)) between 1 and 32),
  account_name_ar text not null check (length(btrim(account_name_ar)) > 0),
  account_name_en text,
  parent_account_id uuid,
  account_type text not null check (account_type in
    ('asset','liability','equity','revenue','expense','contra_asset','contra_revenue')),
  normal_balance text not null check (normal_balance in ('debit','credit')),
  currency_code char(3),
  is_control_account boolean not null default false,
  is_active boolean not null default true,
  created_by_membership_id uuid not null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (firm_id, id),
  unique (firm_id, account_code),
  foreign key (firm_id, parent_account_id)
    references taxos_prototype.accounting_accounts(firm_id, id) on delete restrict,
  foreign key (firm_id, created_by_membership_id)
    references taxos_prototype.firm_memberships(firm_id, id) on delete restrict
);

create table if not exists taxos_prototype.accounting_journals (
  id uuid primary key default gen_random_uuid(),
  firm_id uuid not null references taxos_prototype.firms(id) on delete restrict,
  client_id uuid not null,
  journal_number text not null,
  journal_date date not null,
  description text not null check (length(btrim(description)) > 0),
  currency_code char(3) not null default 'EGP',
  exchange_rate numeric(20,8) not null default 1 check (exchange_rate > 0),
  status text not null default 'draft' check (status in ('draft','in_review','approved','posted','reversed')),
  source_type text not null default 'manual' check (source_type in
    ('manual','recurring','bank_import','sales','purchase','payroll','tax','opening_balance','other')),
  created_by_membership_id uuid not null,
  approved_by_membership_id uuid,
  posted_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (firm_id, id),
  unique (firm_id, client_id, journal_number),
  foreign key (firm_id, client_id)
    references taxos_prototype.clients(firm_id, id) on delete restrict,
  foreign key (firm_id, created_by_membership_id)
    references taxos_prototype.firm_memberships(firm_id, id) on delete restrict,
  foreign key (firm_id, approved_by_membership_id)
    references taxos_prototype.firm_memberships(firm_id, id) on delete restrict,
  check (approved_by_membership_id is null or approved_by_membership_id <> created_by_membership_id),
  check ((status in ('posted','reversed')) = (posted_at is not null))
);

create table if not exists taxos_prototype.accounting_journal_lines (
  id uuid primary key default gen_random_uuid(),
  firm_id uuid not null,
  journal_id uuid not null,
  line_number integer not null check (line_number > 0),
  account_id uuid not null,
  description text,
  debit numeric(20,4) not null default 0 check (debit >= 0),
  credit numeric(20,4) not null default 0 check (credit >= 0),
  transaction_currency char(3) not null default 'EGP',
  transaction_amount numeric(20,4) not null default 0,
  created_at timestamptz not null default now(),
  foreign key (firm_id, journal_id)
    references taxos_prototype.accounting_journals(firm_id, id) on delete cascade,
  foreign key (firm_id, account_id)
    references taxos_prototype.accounting_accounts(firm_id, id) on delete restrict,
  unique (firm_id, journal_id, line_number),
  check ((debit = 0 and credit > 0) or (credit = 0 and debit > 0)),
  check (transaction_amount <> 0 or (debit = 0 and credit = 0))
);

create table if not exists taxos_prototype.tax_return_workflows (
  id uuid primary key default gen_random_uuid(),
  firm_id uuid not null references taxos_prototype.firms(id) on delete restrict,
  client_id uuid not null,
  return_type text not null check (return_type in
    ('vat','payroll','corporate_income','individual_income','withholding','form_41','other')),
  tax_period_start date not null,
  tax_period_end date not null,
  due_date date,
  status text not null default 'draft' check (status in
    ('draft','in_progress','ready_for_review','approved','filed','paid','closed','returned_for_correction')),
  assigned_to_membership_id uuid,
  reviewer_membership_id uuid,
  approved_by_membership_id uuid,
  filed_at timestamptz,
  filing_reference text,
  filing_receipt_storage_path text,
  tax_due numeric(20,4),
  tax_paid numeric(20,4),
  currency_code char(3) not null default 'EGP',
  notes text,
  created_by_membership_id uuid not null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (firm_id, id),
  unique (firm_id, client_id, return_type, tax_period_start, tax_period_end),
  foreign key (firm_id, client_id)
    references taxos_prototype.clients(firm_id, id) on delete restrict,
  foreign key (firm_id, assigned_to_membership_id)
    references taxos_prototype.firm_memberships(firm_id, id) on delete restrict,
  foreign key (firm_id, reviewer_membership_id)
    references taxos_prototype.firm_memberships(firm_id, id) on delete restrict,
  foreign key (firm_id, approved_by_membership_id)
    references taxos_prototype.firm_memberships(firm_id, id) on delete restrict,
  foreign key (firm_id, created_by_membership_id)
    references taxos_prototype.firm_memberships(firm_id, id) on delete restrict,
  check (tax_period_end >= tax_period_start),
  check (tax_due is null or tax_due >= 0),
  check (tax_paid is null or tax_paid >= 0),
  check (filed_at is null or status in ('filed','paid','closed')),
  check (filing_receipt_storage_path is null or filed_at is not null)
);

create table if not exists taxos_prototype.corporate_change_cases (
  id uuid primary key default gen_random_uuid(),
  firm_id uuid not null references taxos_prototype.firms(id) on delete restrict,
  client_id uuid not null,
  case_number text not null,
  change_type text not null check (change_type in
    ('incorporation','name_change','address_change','activity_change','capital_change',
     'ownership_change','manager_change','articles_amendment','branch_opening','branch_closure',
     'merger','transformation','liquidation','renewal','other')),
  legal_form text,
  status text not null default 'intake' check (status in
    ('intake','documents_pending','under_preparation','under_review','ready_to_submit',
     'submitted','authority_follow_up','approved','rejected','closed','on_hold')),
  authority_name text,
  assigned_to_membership_id uuid,
  reviewer_membership_id uuid,
  submitted_at timestamptz,
  authority_reference text,
  decision_date date,
  next_follow_up_date date,
  notes text,
  created_by_membership_id uuid not null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (firm_id, id),
  unique (firm_id, case_number),
  foreign key (firm_id, client_id)
    references taxos_prototype.clients(firm_id, id) on delete restrict,
  foreign key (firm_id, assigned_to_membership_id)
    references taxos_prototype.firm_memberships(firm_id, id) on delete restrict,
  foreign key (firm_id, reviewer_membership_id)
    references taxos_prototype.firm_memberships(firm_id, id) on delete restrict,
  foreign key (firm_id, created_by_membership_id)
    references taxos_prototype.firm_memberships(firm_id, id) on delete restrict
);

create index if not exists accounting_accounts_firm_parent_idx
  on taxos_prototype.accounting_accounts(firm_id, parent_account_id, account_code);
create index if not exists accounting_journals_client_date_idx
  on taxos_prototype.accounting_journals(firm_id, client_id, journal_date desc);
create index if not exists accounting_journal_lines_account_idx
  on taxos_prototype.accounting_journal_lines(firm_id, account_id, journal_id);
create index if not exists tax_return_workflows_due_status_idx
  on taxos_prototype.tax_return_workflows(firm_id, status, due_date);
create index if not exists corporate_change_cases_follow_up_idx
  on taxos_prototype.corporate_change_cases(firm_id, status, next_follow_up_date);

alter table taxos_prototype.accounting_accounts enable row level security;
alter table taxos_prototype.accounting_journals enable row level security;
alter table taxos_prototype.accounting_journal_lines enable row level security;
alter table taxos_prototype.tax_return_workflows enable row level security;
alter table taxos_prototype.corporate_change_cases enable row level security;

revoke all on taxos_prototype.accounting_accounts, taxos_prototype.accounting_journals,
  taxos_prototype.accounting_journal_lines, taxos_prototype.tax_return_workflows,
  taxos_prototype.corporate_change_cases from anon, authenticated;

grant select, insert, update on taxos_prototype.accounting_accounts,
  taxos_prototype.accounting_journals, taxos_prototype.accounting_journal_lines,
  taxos_prototype.tax_return_workflows, taxos_prototype.corporate_change_cases to authenticated;

create policy accounting_accounts_member_access
  on taxos_prototype.accounting_accounts for all to authenticated
  using (private.is_active_firm_member(firm_id))
  with check (private.is_active_firm_member(firm_id));

create policy accounting_journals_member_access
  on taxos_prototype.accounting_journals for all to authenticated
  using (private.is_active_firm_member(firm_id))
  with check (private.is_active_firm_member(firm_id));

create policy accounting_journal_lines_member_access
  on taxos_prototype.accounting_journal_lines for all to authenticated
  using (private.is_active_firm_member(firm_id))
  with check (
    private.is_active_firm_member(firm_id)
    and exists (
      select 1 from taxos_prototype.accounting_journals j
      where j.id = journal_id and j.firm_id = accounting_journal_lines.firm_id
        and j.status in ('draft','in_review')
    )
  );

create policy tax_return_workflows_member_access
  on taxos_prototype.tax_return_workflows for all to authenticated
  using (private.is_active_firm_member(firm_id))
  with check (private.is_active_firm_member(firm_id));

create policy corporate_change_cases_member_access
  on taxos_prototype.corporate_change_cases for all to authenticated
  using (private.is_active_firm_member(firm_id))
  with check (private.is_active_firm_member(firm_id));

comment on table taxos_prototype.accounting_accounts is
  'Firm-scoped chart of accounts. Posting and period-lock controls are enforced by later service workflows.';
comment on table taxos_prototype.accounting_journals is
  'Firm/client-scoped journal headers. Approval and posting require explicit service-level controls.';
comment on table taxos_prototype.accounting_journal_lines is
  'Journal lines; balanced-entry validation must run before posting.';
comment on table taxos_prototype.tax_return_workflows is
  'Tax return preparation/review/filing register. Filed status requires stored official filing evidence.';
comment on table taxos_prototype.corporate_change_cases is
  'Company formation and corporate amendment case tracker; authority approval is recorded, not inferred.';

commit;
