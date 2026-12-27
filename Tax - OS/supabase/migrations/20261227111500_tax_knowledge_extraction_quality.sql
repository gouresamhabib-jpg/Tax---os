-- Track extraction quality separately from legal verification status.
-- Documents with severely concatenated OCR/text are repaired before passage search.
alter table taxos_prototype.tax_knowledge_documents
  add column if not exists extraction_quality text not null default 'unknown';

alter table taxos_prototype.tax_knowledge_documents
  drop constraint if exists tax_knowledge_documents_extraction_quality_check;

alter table taxos_prototype.tax_knowledge_documents
  add constraint tax_knowledge_documents_extraction_quality_check
  check (extraction_quality in ('unknown', 'pending', 'good', 'repaired', 'needs_repair', 'repair_failed'));

-- Flag only strongly abnormal text: very low whitespace, or low whitespace
-- combined with extremely long unbroken tokens. Original PDFs/text remain intact.
with candidates as (
  select id
  from taxos_prototype.tax_knowledge_documents d
  where d.extracted_text is not null
    and length(d.extracted_text) > 1000
    and (
      (length(d.extracted_text) - length(regexp_replace(d.extracted_text, '[[:space:]]', '', 'g')))::numeric
        / nullif(length(d.extracted_text), 0) < 0.07
      or (
        (length(d.extracted_text) - length(regexp_replace(d.extracted_text, '[[:space:]]', '', 'g')))::numeric
          / nullif(length(d.extracted_text), 0) < 0.12
        and exists (
          select 1
          from regexp_split_to_table(d.extracted_text, '[[:space:]]+') token
          where length(token) > 120
        )
      )
    )
)
update taxos_prototype.tax_knowledge_documents d
set extraction_quality = 'needs_repair'
from candidates c
where d.id = c.id
  and d.extraction_quality = 'unknown';

create or replace function taxos_prototype.search_tax_knowledge(
  p_firm_id uuid,
  p_query text,
  p_limit integer default 50,
  p_offset integer default 0
)
returns table (
  source_kind text,
  source_id uuid,
  parent_id uuid,
  title text,
  reference_text text,
  snippet text,
  relevance real,
  source_date date
)
language sql
stable
security invoker
set search_path = pg_catalog, taxos_prototype
as $function$
  with search_input as (
    select websearch_to_tsquery('simple'::regconfig, nullif(taxos_prototype.tax_arabic_normalize(btrim(p_query)), '')) as query
  ),
  document_results as (
    select
      'document'::text as source_kind,
      d.id as source_id,
      d.id as parent_id,
      d.title,
      concat_ws(
        ' • ',
        nullif(d.document_number, ''),
        d.document_year::text,
        nullif(d.issuing_authority, '')
      ) as reference_text,
      ts_headline(
        'simple'::regconfig,
        coalesce(d.extracted_text, d.summary, d.title),
        si.query,
        'MaxFragments=2, MinWords=8, MaxWords=35, StartSel=〔, StopSel=〕'
      ) as snippet,
      ts_rank(
        taxos_prototype.tax_arabic_to_tsvector(coalesce(d.title, '') || ' ' ||
          coalesce(d.document_number, '') || ' ' ||
          coalesce(d.document_year::text, '') || ' ' ||
          coalesce(d.issuing_authority, '') || ' ' ||
          coalesce(d.extracted_text, '') || ' ' ||
          coalesce(d.summary, '')
        ),
        si.query
      ) as relevance,
      coalesce(d.issued_at, d.effective_from, d.created_at::date) as source_date
    from taxos_prototype.tax_knowledge_documents d
    cross join search_input si
    where d.firm_id = p_firm_id
      and d.extraction_quality not in ('needs_repair', 'repair_failed')
      and si.query is not null
      and taxos_prototype.tax_arabic_to_tsvector(coalesce(d.title, '') || ' ' ||
        coalesce(d.document_number, '') || ' ' ||
        coalesce(d.document_year::text, '') || ' ' ||
        coalesce(d.issuing_authority, '') || ' ' ||
        coalesce(d.extracted_text, '') || ' ' ||
        coalesce(d.summary, '')
      ) @@ si.query
      and not exists (
        select 1
        from taxos_prototype.tax_knowledge_document_domains dd
        join taxos_prototype.tax_knowledge_domains kd
          on kd.id = dd.domain_id
         and kd.firm_id = dd.firm_id
        where dd.firm_id = d.firm_id
          and dd.document_id = d.id
          and kd.code in ('e_invoice', 'e_receipt', 'electronic_invoice_receipt')
      )
      and taxos_prototype.tax_arabic_normalize(lower(d.title)) not like '%الفاتوره الالكترونيه%'
      and taxos_prototype.tax_arabic_normalize(lower(d.title)) not like '%الايصال الالكتروني%'
      and taxos_prototype.tax_arabic_normalize(lower(d.title)) not like '%فاتوره الكترونيه%'
      and taxos_prototype.tax_arabic_normalize(lower(d.title)) not like '%ايصال الكتروني%'
  ),
  article_results as (
    select
      'article'::text as source_kind,
      a.id as source_id,
      a.document_id as parent_id,
      d.title,
      concat('المادة ', a.article_number,
        case when nullif(a.article_title, '') is null then '' else ' — ' || a.article_title end
      ) as reference_text,
      ts_headline(
        'simple'::regconfig,
        coalesce(a.article_text, a.article_title, a.article_number),
        si.query,
        'MaxFragments=2, MinWords=8, MaxWords=35, StartSel=〔, StopSel=〕'
      ) as snippet,
      ts_rank(
        taxos_prototype.tax_arabic_to_tsvector(coalesce(a.article_number, '') || ' ' ||
          coalesce(a.article_title, '') || ' ' ||
          coalesce(a.article_text, '')
        ),
        si.query
      ) as relevance,
      coalesce(a.effective_from, d.issued_at, d.created_at::date) as source_date
    from taxos_prototype.tax_knowledge_articles a
    join taxos_prototype.tax_knowledge_documents d
      on d.id = a.document_id
     and d.firm_id = a.firm_id
    cross join search_input si
    where a.firm_id = p_firm_id
      and d.extraction_quality not in ('needs_repair', 'repair_failed')
      and si.query is not null
      and taxos_prototype.tax_arabic_to_tsvector(coalesce(a.article_number, '') || ' ' ||
        coalesce(a.article_title, '') || ' ' ||
        coalesce(a.article_text, '')
      ) @@ si.query
      and not exists (
        select 1
        from taxos_prototype.tax_knowledge_document_domains dd
        join taxos_prototype.tax_knowledge_domains kd
          on kd.id = dd.domain_id
         and kd.firm_id = dd.firm_id
        where dd.firm_id = d.firm_id
          and dd.document_id = d.id
          and kd.code in ('e_invoice', 'e_receipt', 'electronic_invoice_receipt')
      )
      and taxos_prototype.tax_arabic_normalize(lower(d.title)) not like '%الفاتوره الالكترونيه%'
      and taxos_prototype.tax_arabic_normalize(lower(d.title)) not like '%الايصال الالكتروني%'
      and taxos_prototype.tax_arabic_normalize(lower(d.title)) not like '%فاتوره الكترونيه%'
      and taxos_prototype.tax_arabic_normalize(lower(d.title)) not like '%ايصال الكتروني%'
  ),
  appeal_results as (
    select
      'appeal'::text as source_kind,
      c.id as source_id,
      c.id as parent_id,
      c.title,
      concat_ws(
        ' • ',
        nullif(c.tax_type, ''),
        nullif(c.dispute_subject, ''),
        case when c.reference_number is null then null else 'مرجع ' || c.reference_number end,
        c.case_date::text,
        nullif(c.outcome, '')
      ) as reference_text,
      ts_headline(
        'simple'::regconfig,
        concat_ws(
          ' ',
          c.facts,
          c.legal_basis,
          c.legal_articles,
          c.committee_decision,
          c.outcome,
          c.appeal_memo,
          c.dispute_subject,
          c.decision_authority,
          array_to_string(c.keywords, ' ')
        )),
        si.query,
        'MaxFragments=2, MinWords=8, MaxWords=35, StartSel=〔, StopSel=〕'
      ) as snippet,
      ts_rank(
        taxos_prototype.tax_arabic_to_tsvector(coalesce(c.title, '') || ' ' ||
          coalesce(c.tax_type, '') || ' ' ||
          coalesce(c.tax_office, '') || ' ' ||
          coalesce(c.reference_number, '') || ' ' ||
          coalesce(c.facts, '') || ' ' ||
          coalesce(c.legal_basis, '') || ' ' ||
          coalesce(c.legal_articles, '') || ' ' ||
          coalesce(c.committee_decision, '') || ' ' ||
          coalesce(c.outcome, '') || ' ' ||
          coalesce(c.appeal_memo, '') || ' ' ||
          coalesce(c.dispute_subject, '') || ' ' ||
          coalesce(c.decision_authority, '')
        ) || taxos_prototype.tax_keywords_to_tsvector(c.keywords),
        si.query
      ) as relevance,
      c.case_date as source_date
    from taxos_prototype.tax_appeal_cases c
    cross join search_input si
    where c.firm_id = p_firm_id
      and si.query is not null
      and (taxos_prototype.tax_arabic_to_tsvector(coalesce(c.title, '') || ' ' ||
        coalesce(c.tax_type, '') || ' ' ||
        coalesce(c.tax_office, '') || ' ' ||
        coalesce(c.reference_number, '') || ' ' ||
        coalesce(c.facts, '') || ' ' ||
        coalesce(c.legal_basis, '') || ' ' ||
        coalesce(c.legal_articles, '') || ' ' ||
        coalesce(c.committee_decision, '') || ' ' ||
        coalesce(c.outcome, '') || ' ' ||
        coalesce(c.appeal_memo, '') || ' ' ||
        coalesce(c.dispute_subject, '') || ' ' ||
        coalesce(c.decision_authority, '')
      ) || taxos_prototype.tax_keywords_to_tsvector(c.keywords)) @@ si.query
  ),
  all_results as (
    select * from document_results
    union all
    select * from article_results
    union all
    select * from appeal_results
  )
  select
    r.source_kind,
    r.source_id,
    r.parent_id,
    r.title,
    r.reference_text,
    r.snippet,
    r.relevance,
    r.source_date
  from all_results r
  order by r.relevance desc, r.source_date desc nulls last, r.title, r.source_kind, r.source_id
  limit greatest(1, least(coalesce(p_limit, 50), 100))
  offset greatest(coalesce(p_offset, 0), 0);
$function$;

