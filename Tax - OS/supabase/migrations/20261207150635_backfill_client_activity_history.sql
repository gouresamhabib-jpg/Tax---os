insert into taxos_prototype.client_activity_events
  (firm_id,client_id,event_type,title_ar,title_en,description,actor_membership_id,entity_table,entity_id,metadata,occurred_at)
select c.firm_id,c.id,'client_created','تم إنشاء ملف العميل','Client profile created',
       null,m.id,'clients',c.id,jsonb_build_object('display_name',c.display_name),c.created_at
from taxos_prototype.clients c
left join taxos_prototype.firm_memberships m on m.firm_id=c.firm_id and m.user_id=c.created_by
where not exists (select 1 from taxos_prototype.client_activity_events e
  where e.entity_table='clients' and e.entity_id=c.id and e.event_type='client_created');

insert into taxos_prototype.client_activity_events
  (firm_id,client_id,event_type,title_ar,title_en,description,actor_membership_id,entity_table,entity_id,metadata,occurred_at)
select e.firm_id,e.client_id,
  case when e.event_type='assigned' then 'client_assigned' else 'client_assignment_ended' end,
  case when e.event_type='assigned' then 'تم تعيين مسؤول للعميل' else 'تم إنهاء تكليف مسؤول عن العميل' end,
  case when e.event_type='assigned' then 'Client team member assigned' else 'Client team member assignment ended' end,
  e.reason,e.performed_by_membership_id,'client_assignments',e.assignment_id,
  jsonb_build_object('assignment_event',e.event_type,'member_id',e.member_id),e.event_at
from taxos_prototype.client_assignment_events e
where not exists (select 1 from taxos_prototype.client_activity_events a
  where a.entity_table='client_assignments' and a.entity_id=e.assignment_id
    and a.event_type=case when e.event_type='assigned' then 'client_assigned' else 'client_assignment_ended' end
    and a.occurred_at=e.event_at);

insert into taxos_prototype.client_activity_events
  (firm_id,client_id,event_type,title_ar,title_en,description,actor_membership_id,entity_table,entity_id,metadata,occurred_at)
select wi.firm_id,wi.client_id,'task_created','تم إنشاء مهمة','Task created',wi.title,
       wi.created_by_membership_id,'work_items',wi.id,
       jsonb_build_object('status',wi.status,'due_at',wi.due_at),wi.created_at
from taxos_prototype.work_items wi
where wi.client_id is not null and not exists (select 1 from taxos_prototype.client_activity_events a
  where a.entity_table='work_items' and a.entity_id=wi.id and a.event_type='task_created');

insert into taxos_prototype.client_activity_events
  (firm_id,client_id,event_type,title_ar,title_en,description,actor_membership_id,entity_table,entity_id,metadata,occurred_at)
select wi.firm_id,wi.client_id,'task_assignment_changed','تم تغيير تكليف مهمة','Task assignment changed',
       concat_ws(' — ',wi.title,e.event_type,e.reason),e.performed_by_membership_id,'work_items',wi.id,
       jsonb_build_object('assignment_event',e.event_type,
         'previous_assignee',e.previous_assignee_membership_id,'new_assignee',e.new_assignee_membership_id,
         'previous_reviewer',e.previous_reviewer_membership_id,'new_reviewer',e.new_reviewer_membership_id),e.event_at
from taxos_prototype.work_item_assignment_events e
join taxos_prototype.work_items wi on wi.id=e.work_item_id and wi.firm_id=e.firm_id
where wi.client_id is not null and not exists (select 1 from taxos_prototype.client_activity_events a
  where a.entity_table='work_items' and a.entity_id=wi.id
    and a.event_type='task_assignment_changed' and a.occurred_at=e.event_at);

insert into taxos_prototype.client_activity_events
  (firm_id,client_id,event_type,title_ar,title_en,description,actor_membership_id,entity_table,entity_id,metadata,occurred_at)
select wi.firm_id,wi.client_id,'task_review_'||r.action,
       case r.action when 'submitted' then 'تم إرسال المهمة للمراجعة'
         when 'approved' then 'تم اعتماد المهمة' when 'returned' then 'تم إرجاع المهمة للتعديل'
         else 'تم تحديث مراجعة المهمة' end,
       case r.action when 'submitted' then 'Task submitted for review'
         when 'approved' then 'Task approved' when 'returned' then 'Task returned for changes'
         else 'Task review updated' end,
       concat_ws(' — ',wi.title,r.comment),r.actor_membership_id,'work_items',wi.id,
       jsonb_build_object('review_action',r.action,'comment',r.comment),r.created_at
from taxos_prototype.work_item_review_events r
join taxos_prototype.work_items wi on wi.id=r.work_item_id and wi.firm_id=r.firm_id
where wi.client_id is not null and not exists (select 1 from taxos_prototype.client_activity_events a
  where a.entity_table='work_items' and a.entity_id=wi.id
    and a.event_type='task_review_'||r.action and a.occurred_at=r.created_at);

insert into taxos_prototype.client_activity_events
  (firm_id,client_id,event_type,title_ar,title_en,description,actor_membership_id,entity_table,entity_id,metadata,occurred_at)
select d.firm_id,d.client_id,'document_uploaded','تم رفع مستند','Document uploaded',
       coalesce(d.title,d.original_file_name),d.uploaded_by_membership_id,'client_documents',d.id,
       jsonb_build_object('category',d.category),d.created_at
from taxos_prototype.client_documents d
where not exists (select 1 from taxos_prototype.client_activity_events a
  where a.entity_table='client_documents' and a.entity_id=d.id and a.event_type='document_uploaded');

insert into taxos_prototype.client_activity_events
  (firm_id,client_id,event_type,title_ar,title_en,description,actor_membership_id,entity_table,entity_id,metadata,occurred_at)
select o.firm_id,o.client_id,'obligation_added','تم إضافة التزام ضريبي','Tax obligation added',
       o.notes,o.created_by_membership_id,'client_tax_obligations',o.id,
       jsonb_build_object('obligation_id',o.obligation_id,'effective_from',o.effective_from),o.created_at
from taxos_prototype.client_tax_obligations o
where not exists (select 1 from taxos_prototype.client_activity_events a
  where a.entity_table='client_tax_obligations' and a.entity_id=o.id and a.event_type='obligation_added');
