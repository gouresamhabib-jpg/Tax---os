-- Integration checks for the filing-period -> office-task link.
-- Run after the prototype schema and the production-shaped migrations on a disposable local Supabase DB.
-- The fixture transaction is rolled back.

\if :{?user_a}
\else
  \echo 'Missing -v user_a=<existing auth.users UUID>'
  \quit
\endif
\if :{?user_b}
\else
  \echo 'Missing -v user_b=<existing auth.users UUID>'
  \quit
\endif

begin;

insert into taxos_prototype.firms (name, created_by)
values ('Filing Link Test Firm', :'user_a'::uuid)
returning id as firm_id \gset

select id as owner_membership_id
from taxos_prototype.firm_memberships
where firm_id = :'firm_id'::uuid and user_id = :'user_a'::uuid
\gset

insert into taxos_prototype.firm_memberships (firm_id, user_id, role, status)
values (:'firm_id'::uuid, :'user_b'::uuid, 'accountant', 'active')
returning id as accountant_membership_id \gset

insert into taxos_prototype.clients (firm_id, client_type, display_name, created_by)
values (:'firm_id'::uuid, 'company', 'Filing Link Test Client', :'user_a'::uuid)
returning id as client_id \gset

insert into taxos_prototype.client_tax_obligations (
  firm_id, client_id, obligation_id, created_by_membership_id
)
select :'firm_id'::uuid, :'client_id'::uuid, id, :'owner_membership_id'::uuid
from taxos_prototype.tax_obligation_catalog
where code = 'VAT_RETURN'
returning id as client_obligation_id \gset

set local role authenticated;
select set_config('request.jwt.claim.sub', :'user_a', true);
select set_config('request.jwt.claims', json_build_object('sub', :'user_a')::text, true);

insert into taxos_prototype.tax_filing_periods (
  firm_id, client_id, client_tax_obligation_id,
  period_start, period_end, due_date, status,
  assignee_membership_id, reviewer_membership_id,
  created_by_membership_id, updated_by_membership_id
)
values (
  :'firm_id'::uuid, :'client_id'::uuid, :'client_obligation_id'::uuid,
  date '2026-10-01', date '2026-10-31', date '2026-11-15', 'not_started',
  :'accountant_membership_id'::uuid, :'owner_membership_id'::uuid,
  :'owner_membership_id'::uuid, :'owner_membership_id'::uuid
)
returning id as filing_period_id \gset

select set_config('taxos_test.firm_id', :'firm_id', true);
select set_config('taxos_test.client_id', :'client_id', true);
select set_config('taxos_test.filing_period_id', :'filing_period_id', true);
select set_config('taxos_test.accountant_membership_id', :'accountant_membership_id', true);
select set_config('taxos_test.owner_membership_id', :'owner_membership_id', true);
select set_config('taxos_test.client_obligation_id', :'client_obligation_id', true);

do $$
begin
  begin
    insert into taxos_prototype.tax_filing_periods (
      firm_id, client_id, client_tax_obligation_id,
      period_start, period_end, due_date, status,
      assignee_membership_id, reviewer_membership_id,
      created_by_membership_id, updated_by_membership_id
    )
    values (
      current_setting('taxos_test.firm_id')::uuid,
      current_setting('taxos_test.client_id')::uuid,
      current_setting('taxos_test.client_obligation_id')::uuid,
      date '2026-11-01', date '2026-11-30', date '2026-12-15', 'not_started',
      current_setting('taxos_test.owner_membership_id')::uuid,
      current_setting('taxos_test.owner_membership_id')::uuid,
      current_setting('taxos_test.owner_membership_id')::uuid,
      current_setting('taxos_test.owner_membership_id')::uuid
    );
    raise exception 'Expected a same-person assignee/reviewer filing period to be rejected';
  exception when check_violation then
    null;
  end;
end;
$$;

do $$
begin
  if (select count(*) from taxos_prototype.work_items
      where firm_id = current_setting('taxos_test.firm_id')::uuid
        and tax_filing_period_id = current_setting('taxos_test.filing_period_id')::uuid) <> 1 then
    raise exception 'Creating a filing period must create exactly one linked work item';
  end if;
  if (select status from taxos_prototype.work_items
      where tax_filing_period_id = current_setting('taxos_test.filing_period_id')::uuid) <> 'todo' then
    raise exception 'A new filing period must create a todo work item';
  end if;
end;
$$;

reset role;
set local role authenticated;
select set_config('request.jwt.claim.sub', :'user_b', true);
select set_config('request.jwt.claims', json_build_object('sub', :'user_b')::text, true);

update taxos_prototype.tax_filing_periods
set status = 'in_progress',
    updated_by_membership_id = :'accountant_membership_id'::uuid
where id = current_setting('taxos_test.filing_period_id')::uuid;

do $$
begin
  if (select status from taxos_prototype.work_items
      where tax_filing_period_id = current_setting('taxos_test.filing_period_id')::uuid) <> 'in_progress' then
    raise exception 'Filing progress must be reflected in the linked task';
  end if;
end;
$$;

do $$
begin
  begin
    update taxos_prototype.work_items
    set status = 'blocked',
        updated_by_membership_id = current_setting('taxos_test.accountant_membership_id')::uuid
    where tax_filing_period_id = current_setting('taxos_test.filing_period_id')::uuid;
    raise exception 'Expected direct linked-task status changes to be rejected';
  exception when check_violation then
    null;
  end;
end;
$$;

update taxos_prototype.tax_filing_periods
set status = 'ready_for_review',
    updated_by_membership_id = :'accountant_membership_id'::uuid
where id = current_setting('taxos_test.filing_period_id')::uuid;

do $$
begin
  if (select status from taxos_prototype.work_items
      where tax_filing_period_id = current_setting('taxos_test.filing_period_id')::uuid) <> 'ready_for_review' then
    raise exception 'Ready-for-review filing state must be reflected in the linked task';
  end if;
end;
$$;

reset role;
set local role authenticated;
select set_config('request.jwt.claim.sub', :'user_a', true);
select set_config('request.jwt.claims', json_build_object('sub', :'user_a')::text, true);

update taxos_prototype.tax_filing_periods
set status = 'filed',
    filed_at = now(),
    updated_by_membership_id = :'owner_membership_id'::uuid
where id = current_setting('taxos_test.filing_period_id')::uuid;

do $$
begin
  if (select status from taxos_prototype.work_items
      where tax_filing_period_id = current_setting('taxos_test.filing_period_id')::uuid) <> 'completed' then
    raise exception 'A filed return must complete the linked office task';
  end if;
  if (select completed_at from taxos_prototype.work_items
      where tax_filing_period_id = current_setting('taxos_test.filing_period_id')::uuid) is null then
    raise exception 'A filed return must set the linked task completion timestamp';
  end if;
end;
$$;

reset role;

-- Simulate a pre-existing filing period with the legacy same-person reviewer
-- assignment. The link migration must preserve it and allow an owner-triggered
-- backfill into the task table without changing its reviewer.
set local session_replication_role = replica;
insert into taxos_prototype.tax_filing_periods (
  firm_id, client_id, client_tax_obligation_id,
  period_start, period_end, due_date, status,
  assignee_membership_id, reviewer_membership_id,
  created_by_membership_id, updated_by_membership_id
)
values (
  current_setting('taxos_test.firm_id')::uuid,
  current_setting('taxos_test.client_id')::uuid,
  current_setting('taxos_test.client_obligation_id')::uuid,
  date '2026-07-01', date '2026-09-30', date '2026-10-15', 'not_started',
  current_setting('taxos_test.owner_membership_id')::uuid,
  current_setting('taxos_test.owner_membership_id')::uuid,
  current_setting('taxos_test.owner_membership_id')::uuid,
  current_setting('taxos_test.owner_membership_id')::uuid
)
returning id as legacy_filing_period_id \gset
select set_config('taxos_test.legacy_filing_period_id', :'legacy_filing_period_id', true);
set local session_replication_role = origin;

set local role authenticated;
select set_config('request.jwt.claim.sub', :'user_a', true);
select set_config('request.jwt.claims', json_build_object('sub', :'user_a')::text, true);

update taxos_prototype.tax_filing_periods
set status = 'not_started',
    updated_by_membership_id = :'owner_membership_id'::uuid
where id = :'legacy_filing_period_id'::uuid;

do $$
begin
  if not exists (
    select 1 from taxos_prototype.work_items
    where tax_filing_period_id = current_setting('taxos_test.legacy_filing_period_id')::uuid
      and assignee_membership_id = current_setting('taxos_test.owner_membership_id')::uuid
      and reviewer_membership_id = current_setting('taxos_test.owner_membership_id')::uuid
  ) then
    raise exception 'Legacy same-person filing assignments must be preserved when backfilled';
  end if;
end;
$$;

reset role;
rollback;

\echo 'Filing-period to work-item linkage tests passed; all fixture data rolled back.'
