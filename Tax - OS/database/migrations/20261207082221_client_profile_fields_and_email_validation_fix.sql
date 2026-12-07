alter table taxos_prototype.clients
  add column if not exists legal_form text,
  add column if not exists investment_authority text,
  add column if not exists commercial_register_number text,
  add column if not exists business_activity text;

alter table taxos_prototype.clients
  drop constraint if exists clients_email_format;

alter table taxos_prototype.clients
  add constraint clients_email_format
  check (
    email is null
    or btrim(email) = ''
    or email ~* '^[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\\.[A-Za-z]{2,}$'
  );

alter table taxos_prototype.clients
  add constraint clients_legal_form_check
  check (
    legal_form is null or legal_form = any (array[
      'منشأة فردية',
      'شركة تضامن',
      'شركة توصية بسيطة',
      'شركة شخص واحد',
      'شركة ذات مسئولية محدودة',
      'شركة مساهمة'
    ]::text[])
  );

alter table taxos_prototype.clients
  add constraint clients_investment_authority_check
  check (
    investment_authority is null or investment_authority = any (
      array['الإسكندرية', 'القاهرة', '6 أكتوبر']::text[]
    )
  );

comment on column taxos_prototype.clients.legal_form is 'Egyptian legal entity form selected for the client.';
comment on column taxos_prototype.clients.investment_authority is 'GAFI authority office: Alexandria, Cairo, or 6 October.';
comment on column taxos_prototype.clients.commercial_register_number is 'Commercial registration number.';
comment on column taxos_prototype.clients.business_activity is 'Primary business activity.';
