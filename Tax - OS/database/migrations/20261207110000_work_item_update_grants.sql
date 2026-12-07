-- Allow authenticated firm members to issue UPDATE statements on work items.
-- Row-level security and validate_work_item() continue to enforce firm membership,
-- manager-only reassignment/details changes, and assignee/reviewer status updates.
GRANT UPDATE ON TABLE taxos_prototype.work_items TO authenticated;
