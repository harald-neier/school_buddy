-- School Buddy 0.9.4+65. Additive community safety; private notebook RLS stays unchanged.
-- Requires migrations through 202612260005. Apply before deploying the client.
begin;

create table public.sb_community_acceptance (
  user_id uuid primary key references auth.users(id) on delete cascade,
  version integer not null check (version > 0),
  accepted_at timestamptz not null default clock_timestamp()
);
create table public.sb_member_blocks (
  blocker_id uuid not null references auth.users(id) on delete cascade,
  blocked_id uuid not null references auth.users(id) on delete cascade,
  created_at timestamptz not null default clock_timestamp(),
  primary key(blocker_id,blocked_id),
  check(blocker_id<>blocked_id)
);
create index sb_member_blocks_reverse on public.sb_member_blocks(blocked_id,blocker_id);

-- Keep a report even if the share/request is withdrawn. No private notebook
-- images are copied into this table. Reporter deletion anonymizes the report.
create table public.sb_community_reports (
  id uuid primary key default gen_random_uuid(),
  reporter_id uuid references auth.users(id) on delete set null,
  target_id uuid not null references auth.users(id) on delete cascade,
  target_name text not null,
  source_kind text not null check(source_kind in ('share','request')),
  subject_kind text not null check(subject_kind in ('content','user')),
  source_id uuid not null,
  resource_id uuid not null, -- note entry or requested subject
  class_id uuid not null,
  year_id uuid not null,
  note_date date not null,
  source_revision timestamptz not null,
  title text not null,
  context_label text not null,
  reason text not null check(reason in ('bullying','sexual','violence','privacy','spam','other')),
  detail text not null default '' check(char_length(detail)<=500),
  created_at timestamptz not null default clock_timestamp(),
  status text not null default 'open' check(status in ('open','dismissed','removed')),
  reviewed_at timestamptz,
  reviewed_by uuid references auth.users(id) on delete set null,
  check(reporter_id is distinct from target_id)
);
create unique index sb_report_open_once on public.sb_community_reports(reporter_id,source_kind,source_id,subject_kind,source_revision) where status='open';
create index sb_report_queue on public.sb_community_reports(status,created_at,id);
create index sb_report_preview on public.sb_community_reports(source_id,source_revision) where status='open' and source_kind='share';
create index sb_report_reporter on public.sb_community_reports(reporter_id,created_at);
create index sb_report_removed on public.sb_community_reports(target_id,source_kind,resource_id,class_id,year_id,note_date) where status='removed';

alter table public.sb_community_acceptance enable row level security;
alter table public.sb_member_blocks enable row level security;
alter table public.sb_community_reports enable row level security;
revoke all on public.sb_community_acceptance,public.sb_member_blocks,public.sb_community_reports from public,anon,authenticated;

create function public.sb_community_actor() returns boolean
language sql stable security definer set search_path='' as $$
  select auth.uid() is not null and not exists(
    select 1 from public.sb_access where user_id=auth.uid() and blocked);
$$;
create function public.sb_community_terms_status() returns boolean
language sql stable security definer set search_path='' as $$
  select public.sb_community_actor() and exists(
    select 1 from public.sb_community_acceptance a where a.user_id=auth.uid() and a.version=1);
$$;
create function public.sb_accept_community_terms(p_version integer) returns void
language plpgsql security definer set search_path='' as $$
begin
  if not public.sb_community_actor() then raise exception 'Access denied' using errcode='42501'; end if;
  if p_version is distinct from 1 then raise exception 'Terms version unavailable' using errcode='22023'; end if;
  insert into public.sb_community_acceptance(user_id,version) values(auth.uid(),p_version)
    on conflict(user_id) do update set version=excluded.version,accepted_at=clock_timestamp()
      where public.sb_community_acceptance.version<>excluded.version;
end $$;

create function public.sb_members_blocked(p_a uuid,p_b uuid) returns boolean
language sql stable security definer set search_path='' as $$
  select exists(select 1 from public.sb_member_blocks b
    where (b.blocker_id=p_a and b.blocked_id=p_b) or (b.blocker_id=p_b and b.blocked_id=p_a));
$$;

-- All existing share catalog, daily status, manifest, copy and Storage checks
-- already delegate to this helper. Ownership and class/year isolation remain.
create or replace function public.sb_share_can_view(p_share uuid,p_viewer uuid)
returns boolean language sql stable security definer set search_path='' as $$
  select exists(
    select 1 from public.sb_note_shares s
    join public.entries e on e.id=s.entry_id and e.owner_id=s.owner_id
    join public.notebooks n on n.id=e.notebook_id and n.owner_id=e.owner_id
    where s.id=p_share and e.deleted_at is null and n.deleted_at is null
      and public.sb_share_member(s.owner_id,s.class_id,s.year_id)
      and public.sb_share_member(p_viewer,s.class_id,s.year_id)
      and not public.sb_members_blocked(s.owner_id,p_viewer)
      and not exists(select 1 from public.sb_community_reports r
        where r.status='removed' and r.source_kind='share' and r.target_id=s.owner_id
          and r.resource_id=s.entry_id and r.class_id=s.class_id and r.year_id=s.year_id)
  );
$$;

create or replace function public.sb_read_shared_note(p_share uuid) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare result jsonb;
begin
  if not public.sb_share_can_view(p_share,auth.uid()) then
    raise exception 'Share unavailable' using errcode='42501';
  end if;
  select jsonb_build_object('id',s.id,'notebook_name',s.notebook_name,
    'note_title',s.note_title,'note_date',s.note_date,'class_name',c.name,
    'shared_at',s.shared_at,'allow_copy',s.allow_copy,'is_mine',s.owner_id=auth.uid(),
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

-- Filter classroom requests in exactly the same way, including badge counts.
create or replace function public.sb_visible_note_requests(p_viewer uuid)
returns table(id uuid,class_id uuid,year_id uuid,subject_id uuid,note_date date,
  requested_at timestamptz,requester_name text,class_name text,year_name text,
  school_name text,subject_name text,color text,symbol text,is_mine boolean)
language sql stable security definer set search_path='' as $$
  select r.id,r.class_id,r.year_id,r.subject_id,r.note_date,r.requested_at,
    coalesce(nullif(left(btrim(u.raw_user_meta_data->>'display_name'),80),''),'Klassenmitglied'),
    c.name,y.name,sc.name,s.name,s.color::text,s.symbol::text,r.requester_id=p_viewer
  from public.sb_memberships m
  join public.sb_note_requests r on r.class_id=m.class_id
  join public.sb_classes c on c.id=r.class_id and c.year_id=r.year_id
  join public.sb_years y on y.id=c.year_id
  join public.sb_schools sc on sc.id=c.school_id
  join public.sb_subjects s on s.id=r.subject_id and s.school_id=c.school_id
  join auth.users u on u.id=r.requester_id
  where m.user_id=p_viewer
    and r.note_date >= (now() at time zone 'Europe/Vienna')::date-366
    and public.sb_share_member(p_viewer,c.id,y.id)
    and public.sb_share_member(r.requester_id,c.id,y.id)
    and not public.sb_members_blocked(r.requester_id,p_viewer)
    and not exists(select 1 from public.sb_community_reports cr
      where cr.status='removed' and cr.source_kind='request' and cr.target_id=r.requester_id
        and cr.resource_id=r.subject_id and cr.class_id=r.class_id and cr.year_id=r.year_id and cr.note_date=r.note_date);
$$;

-- Guard even old RPCs. Existing publications stay readable until withdrawn
-- or moderated, but creating/updating any publication requires acceptance.
create function public.sb_guard_community_share() returns trigger
language plpgsql security definer set search_path='' as $$
begin
  if not exists(select 1 from public.sb_community_acceptance
      where user_id=new.owner_id and version=1) then
    raise exception 'Community terms required' using errcode='P0001',detail='SB_TERMS_REQUIRED';
  end if;
  if exists(select 1 from public.sb_community_reports r where r.status='removed'
      and r.source_kind='share' and r.target_id=new.owner_id and r.resource_id=new.entry_id
      and r.class_id=new.class_id and r.year_id=new.year_id) then
    raise exception 'Publication removed by moderation' using errcode='P0001',detail='SB_MODERATED';
  end if;
  return new;
end $$;
create trigger sb_community_share_guard before insert or update on public.sb_note_shares
for each row execute function public.sb_guard_community_share();

create function public.sb_guard_community_request() returns trigger
language plpgsql security definer set search_path='' as $$
begin
  if not exists(select 1 from public.sb_community_acceptance
      where user_id=new.requester_id and version=1) then
    raise exception 'Community terms required' using errcode='P0001',detail='SB_TERMS_REQUIRED';
  end if;
  if exists(select 1 from public.sb_community_reports r where r.status='removed'
      and r.source_kind='request' and r.target_id=new.requester_id and r.resource_id=new.subject_id
      and r.class_id=new.class_id and r.year_id=new.year_id and r.note_date=new.note_date) then
    raise exception 'Request removed by moderation' using errcode='P0001',detail='SB_MODERATED';
  end if;
  return new;
end $$;
create trigger sb_community_request_guard before insert or update on public.sb_note_requests
for each row execute function public.sb_guard_community_request();

-- Resolve a target ONLY from currently visible shared material. No arbitrary
-- member IDs or client-supplied authors are accepted for reporting/blocking.
create function public.sb_community_context(p_kind text,p_source uuid) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare v jsonb;
begin
  if not public.sb_community_actor() then raise exception 'Access denied' using errcode='42501'; end if;
  if p_kind='share' then
    select jsonb_build_object('target_id',s.owner_id,'target_name',coalesce(nullif(left(btrim(u.raw_user_meta_data->>'display_name'),80),''),'Klassenmitglied'),
      'resource_id',s.entry_id,'class_id',s.class_id,'year_id',s.year_id,'note_date',s.note_date,
      'source_revision',s.shared_at,'title',left(s.notebook_name||' · '||s.note_title,300),
      'context_label',left(sc.name||' · '||c.name||' · '||y.name,300))
    into v from public.sb_note_shares s
    join auth.users u on u.id=s.owner_id
    join public.sb_classes c on c.id=s.class_id
    join public.sb_years y on y.id=s.year_id
    join public.sb_schools sc on sc.id=c.school_id
    where s.id=p_source and s.owner_id<>auth.uid()
      and public.sb_share_can_view(s.id,auth.uid())
      and exists(select 1 from public.sb_share_live_pages(s.id));
  elsif p_kind='request' then
    select jsonb_build_object('target_id',r.requester_id,'target_name',vnr.requester_name,
      'resource_id',r.subject_id,'class_id',r.class_id,'year_id',r.year_id,'note_date',r.note_date,
      'source_revision',r.requested_at,'title',left(vnr.subject_name,300),
      'context_label',left(vnr.school_name||' · '||vnr.class_name||' · '||vnr.year_name,300))
    into v from public.sb_visible_note_requests(auth.uid()) vnr
    join public.sb_note_requests r on r.id=vnr.id
    where r.id=p_source and not vnr.is_mine;
  end if;
  if v is null then raise exception 'Content unavailable' using errcode='42501'; end if;
  return v;
end $$;

create function public.sb_block_community_member(p_kind text,p_source uuid) returns void
language plpgsql security definer set search_path='' as $$
declare v jsonb;
begin
  v:=public.sb_community_context(p_kind,p_source);
  insert into public.sb_member_blocks(blocker_id,blocked_id) values(auth.uid(),(v->>'target_id')::uuid)
    on conflict do nothing;
end $$;
create function public.sb_list_blocked_members() returns jsonb
language plpgsql stable security definer set search_path='' as $$
begin
  if not public.sb_community_actor() then raise exception 'Access denied' using errcode='42501'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('id',b.blocked_id,
    'name',coalesce(nullif(left(btrim(u.raw_user_meta_data->>'display_name'),80),''),'Klassenmitglied'))
    order by b.created_at desc) from public.sb_member_blocks b join auth.users u on u.id=b.blocked_id
    where b.blocker_id=auth.uid()),'[]'::jsonb);
end $$;
create function public.sb_unblock_community_member(p_member uuid) returns void
language plpgsql security definer set search_path='' as $$
begin
  if not public.sb_community_actor() then raise exception 'Access denied' using errcode='42501'; end if;
  delete from public.sb_member_blocks where blocker_id=auth.uid() and blocked_id=p_member;
end $$;

create function public.sb_report_community_content(p_kind text,p_source uuid,p_subject text,p_reason text,p_detail text,
  p_revision timestamptz default null) returns uuid
language plpgsql security definer set search_path='' as $$
declare v jsonb; rid uuid;
begin
  if not public.sb_community_actor() then raise exception 'Access denied' using errcode='42501'; end if;
  if p_subject is null or p_subject not in ('content','user')
    or p_reason is null or p_reason not in ('bullying','sexual','violence','privacy','spam','other')
    or char_length(coalesce(p_detail,''))>500 then
    raise exception 'Invalid report' using errcode='22023';
  end if;
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('school-buddy/report/'||auth.uid()::text,0));
  v:=public.sb_community_context(p_kind,p_source);
  if p_revision is not null and (v->>'source_revision')::timestamptz<>p_revision then
    raise exception 'Content changed' using errcode='42501';
  end if;
  -- A retry for this exact revision is idempotent, but a newly published
  -- revision may be reported independently.
  select id into rid from public.sb_community_reports where reporter_id=auth.uid() and source_kind=p_kind
    and source_id=p_source and subject_kind=p_subject and status='open'
    and source_revision=(v->>'source_revision')::timestamptz;
  if rid is not null then return rid; end if;
  if (select count(*) from public.sb_community_reports where reporter_id=auth.uid()
    and created_at>now()-interval '1 day')>=20 then
    raise exception 'Daily report limit' using errcode='22023';
  end if;
  insert into public.sb_community_reports(reporter_id,target_id,target_name,source_kind,subject_kind,
    source_id,resource_id,class_id,year_id,note_date,source_revision,title,context_label,reason,detail)
  values(auth.uid(),(v->>'target_id')::uuid,v->>'target_name',p_kind,p_subject,p_source,(v->>'resource_id')::uuid,
    (v->>'class_id')::uuid,(v->>'year_id')::uuid,(v->>'note_date')::date,(v->>'source_revision')::timestamptz,
    v->>'title',v->>'context_label',p_reason,btrim(coalesce(p_detail,''))) returning id into rid;
  return rid;
end $$;

create function public.sb_my_community_reports() returns jsonb
language plpgsql stable security definer set search_path='' as $$
begin
  if not public.sb_community_actor() then raise exception 'Access denied' using errcode='42501'; end if;
  return coalesce((select jsonb_agg(to_jsonb(q) order by q.created_at desc) from (
    select id,title,target_name,source_kind,subject_kind,reason,created_at,status,reviewed_at
    from public.sb_community_reports where reporter_id=auth.uid()
    order by created_at desc limit 100) q),'[]'::jsonb);
end $$;

-- Admin-only queue. No reporter email or arbitrary notebook access.
create function public.sb_admin_community_reports(p_status text,p_offset integer,p_limit integer) returns jsonb
language plpgsql stable security definer set search_path='' as $$
begin
  if not public.sb_is_admin() then raise exception 'Access denied' using errcode='42501'; end if;
  if p_status is null or p_status not in ('open','closed') or p_offset is null or p_offset<0
    or p_limit is null or p_limit not between 1 and 100 then raise exception 'Invalid filter' using errcode='22023'; end if;
  return coalesce((select jsonb_agg(to_jsonb(q) order by q.created_at desc,q.id) from (
    select r.id,r.target_id,r.target_name,r.source_kind,r.subject_kind,r.title,r.context_label,r.note_date,
      r.reason,r.detail,r.created_at,r.status,r.reviewed_at,
      coalesce(nullif(left(btrim(u.raw_user_meta_data->>'display_name'),80),''),'Unbekannt') as reporter_name
    from public.sb_community_reports r left join auth.users u on u.id=r.reporter_id
    where (p_status='open' and r.status='open') or (p_status='closed' and r.status<>'open')
    order by r.created_at desc,r.id limit p_limit offset p_offset) q),'[]'::jsonb);
end $$;

-- Only the still-existing, unchanged version of a reported OPEN share may
-- be examined by operators. Never expose unshared or replaced pages.
create function public.sb_admin_report_live_pages(p_report uuid)
returns table(page_id uuid,storage_path text,"position" integer)
language sql stable security definer set search_path='' as $$
  select p.page_id,p.storage_path,p.position from public.sb_community_reports r
  join public.sb_note_shares s on s.id=r.source_id and s.owner_id=r.target_id and s.shared_at=r.source_revision
  join public.entries e on e.id=s.entry_id and e.owner_id=s.owner_id and e.deleted_at is null
  join public.notebooks n on n.id=e.notebook_id and n.owner_id=e.owner_id and n.deleted_at is null
  cross join lateral public.sb_share_live_pages(s.id) p
  where public.sb_is_admin() and r.id=p_report and r.status='open' and r.source_kind='share'
    and public.sb_share_member(s.owner_id,s.class_id,s.year_id);
$$;
create function public.sb_admin_read_report_pages(p_report uuid) returns jsonb
language plpgsql stable security definer set search_path='' as $$
begin
  if not public.sb_is_admin() then raise exception 'Access denied' using errcode='42501'; end if;
  return coalesce((select jsonb_agg(to_jsonb(p) order by p.position)
    from public.sb_admin_report_live_pages(p_report) p),'[]'::jsonb);
end $$;

-- Extend the previous operation-scoped GET helper only for a current report.
-- Existing Storage policy still limits operations to authenticated GET/info.
create or replace function public.sb_can_download_shared_page(p_path text) returns boolean
language sql stable security definer set search_path='' as $$
  select auth.uid() is not null and (
    exists(select 1 from public.sb_note_share_pages sp
      join public.sb_note_shares s on s.id=sp.share_id
      join public.pages p on p.id=sp.page_id and p.owner_id=s.owner_id
        and p.entry_id=s.entry_id and p.storage_path=sp.storage_path
      where sp.storage_path=p_path and p.deleted_at is null
        and public.sb_share_can_view(s.id,auth.uid()))
    or (public.sb_is_admin() and exists(
      select 1 from public.sb_community_reports r
      join public.sb_note_share_pages sp on sp.share_id=r.source_id and sp.storage_path=p_path
      cross join lateral public.sb_admin_report_live_pages(r.id) p
      where r.status='open' and r.source_kind='share' and p.storage_path=p_path))
  );
$$;

-- Removal is limited to this note/class/year or request context, and prevents
-- re-publishing the same context. It never deletes originals or saved copies.
create function public.sb_admin_review_community_report(p_report uuid,p_action text) returns void
language plpgsql security definer set search_path='' as $$
declare r public.sb_community_reports%rowtype;
begin
  if not public.sb_is_admin() then raise exception 'Access denied' using errcode='42501'; end if;
  if p_action is null or p_action not in ('dismissed','removed') then raise exception 'Invalid action' using errcode='22023'; end if;
  select * into r from public.sb_community_reports where id=p_report for update;
  if not found or r.status<>'open' then raise exception 'Report unavailable' using errcode='42501'; end if;
  if p_action='removed' then
    -- Same per-author locks as publish/request to prevent concurrent re-share.
    if r.source_kind='share' then
      perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(r.target_id::text,0));
      delete from public.sb_note_shares where owner_id=r.target_id and entry_id=r.resource_id
        and class_id=r.class_id and year_id=r.year_id;
    else
      perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('school-buddy/request/'||r.target_id::text,0));
      delete from public.sb_note_requests where requester_id=r.target_id and subject_id=r.resource_id
        and class_id=r.class_id and year_id=r.year_id and note_date=r.note_date;
    end if;
  end if;
  update public.sb_community_reports set status=p_action,reviewed_by=auth.uid(),reviewed_at=clock_timestamp()
    where id=p_report;
end $$;

revoke all on function public.sb_community_actor(),public.sb_members_blocked(uuid,uuid),
  public.sb_community_context(text,uuid),public.sb_guard_community_share(),public.sb_guard_community_request(),
  public.sb_admin_report_live_pages(uuid),public.sb_share_can_view(uuid,uuid),public.sb_visible_note_requests(uuid)
  from public,anon,authenticated;
revoke all on function public.sb_community_terms_status(),public.sb_accept_community_terms(integer),
  public.sb_block_community_member(text,uuid),public.sb_list_blocked_members(),public.sb_unblock_community_member(uuid),
  public.sb_report_community_content(text,uuid,text,text,text,timestamptz),public.sb_my_community_reports(),
  public.sb_admin_community_reports(text,integer,integer),public.sb_admin_read_report_pages(uuid),
  public.sb_admin_review_community_report(uuid,text) from public,anon,authenticated;
grant execute on function public.sb_community_terms_status(),public.sb_accept_community_terms(integer),
  public.sb_block_community_member(text,uuid),public.sb_list_blocked_members(),public.sb_unblock_community_member(uuid),
  public.sb_report_community_content(text,uuid,text,text,text,timestamptz),public.sb_my_community_reports(),
  public.sb_admin_community_reports(text,integer,integer),public.sb_admin_read_report_pages(uuid),
  public.sb_admin_review_community_report(uuid,text) to authenticated;
commit;
