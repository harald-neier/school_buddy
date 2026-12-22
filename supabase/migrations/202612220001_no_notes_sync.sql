begin;
create table public.sb_no_notes_versions (
 owner_id uuid not null references auth.users(id) on delete cascade,
 notebook_id uuid not null, date date not null, value integer not null check(value in (0,1)), stamp text not null,
 primary key(owner_id,notebook_id,date)
);
alter table public.sb_no_notes_versions enable row level security;
revoke all on public.sb_no_notes_versions from public,anon,authenticated;
create function public.sb_sync_no_notes(changes jsonb) returns jsonb language plpgsql security definer set search_path='' as $$
declare uid uuid := auth.uid(); c jsonb; bid uuid; d date; v integer; st text;
begin
 if uid is null or not public.sb_can_use_notebooks() then raise exception 'Access denied' using errcode='42501'; end if;
 if jsonb_typeof(changes) is distinct from 'array' then raise exception 'Invalid payload'; end if;
 perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(uid::text,0));
 for c in select value from jsonb_array_elements(changes) loop
  bid := (c->>'notebook_id')::uuid; d := (c->>'date')::date; v := (c->>'value')::integer; st := c->>'stamp';
  if v is null or v not in (0,1) or st is null or st !~ '^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.\d{3}Z$' or st::timestamptz > now()+interval '5 minutes' then continue; end if;
  if not exists(select 1 from public.notebooks n where n.owner_id=uid and n.client_id=bid and n.deleted_at is null) then continue; end if;
  insert into public.sb_no_notes_versions as x values(uid,bid,d,v,st)
  on conflict(owner_id,notebook_id,date) do update set value=excluded.value,stamp=excluded.stamp
  where (excluded.stamp collate "C",-excluded.value) > (x.stamp collate "C",-x.value);
 end loop;
 update public.sb_no_notes_versions x set value=0 where x.owner_id=uid and x.value=1 and exists(
 select 1 from public.notebooks n join public.entries e on e.notebook_id=n.id and e.owner_id=uid join public.pages p on p.entry_id=e.id and p.owner_id=uid
 where n.owner_id=uid and n.client_id=x.notebook_id and n.deleted_at is null and e.deleted_at is null and p.deleted_at is null and e.date=x.date);
 return (select coalesce(jsonb_agg(jsonb_build_object('notebook_id',x.notebook_id,'date',x.date,'value',x.value,'stamp',x.stamp)),'[]'::jsonb) from public.sb_no_notes_versions x where x.owner_id=uid and exists(select 1 from public.notebooks n where n.owner_id=uid and n.client_id=x.notebook_id and n.deleted_at is null));
end $$;
revoke all on function public.sb_sync_no_notes(jsonb) from public,anon;
grant execute on function public.sb_sync_no_notes(jsonb) to authenticated;
commit;
