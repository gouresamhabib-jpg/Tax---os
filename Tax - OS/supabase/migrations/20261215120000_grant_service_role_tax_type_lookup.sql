-- The source-import Edge Function uses the service role to validate selected tax categories.
-- Keep the grant read-only; firm ownership and active status are checked in the function.
grant select on table taxos_prototype.tax_knowledge_tax_types to service_role;
