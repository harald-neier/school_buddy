begin;
create table public.sb_subjects(id uuid primary key default gen_random_uuid(), school_id uuid not null references public.sb_schools(id), name text not null check(length(btrim(name)) between 1 and 100), color text not null check(color ~ '^#[0-9A-Fa-f]{6}$'), symbol text not null check(length(symbol) between 1 and 30), unique(school_id,name));
create table public.sb_week_plans(class_id uuid not null references public.sb_classes(id), year_id uuid not null references public.sb_years(id), valid_from date not null, subjects jsonb not null, days jsonb not null, primary key(class_id,year_id,valid_from));
create table public.sb_free_days(school_id uuid not null references public.sb_schools(id), day date not null, label text not null check(length(btrim(label)) between 1 and 100), primary key(school_id,day));
alter table public.sb_subjects enable row level security;
alter table public.sb_week_plans enable row level security;
alter table public.sb_free_days enable row level security;
revoke all on public.sb_subjects,public.sb_week_plans,public.sb_free_days from public,anon,authenticated;
create function public.sb_admin_subject(school uuid,target uuid,label text,shade text,icon_name text) returns void language plpgsql security definer set search_path='' as $$ begin
 if not public.sb_is_admin() then raise exception 'Access denied' using errcode='42501'; end if;
 if target is null then insert into public.sb_subjects(school_id,name,color,symbol) values(school,btrim(label),shade,icon_name); else update public.sb_subjects set name=btrim(label),color=shade,symbol=icon_name where id=target and school_id=school; if not found then raise exception 'Subject not found'; end if; end if;
end $$;
create function public.sb_admin_curriculum(target uuid) returns jsonb language plpgsql stable security definer set search_path='' as $$ declare c public.sb_classes%rowtype; begin
 if not public.sb_is_admin() then raise exception 'Access denied' using errcode='42501'; end if;
 select * into strict c from public.sb_classes where id=target;
 return jsonb_build_object('subjects',(select coalesce(jsonb_agg(s order by s.name),'[]') from public.sb_subjects s where s.school_id=c.school_id),'plans',(select coalesce(jsonb_agg(p order by p.valid_from desc),'[]') from public.sb_week_plans p where p.class_id=c.id and p.year_id=c.year_id));
end $$;
create function public.sb_admin_week(target uuid,school_year uuid,start_day date,assignment jsonb,schedule jsonb) returns void language plpgsql security definer set search_path='' as $$ declare c public.sb_classes%rowtype; item jsonb; d jsonb; sid text; begin
 if not public.sb_is_admin() then raise exception 'Access denied' using errcode='42501'; end if;
 select * into strict c from public.sb_classes where id=target and year_id=school_year and not archived for update;
 if jsonb_typeof(assignment) is distinct from 'array' or jsonb_typeof(schedule) is distinct from 'array' or jsonb_array_length(schedule)<>5 then raise exception 'Invalid plan'; end if;
 for item in select value from jsonb_array_elements(assignment) loop
 if jsonb_typeof(item->'notes') is distinct from 'boolean' or not exists(select 1 from public.sb_subjects s where s.id::text=item->>'id' and s.school_id=c.school_id) then raise exception 'Invalid subject'; end if;
 end loop;
 if (select count(distinct value->>'id') from jsonb_array_elements(assignment))<>jsonb_array_length(assignment) then raise exception 'Duplicate subject'; end if;
 for d in select value from jsonb_array_elements(schedule) loop
 if jsonb_typeof(d) is distinct from 'array' then raise exception 'Invalid day'; end if;
 for sid in select value from jsonb_array_elements_text(d) loop
 if not exists(select 1 from jsonb_array_elements(assignment) a where a->>'id'=sid) then raise exception 'Subject not assigned'; end if;
 end loop; end loop;
 if exists(select 1 from public.sb_week_plans p where p.class_id=target and p.year_id=school_year and p.valid_from>=start_day) then raise exception 'Choose a date after the latest plan'; end if;
 if exists(select 1 from public.sb_week_plans p where p.class_id=target and p.year_id=school_year) and start_day <= (now() at time zone 'Europe/Vienna')::date then raise exception 'Changes must start in the future'; end if;
 insert into public.sb_week_plans values(target,school_year,start_day,assignment,schedule);
end $$;
create function public.sb_admin_holidays(school uuid) returns jsonb language plpgsql stable security definer set search_path='' as $$ begin
 if not public.sb_is_admin() then raise exception 'Access denied' using errcode='42501'; end if;
 return (select coalesce(jsonb_agg(f order by f.day),'[]') from public.sb_free_days f where f.school_id=school);
end $$;
create function public.sb_admin_holiday(school uuid,start_day date,end_day date,label text,remove_day boolean) returns void language plpgsql security definer set search_path='' as $$ begin
 if not public.sb_is_admin() then raise exception 'Access denied' using errcode='42501'; end if;
 if end_day<start_day or end_day-start_day>366 then raise exception 'Invalid date range'; end if;
 if remove_day then delete from public.sb_free_days where school_id=school and day between start_day and end_day; else insert into public.sb_free_days select school,d::date,btrim(label) from generate_series(start_day::timestamp,end_day::timestamp,interval '1 day') d on conflict(school_id,day) do update set label=excluded.label; end if;
end $$;
create function public.sb_my_week(start_day date) returns jsonb language plpgsql stable security definer set search_path='' as $$ begin
 if auth.uid() is null or exists(select 1 from public.sb_access where user_id=auth.uid() and blocked) then raise exception 'Access denied' using errcode='42501'; end if;
 return (select coalesce(jsonb_agg(jsonb_build_object('date',d.day,'class',c.name,'class_id',c.id,'holiday',f.label,'subjects',coalesce((select jsonb_agg(jsonb_build_object('id',s.id,'name',s.name,'color',s.color,'symbol',s.symbol,'notes',a->'notes') order by s.name) from public.sb_subjects s cross join jsonb_array_elements(p.subjects) a where s.id::text=a->>'id' and p.days->(extract(isodow from d.day)::int-1) ? s.id::text),'[]')) order by d.day,c.name),'[]') from public.sb_memberships m join public.sb_classes c on c.id=m.class_id cross join lateral (select start_day+i as day from generate_series(0,6) i where extract(isodow from start_day+i)<=5) d left join lateral (select * from public.sb_week_plans w where w.class_id=c.id and w.valid_from<=d.day order by w.valid_from desc limit 1) p on true left join public.sb_free_days f on f.school_id=c.school_id and f.day=d.day where m.user_id=auth.uid() and not c.archived);
end $$;
revoke all on function public.sb_admin_subject(uuid,uuid,text,text,text),public.sb_admin_curriculum(uuid),public.sb_admin_week(uuid,uuid,date,jsonb,jsonb),public.sb_admin_holidays(uuid),public.sb_admin_holiday(uuid,date,date,text,boolean),public.sb_my_week(date) from public,anon;
grant execute on function public.sb_admin_subject(uuid,uuid,text,text,text),public.sb_admin_curriculum(uuid),public.sb_admin_week(uuid,uuid,date,jsonb,jsonb),public.sb_admin_holidays(uuid),public.sb_admin_holiday(uuid,date,date,text,boolean),public.sb_my_week(date) to authenticated;
commit;
