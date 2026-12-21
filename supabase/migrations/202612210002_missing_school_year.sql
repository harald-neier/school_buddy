begin;
create or replace function public.sb_my_missing_candidates(end_day date) returns jsonb language plpgsql stable security definer set search_path='' as $$
begin
 if not public.sb_can_use_notebooks() then raise exception 'Access denied' using errcode='42501'; end if;
 if end_day > (now() at time zone 'Europe/Vienna')::date then raise exception 'Invalid date'; end if;
 return (select coalesce(jsonb_agg(q order by q.date desc,q.name), '[]'::jsonb) from (
 select d.day::date as date,s.id as subject_id,s.name,s.color,s.symbol,y.id as year_id,y.name as year_name,true as expected
 from public.sb_memberships m join public.sb_classes c on c.id=m.class_id join public.sb_years y on y.id=c.year_id
 cross join lateral generate_series(greatest((m.joined_at at time zone 'Europe/Vienna')::date,end_day-366)::timestamp,(end_day-1)::timestamp,interval '1 day') d(day)
 join lateral (select * from public.sb_week_plans w where w.class_id=c.id and w.year_id=c.year_id and w.valid_from<=d.day::date order by w.valid_from desc limit 1) p on true
 cross join lateral jsonb_array_elements(p.subjects) a
 join public.sb_subjects s on s.id::text=a->>'id' and s.school_id=c.school_id
 left join public.sb_free_days f on f.school_id=c.school_id and f.day=d.day::date
 where m.user_id=auth.uid() and not c.archived and extract(isodow from d.day)<=5 and f.day is null and a->>'notes'='true' and (p.days->(extract(isodow from d.day)::int-1)) ? s.id::text
 group by d.day,s.id,s.name,s.color,s.symbol,y.id,y.name) q);
end $$;
revoke all on function public.sb_my_missing_candidates(date) from public,anon;
grant execute on function public.sb_my_missing_candidates(date) to authenticated;
commit;
