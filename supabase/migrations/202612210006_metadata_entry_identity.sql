begin;
alter table public.entries add column if not exists client_id uuid, add column if not exists daily boolean not null default false;
create unique index if not exists sb_entry_client_key on public.entries(owner_id,notebook_id,client_id);
create unique index if not exists sb_entry_daily_key on public.entries(owner_id,notebook_id,date) where daily and deleted_at is null;
create function public.sb_sync_metadata_v2(payload jsonb) returns jsonb
language plpgsql security invoker set search_path='' as $$
declare b jsonb; e jsonb; book_id uuid; uid uuid := auth.uid(); result jsonb; aliases jsonb := '{}'::jsonb; claimed uuid[]; eid uuid; lid uuid; is_daily boolean; uploaded integer := 0;
begin
 if uid is null or not public.sb_can_use_notebooks() then raise exception 'Access denied' using errcode='42501'; end if;
 if jsonb_typeof(payload) is distinct from 'array' or jsonb_array_length(payload)>2000 then raise exception 'Invalid payload'; end if;
 perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(uid::text,0));
 for b in select value from jsonb_array_elements(payload) loop
   insert into public.notebooks(id,owner_id,client_id,name,color,symbol)
   values (gen_random_uuid(),uid,(b->>'id')::uuid,b->>'name',(b->>'color')::bigint,b->>'symbol') on conflict(owner_id,client_id) do nothing;
   select id into book_id from public.notebooks where owner_id=uid and client_id=(b->>'id')::uuid and deleted_at is null;
   if book_id is null then continue; end if;
   claimed := array[]::uuid[];
   for e in select value from jsonb_array_elements(b->'entries') order by (value->>'cloud_id' is null), (value->>'id') loop
     lid := (e->>'id')::uuid;
     is_daily := coalesce((e->>'daily')::integer,0)=1;
     select id into eid from public.entries where owner_id=uid and notebook_id=book_id and (id=lid or client_id=lid or id=(e->>'cloud_id')::uuid) order by (id=(e->>'cloud_id')::uuid) desc nulls last limit 1;
     if eid is null and is_daily then
       select id into eid from public.entries where owner_id=uid and notebook_id=book_id and date=(e->>'date')::date and daily and deleted_at is null limit 1;
     end if;
     -- Legacy pilot rows have no client identity. Match at most one per snapshot by exact title and date.
     if eid is null then
       select id into eid from public.entries where owner_id=uid and notebook_id=book_id and client_id is null and date=(e->>'date')::date and title=e->>'title' and deleted_at is null and not(id=any(claimed)) order by id limit 1;
     end if;
     if eid is null then
       insert into public.entries(id,owner_id,notebook_id,client_id,title,date,daily) values(gen_random_uuid(),uid,book_id,lid,e->>'title',(e->>'date')::date,is_daily) returning id into eid;
       uploaded := uploaded+1;
     end if;
     claimed := array_append(claimed,eid);
     aliases := aliases || jsonb_build_object(lid::text,eid::text);
   end loop;
 end loop;
 select coalesce(jsonb_agg(jsonb_build_object('client_id',n.client_id,'name',n.name,'color',n.color,'symbol',n.symbol,'entries',
   (select coalesce(jsonb_agg(jsonb_build_object('id',e.id,'title',e.title,'date',e.date,'daily',e.daily)),'[]'::jsonb) from public.entries e where e.owner_id=uid and e.notebook_id=n.id and e.deleted_at is null))), '[]'::jsonb)
 into result from public.notebooks n where n.owner_id=uid and n.client_id is not null and n.deleted_at is null;
 return jsonb_build_object('books',result,'aliases',aliases,'uploaded',uploaded);
end $$;
revoke all on function public.sb_sync_metadata_v2(jsonb) from public,anon;
grant execute on function public.sb_sync_metadata_v2(jsonb) to authenticated;
-- Prevent outdated clients from applying the old date-only logic.
revoke execute on function public.sb_sync_metadata(jsonb) from authenticated;
commit;
