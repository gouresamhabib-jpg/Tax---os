create table if not exists taxos_prototype.client_engagements (
  id uuid primary key default gen_random_uuid(),
  firm_id uuid not null references taxos_prototype.firms(id) on delete restrict,
  client_id uuid not null,
  engagement_type text not null check (engagement_type in ('tax_audit','company_formation','tax_registration','appeal','inspection','tax_advisory','other')),
  title text not null check (length(btrim(title)) > 0),
  reference_number text,
  tax_year text,
  status text not null default 'new' check (status in ('new','in_progress','waiting_client','waiting_authority','completed','cancelled')),
  start_date date not null default current_date,
  due_date date,
  completed_at date,
  assignee_membership_id uuid,
  reviewer_membership_id uuid,
  scope text,
  description text,
  outcome text,
  notes text,
  created_by_membership_id uuid not null,
  updated_by_membership_id uuid,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint client_engagements_firm_id_id_key unique (firm_id,id),
  constraint client_engagements_client_fk foreign key (firm_id,client_id) references taxos_prototype.clients(firm_id,id) on delete restrict,
  constraint client_engagements_assignee_fk foreign key (firm_id,assignee_membership_id) references taxos_prototype.firm_memberships(firm_id,id) on delete restrict,
  constraint client_engagements_reviewer_fk foreign key (firm_id,reviewer_membership_id) references taxos_prototype.firm_memberships(firm_id,id) on delete restrict,
  constraint client_engagements_creator_fk foreign key (firm_id,created_by_membership_id) references taxos_prototype.firm_memberships(firm_id,id) on delete restrict,
  constraint client_engagements_updater_fk foreign key (firm_id,updated_by_membership_id) references taxos_prototype.firm_memberships(firm_id,id) on delete restrict,
  constraint client_engagements_dates_check check (due_date is null or due_date >= start_date),
  constraint client_engagements_completed_check check (status <> 'completed' or completed_at is not null)
);
create index if not exists client_engagements_firm_status_due_idx on taxos_prototype.client_engagements(firm_id,status,due_date);
create index if not exists client_engagements_client_start_idx on taxos_prototype.client_engagements(firm_id,client_id,start_date desc);

create table if not exists taxos_prototype.client_engagement_events (
  id uuid primary key default gen_random_uuid(),
  firm_id uuid not null references taxos_prototype.firms(id) on delete restrict,
  engagement_id uuid not null,
  event_type text not null default 'update' check (event_type in ('created','update','document_received','meeting','submission','decision','status_change','other')),
  event_date timestamptz not null default now(),
  title text not null check (length(btrim(title)) > 0),
  details text,
  actor_membership_id uuid not null,
  created_at timestamptz not null default now(),
  constraint client_engagement_events_engagement_fk foreign key (firm_id,engagement_id) references taxos_prototype.client_engagements(firm_id,id) on delete restrict,
  constraint client_engagement_events_actor_fk foreign key (firm_id,actor_membership_id) references taxos_prototype.firm_memberships(firm_id,id) on delete restrict
);
create index if not exists client_engagement_events_timeline_idx on taxos_prototype.client_engagement_events(firm_id,engagement_id,event_date desc);

alter table taxos_prototype.client_engagements enable row level security;
alter table taxos_prototype.client_engagement_events enable row level security;
create policy client_engagements_select_member on taxos_prototype.client_engagements for select to authenticated using (private.is_active_firm_member(firm_id));
create policy client_engagements_insert_member on taxos_prototype.client_engagements for insert to authenticated with check (
  private.is_active_firm_membership(firm_id,created_by_membership_id)
  and exists(select 1 from taxos_prototype.firm_memberships m where m.firm_id=client_engagements.firm_id and m.id=client_engagements.created_by_membership_id and m.user_id=auth.uid() and m.status='active')
  and exists(select 1 from taxos_prototype.clients c where c.firm_id=client_engagements.firm_id and c.id=client_engagements.client_id and c.archived_at is null)
);
create policy client_engagements_update_manager_assignee_creator on taxos_prototype.client_engagements for update to authenticated using (
  private.is_active_firm_member(firm_id) and (private.is_firm_manager(firm_id) or exists(
    select 1 from taxos_prototype.firm_memberships m where m.firm_id=client_engagements.firm_id
    and m.id in (client_engagements.created_by_membership_id,client_engagements.assignee_membership_id)
    and m.user_id=auth.uid() and m.status='active'))
) with check (
  private.is_active_firm_membership(firm_id,created_by_membership_id)
  and (updated_by_membership_id is null or private.is_active_firm_membership(firm_id,updated_by_membership_id))
);
create policy client_engagement_events_select_member on taxos_prototype.client_engagement_events for select to authenticated using (private.is_active_firm_member(firm_id));
create policy client_engagement_events_insert_actor on taxos_prototype.client_engagement_events for insert to authenticated with check (
  private.is_active_firm_membership(firm_id,actor_membership_id)
  and exists(select 1 from taxos_prototype.firm_memberships m where m.firm_id=client_engagement_events.firm_id and m.id=client_engagement_events.actor_membership_id and m.user_id=auth.uid() and m.status='active')
  and exists(select 1 from taxos_prototype.client_engagements e where e.firm_id=client_engagement_events.firm_id and e.id=client_engagement_events.engagement_id)
);
revoke all on taxos_prototype.client_engagements,taxos_prototype.client_engagement_events from anon,authenticated;
grant select,insert,update on taxos_prototype.client_engagements to authenticated;
grant select,insert on taxos_prototype.client_engagement_events to authenticated;
create or replace function private.set_client_engagement_updated_at()
returns trigger language plpgsql security invoker set search_path=pg_catalog,taxos_prototype as $$
begin new.updated_at:=now(); return new; end; $$;
revoke all on function private.set_client_engagement_updated_at() from public,anon,authenticated;
create trigger client_engagements_updated_at before update on taxos_prototype.client_engagements for each row execute function private.set_client_engagement_updated_at();
