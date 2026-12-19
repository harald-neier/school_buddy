begin;
create function public.sb_admin_week_change(target uuid,school_year uuid,start_day date,assignment jsonb,schedule jsonb,operation text) returns void language plpgsql security definer set search_path='' as $$ declare c public.sb_classes%rowtype; item jsonb; d jsonb; sid text; begin
 if not public.sb_is_admin() then raise exception 'Access denied' using errcode='42501'; end if;
 select * into strict c from public.sb_classes where id=target and year_id=school_year and not archived for update;
 if start_day < (now() at time zone 'Europe/Vienna')::date then raise exception 'Past plans are immutable'; end if;
 if operation = 'delete' then delete from public.sb_week_plans where class_id=target and year_id=school_year and valid_from=start_day; if not found then raise exception 'Plan not found'; end if; return; end if;
 if operation not in ('create','edit') or operation is null then raise exception 'Invalid operation'; end if;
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
 if operation='edit' then update public.sb_week_plans set subjects=assignment,days=schedule where class_id=target and year_id=school_year and valid_from=start_day; if not found then raise exception 'Plan not found'; end if;
 else insert into public.sb_week_plans values(target,school_year,start_day,assignment,schedule); end if;
end $$;
create function public.sb_admin_school_subjects(target uuid) returns jsonb language plpgsql stable security definer set search_path='' as $$ begin
 if not public.sb_is_admin() then raise exception 'Access denied' using errcode='42501'; end if;
 return jsonb_build_object('subjects',(select coalesce(jsonb_agg(s order by s.name),'[]') from public.sb_subjects s where s.school_id=target),'plans','[]'::jsonb);
end $$;
create function public.sb_admin_holiday_edit(school uuid,old_start date,old_end date,old_label text,start_day date,end_day date,label text) returns void language plpgsql security definer set search_path='' as $$ begin
 if not public.sb_is_admin() then raise exception 'Access denied' using errcode='42501'; end if;
 if old_end<old_start or end_day<start_day or end_day-start_day>366 then raise exception 'Invalid date range'; end if;
 perform 1 from public.sb_schools where id=school for update;
 delete from public.sb_free_days f where f.school_id=school and f.day between old_start and old_end and f.label=old_label;
 if not found then raise exception 'Range not found'; end if;
 perform public.sb_admin_holiday(school,start_day,end_day,label,false);
end $$;
revoke all on function public.sb_admin_week_change(uuid,uuid,date,jsonb,jsonb,text),public.sb_admin_school_subjects(uuid),public.sb_admin_holiday_edit(uuid,date,date,text,date,date,text) from public,anon;
grant execute on function public.sb_admin_week_change(uuid,uuid,date,jsonb,jsonb,text),public.sb_admin_school_subjects(uuid),public.sb_admin_holiday_edit(uuid,date,date,text,date,date,text) to authenticated;
commit;
