-- 0.9.1: explicit permission to keep personal copies and synchronized attribution.
-- Existing and old-client publications remain view-only unless explicitly opted in.
begin;
alter table public.sb_note_shares add column allow_copy boolean not null default false;
alter table public.pages add column import_origin jsonb;
alter table public.pages add constraint sb_page_import_origin_format check (
  import_origin is null or (
    jsonb_typeof(import_origin)='object'
    and import_origin ?& array['source_page_id','author','source_date']
    and (import_origin - array['source_page_id','author','source_date'])='{}'::jsonb
    and jsonb_typeof(import_origin->'source_page_id')='string'
    and (import_origin->>'source_page_id') ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
    and jsonb_typeof(import_origin->'author')='string'
    and length(btrim(import_origin->>'author')) between 1 and 80
    and length(import_origin->>'author')<=80
    and jsonb_typeof(import_origin->'source_date')='string'
    and (import_origin->>'source_date') ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$'
  )
);

-- No change to owner-only RLS, Storage policies or shared image access.
-- Prevent accidental removal of attribution from an existing cloud page.
create function public.sb_guard_page_origin() returns trigger
language plpgsql set search_path='' as $$
begin
  if new.import_origin is distinct from old.import_origin then
    raise exception 'Page origin is immutable' using errcode='42501';
  end if;
  return new;
end $$;
revoke all on function public.sb_guard_page_origin() from public,anon,authenticated;
create trigger sb_page_origin_immutable before update of import_origin on public.pages
for each row execute function public.sb_guard_page_origin();

-- Keep the existing four-argument RPC for older clients. When they publish
-- again they have not explicitly approved permanent copies, so clear consent.

create or replace function public.sb_publish_note(p_entry uuid,p_class uuid,p_year uuid,p_pages uuid[])
returns uuid language plpgsql security definer set search_path='' as $$
declare
  uid uuid := auth.uid();
  entry_row public.entries%rowtype;
  book_row public.notebooks%rowtype;
  v_share_id uuid;
begin
  if uid is null or not public.sb_share_member(uid,p_class,p_year) then
    raise exception 'Access denied' using errcode='42501';
  end if;
  if p_pages is null or cardinality(p_pages) not between 1 and 200
    or exists(select 1 from unnest(p_pages) as u(id) where u.id is null)
    or (select count(distinct u.id) from unnest(p_pages) as u(id))<>cardinality(p_pages) then
    raise exception 'Select between 1 and 200 different pages' using errcode='22023';
  end if;
  -- Same per-owner lock as existing metadata/tombstone synchronization.
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(uid::text,0));
  -- Lock membership/class/year while installing this share. The lifecycle
  -- triggers can revoke it after commit if any of them subsequently changes.
  perform 1 from public.sb_memberships m
    join public.sb_classes c on c.id=m.class_id
    join public.sb_years y on y.id=c.year_id
    where m.user_id=uid and c.id=p_class and c.year_id=p_year
      and not c.archived and not y.archived for share of m,c,y;
  if not found or not public.sb_share_member(uid,p_class,p_year) then
    raise exception 'Access denied' using errcode='42501';
  end if;
  select e.* into entry_row from public.entries e
    where e.id=p_entry and e.owner_id=uid and e.deleted_at is null;
  if not found then raise exception 'Note unavailable' using errcode='42501'; end if;
  select n.* into book_row from public.notebooks n
    where n.id=entry_row.notebook_id and n.owner_id=uid and n.deleted_at is null;
  if not found then raise exception 'Note unavailable' using errcode='42501'; end if;
  -- All requested pages must already have been successfully synchronized,
  -- must belong to this exact note and must have the canonical image path.
  if (select count(*) from public.pages p
      join storage.objects o on o.bucket_id='notebook-pages' and o.name=p.storage_path
      where p.id=any(p_pages) and p.entry_id=p_entry and p.owner_id=uid
        and p.deleted_at is null and p.import_origin is null
        and p.storage_path in (
          uid::text||'/pages/'||p.id::text||'.jpg',
          uid::text||'/pages/'||p.id::text||'.jpeg',
          uid::text||'/pages/'||p.id::text||'.png',
          uid::text||'/pages/'||p.id::text||'.webp'
        ))<>cardinality(p_pages) then
    raise exception 'Selected pages not synchronized or unavailable' using errcode='22023';
  end if;
  insert into public.sb_note_shares(owner_id,entry_id,class_id,year_id,notebook_name,note_title,note_date)
  values(uid,p_entry,p_class,p_year,book_row.name,entry_row.title,entry_row.date)
  on conflict(owner_id,entry_id,class_id,year_id) do update set
    notebook_name=excluded.notebook_name,note_title=excluded.note_title,
    note_date=excluded.note_date,shared_at=clock_timestamp(),allow_copy=false
  returning id into v_share_id;
  delete from public.sb_note_share_pages sp where sp.share_id=v_share_id;
  insert into public.sb_note_share_pages(share_id,page_id,storage_path,position)
    select v_share_id,p.id,p.storage_path,(u.ord-1)::integer
    from unnest(p_pages) with ordinality as u(id,ord)
    join public.pages p on p.id=u.id and p.owner_id=uid and p.entry_id=p_entry;
  return v_share_id;
end $$;

-- Explicit new-client consent, applied in the same transaction as publishing.
create function public.sb_publish_note_with_copy(p_entry uuid,p_class uuid,p_year uuid,p_pages uuid[],p_allow_copy boolean)
returns uuid language plpgsql security definer set search_path='' as $$
declare v_id uuid;
begin
  if p_allow_copy is null then raise exception 'Consent must be explicit' using errcode='22023'; end if;
  v_id := public.sb_publish_note(p_entry,p_class,p_year,p_pages);
  update public.sb_note_shares s set allow_copy=p_allow_copy
    where s.id=v_id and s.owner_id=auth.uid();
  return v_id;
end $$;
revoke all on function public.sb_publish_note_with_copy(uuid,uuid,uuid,uuid[],boolean) from public,anon,authenticated;
grant execute on function public.sb_publish_note_with_copy(uuid,uuid,uuid,uuid[],boolean) to authenticated;

create or replace function public.sb_list_note_shares(p_mine boolean,p_offset integer,p_limit integer)
returns jsonb language plpgsql stable security definer set search_path='' as $$
begin
  if auth.uid() is null or exists(select 1 from public.sb_access a where a.user_id=auth.uid() and a.blocked) then
    raise exception 'Access denied' using errcode='42501';
  end if;
  if p_mine is null or p_offset is null or p_limit is null
    or p_offset<0 or p_limit not between 1 and 100 then
    raise exception 'Invalid pagination' using errcode='22023';
  end if;
  return coalesce((select jsonb_agg(to_jsonb(q) order by q.shared_at desc,q.id) from (
    select s.id,s.notebook_name,s.note_title,s.note_date,s.shared_at,s.allow_copy,
      c.name as class_name,sch.name as school_name,y.name as year_name,
      coalesce(nullif(left(btrim(u.raw_user_meta_data->>'display_name'),80),''),'Klassenmitglied') as author_name,
      (select count(*) from public.sb_share_live_pages(s.id)) as page_count,
      public.sb_share_can_view(s.id,auth.uid()) as active
    from public.sb_note_shares s
    join public.sb_classes c on c.id=s.class_id
    join public.sb_schools sch on sch.id=c.school_id
    join public.sb_years y on y.id=s.year_id
    join auth.users u on u.id=s.owner_id
    where (p_mine and s.owner_id=auth.uid())
       or (not p_mine and s.owner_id<>auth.uid()
         and public.sb_share_can_view(s.id,auth.uid())
         and exists(select 1 from public.sb_share_live_pages(s.id)))
    order by s.shared_at desc,s.id limit p_limit offset p_offset
  ) q),'[]'::jsonb);
end $$;

create or replace function public.sb_read_shared_note(p_share uuid) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare result jsonb;
begin
  if not public.sb_share_can_view(p_share,auth.uid()) then
    raise exception 'Share unavailable' using errcode='42501';
  end if;
  select jsonb_build_object('id',s.id,'notebook_name',s.notebook_name,
    'note_title',s.note_title,'note_date',s.note_date,'class_name',c.name,
    'allow_copy',s.allow_copy,'is_mine',s.owner_id=auth.uid(),
    'author_name',coalesce(nullif(left(btrim(u.raw_user_meta_data->>'display_name'),80),''),'Klassenmitglied'),
    'pages',(select coalesce(jsonb_agg(to_jsonb(p) order by p.position),'[]'::jsonb)
      from public.sb_share_live_pages(s.id) p))
  into result
  from public.sb_note_shares s join public.sb_classes c on c.id=s.class_id
  join auth.users u on u.id=s.owner_id where s.id=p_share;
  if result is null or jsonb_array_length(result->'pages')=0 then
    raise exception 'Share unavailable' using errcode='42501';
  end if;
  return result;
end $$;
commit;
