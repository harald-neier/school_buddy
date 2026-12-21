begin;
alter table public.sb_years add column archived boolean not null default false;
create function public.sb_admin_year_lifecycle(target uuid, operation text) returns void language plpgsql security definer set search_path='' as $$
declare y public.sb_years%rowtype;
begin
 if not public.sb_is_admin() then raise exception 'Access denied' using errcode='42501'; end if;
 select * into strict y from public.sb_years where id=target for update;
 if operation='restore' then update public.sb_years set archived=false where id=target;
 elsif operation='remove' then
  if exists(select 1 from public.sb_classes where year_id=target) or exists(select 1 from public.sb_class_history where year_id=target) or exists(select 1 from public.sb_week_plans where year_id=target) then
   update public.sb_years set archived=true where id=target;
  else delete from public.sb_years where id=target; end if;
 else raise exception 'Invalid operation'; end if;
end $$;
revoke all on function public.sb_admin_year_lifecycle(uuid,text) from public,anon;
grant execute on function public.sb_admin_year_lifecycle(uuid,text) to authenticated;
create function public.sb_guard_archived_year() returns trigger language plpgsql security definer set search_path='' as $$
declare inactive boolean;
begin
 if TG_OP='UPDATE' then if new.year_id=old.year_id then return new; end if; end if;
 select archived into strict inactive from public.sb_years where id=new.year_id for update;
 if inactive then raise exception 'Archived school year'; end if;
 return new;
end $$;
revoke all on function public.sb_guard_archived_year() from public,anon,authenticated;
create trigger sb_guard_archived_year before insert or update of year_id on public.sb_classes for each row execute function public.sb_guard_archived_year();
commit;
