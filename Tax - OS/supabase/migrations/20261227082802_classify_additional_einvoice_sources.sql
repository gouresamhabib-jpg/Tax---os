-- Classify two clearly identified official source documents in their dedicated domains.
insert into taxos_prototype.tax_knowledge_document_domains (firm_id, document_id, domain_id)
select d.firm_id, d.id, kd.id
from taxos_prototype.tax_knowledge_documents d
join taxos_prototype.tax_knowledge_domains kd
  on kd.firm_id = d.firm_id
 and kd.code = 'e_receipt'
where d.title = 'قرار رئيس المصلحة رقم 139 لسنة 2024 لإلزام الممولين بالتعامل باللإيصال الالكتروني ومنظومة التحفيز - المرحلة الرابعة - الفرعية الرابعة'
on conflict do nothing;

insert into taxos_prototype.tax_knowledge_document_domains (firm_id, document_id, domain_id)
select d.firm_id, d.id, kd.id
from taxos_prototype.tax_knowledge_documents d
join taxos_prototype.tax_knowledge_domains kd
  on kd.firm_id = d.firm_id
 and kd.code = 'e_invoice'
where d.title = 'قرارات الالزام بمنظومة الفاتورة الالكترونية'
on conflict do nothing;
