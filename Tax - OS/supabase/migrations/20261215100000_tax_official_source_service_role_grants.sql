-- Grant the privileged Edge Functions only the operations they need.
-- Authorization remains enforced inside the functions before any service-role operation.

grant select, update
  on table taxos_prototype.tax_import_sources
  to service_role;

grant select, insert, update
  on table taxos_prototype.tax_import_candidates
  to service_role;

grant select, insert, update, delete
  on table taxos_prototype.tax_knowledge_documents
  to service_role;

grant insert
  on table taxos_prototype.tax_knowledge_document_tax_types
  to service_role;
