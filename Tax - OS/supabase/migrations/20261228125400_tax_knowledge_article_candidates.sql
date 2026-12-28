-- AI-proposed legal articles remain quarantined until a firm manager approves them.
begin;
create table if not exists taxos_prototype.tax_knowledge_article_candidates (
  id uuid primary key default gen_random_uuid(),
  firm_id uuid not null references taxos_prototype.firms(id) on delete cascade,
  document_id uuid not null,
  article_number text not null check (length(btrim(article_number)) > 0),
  article_title text,
  article_text text not null check (length(btrim(article_text)) > 0),
  evidence_excerpt text not null check (length(btrim(evidence_excerpt)) >= 20),
  source_page integer check (source_page is null or source_page > 0),
  confidence numeric(4,3) check (confidence is null or confidence between 0 and 1),
  review_status text not null default 'pending' check (review_status in ('pending','approved','rejected')),
  reviewed_by_membership_id uuid,
  reviewed_at timestamptz,
  review_notes text,
  approved_article_id uuid,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint tax_knowledge_article_candidates_document_fk foreign key (firm_id, document_id)
    references taxos_prototype.tax_knowledge_documents(firm_id,id) on delete cascade,
  constraint tax_knowledge_article_candidates_reviewer_fk foreign key (firm_id, reviewed_by_membership_id)
    references taxos_prototype.firm_memberships(firm_id,id) on delete restrict,
  constraint tax_knowledge_article_candidates_approved_article_fk foreign key (firm_id, approved_article_id)
    references taxos_prototype.tax_knowledge_articles(firm_id,id) on delete restrict,
  constraint tax_knowledge_article_candidates_review_state_check check (
    (review_status = 'pending' and reviewed_at is null and reviewed_by_membership_id is null and approved_article_id is null)
    or (review_status = 'approved' and reviewed_at is not null and reviewed_by_membership_id is not null and approved_article_id is not null)
    or (review_status = 'rejected' and reviewed_at is not null and reviewed_by_membership_id is not null and approved_article_id is null)
  )
);
create index if not exists tax_knowledge_article_candidates_review_idx
  on taxos_prototype.tax_knowledge_article_candidates(firm_id, document_id, review_status, created_at desc);
create unique index if not exists tax_knowledge_article_candidates_pending_unique_idx
  on taxos_prototype.tax_knowledge_article_candidates(firm_id, document_id, article_number)
  where review_status = 'pending';
alter table taxos_prototype.tax_knowledge_article_candidates enable row level security;
drop policy if exists tax_knowledge_article_candidates_select_member on taxos_prototype.tax_knowledge_article_candidates;
create policy tax_knowledge_article_candidates_select_member
  on taxos_prototype.tax_knowledge_article_candidates for select to authenticated
  using (private.is_active_firm_member(firm_id));
drop policy if exists tax_knowledge_article_candidates_update_manager on taxos_prototype.tax_knowledge_article_candidates;
create policy tax_knowledge_article_candidates_update_manager
  on taxos_prototype.tax_knowledge_article_candidates for update to authenticated
  using (private.is_firm_manager(firm_id)) with check (private.is_firm_manager(firm_id));
revoke all on taxos_prototype.tax_knowledge_article_candidates from anon, authenticated;
grant select on taxos_prototype.tax_knowledge_article_candidates to authenticated;
grant all on taxos_prototype.tax_knowledge_article_candidates to service_role;

create or replace function taxos_prototype.review_tax_knowledge_article_candidate(
  p_candidate_id uuid, p_action text, p_review_notes text default null
) returns uuid
language plpgsql security definer
set search_path = pg_catalog, taxos_prototype, private, auth
as $function$
declare
  v_candidate taxos_prototype.tax_knowledge_article_candidates%rowtype;
  v_document taxos_prototype.tax_knowledge_documents%rowtype;
  v_membership_id uuid;
  v_article_id uuid;
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  if p_action is null or p_action not in ('approve','reject') then raise exception 'Action must be approve or reject'; end if;
  select c.* into v_candidate from taxos_prototype.tax_knowledge_article_candidates c
  where c.id = p_candidate_id for update;
  if not found then raise exception 'Article candidate not found'; end if;
  if not private.is_firm_manager(v_candidate.firm_id) then
    raise exception 'Only firm managers can review legal article candidates';
  end if;
  if v_candidate.review_status <> 'pending' then raise exception 'Only pending candidates can be reviewed'; end if;
  select m.id into v_membership_id from taxos_prototype.firm_memberships m
  where m.firm_id = v_candidate.firm_id and m.user_id = auth.uid()
    and m.status = 'active' and m.role in ('owner','admin','manager') limit 1;
  if v_membership_id is null then raise exception 'Active manager membership not found'; end if;
  if p_action = 'approve' then
    select d.* into v_document from taxos_prototype.tax_knowledge_documents d
    where d.firm_id = v_candidate.firm_id and d.id = v_candidate.document_id;
    insert into taxos_prototype.tax_knowledge_articles (
      firm_id, document_id, article_number, article_title, article_text,
      effective_from, effective_to, version_label
    ) values (
      v_candidate.firm_id, v_candidate.document_id, v_candidate.article_number,
      v_candidate.article_title, v_candidate.article_text,
      v_document.effective_from, v_document.effective_to,
      nullif(concat_ws(' ', v_document.document_number, v_document.document_year::text), '')
    ) returning id into v_article_id;
    update taxos_prototype.tax_knowledge_article_candidates
    set review_status = 'approved', reviewed_by_membership_id = v_membership_id,
        reviewed_at = now(), review_notes = nullif(btrim(p_review_notes), ''),
        approved_article_id = v_article_id, updated_at = now()
    where id = p_candidate_id;
  else
    update taxos_prototype.tax_knowledge_article_candidates
    set review_status = 'rejected', reviewed_by_membership_id = v_membership_id,
        reviewed_at = now(), review_notes = nullif(btrim(p_review_notes), ''),
        updated_at = now()
    where id = p_candidate_id;
  end if;
  return p_candidate_id;
end;
$function$;
revoke all on function taxos_prototype.review_tax_knowledge_article_candidate(uuid,text,text) from public, anon;
grant execute on function taxos_prototype.review_tax_knowledge_article_candidate(uuid,text,text) to authenticated;
comment on table taxos_prototype.tax_knowledge_article_candidates is
  'AI-suggested legal article transcriptions quarantined from search until reviewed and approved by a firm manager.';
commit;
