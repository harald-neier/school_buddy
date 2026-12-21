begin;
alter table public.notebooks add column client_id uuid, add column symbol text;
create unique index sb_notebook_client_key on public.notebooks(owner_id,client_id);
-- Existing rows without client_id are intentionally not imported by the pilot.
create function public.sb_sync_metadata(payload jsonb) returns jsonb
language plpgsql security invoker set search_path='' as $$
declare b jsonb; e jsonb; book_id uuid; uid uuid := auth.uid(); result jsonb;
begin
 if uid is null or not public.sb_can_use_notebooks() then raise exception 'Access denied' using errcode='42501'; end if;
 if jsonb_typeof(payload) is distinct from 'array' or jsonb_array_length(payload)>2000 then raise exception 'Invalid payload'; end if;
 -- Serialize pilot calls for the same owner, including calls from other devices.
 perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(uid::text,0));
 for b in select value from jsonb_array_elements(payload) loop
   insert into public.notebooks(id,owner_id,client_id,name,color,symbol)
   values (gen_random_uuid(),uid,(b->>'id')::uuid,b->>'name',(b->>'color')::bigint,b->>'symbol')
   on conflict(owner_id,client_id) do nothing;
   select id into book_id from public.notebooks where owner_id=uid and client_id=(b->>'id')::uuid and deleted_at is null;
   if book_id is null then continue; end if;
   for e in select value from jsonb_array_elements(b->'entries') loop
     if not exists(select 1 from public.entries where owner_id=uid and notebook_id=book_id and date=(e->>'date')::date) then
       insert into public.entries(id,owner_id,notebook_id,title,date) values(gen_random_uuid(),uid,book_id,e->>'title',(e->>'date')::date);
     end if;
   end loop;
 end loop;
 select coalesce(jsonb_agg(jsonb_build_object('client_id',n.client_id,'name',n.name,'color',n.color,'symbol',n.symbol,'entries',
   (select coalesce(jsonb_agg(jsonb_build_object('id',e.id,'title',e.title,'date',e.date)),'[]'::jsonb) from public.entries e where e.owner_id=uid and e.notebook_id=n.id and e.deleted_at is null))), '[]'::jsonb)
 into result from public.notebooks n where n.owner_id=uid and n.client_id is not null and n.deleted_at is null;
 return result;
end $$;
revoke all on function public.sb_sync_metadata(jsonb) from public,anon;
grant execute on function public.sb_sync_metadata(jsonb) to authenticated;
commit;
