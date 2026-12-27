-- Human-reviewed learning feedback for the TaxOS legal assistant.
-- Only approved entries are supplied to future document analyses.
begin;

create table if not exists taxos_prototype.tax_agent_learning_feedback (
  id uuid primary key default gen_random_uuid(),
  firm_id uuid not null references taxos_prototype.firms(id) on delete cascade,
  title text not null check (length(btrim(title)) > 0),
  feedback_type text not null default 'correction'
    check (feedback_type in ('correction','preference','source_quality','analysis_rating')),
  tax_type text,
  context text,
  agent_output text,
  corrected_content text not null check (length(btrim(corrected_content)) > 0),
  rationale text,
  source_reference text,
  source_url text,
  review_status text not null default 'pending'
    check (review_status in ('pending','approved','rejected')),
  submitted_by_membership_id uuid not null,
  reviewed_by_membership_id uuid,
  reviewed_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint tax_agent_learning_submitter_fk
    foreign key (firm_id, submitted_by_membership_id)
    references taxos_prototype.firm_memberships(firm_id,id) on delete restrict,
  constraint tax_agent_learning_reviewer_fk
    foreign key (firm_id, reviewed_by_membership_id)
    references taxos_prototype.firm_memberships(firm_id,id) on delete restrict,
  constraint tax_agent_learning_review_state_check
    check (
      (review_status = 'pending' and reviewed_at is null and reviewed_by_membership_id is null)
      or (review_status in ('approved','rejected') and reviewed_at is not null and reviewed_by_membership_id is not null)
    )
);

create index if not exists tax_agent_learning_feedback_review_idx
  on taxos_prototype.tax_agent_learning_feedback(firm_id, review_status, reviewed_at desc nulls last, created_at desc);

alter table taxos_prototype.tax_agent_learning_feedback enable row level security;

drop policy if exists tax_agent_learning_feedback_select_member on taxos_prototype.tax_agent_learning_feedback;
create policy tax_agent_learning_feedback_select_member
  on taxos_prototype.tax_agent_learning_feedback for select to authenticated
  using (private.is_active_firm_member(firm_id));

drop policy if exists tax_agent_learning_feedback_insert_member on taxos_prototype.tax_agent_learning_feedback;
create policy tax_agent_learning_feedback_insert_member
  on taxos_prototype.tax_agent_learning_feedback for insert to authenticated
  with check (
    private.is_active_firm_membership(firm_id, submitted_by_membership_id)
    and exists (
      select 1 from taxos_prototype.firm_memberships m
      where m.firm_id = tax_agent_learning_feedback.firm_id
        and m.id = tax_agent_learning_feedback.submitted_by_membership_id
        and m.user_id = auth.uid()
        and m.status = 'active'
    )
    and review_status = 'pending'
    and reviewed_at is null
    and reviewed_by_membership_id is null
  );

drop policy if exists tax_agent_learning_feedback_update_manager on taxos_prototype.tax_agent_learning_feedback;
create policy tax_agent_learning_feedback_update_manager
  on taxos_prototype.tax_agent_learning_feedback for update to authenticated
  using (private.is_firm_manager(firm_id))
  with check (
    private.is_firm_manager(firm_id)
    and reviewed_at is not null
    and exists (
      select 1 from taxos_prototype.firm_memberships m
      where m.firm_id = tax_agent_learning_feedback.firm_id
        and m.id = tax_agent_learning_feedback.reviewed_by_membership_id
        and m.user_id = auth.uid()
        and m.status = 'active'
    )
  );

revoke all on taxos_prototype.tax_agent_learning_feedback from anon, authenticated;
grant select, insert on taxos_prototype.tax_agent_learning_feedback to authenticated;
grant update (review_status, reviewed_by_membership_id, reviewed_at) on taxos_prototype.tax_agent_learning_feedback to authenticated;
grant all on taxos_prototype.tax_agent_learning_feedback to service_role;

comment on table taxos_prototype.tax_agent_learning_feedback is
  'Firm-scoped human feedback for the TaxOS legal assistant. Only manager-approved entries may influence future AI analysis; feedback is guidance, never legal authority.';

commit;
