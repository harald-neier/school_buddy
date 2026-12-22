begin;
create table public.sb_field_versions (
 owner_id uuid not null references auth.users(id) on delete cascade,
 kind text not null, id uuid not null, field text not null, value text not null, stamp text not null,
 primary key(owner_id,kind,id,field)
);
alter table public.sb_field_versions enable row level security;
revoke all on public.sb_field_versions from public,anon,authenticated;
grant select,insert,update on public.sb_field_versions to authenticated;
create policy sb_field_owner on public.sb_field_versions for all to authenticated using(owner_id=auth.uid() and public.sb_can_use_notebooks()) with check(owner_id=auth.uid() and public.sb_can_use_notebooks());
create function public.sb_sync_fields(changes jsonb) returns jsonb language plpgsql security invoker set search_path='' as $$
declare uid uuid := auth.uid(); c jsonb; k text; f text; v text; st text; rid uuid; affected integer; prior public.sb_field_versions%rowtype;
begin
 if uid is null or not public.sb_can_use_notebooks() then raise exception 'Access denied' using errcode='42501'; end if;
 if jsonb_typeof(changes) is distinct from 'array' then raise exception 'Invalid payload'; end if;
 perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(uid::text,0));
 for c in select value from jsonb_array_elements(changes) loop
  k:=c->>'kind'; f:=c->>'field'; v:=c->>'value'; st:=c->>'stamp'; rid:=(c->>'id')::uuid;
  if st is null or st !~ '^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.\d{3}Z$' or st::timestamptz > now()+interval '5 minutes' or v is null then continue; end if;
  select * into prior from public.sb_field_versions x where x.owner_id=uid and x.kind=k and x.id=rid and x.field=f;
  if found and (prior.stamp collate "C",prior.value collate "C") >= (st collate "C",v collate "C") then continue; end if;
  affected:=0;
  if k='book' and f='name' then update public.notebooks set name=v where owner_id=uid and client_id=rid and deleted_at is null;
  elsif k='book' and f='color' then update public.notebooks set color=v::bigint where owner_id=uid and client_id=rid and deleted_at is null;
  elsif k='entry' and f='title' then update public.entries set title=v where owner_id=uid and id=rid and deleted_at is null;
  elsif k='entry' and f='date' then
   update public.entries e set date=v::date where e.owner_id=uid and e.id=rid and e.deleted_at is null and not exists(select 1 from public.entries other where other.owner_id=uid and other.notebook_id=e.notebook_id and other.id<>e.id and other.daily and e.daily and other.deleted_at is null and other.date=v::date);
  elsif k='page' and f='position' then update public.pages set position=v::integer where owner_id=uid and id=rid and deleted_at is null;
  else continue; end if;
  get diagnostics affected=row_count;
  if affected>0 then insert into public.sb_field_versions values(uid,k,rid,f,v,st) on conflict(owner_id,kind,id,field) do update set value=excluded.value,stamp=excluded.stamp; end if;
 end loop;
 return (select coalesce(jsonb_agg(jsonb_build_object('kind',x.kind,'id',x.id,'field',x.field,'value',x.value,'stamp',x.stamp)),'[]'::jsonb) from public.sb_field_versions x where x.owner_id=uid);
end $$;
revoke all on function public.sb_sync_fields(jsonb) from public,anon;
grant execute on function public.sb_sync_fields(jsonb) to authenticated;
commit;
