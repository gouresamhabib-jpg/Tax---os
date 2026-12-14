-- Expose TaxOS research-center tables to the authenticated Data API role.
-- RLS policies on each table remain responsible for firm-level authorization.

grant usage on schema taxos_prototype to authenticated;

grant select, insert, update, delete
  on table taxos_prototype.tax_knowledge_tax_types
  to authenticated;

grant select, insert, update, delete
  on table taxos_prototype.tax_knowledge_documents
  to authenticated;

grant select, insert, delete
  on table taxos_prototype.tax_knowledge_document_tax_types
  to authenticated;

grant select, insert, update, delete
  on table taxos_prototype.tax_knowledge_articles
  to authenticated;

grant select, insert, delete
  on table taxos_prototype.tax_appeal_case_knowledge_links
  to authenticated;
