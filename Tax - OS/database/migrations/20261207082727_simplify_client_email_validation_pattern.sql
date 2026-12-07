alter table taxos_prototype.clients drop constraint if exists clients_email_format;
alter table taxos_prototype.clients add constraint clients_email_format
check (email is null or btrim(email) = '' or email ~* '^[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+[.][A-Za-z]{2,}$');