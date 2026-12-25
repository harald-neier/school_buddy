-- 0.9.0: explicit classroom shares. Owner RLS and private sync remain unchanged.
-- Requires migrations up to 202612220002 and the operation-aware Storage helper.
begin;

-- Refuse to install an insecure fallback on an older Storage service.
do $$ begin
  if pg_catalog.to_regprocedure('storage.allow_only_operation(text)') is null then
    raise exception 'Storage operation-aware permissions are required for School Buddy sharing';
  end if;
  if not exists(select 1 from storage.buckets where id='notebook-pages' and not public) then
    raise exception 'The notebook-pages bucket must be private';
  end if;
end $$;

create table public.sb_note_shares (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references auth.users(id) on delete cascade,
  entry_id uuid not null,
  class_id uuid not null references public.sb_classes(id) on delete cascade,
  year_id uuid not null references public.sb_years(id) on delete cascade,
  notebook_name text not null,
  note_title text not null,
  note_date date not null,
  shared_at timestamptz not null default clock_timestamp(),
  unique(owner_id,entry_id,class_id,year_id),
  foreign key(entry_id,owner_id) references public.entries(id,owner_id) on delete cascade
);
create index sb_note_shares_class_idx on public.sb_note_shares(class_id,year_id,shared_at desc,id);
create table public.sb_note_share_pages (
  share_id uuid not null references public.sb_note_shares(id) on delete cascade,
  page_id uuid not null references public.pages(id) on delete cascade,
  storage_path text not null,
  position integer not null check(position>=0),
  primary key(share_id,page_id),
  unique(share_id,position)
);
create index sb_note_share_path_idx on public.sb_note_share_pages(storage_path,share_id);
alter table public.sb_note_shares enable row level security;
alter table public.sb_note_share_pages enable row level security;
revoke all on public.sb_note_shares,public.sb_note_share_pages from public,anon,authenticated;

-- Internal helpers: only called from the narrow SECURITY DEFINER RPCs below.
-- Both the viewer and the author must still belong to the same active class
-- and its exact school year; the administrator role confers no exception.
create function public.sb_share_member(p_user uuid,p_class uuid,p_year uuid)
returns boolean language sql stable security definer set search_path='' as $$
  select p_user is not null
    and not exists(select 1 from public.sb_access a where a.user_id=p_user and a.blocked)
    and exists(
      select 1 from public.sb_memberships m
      join public.sb_classes c on c.id=m.class_id
      join public.sb_years y on y.id=c.year_id
      where m.user_id=p_user and c.id=p_class and c.year_id=p_year
        and not c.archived and not y.archived
    );
$$;

create function public.sb_share_can_view(p_share uuid,p_viewer uuid)
returns boolean language sql stable security definer set search_path='' as $$
  select exists(
    select 1 from public.sb_note_shares s
    join public.entries e on e.id=s.entry_id and e.owner_id=s.owner_id
    join public.notebooks n on n.id=e.notebook_id and n.owner_id=e.owner_id
    where s.id=p_share and e.deleted_at is null and n.deleted_at is null
      and public.sb_share_member(s.owner_id,s.class_id,s.year_id)
      and public.sb_share_member(p_viewer,s.class_id,s.year_id)
  );
$$;

-- References are a snapshot of the explicitly selected IDs/paths/order.
-- New or replacement page IDs are never implicitly exposed.
create function public.sb_share_live_pages(p_share uuid)
returns table(page_id uuid,storage_path text,"position" integer)
language sql stable security definer set search_path='' as $$
  select sp.page_id,sp.storage_path,sp.position
  from public.sb_note_share_pages sp
  join public.sb_note_shares s on s.id=sp.share_id
  join public.pages p on p.id=sp.page_id and p.owner_id=s.owner_id
    and p.entry_id=s.entry_id and p.storage_path=sp.storage_path
  join storage.objects o on o.bucket_id='notebook-pages' and o.name=sp.storage_path
  where sp.share_id=p_share and p.deleted_at is null
  order by sp.position;
$$;

revoke all on function public.sb_share_member(uuid,uuid,uuid),
  public.sb_share_can_view(uuid,uuid),public.sb_share_live_pages(uuid)
  from public,anon,authenticated;

create function public.sb_share_classes() returns jsonb
language sql stable security definer set search_path='' as $$
  select coalesce(jsonb_agg(jsonb_build_object('id',c.id,'year_id',y.id,
     'name',c.name,'school',s.name,'year',y.name) order by s.name,y.name,c.name),'[]'::jsonb)
  from public.sb_memberships m
  join public.sb_classes c on c.id=m.class_id
  join public.sb_schools s on s.id=c.school_id
  join public.sb_years y on y.id=c.year_id
  where m.user_id=auth.uid() and public.sb_share_member(auth.uid(),c.id,y.id);
$$;

create function public.sb_publish_note(p_entry uuid,p_class uuid,p_year uuid,p_pages uuid[])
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
        and p.deleted_at is null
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
    note_date=excluded.note_date,shared_at=clock_timestamp()
  returning id into v_share_id;
  delete from public.sb_note_share_pages sp where sp.share_id=v_share_id;
  insert into public.sb_note_share_pages(share_id,page_id,storage_path,position)
    select v_share_id,p.id,p.storage_path,(u.ord-1)::integer
    from unnest(p_pages) with ordinality as u(id,ord)
    join public.pages p on p.id=u.id and p.owner_id=uid and p.entry_id=p_entry;
  return v_share_id;
end $$;

-- Catalog only exposes explicitly shared metadata; no email address and
-- no other notebooks, private entry metadata, or unshared image references.
create function public.sb_list_note_shares(p_mine boolean,p_offset integer,p_limit integer)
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
    select s.id,s.notebook_name,s.note_title,s.note_date,s.shared_at,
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

create function public.sb_read_shared_note(p_share uuid) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare result jsonb;
begin
  if not public.sb_share_can_view(p_share,auth.uid()) then
    raise exception 'Share unavailable' using errcode='42501';
  end if;
  select jsonb_build_object('id',s.id,'notebook_name',s.notebook_name,
    'note_title',s.note_title,'note_date',s.note_date,'class_name',c.name,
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

create function public.sb_revoke_note_share(p_share uuid) returns void
language plpgsql security definer set search_path='' as $$
begin
  if auth.uid() is null then raise exception 'Access denied' using errcode='42501'; end if;
  delete from public.sb_note_shares s where s.id=p_share and s.owner_id=auth.uid();
  -- Idempotent for a removed share and deliberately no existence oracle.
end $$;

-- Storage read helper exposes only a Boolean for the authenticated viewer.
-- Recheck membership, parent lifecycle, and the precise shared page/path
-- on every authenticated file request.
create function public.sb_can_download_shared_page(p_path text) returns boolean
language sql stable security definer set search_path='' as $$
  select auth.uid() is not null and exists(
    select 1 from public.sb_note_share_pages sp
    join public.sb_note_shares s on s.id=sp.share_id
    join public.pages p on p.id=sp.page_id and p.owner_id=s.owner_id
      and p.entry_id=s.entry_id and p.storage_path=sp.storage_path
    where sp.storage_path=p_path and p.deleted_at is null
      and public.sb_share_can_view(s.id,auth.uid())
  );
$$;

revoke all on function public.sb_share_classes(),public.sb_publish_note(uuid,uuid,uuid,uuid[]),
  public.sb_list_note_shares(boolean,integer,integer),public.sb_read_shared_note(uuid),
  public.sb_revoke_note_share(uuid),public.sb_can_download_shared_page(text) from public,anon,authenticated;
grant execute on function public.sb_share_classes(),public.sb_publish_note(uuid,uuid,uuid,uuid[]),
  public.sb_list_note_shares(boolean,integer,integer),public.sb_read_shared_note(uuid),
  public.sb_revoke_note_share(uuid),public.sb_can_download_shared_page(text) to authenticated;

-- Do NOT widen the RLS policies of notebooks, entries or pages.
-- In Storage we grant only authenticated GET, not list/sign/copy/move/update.
create policy sb_shared_page_download on storage.objects for select to authenticated
using (bucket_id='notebook-pages'
  and storage.allow_only_operation('storage.object.get_authenticated')
  and public.sb_can_download_shared_page(name));

-- Permanently remove outgoing grants if the author leaves a class, the
-- class changes school year/archives, or the year is archived.
create function public.sb_share_membership_removed() returns trigger
language plpgsql security definer set search_path='' as $$
begin
  delete from public.sb_note_shares where class_id=old.class_id and owner_id=old.user_id;
  return old;
end $$;
create function public.sb_share_class_changed() returns trigger
language plpgsql security definer set search_path='' as $$
begin
  if new.archived or new.year_id is distinct from old.year_id then
    delete from public.sb_note_shares where class_id=old.id;
  end if;
  return new;
end $$;
create function public.sb_share_year_archived() returns trigger
language plpgsql security definer set search_path='' as $$
begin
  if new.archived then delete from public.sb_note_shares where year_id=old.id; end if;
  return new;
end $$;
revoke all on function public.sb_share_membership_removed(),public.sb_share_class_changed(),
  public.sb_share_year_archived() from public,anon,authenticated;
create trigger sb_share_membership_removed after delete on public.sb_memberships
  for each row execute function public.sb_share_membership_removed();
create trigger sb_share_class_changed after update of archived,year_id on public.sb_classes
  for each row execute function public.sb_share_class_changed();
create trigger sb_share_year_archived after update of archived on public.sb_years
  for each row execute function public.sb_share_year_archived();
commit;
