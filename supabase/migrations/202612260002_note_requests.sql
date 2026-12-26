-- 0.9.1+58: requests for missing classroom notes.
-- A request is only a date/subject/class reference, never a grant to private data.
begin;
create table public.sb_note_requests (
  id uuid primary key default gen_random_uuid(),
  requester_id uuid not null references auth.users(id) on delete cascade,
  class_id uuid not null references public.sb_classes(id) on delete cascade,
  year_id uuid not null references public.sb_years(id) on delete cascade,
  subject_id uuid not null references public.sb_subjects(id) on delete cascade,
  note_date date not null,
  requested_at timestamptz not null default clock_timestamp(),
  unique(requester_id,class_id,year_id,subject_id,note_date)
);
create index sb_note_requests_class_idx on public.sb_note_requests(class_id,year_id,requested_at desc,id);
alter table public.sb_note_requests enable row level security;
revoke all on public.sb_note_requests from public,anon,authenticated;

-- Only an expected lesson in the requester's own class, on a teaching day,
-- on/after joining, and within the same history window as missing notes.
create function public.sb_note_request_context(p_user uuid,p_class uuid,p_year uuid,p_subject uuid,p_date date)
returns boolean language sql stable security definer set search_path='' as $$
  select public.sb_share_member(p_user,p_class,p_year)
    and p_date between (now() at time zone 'Europe/Vienna')::date-366
      and (now() at time zone 'Europe/Vienna')::date
    and extract(isodow from p_date) between 1 and 5
    and exists (
      select 1 from public.sb_memberships m
      join public.sb_classes c on c.id=m.class_id and c.year_id=p_year
      join public.sb_subjects s on s.id=p_subject and s.school_id=c.school_id
      join lateral (
        select w.subjects,w.days from public.sb_week_plans w
        where w.class_id=c.id and w.year_id=p_year and w.valid_from<=p_date
        order by w.valid_from desc limit 1
      ) w on true
      where m.user_id=p_user and c.id=p_class
        and (m.joined_at at time zone 'Europe/Vienna')::date<=p_date
        and not exists(select 1 from public.sb_free_days f where f.school_id=c.school_id and f.day=p_date)
        and w.subjects @> jsonb_build_array(jsonb_build_object('id',p_subject::text,'notes',true))
        and (w.days->(extract(isodow from p_date)::integer-1)) ? p_subject::text
    );
$$;

create function public.sb_note_request_targets(p_subject uuid,p_year uuid,p_date date)
returns jsonb language plpgsql stable security definer set search_path='' as $$
begin
  if not public.sb_can_use_notebooks() then raise exception 'Access denied' using errcode='42501'; end if;
  return coalesce((select jsonb_agg(to_jsonb(q) order by q.school_name,q.class_name,q.class_id) from (
    select c.id as class_id,c.name as class_name,y.name as year_name,sc.name as school_name,
      r.id as request_id
    from public.sb_memberships m
    join public.sb_classes c on c.id=m.class_id and c.year_id=p_year
    join public.sb_years y on y.id=c.year_id
    join public.sb_schools sc on sc.id=c.school_id
    left join public.sb_note_requests r on r.requester_id=auth.uid()
      and r.class_id=c.id and r.year_id=p_year and r.subject_id=p_subject and r.note_date=p_date
    where m.user_id=auth.uid() and public.sb_note_request_context(auth.uid(),c.id,p_year,p_subject,p_date)
  ) q),'[]'::jsonb);
end $$;

create function public.sb_open_note_request(p_class uuid,p_year uuid,p_subject uuid,p_date date)
returns uuid language plpgsql security definer set search_path='' as $$
declare uid uuid:=auth.uid(); rid uuid;
begin
  if uid is null or not public.sb_can_use_notebooks() then raise exception 'Access denied' using errcode='42501'; end if;
  -- Serialize one requester's quota and retries. Lock the membership and
  -- class/year against concurrent removal/archiving, like note publication.
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('school-buddy/request/'||uid::text,0));
  perform 1 from public.sb_memberships m join public.sb_classes c on c.id=m.class_id
    join public.sb_years y on y.id=c.year_id
    where m.user_id=uid and c.id=p_class and c.year_id=p_year
    and not c.archived and not y.archived for share of m,c,y;
  if not found or public.sb_note_request_context(uid,p_class,p_year,p_subject,p_date) is not true then
    raise exception 'Request context not available' using errcode='42501';
  end if;
  select r.id into rid from public.sb_note_requests r where r.requester_id=uid
    and r.class_id=p_class and r.year_id=p_year and r.subject_id=p_subject and r.note_date=p_date;
  if rid is not null then return rid; end if;
  delete from public.sb_note_requests r where r.requester_id=uid and
    r.note_date < (now() at time zone 'Europe/Vienna')::date-366;
  if (select count(*) from public.sb_note_requests r where r.requester_id=uid)>=100 then
    raise exception 'Too many open requests' using errcode='22023';
  end if;
  insert into public.sb_note_requests(requester_id,class_id,year_id,subject_id,note_date)
    values(uid,p_class,p_year,p_subject,p_date) returning id into rid;
  return rid;
end $$;

-- Internal view function: only active classmates see a request, even if they
-- know its ID. No emails, notebook identifiers, pages or storage paths.
create function public.sb_visible_note_requests(p_viewer uuid)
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
    and public.sb_share_member(r.requester_id,c.id,y.id);
$$;

create function public.sb_list_note_requests(p_mine boolean,p_offset integer,p_limit integer)
returns jsonb language plpgsql stable security definer set search_path='' as $$
begin
  if not public.sb_can_use_notebooks() then raise exception 'Access denied' using errcode='42501'; end if;
  if p_mine is null or p_offset is null or p_limit is null or p_offset<0 or p_limit not between 1 and 100 then
    raise exception 'Invalid pagination' using errcode='22023';
  end if;
  return coalesce((select jsonb_agg(to_jsonb(q) order by q.requested_at desc,q.id) from (
    select * from public.sb_visible_note_requests(auth.uid()) r where r.is_mine=p_mine
    order by r.requested_at desc,r.id limit p_limit offset p_offset
  ) q),'[]'::jsonb);
end $$;

create function public.sb_note_request_count()
returns integer language plpgsql stable security definer set search_path='' as $$
begin
  if not public.sb_can_use_notebooks() then raise exception 'Access denied' using errcode='42501'; end if;
  return (select count(*)::integer from public.sb_visible_note_requests(auth.uid()) r where not r.is_mine);
end $$;

create function public.sb_read_note_request(p_request uuid)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare result jsonb;
begin
  if not public.sb_can_use_notebooks() then raise exception 'Access denied' using errcode='42501'; end if;
  select to_jsonb(r) into result from public.sb_visible_note_requests(auth.uid()) r where r.id=p_request;
  if result is null then raise exception 'Request unavailable' using errcode='42501'; end if;
  return result;
end $$;

-- Only the requester can withdraw/mark done. A publication is not proof
-- that the requester has received the required pages.
create function public.sb_close_note_request(p_request uuid)
returns boolean language plpgsql security definer set search_path='' as $$
begin
  if not public.sb_can_use_notebooks() then raise exception 'Access denied' using errcode='42501'; end if;
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('school-buddy/request/'||auth.uid()::text,0));
  delete from public.sb_note_requests r where r.id=p_request and r.requester_id=auth.uid();
  return found;
end $$;

revoke all on function public.sb_note_request_context(uuid,uuid,uuid,uuid,date),
  public.sb_visible_note_requests(uuid),public.sb_note_request_targets(uuid,uuid,date),
  public.sb_open_note_request(uuid,uuid,uuid,date),public.sb_list_note_requests(boolean,integer,integer),
  public.sb_note_request_count(),public.sb_read_note_request(uuid),public.sb_close_note_request(uuid)
  from public,anon,authenticated;
grant execute on function public.sb_note_request_targets(uuid,uuid,date),
  public.sb_open_note_request(uuid,uuid,uuid,date),public.sb_list_note_requests(boolean,integer,integer),
  public.sb_note_request_count(),public.sb_read_note_request(uuid),public.sb_close_note_request(uuid) to authenticated;

-- Requests must not revive after membership/class/year lifecycle changes.
create function public.sb_note_request_membership_removed() returns trigger
language plpgsql security definer set search_path='' as $$
begin
  delete from public.sb_note_requests where requester_id=old.user_id and class_id=old.class_id;
  return old;
end $$;
create function public.sb_note_request_class_changed() returns trigger
language plpgsql security definer set search_path='' as $$
begin
  if new.archived or new.year_id is distinct from old.year_id then
    delete from public.sb_note_requests where class_id=old.id;
  end if;
  return new;
end $$;
create function public.sb_note_request_year_archived() returns trigger
language plpgsql security definer set search_path='' as $$
begin
  if new.archived then delete from public.sb_note_requests where year_id=old.id; end if;
  return new;
end $$;
revoke all on function public.sb_note_request_membership_removed(),
  public.sb_note_request_class_changed(),public.sb_note_request_year_archived()
  from public,anon,authenticated;
create trigger sb_note_request_membership_removed after delete on public.sb_memberships
  for each row execute function public.sb_note_request_membership_removed();
create trigger sb_note_request_class_changed after update of archived,year_id on public.sb_classes
  for each row execute function public.sb_note_request_class_changed();
create trigger sb_note_request_year_archived after update of archived on public.sb_years
  for each row execute function public.sb_note_request_year_archived();
commit;
