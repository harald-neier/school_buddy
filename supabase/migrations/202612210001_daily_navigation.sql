begin;
create function public.sb_my_day_off(target_day date) returns text language plpgsql stable security definer set search_path='' as $$
begin
 if not public.sb_can_use_notebooks() then raise exception 'Access denied' using errcode='42501'; end if;
 return (select string_agg(distinct f.label, ' · ' order by f.label) from public.sb_memberships m join public.sb_classes c on c.id=m.class_id left join public.sb_free_days f on f.school_id=c.school_id and f.day=target_day where m.user_id=auth.uid() and not c.archived having count(*)=count(f.day));
end $$;
create function public.sb_my_missing_candidates(end_day date) returns jsonb language plpgsql stable security definer set search_path='' as $$
begin
 if not public.sb_can_use_notebooks() then raise exception 'Access denied' using errcode='42501'; end if;
 if end_day > (now() at time zone 'Europe/Vienna')::date then raise exception 'Invalid date'; end if;
 return (select coalesce(jsonb_agg(r.value || jsonb_build_object('date',end_day-i)), '[]'::jsonb) from generate_series(1,14) i cross join lateral jsonb_array_elements(public.sb_my_daily_notes(end_day-i)) r where extract(isodow from end_day-i)<=5 and r.value->>'expected'='true');
end $$;
revoke all on function public.sb_my_day_off(date),public.sb_my_missing_candidates(date) from public,anon;
grant execute on function public.sb_my_day_off(date),public.sb_my_missing_candidates(date) to authenticated;
commit;
