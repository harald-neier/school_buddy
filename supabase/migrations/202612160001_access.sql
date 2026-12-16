begin;
create table public.sb_access (
 user_id uuid primary key references auth.users(id) on delete cascade,
 is_admin boolean not null default false,
 blocked boolean not null default false
);
alter table public.sb_access enable row level security;
revoke all on public.sb_access from public, anon, authenticated;
create function public.sb_is_admin() returns boolean language sql stable security definer set search_path = '' as $$
 select exists(select 1 from public.sb_access where user_id=auth.uid() and is_admin and not blocked);
$$;
create function public.sb_access_status() returns jsonb language sql stable security definer set search_path = '' as $$
 select jsonb_build_object('admin',public.sb_is_admin(),'blocked',coalesce((select blocked from public.sb_access where user_id=auth.uid()),false));
$$;
create function public.sb_admin_users() returns jsonb language plpgsql security definer set search_path = '' as $$
begin
 if not public.sb_is_admin() then raise exception 'Access denied' using errcode='42501'; end if;
 return (select coalesce(jsonb_agg(jsonb_build_object('id',u.id,'email',u.email,'created_at',u.created_at,'admin',coalesce(a.is_admin,false),'blocked',coalesce(a.blocked,false)) order by u.created_at),'[]'::jsonb) from auth.users u left join public.sb_access a on a.user_id=u.id);
end $$;
create function public.sb_admin_block(target uuid, value boolean) returns void language plpgsql security definer set search_path = '' as $$
begin
 if not public.sb_is_admin() then raise exception 'Access denied' using errcode='42501'; end if;
 if target=auth.uid() or exists(select 1 from public.sb_access where user_id=target and is_admin) then raise exception 'Cannot block administrator'; end if;
 insert into public.sb_access(user_id,blocked) values(target,value) on conflict(user_id) do update set blocked=excluded.blocked where not public.sb_access.is_admin;
end $$;
revoke all on function public.sb_is_admin(), public.sb_access_status(), public.sb_admin_users(), public.sb_admin_block(uuid,boolean) from public, anon;
grant execute on function public.sb_is_admin(), public.sb_access_status(), public.sb_admin_users(), public.sb_admin_block(uuid,boolean) to authenticated;
-- Restrictive policies combine with existing owner policies. No student access until class membership exists.
do $$ declare t text; begin
 foreach t in array array['notebooks','entries','pages'] loop
 execute format('create policy sb_access_gate on public.%I as restrictive for all to authenticated using ((select public.sb_is_admin())) with check ((select public.sb_is_admin()))',t);
 end loop;
end $$;
create policy sb_access_gate on storage.objects as restrictive for all to authenticated
 using (bucket_id <> 'notebook-pages' or (select public.sb_is_admin()))
 with check (bucket_id <> 'notebook-pages' or (select public.sb_is_admin()));
commit;
