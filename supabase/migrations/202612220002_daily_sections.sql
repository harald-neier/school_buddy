begin;
create or replace function public.sb_my_daily_notes(target_day date) returns jsonb language plpgsql stable security definer set search_path='' as $$
begin
 if not public.sb_can_use_notebooks() then raise exception 'Access denied' using errcode='42501'; end if;
 return coalesce((select jsonb_agg(q) from (
 select s.id as subject_id, s.name, s.color, s.symbol, y.id as year_id, y.name as year_name,
 bool_or(extract(isodow from target_day)<=5 and f.day is null and coalesce((p.days->(extract(isodow from target_day)::int-1)) ? s.id::text,false)) as scheduled,
 bool_or((extract(isodow from target_day)<=5 and f.day is null and coalesce((p.days->(extract(isodow from target_day)::int-1)) ? s.id::text,false)) and a->>'notes'='true') as expected
 from public.sb_memberships m join public.sb_classes c on c.id=m.class_id
 join public.sb_years y on y.id=c.year_id
 join lateral (select * from public.sb_week_plans w where w.class_id=c.id and w.year_id=c.year_id and w.valid_from<=target_day order by w.valid_from desc limit 1) p on true
 cross join lateral jsonb_array_elements(p.subjects) a
 join public.sb_subjects s on s.id::text=a->>'id' and s.school_id=c.school_id
 left join public.sb_free_days f on f.school_id=c.school_id and f.day=target_day
 where m.user_id=auth.uid() and not c.archived
 group by s.id,s.name,s.color,s.symbol,y.id,y.name
 order by s.name,y.name) q),'[]'::jsonb);
end $$;
revoke all on function public.sb_my_daily_notes(date) from public,anon;
grant execute on function public.sb_my_daily_notes(date) to authenticated;
commit;
