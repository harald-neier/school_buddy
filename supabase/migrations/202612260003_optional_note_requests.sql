-- 0.9.1+59: optional scheduled lessons can be requested too.
-- Apply after 202612260002_note_requests.sql. No table or storage changes.
begin;
create or replace function public.sb_note_request_context(p_user uuid,p_class uuid,p_year uuid,p_subject uuid,p_date date)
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
        and w.subjects @> jsonb_build_array(jsonb_build_object('id',p_subject::text))
        and (w.days->(extract(isodow from p_date)::integer-1)) ? p_subject::text
    );
$$;
-- Keep the internal helper private; existing authenticated RPCs call it.
revoke all on function public.sb_note_request_context(uuid,uuid,uuid,uuid,date)
  from public,anon,authenticated;
commit;
