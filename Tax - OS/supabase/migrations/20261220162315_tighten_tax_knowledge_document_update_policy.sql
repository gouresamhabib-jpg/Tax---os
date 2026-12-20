-- Require an active membership in the target firm on both the old and new row.
-- This prevents an editor from moving a knowledge document across firms while
-- setting updated_by_membership_id to NULL.
drop policy if exists tax_knowledge_documents_update_author_or_manager
  on taxos_prototype.tax_knowledge_documents;

create policy tax_knowledge_documents_update_author_or_manager
on taxos_prototype.tax_knowledge_documents
for update
using (
  private.is_active_firm_member(firm_id)
  and (
    private.is_firm_manager(firm_id)
    or exists (
      select 1
      from taxos_prototype.firm_memberships m
      where m.firm_id = tax_knowledge_documents.firm_id
        and m.id = tax_knowledge_documents.created_by_membership_id
        and m.user_id = auth.uid()
        and m.status = 'active'
    )
  )
)
with check (
  private.is_active_firm_member(firm_id)
  and (
    updated_by_membership_id is null
    or private.is_active_firm_membership(firm_id, updated_by_membership_id)
  )
);
