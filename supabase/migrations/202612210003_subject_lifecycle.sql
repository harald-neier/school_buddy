begin;
alter table public.sb_subjects add column archived boolean not null default false;
alter table public.sb_subjects add column ever_used boolean not null default false;
update public.sb_subjects set ever_used=true; -- Existing subjects may have historical offline notebooks.
-- Retain subject identity even after a plan is removed.
create function public.sb_track_plan_subjects() returns trigger language plpgsql security definer set search_path='' as $$
declare item jsonb; subject_row public.sb_subjects%rowtype;
begin
 for item in select value from jsonb_array_elements(new.subjects) order by value->>'id' loop
  select * into strict subject_row from public.sb_subjects where id=(item->>'id')::uuid for update;
  if subject_row.archived then
   if TG_OP='INSERT' then raise exception 'Archived subject'; end if;
   if not (old.subjects @> jsonb_build_array(jsonb_build_object('id',subject_row.id::text))) then raise exception 'Archived subject'; end if;
  end if;
  update public.sb_subjects set ever_used=true where id=subject_row.id and not ever_used;
 end loop;
 return new;
end $$;
revoke all on function public.sb_track_plan_subjects() from public,anon,authenticated;
create trigger sb_track_plan_subjects before insert or update on public.sb_week_plans for each row execute function public.sb_track_plan_subjects();
create function public.sb_admin_subject_lifecycle(target uuid,operation text) returns void language plpgsql security definer set search_path='' as $$
declare s public.sb_subjects%rowtype;
begin
 if not public.sb_is_admin() then raise exception 'Access denied' using errcode='42501'; end if;
 select * into strict s from public.sb_subjects where id=target for update;
 if operation='restore' then update public.sb_subjects set archived=false where id=target;
 elsif operation='remove' then
  if s.ever_used or exists(select 1 from public.sb_week_plans p where p.subjects @> jsonb_build_array(jsonb_build_object('id',target::text))) then update public.sb_subjects set archived=true,ever_used=true where id=target;
  else delete from public.sb_subjects where id=target; end if;
 else raise exception 'Invalid operation'; end if;
end $$;
revoke all on function public.sb_admin_subject_lifecycle(uuid,text) from public,anon;
grant execute on function public.sb_admin_subject_lifecycle(uuid,text) to authenticated;
commit;
