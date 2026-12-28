-- 0.9.2+62: school-year notebook types and contextual share management.
-- The original managed notebook UUID remains unchanged. Additional books use
-- school-buddy/<year>/<subject>/<type UUID>. No personal data is migrated.
begin;

-- Keep the Dart and PostgreSQL managed-book identity algorithms in lockstep.
do $$ begin
  if extensions.uuid_generate_v5(
    '6ba7b811-9dad-11d1-80b4-00c04fd430c8'::uuid,
    'school-buddy/11111111-1111-4111-8111-111111111111/22222222-2222-4222-8222-222222222222/33333333-3333-4333-8333-333333333333'
  ) <> '4b4de560-85b9-5287-b963-12702ba96c3d'::uuid then
    raise exception 'Unexpected typed managed notebook UUID algorithm';
  end if;
end $$;

create table public.sb_notebook_types (
  id uuid primary key default gen_random_uuid(),
  year_id uuid not null references public.sb_years(id) on delete cascade,
  subject_id uuid not null references public.sb_subjects(id),
  name text not null check(length(btrim(name)) between 1 and 60),
  color text not null check(color ~ '^#[0-9A-Fa-f]{6}$'),
  symbol text not null check(length(symbol) between 1 and 30),
  archived boolean not null default false
);
create unique index sb_notebook_types_name_idx
  on public.sb_notebook_types(year_id,subject_id,lower(btrim(name)));
alter table public.sb_notebook_types enable row level security;
revoke all on public.sb_notebook_types from public,anon,authenticated;

create function public.sb_admin_notebook_types(p_class uuid,p_subject uuid)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare c public.sb_classes%rowtype;
begin
  if not public.sb_is_admin() then raise exception 'Access denied' using errcode='42501'; end if;
  select * into strict c from public.sb_classes where id=p_class;
  if not exists(select 1 from public.sb_subjects s where s.id=p_subject and s.school_id=c.school_id) then
    raise exception 'Invalid subject';
  end if;
  return coalesce((select jsonb_agg(to_jsonb(t) order by t.archived,t.name,t.id)
    from public.sb_notebook_types t where t.year_id=c.year_id and t.subject_id=p_subject),'[]'::jsonb);
end $$;

create function public.sb_admin_save_notebook_type(p_class uuid,p_subject uuid,p_type uuid,
  p_name text,p_color text,p_symbol text,p_archived boolean)
returns void language plpgsql security definer set search_path='' as $$
declare c public.sb_classes%rowtype; s public.sb_subjects%rowtype;
begin
  if not public.sb_is_admin() then raise exception 'Access denied' using errcode='42501'; end if;
  select * into strict c from public.sb_classes where id=p_class and not archived;
  -- Serialize writes per subject and retain its ID even if no plan uses it yet.
  select * into strict s from public.sb_subjects where id=p_subject and school_id=c.school_id for update;
  if s.archived or exists(select 1 from public.sb_years y where y.id=c.year_id and y.archived) then
    raise exception 'Archived context';
  end if;
  if p_name is null or lower(btrim(p_name))='allgemein' or p_archived is null then
    raise exception 'Invalid notebook type';
  end if;
  if p_type is null then
    if (select count(*) from public.sb_notebook_types t where t.year_id=c.year_id and t.subject_id=p_subject)>=20 then
      raise exception 'Maximum 20 additional notebook types per subject and school year';
    end if;
    insert into public.sb_notebook_types(year_id,subject_id,name,color,symbol,archived)
      values(c.year_id,p_subject,btrim(p_name),p_color,p_symbol,p_archived);
  else
    update public.sb_notebook_types t set name=btrim(p_name),color=p_color,symbol=p_symbol,archived=p_archived
      where t.id=p_type and t.year_id=c.year_id and t.subject_id=p_subject;
    if not found then raise exception 'Notebook type not found'; end if;
  end if;
  update public.sb_subjects set ever_used=true where id=p_subject;
end $$;

-- Catalog only, scoped to the viewer's active school-year memberships.
-- Archived types remain resolvable for historical pages and existing shares.
create function public.sb_my_notebook_types()
returns jsonb language plpgsql stable security definer set search_path='' as $$
begin
  if not public.sb_can_use_notebooks() then raise exception 'Access denied' using errcode='42501'; end if;
  return coalesce((select jsonb_agg(to_jsonb(t) order by t.archived,t.name,t.id)
    from public.sb_notebook_types t
    where exists(select 1 from public.sb_memberships m
      join public.sb_classes c on c.id=m.class_id
      join public.sb_years y on y.id=c.year_id
      join public.sb_subjects s on s.id=t.subject_id and s.school_id=c.school_id
      where m.user_id=auth.uid() and c.year_id=t.year_id and not c.archived)),'[]'::jsonb);
end $$;

revoke all on function public.sb_admin_notebook_types(uuid,uuid),
  public.sb_admin_save_notebook_type(uuid,uuid,uuid,text,text,text,boolean),
  public.sb_my_notebook_types() from public,anon,authenticated;
grant execute on function public.sb_admin_notebook_types(uuid,uuid),
  public.sb_admin_save_notebook_type(uuid,uuid,uuid,text,text,text,boolean),
  public.sb_my_notebook_types() to authenticated;

create or replace function public.sb_list_context_note_shares(p_from date, p_to date)
returns jsonb language plpgsql stable security definer set search_path='' as $$
begin
  if not public.sb_can_use_notebooks() then
    raise exception 'Access denied' using errcode='42501';
  end if;
  if p_from is null or p_to is null or p_to < p_from or p_to - p_from > 366 then
    raise exception 'Invalid date range' using errcode='22023';
  end if;

  return coalesce((
    with recursive visible as materialized (
      select s.id,s.year_id,c.school_id,s.note_date,n.client_id,
        c.name as class_name,
        coalesce(nullif(left(btrim(u.raw_user_meta_data->>'display_name'),80),''),'Klassenmitglied') as author_name
      from public.sb_memberships m
      join public.sb_note_shares s on s.class_id=m.class_id
      join public.sb_classes c on c.id=s.class_id and c.year_id=s.year_id
      join public.entries e on e.id=s.entry_id and e.owner_id=s.owner_id
      join public.notebooks n on n.id=e.notebook_id and n.owner_id=e.owner_id
      join auth.users u on u.id=s.owner_id
      where m.user_id=auth.uid() and s.owner_id<>auth.uid()
        and s.note_date between p_from and p_to
        and n.client_id is not null
        and public.sb_share_can_view(s.id,auth.uid())
    ), scopes as (
      select distinct school_id,year_id from visible
    ), book_keys(school_id,year_id,subject_id,type_id,type_name,client_id,generation) as (
      select sc.school_id,sc.year_id,sub.id,t.id,t.name,
        extensions.uuid_generate_v5('6ba7b811-9dad-11d1-80b4-00c04fd430c8'::uuid,
          'school-buddy/'||sc.year_id::text||'/'||sub.id::text||
            case when t.id is null then '' else '/'||t.id::text end),0
      from scopes sc join public.sb_subjects sub on sub.school_id=sc.school_id
      cross join lateral (
        select null::uuid as id, null::text as name
        union all
        select nt.id,nt.name from public.sb_notebook_types nt
        where nt.year_id=sc.year_id and nt.subject_id=sub.id
      ) t
      union all
      -- Match recreated managed notebooks too, including a replacement whose
      -- predecessor never reached the cloud. Bound repeated recreation work.
      select k.school_id,k.year_id,k.subject_id,k.type_id,k.type_name,
        extensions.uuid_generate_v5('6ba7b811-9dad-11d1-80b4-00c04fd430c8'::uuid,
          'school-buddy/replacement/'||k.client_id::text),k.generation+1
      from book_keys k where k.generation < 64
    ), matched as (
      select distinct v.id,k.subject_id,v.year_id,v.note_date,v.author_name,v.class_name,k.type_id,k.type_name,
        (select count(*) from public.sb_share_live_pages(v.id)) as page_count
      from visible v
      join book_keys k on k.school_id=v.school_id and k.year_id=v.year_id and k.client_id=v.client_id
    )
    select jsonb_agg(to_jsonb(q) order by q.note_date desc,q.author_name,q.class_name,q.id)
    from matched q where q.page_count>0
  ),'[]'::jsonb);
end $$;

-- Owner-only management lookup. A specific share can be revoked even if
-- membership or a page was removed. No foreign image paths are returned.
create function public.sb_own_note_shares(p_entry uuid default null,
  p_book uuid default null,p_date date default null)
returns jsonb language plpgsql stable security definer set search_path='' as $$
begin
  if auth.uid() is null or exists(select 1 from public.sb_access a where a.user_id=auth.uid() and a.blocked) then
    raise exception 'Access denied' using errcode='42501';
  end if;
  if (p_entry is null and (p_book is null or p_date is null))
    or (p_entry is not null and (p_book is not null or p_date is not null)) then
    raise exception 'Invalid context' using errcode='22023';
  end if;
  return coalesce((select jsonb_agg(to_jsonb(q) order by q.class_name,q.note_title,q.id) from (
    select s.id,s.class_id,c.name as class_name,sch.name as school_name,y.name as year_name,
      s.notebook_name,s.note_title,s.note_date,s.allow_copy,
      (select count(*) from public.sb_share_live_pages(s.id)) as page_count,
      public.sb_share_can_view(s.id,auth.uid()) and exists(select 1 from public.sb_share_live_pages(s.id)) as active
    from public.sb_note_shares s
    join public.entries e on e.id=s.entry_id and e.owner_id=s.owner_id
    join public.notebooks n on n.id=e.notebook_id and n.owner_id=e.owner_id
    join public.sb_classes c on c.id=s.class_id
    join public.sb_schools sch on sch.id=c.school_id
    join public.sb_years y on y.id=s.year_id
    where s.owner_id=auth.uid() and
      ((p_entry is not null and s.entry_id=p_entry) or
       (p_entry is null and n.client_id=p_book and e.date=p_date))
  ) q),'[]'::jsonb);
end $$;
revoke all on function public.sb_own_note_shares(uuid,uuid,date) from public,anon,authenticated;
grant execute on function public.sb_own_note_shares(uuid,uuid,date) to authenticated;

-- Existing sb_daily_share_status still calls the same context function.
-- Its own flags are per actual book ID, so no change is needed there.
commit;
