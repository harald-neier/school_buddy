-- Requires 202612140001_initial.sql. Run once in Supabase SQL Editor.
begin;
-- Keep tombstones for future synchronization; clients cannot hard-delete.
do $$ declare t text; begin
  foreach t in array array['notebooks','entries','pages'] loop
    execute format('revoke delete on public.%I from authenticated, anon', t);
    execute format('create index if not exists %I on public.%I(owner_id, updated_at, id)', 'sb_' || t || '_sync_idx', t);
  end loop;
end $$;
-- Prevent changes to identity and parent relationships, and resurrection of tombstones.
create function public.sb_guard_identity() returns trigger
language plpgsql set search_path = '' as $$
begin
  if new.id is distinct from old.id or new.owner_id is distinct from old.owner_id then
    raise exception 'Immutable row identity';
  end if;
  if tg_table_name = 'entries' then
    if (to_jsonb(new)->>'notebook_id') is distinct from (to_jsonb(old)->>'notebook_id') then
      raise exception 'Immutable notebook';
    end if;
  elsif tg_table_name = 'pages' then
    if (to_jsonb(new)->>'entry_id') is distinct from (to_jsonb(old)->>'entry_id') then
      raise exception 'Immutable entry';
    end if;
  end if;
  if old.deleted_at is not null then
    raise exception 'Deleted row is immutable';
  end if;
  if new.deleted_at is not null then new.deleted_at := clock_timestamp(); end if;
  new.updated_at := clock_timestamp();
  return new;
end $$;
do $$ declare t text; begin
  foreach t in array array['notebooks','entries','pages'] loop
    execute format('drop trigger sb_touch on public.%I', t);
    execute format('create trigger sb_guard before update on public.%I for each row execute function public.sb_guard_identity()', t);
  end loop;
end $$;
-- Read-only diagnostic, using caller privileges and existing RLS.
create function public.sb_cloud_status() returns jsonb
language sql stable security invoker set search_path = '' as $$
  select jsonb_build_object('schema_version', 3,
    'notebooks', (select count(*) from public.notebooks where deleted_at is null),
    'entries', (select count(*) from public.entries e join public.notebooks n on n.id=e.notebook_id and n.owner_id=e.owner_id where e.deleted_at is null and n.deleted_at is null),
    'pages', (select count(*) from public.pages p join public.entries e on e.id=p.entry_id and e.owner_id=p.owner_id join public.notebooks n on n.id=e.notebook_id and n.owner_id=e.owner_id where p.deleted_at is null and e.deleted_at is null and n.deleted_at is null));
$$;
revoke all on function public.sb_cloud_status() from public, anon;
grant execute on function public.sb_cloud_status() to authenticated;
commit;
