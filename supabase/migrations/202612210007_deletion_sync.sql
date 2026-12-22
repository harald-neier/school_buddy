begin;
create function public.sb_sync_deletions(hidden jsonb) returns jsonb
language plpgsql security invoker set search_path='' as $$
declare uid uuid := auth.uid(); result jsonb;
begin
 if uid is null or not public.sb_can_use_notebooks() then raise exception 'Access denied' using errcode='42501'; end if;
 if jsonb_typeof(hidden) is distinct from 'array' then raise exception 'Invalid payload'; end if;
 perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(uid::text,0));
 update public.notebooks n set deleted_at=now() where n.owner_id=uid and n.deleted_at is null and n.client_id is not null and hidden ? n.client_id::text;
 update public.entries e set deleted_at=now() where e.owner_id=uid and e.deleted_at is null and (hidden ? ('entry/'||e.id::text) or hidden ? ('entry/'||e.client_id::text) or exists(select 1 from public.notebooks n where n.id=e.notebook_id and n.owner_id=uid and n.deleted_at is not null and n.client_id is not null));
 update public.pages p set deleted_at=now() where p.owner_id=uid and p.deleted_at is null and (hidden ? ('page/'||p.id::text) or exists(select 1 from public.entries e where e.id=p.entry_id and e.owner_id=uid and e.deleted_at is not null));
 select coalesce(jsonb_agg(k),'[]'::jsonb) into result from (
 select client_id::text k from public.notebooks where owner_id=uid and deleted_at is not null and client_id is not null
 union select 'entry/'||id::text from public.entries where owner_id=uid and deleted_at is not null
 union select 'entry/'||client_id::text from public.entries where owner_id=uid and deleted_at is not null and client_id is not null
 union select 'page/'||id::text from public.pages where owner_id=uid and deleted_at is not null) q;
 return result;
end $$;
revoke all on function public.sb_sync_deletions(jsonb) from public,anon;
grant execute on function public.sb_sync_deletions(jsonb) to authenticated;
-- Prevent new children of deleted parents, including uploads from older clients.
create function public.sb_guard_live_parent() returns trigger language plpgsql security invoker set search_path='' as $$
begin
 if tg_table_name='entries' then
 if not exists(select 1 from public.notebooks n where n.id=new.notebook_id and n.owner_id=new.owner_id and n.deleted_at is null) then raise exception 'Deleted or inaccessible notebook'; end if;
 else
 if not exists(select 1 from public.entries e join public.notebooks n on n.id=e.notebook_id and n.owner_id=e.owner_id where e.id=new.entry_id and e.owner_id=new.owner_id and e.deleted_at is null and n.deleted_at is null) then raise exception 'Deleted or inaccessible entry'; end if;
 end if;
 return new;
end $$;
create trigger sb_live_parent before insert on public.entries for each row execute function public.sb_guard_live_parent();
create trigger sb_live_parent before insert on public.pages for each row execute function public.sb_guard_live_parent();
commit;
