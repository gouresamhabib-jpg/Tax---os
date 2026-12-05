-- Repair trigger functions that still referenced RLS helpers in their old schema.
begin;

CREATE OR REPLACE FUNCTION taxos_prototype.validate_client_assignment()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, private, taxos_prototype, auth
AS $$
BEGIN
  IF NOT private.is_active_firm_member(NEW.firm_id) THEN
    RAISE EXCEPTION 'Caller is not an active member of this firm'
      USING ERRCODE = '42501';
  END IF;

  IF NOT private.is_firm_manager(NEW.firm_id) THEN
    RAISE EXCEPTION 'Only owner, admin, or manager may change client assignments'
      USING ERRCODE = '42501';
  END IF;

  IF TG_OP = 'INSERT' THEN
    IF NEW.ended_at IS NOT NULL OR NEW.ended_by_membership_id IS NOT NULL THEN
      RAISE EXCEPTION 'A new assignment cannot start in an ended state'
        USING ERRCODE = '23514';
    END IF;
    IF NOT private.is_active_firm_membership(NEW.firm_id, NEW.member_id)
       OR NOT private.is_active_firm_membership(NEW.firm_id, NEW.assigned_by_membership_id)
       OR NOT EXISTS (
         SELECT 1 FROM taxos_prototype.firm_memberships AS actor
         WHERE actor.firm_id = NEW.firm_id
           AND actor.id = NEW.assigned_by_membership_id
           AND actor.user_id = auth.uid()
           AND actor.status = 'active'
       ) THEN
      RAISE EXCEPTION 'Assignee and assigning actor must be active members; actor must be the caller'
        USING ERRCODE = '23514';
    END IF;
  ELSE
    IF NEW.ended_by_membership_id IS NOT NULL
       AND (
         NOT private.is_active_firm_membership(NEW.firm_id, NEW.ended_by_membership_id)
         OR NOT EXISTS (
           SELECT 1 FROM taxos_prototype.firm_memberships AS actor
           WHERE actor.firm_id = NEW.firm_id
             AND actor.id = NEW.ended_by_membership_id
             AND actor.user_id = auth.uid()
             AND actor.status = 'active'
         )
       ) THEN
      RAISE EXCEPTION 'Ending actor must be the current active caller'
        USING ERRCODE = '23514';
    END IF;
  END IF;

  IF TG_OP = 'INSERT' AND EXISTS (
    SELECT 1 FROM taxos_prototype.clients AS client
    WHERE client.firm_id = NEW.firm_id
      AND client.id = NEW.client_id
      AND client.archived_at IS NOT NULL
  ) THEN
    RAISE EXCEPTION 'Archived clients cannot receive new assignments'
      USING ERRCODE = '23514';
  END IF;

  IF TG_OP = 'UPDATE' THEN
    IF OLD.firm_id <> NEW.firm_id
       OR OLD.client_id <> NEW.client_id
       OR OLD.member_id <> NEW.member_id
       OR OLD.assignment_role <> NEW.assignment_role
       OR OLD.assigned_by_membership_id <> NEW.assigned_by_membership_id
       OR OLD.assigned_at <> NEW.assigned_at THEN
      RAISE EXCEPTION 'Assignment identity is immutable; close it and create a new assignment'
        USING ERRCODE = '23514';
    END IF;
    IF OLD.ended_at IS NOT NULL THEN
      RAISE EXCEPTION 'A closed assignment cannot be changed'
        USING ERRCODE = '23514';
    END IF;
    IF NEW.ended_at IS NOT NULL THEN
      NEW.ended_at := now();
    END IF;
  ELSE
    NEW.assigned_at := now();
    NEW.created_at := now();
  END IF;

  RETURN NEW;
END;
$$;

CREATE OR REPLACE FUNCTION taxos_prototype.validate_work_item()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, private, taxos_prototype, auth
AS $$
DECLARE
  assignment_changed boolean;
BEGIN
  IF NOT private.is_active_firm_member(NEW.firm_id) THEN
    RAISE EXCEPTION 'Caller is not an active member of this firm'
      USING ERRCODE = '42501';
  END IF;

  IF TG_OP = 'INSERT' THEN
    NEW.created_at := now();
    NEW.updated_at := now();
    IF NEW.status = 'completed' THEN
      NEW.completed_at := now();
    ELSE
      NEW.completed_at := NULL;
    END IF;
    IF NOT private.is_active_firm_membership(NEW.firm_id, NEW.assignee_membership_id)
       OR NOT private.is_active_firm_membership(NEW.firm_id, NEW.created_by_membership_id)
       OR NOT EXISTS (
         SELECT 1 FROM taxos_prototype.firm_memberships AS actor
         WHERE actor.firm_id = NEW.firm_id
           AND actor.id = NEW.created_by_membership_id
           AND actor.user_id = auth.uid()
           AND actor.status = 'active'
       ) THEN
      RAISE EXCEPTION 'Assignee must be active and creator must be the current active caller'
        USING ERRCODE = '23514';
    END IF;
  ELSE
    IF NOT private.is_active_firm_membership(NEW.firm_id, NEW.assignee_membership_id) THEN
      RAISE EXCEPTION 'New assignee must be an active member of this firm'
        USING ERRCODE = '23514';
    END IF;
  END IF;

  IF NEW.updated_by_membership_id IS NULL OR NOT EXISTS (
    SELECT 1 FROM taxos_prototype.firm_memberships AS actor
    WHERE actor.firm_id = NEW.firm_id
      AND actor.id = NEW.updated_by_membership_id
      AND actor.user_id = auth.uid()
      AND actor.status = 'active'
  ) THEN
    RAISE EXCEPTION 'Updater must be the current active caller'
      USING ERRCODE = '23514';
  END IF;

  IF NEW.reviewer_membership_id IS NOT NULL
     AND NOT private.is_active_firm_membership(NEW.firm_id, NEW.reviewer_membership_id) THEN
    RAISE EXCEPTION 'Reviewer must be an active member of this firm'
      USING ERRCODE = '23514';
  END IF;

  IF TG_OP = 'INSERT' AND EXISTS (
    SELECT 1 FROM taxos_prototype.clients AS client
    WHERE client.firm_id = NEW.firm_id
      AND client.id = NEW.client_id
      AND client.archived_at IS NOT NULL
  ) THEN
    RAISE EXCEPTION 'Archived clients cannot receive new work items'
      USING ERRCODE = '23514';
  END IF;

  IF TG_OP = 'INSERT' THEN
    IF NOT private.is_firm_manager(NEW.firm_id) THEN
      RAISE EXCEPTION 'Only owner, admin, or manager may create and assign work items'
        USING ERRCODE = '42501';
    END IF;
    RETURN NEW;
  END IF;

  IF OLD.firm_id <> NEW.firm_id OR OLD.client_id <> NEW.client_id
     OR OLD.created_by_membership_id <> NEW.created_by_membership_id
     OR OLD.created_at <> NEW.created_at THEN
    RAISE EXCEPTION 'Work item tenant, client, creator, and creation time are immutable'
      USING ERRCODE = '23514';
  END IF;

  assignment_changed :=
    OLD.assignee_membership_id IS DISTINCT FROM NEW.assignee_membership_id
    OR OLD.reviewer_membership_id IS DISTINCT FROM NEW.reviewer_membership_id;

  IF NOT private.is_firm_manager(NEW.firm_id)
     AND (
       OLD.title IS DISTINCT FROM NEW.title
       OR OLD.description IS DISTINCT FROM NEW.description
       OR OLD.priority IS DISTINCT FROM NEW.priority
       OR OLD.due_at IS DISTINCT FROM NEW.due_at
       OR OLD.archived_at IS DISTINCT FROM NEW.archived_at
       OR OLD.assignment_change_reason IS DISTINCT FROM NEW.assignment_change_reason
     ) THEN
    RAISE EXCEPTION 'Only owner, admin, or manager may change task details, due date, priority, archive state, or assignment reason'
      USING ERRCODE = '42501';
  END IF;

  IF assignment_changed AND NOT private.is_firm_manager(NEW.firm_id) THEN
    RAISE EXCEPTION 'Only owner, admin, or manager may change task assignments'
      USING ERRCODE = '42501';
  END IF;

  -- Completion time is database-controlled and follows the task status.
  IF NEW.status = 'completed' THEN
    IF OLD.status IS DISTINCT FROM 'completed' THEN
      NEW.completed_at := now();
    ELSE
      NEW.completed_at := OLD.completed_at;
    END IF;
  ELSE
    NEW.completed_at := NULL;
  END IF;

  IF NOT private.is_firm_manager(NEW.firm_id)
     AND OLD.assignee_membership_id <> (
       SELECT membership.id
       FROM taxos_prototype.firm_memberships AS membership
       WHERE membership.firm_id = NEW.firm_id
         AND membership.user_id = auth.uid()
         AND membership.status = 'active'
     )
     AND OLD.reviewer_membership_id IS DISTINCT FROM (
       SELECT membership.id
       FROM taxos_prototype.firm_memberships AS membership
       WHERE membership.firm_id = NEW.firm_id
         AND membership.user_id = auth.uid()
         AND membership.status = 'active'
     ) THEN
    RAISE EXCEPTION 'Only the assignee, reviewer, or a manager may update this work item'
      USING ERRCODE = '42501';
  END IF;

  RETURN NEW;
END;
$$;

commit;
