-- Allow managers to update filing ownership and due dates.
-- Row-level policies still enforce firm membership and manager/assignee/reviewer access.

begin;

grant update (assignee_membership_id, reviewer_membership_id, due_date)
  on taxos_prototype.tax_filing_periods to authenticated;

commit;
