-- Classify every office task by its owning TaxOS workspace.
-- Existing work items are retained and backfilled to Tax by the column default.

begin;

alter table taxos_prototype.work_items
  add column service_area text not null default 'tax';

alter table taxos_prototype.work_items
  add constraint work_items_service_area_check
  check (service_area in ('accounting', 'audit', 'tax', 'corporate'));

create index work_items_firm_service_area_due_idx
  on taxos_prototype.work_items (firm_id, service_area, due_at)
  where archived_at is null;

comment on column taxos_prototype.work_items.service_area is
  'Owning TaxOS service workspace: accounting, audit, tax, or corporate. Existing tasks default to tax.';

commit;
