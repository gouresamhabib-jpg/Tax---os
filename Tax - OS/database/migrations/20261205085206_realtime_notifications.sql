-- Publish recipient-scoped notifications to Supabase Realtime.
begin;

do $body$
begin
  if not exists (
    select 1 from pg_publication where pubname = 'supabase_realtime'
  ) then
    raise exception 'Supabase Realtime publication is not available';
  end if;

  if not exists (
    select 1
    from pg_publication_tables
    where pubname = 'supabase_realtime'
      and schemaname = 'taxos_prototype'
      and tablename = 'notifications'
  ) then
    execute 'alter publication supabase_realtime add table taxos_prototype.notifications';
  end if;
end;
$body$;

comment on table taxos_prototype.notifications is
  'Private, per-member in-app notifications; inserts are published through Realtime and filtered by recipient RLS.';

commit;
