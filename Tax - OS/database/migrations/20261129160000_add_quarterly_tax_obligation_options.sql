-- Add quarterly tracking options parallel to the monthly starter obligations.
-- These are catalogue choices only; quarterly applicability must be verified per client.
-- No statutory filing deadlines are inferred or hard-coded.

begin;

insert into taxos_prototype.tax_obligation_catalog
  (code, name_ar, name_en, frequency, category, description_ar, description_en)
values
  ('VAT_RETURN_QUARTERLY', 'إقرار ضريبة القيمة المضافة - ربع سنوي', 'VAT return - quarterly', 'quarterly', 'vat',
   'اختيار تنظيمي ربع سنوي. لا يُفعّل إلا بعد التحقق من أن الدورية الربع سنوية تنطبق قانونًا على العميل.',
   'Quarterly tracking option only. Enable only after confirming that quarterly filing legally applies to this client.'),
  ('WHT_FORM_11_QUARTERLY', 'نموذج 11 - الخصم والتحصيل تحت حساب الضريبة - ربع سنوي', 'Form 11 - withholding and collection tax - quarterly', 'quarterly', 'withholding',
   'اختيار تنظيمي ربع سنوي. تحقّق من الدورية القانونية المنطبقة على العميل قبل التفعيل.',
   'Quarterly tracking option only. Verify the legally applicable filing frequency for the client before enabling.'),
  ('PAYROLL_TAX_QUARTERLY', 'ضريبة المرتبات وما في حكمها - ربع سنوي', 'Payroll tax - quarterly', 'quarterly', 'payroll',
   'اختيار تنظيمي ربع سنوي. تحقّق من الدورية القانونية المنطبقة على العميل قبل التفعيل.',
   'Quarterly tracking option only. Verify the legally applicable filing frequency for the client before enabling.')
on conflict (code) do nothing;

commit;
