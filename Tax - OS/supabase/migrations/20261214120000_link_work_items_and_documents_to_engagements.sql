alter table taxos_prototype.client_engagements
  add constraint client_engagements_firm_client_id_key unique (firm_id, client_id, id);

alter table taxos_prototype.work_items
  add column engagement_id uuid,
  add constraint work_items_engagement_fk
    foreign key (firm_id, client_id, engagement_id)
    references taxos_prototype.client_engagements (firm_id, client_id, id)
    on delete restrict;

alter table taxos_prototype.client_documents
  add column engagement_id uuid,
  add constraint client_documents_engagement_fk
    foreign key (firm_id, client_id, engagement_id)
    references taxos_prototype.client_engagements (firm_id, client_id, id)
    on delete restrict;

create index work_items_engagement_queue_idx
  on taxos_prototype.work_items (firm_id, engagement_id, status, due_at)
  where engagement_id is not null and archived_at is null;

create index client_documents_engagement_idx
  on taxos_prototype.client_documents (firm_id, engagement_id, created_at desc)
  where engagement_id is not null and archived_at is null;
