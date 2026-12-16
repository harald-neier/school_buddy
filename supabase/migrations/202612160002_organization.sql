begin;
create table public.sb_schools (id uuid primary key default gen_random_uuid(), name text not null check(length(btrim(name)) between 1 and 150));
create table public.sb_years (id uuid primary key default gen_random_uuid(), school_id uuid not null references public.sb_schools(id), name text not null check(length(btrim(name)) between 1 and 40), unique(school_id,name), unique(school_id,id));
create table public.sb_classes (id uuid primary key default gen_random_uuid(), school_id uuid not null, year_id uuid not null, name text not null check(length(btrim(name)) between 1 and 100), kind text not null check(kind in ('class','group')), archived boolean not null default false, foreign key(school_id,year_id) references public.sb_years(school_id,id));
create table public.sb_class_history (id bigint generated always as identity primary key, class_id uuid not null references public.sb_classes(id), year_id uuid not null references public.sb_years(id), name text not null, changed_at timestamptz not null default now());
create unique index sb_active_class_name on public.sb_classes(school_id,year_id,lower(name)) where not archived;
do $$ declare t text; begin foreach t in array array['sb_schools','sb_years','sb_classes','sb_class_history'] loop
 execute format('alter table public.%I enable row level security',t);
 execute format('revoke all on public.%I from public, anon, authenticated',t);
end loop; end $$;
create function public.sb_admin_org() returns jsonb language plpgsql stable security definer set search_path='' as $$
begin
 if not public.sb_is_admin() then raise exception 'Access denied' using errcode='42501'; end if;
 return jsonb_build_object('schools',(select coalesce(jsonb_agg(s order by s.name),'[]'::jsonb) from public.sb_schools s),'years',(select coalesce(jsonb_agg(y order by y.name),'[]'::jsonb) from public.sb_years y),'classes',(select coalesce(jsonb_agg(c order by c.name),'[]'::jsonb) from public.sb_classes c));
end $$;
create function public.sb_admin_school(target uuid, label text) returns void language plpgsql security definer set search_path='' as $$
begin
 if not public.sb_is_admin() then raise exception 'Access denied' using errcode='42501'; end if;
 if target is null then insert into public.sb_schools(name) values(btrim(label)); else update public.sb_schools set name=btrim(label) where id=target; if not found then raise exception 'School not found'; end if; end if;
end $$;
create function public.sb_admin_year(target uuid, school uuid, label text) returns void language plpgsql security definer set search_path='' as $$
begin
 if not public.sb_is_admin() then raise exception 'Access denied' using errcode='42501'; end if;
 if target is null then insert into public.sb_years(school_id,name) values(school,btrim(label)); else update public.sb_years set name=btrim(label) where id=target and school_id=school; if not found then raise exception 'Year not found'; end if; end if;
end $$;
create function public.sb_admin_class(target uuid, school uuid, school_year uuid, label text, category text, inactive boolean) returns void language plpgsql security definer set search_path='' as $$
declare previous public.sb_classes%rowtype;
begin
 if not public.sb_is_admin() then raise exception 'Access denied' using errcode='42501'; end if;
 if target is null then insert into public.sb_classes(school_id,year_id,name,kind,archived) values(school,school_year,btrim(label),category,inactive);
 else
 select * into previous from public.sb_classes where id=target and school_id=school for update;
 if not found then raise exception 'Class not found'; end if;
 if previous.name is distinct from btrim(label) or previous.year_id is distinct from school_year then insert into public.sb_class_history(class_id,year_id,name) values(previous.id,previous.year_id,previous.name); end if;
 update public.sb_classes set year_id=school_year,name=btrim(label),kind=category,archived=inactive where id=target;
 end if;
end $$;
revoke all on function public.sb_admin_org(), public.sb_admin_school(uuid,text), public.sb_admin_year(uuid,uuid,text), public.sb_admin_class(uuid,uuid,uuid,text,text,boolean) from public, anon;
grant execute on function public.sb_admin_org(), public.sb_admin_school(uuid,text), public.sb_admin_year(uuid,uuid,text), public.sb_admin_class(uuid,uuid,uuid,text,text,boolean) to authenticated;
commit;
