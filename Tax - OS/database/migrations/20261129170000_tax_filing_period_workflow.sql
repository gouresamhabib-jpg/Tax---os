-- Track each client tax-obligation filing period through preparation, review, filing and payment.
-- Dates remain user-entered; this migration does not infer statutory deadlines.

begin;

alter table taxos_prototype.client_tax_obligations
  add constraint client_tax_obligations_firm_client_id_unique
  unique (firm_id, client_id, id);

create table taxos_prototype.tax_filing_periods (
  id uuid primary key default gen_random_uuid(),
  firm_id uuid not null,
  client_id uuid not null,
  client_tax_obligation_id uuid not null,
  period_start date not null,
  period_end date not null,
  due_date date,
  status text not null default 'not_started'
    check (status in ('not_started', 'in_progress', 'ready_for_review', 'filed', 'paid', 'closed')),
  assignee_membership_id uuid,
  reviewer_membership_id uuid,
  filed_at timestamptz,
  paid_at timestamptz,
  notes text,
  created_by_membership_id uuid not null,
  updated_by_membership_id uuid not null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint tax_filing_periods_dates_check check (period_end >= period_start),
  constraint tax_filing_periods_obligation_fk
    foreign key (firm_id, client_id, client_tax_obligation_id)
    references taxos_prototype.client_tax_obligations(firm_id, client_id, id) on delete restrict,
  constraint tax_filing_periods_assignee_fk
    foreign key (firm_id, assignee_membership_id)
    references taxos_prototype.firm_memberships(firm_id, id) on delete restrict,
  constraint tax_filing_periods_reviewer_fk
    foreign key (firm_id, reviewer_membership_id)
    references taxos_prototype.firm_memberships(firm_id, id) on delete restrict,
  constraint tax_filing_periods_creator_fk
    foreign key (firm_id, created_by_membership_id)
    references taxos_prototype.firm_memberships(firm_id, id) on delete restrict,
  constraint tax_filing_periods_updater_fk
    foreign key (firm_id, updated_by_membership_id)
    references taxos_prototype.firm_memberships(firm_id, id) on delete restrict,
  constraint tax_filing_periods_unique_period
    unique (firm_id, client_tax_obligation_id, period_start, period_end)
);

create index tax_filing_periods_firm_due_idx
  on taxos_prototype.tax_filing_periods (firm_id, due_date, status);
create index tax_filing_periods_assignee_idx
  on taxos_prototype.tax_filing_periods (firm_id, assignee_membership_id, status);

alter table taxos_prototype.tax_filing_periods enable row level security;
revoke all on taxos_prototype.tax_filing_periods from anon, authenticated;
grant select, insert on taxos_prototype.tax_filing_periods to authenticated;
grant update (status, filed_at, paid_at, notes, updated_by_membership_id)
  on taxos_prototype.tax_filing_periods to authenticated;

create policy tax_filing_periods_read
  on taxos_prototype.tax_filing_periods
  for select to authenticated
  using (private.is_active_firm_member(firm_id));

create policy tax_filing_periods_insert
  on taxos_prototype.tax_filing_periods
  for insert to authenticated
  with check (
    private.has_firm_role(firm_id, array['owner', 'admin', 'manager'])
    and exists (
      select 1 from taxos_prototype.firm_memberships m
      where m.firm_id = tax_filing_periods.firm_id
        and m.id = tax_filing_periods.created_by_membership_id
        and m.user_id = (select auth.uid())
        and m.status = 'active'
    )
    and exists (
      select 1 from taxos_prototype.firm_memberships m
      where m.firm_id = tax_filing_periods.firm_id
        and m.id = tax_filing_periods.updated_by_membership_id
        and m.user_id = (select auth.uid())
        and m.status = 'active'
    )
    and (assignee_membership_id is null or exists (
      select 1 from taxos_prototype.firm_memberships m
      where m.firm_id = tax_filing_periods.firm_id
        and m.id = tax_filing_periods.assignee_membership_id
        and m.status = 'active'
    ))
    and (reviewer_membership_id is null or exists (
      select 1 from taxos_prototype.firm_memberships m
      where m.firm_id = tax_filing_periods.firm_id
        and m.id = tax_filing_periods.reviewer_membership_id
        and m.status = 'active'
    ))
  );

create policy tax_filing_periods_update
  on taxos_prototype.tax_filing_periods
  for update to authenticated
  using (
    private.has_firm_role(firm_id, array['owner', 'admin', 'manager'])
    or exists (
      select 1 from taxos_prototype.firm_memberships m
      where m.firm_id = tax_filing_periods.firm_id
        and m.user_id = (select auth.uid())
        and m.status = 'active'
        and m.id in (tax_filing_periods.assignee_membership_id, tax_filing_periods.reviewer_membership_id)
    )
  )
  with check (
    (
      private.has_firm_role(firm_id, array['owner', 'admin', 'manager'])
      or exists (
        select 1 from taxos_prototype.firm_memberships m
        where m.firm_id = tax_filing_periods.firm_id
          and m.user_id = (select auth.uid())
          and m.status = 'active'
          and m.id in (tax_filing_periods.assignee_membership_id, tax_filing_periods.reviewer_membership_id)
      )
    )
    and exists (
      select 1 from taxos_prototype.firm_memberships m
      where m.firm_id = tax_filing_periods.firm_id
        and m.id = tax_filing_periods.updated_by_membership_id
        and m.user_id = (select auth.uid())
        and m.status = 'active'
    )
  );

comment on table taxos_prototype.tax_filing_periods is
  'Firm-scoped filing work queue. Due dates are explicitly entered and must be legally verified per client and period.';

commit;
