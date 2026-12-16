begin;
create table public.sb_invites (class_id uuid primary key references public.sb_classes(id), code uuid not null unique default gen_random_uuid(), created_at timestamptz not null default now());
create table public.sb_memberships (class_id uuid not null references public.sb_classes(id), user_id uuid not null references auth.users(id) on delete cascade, joined_at timestamptz not null default now(), primary key(class_id,user_id));
alter table public.sb_invites enable row level security;
alter table public.sb_memberships enable row level security;
revoke all on public.sb_invites, public.sb_memberships from public, anon, authenticated;
create function public.sb_admin_members(target uuid) returns jsonb language plpgsql security definer set search_path='' as $$
begin
 if not public.sb_is_admin() then raise exception 'Access denied' using errcode='42501'; end if;
 return jsonb_build_object('code',(select code from public.sb_invites where class_id=target),'members',(select coalesce(jsonb_agg(jsonb_build_object('id',u.id,'email',u.email,'joined_at',m.joined_at) order by u.email),'[]'::jsonb) from public.sb_memberships m join auth.users u on u.id=m.user_id where m.class_id=target));
end $$;
create function public.sb_admin_invite(target uuid, enabled boolean) returns void language plpgsql security definer set search_path='' as $$
begin
 if not public.sb_is_admin() then raise exception 'Access denied' using errcode='42501'; end if;
 if enabled then
 perform 1 from public.sb_classes where id=target and not archived for update;
 if not found then raise exception 'Class unavailable'; end if;
 insert into public.sb_invites(class_id) values(target) on conflict(class_id) do update set code=gen_random_uuid(),created_at=now();
 else delete from public.sb_invites where class_id=target; end if;
end $$;
create function public.sb_admin_remove_member(target uuid, member uuid) returns void language plpgsql security definer set search_path='' as $$
begin
 if not public.sb_is_admin() then raise exception 'Access denied' using errcode='42501'; end if;
 delete from public.sb_memberships where class_id=target and user_id=member;
end $$;
create function public.sb_my_classes() returns jsonb language sql stable security definer set search_path='' as $$
 select coalesce(jsonb_agg(jsonb_build_object('id',c.id,'name',c.name,'school',s.name,'year',y.name) order by c.name),'[]'::jsonb) from public.sb_memberships m join public.sb_classes c on c.id=m.class_id join public.sb_schools s on s.id=c.school_id join public.sb_years y on y.id=c.year_id where m.user_id=auth.uid() and not c.archived and not exists(select 1 from public.sb_access a where a.user_id=auth.uid() and a.blocked);
$$;
create function public.sb_join_class(invitation uuid) returns void language plpgsql security definer set search_path='' as $$
declare cid uuid;
begin
 if auth.uid() is null or exists(select 1 from public.sb_access where user_id=auth.uid() and blocked) then raise exception 'Access denied' using errcode='42501'; end if;
 select c.id into cid from public.sb_classes c join public.sb_invites i on i.class_id=c.id where i.code=invitation and not c.archived for update of c,i;
 if not found then raise exception 'Invalid invitation'; end if;
 insert into public.sb_memberships(class_id,user_id) values(cid,auth.uid()) on conflict do nothing;
end $$;
revoke all on function public.sb_admin_members(uuid), public.sb_admin_invite(uuid,boolean), public.sb_admin_remove_member(uuid,uuid), public.sb_my_classes(), public.sb_join_class(uuid) from public, anon;
grant execute on function public.sb_admin_members(uuid), public.sb_admin_invite(uuid,boolean), public.sb_admin_remove_member(uuid,uuid), public.sb_my_classes(), public.sb_join_class(uuid) to authenticated;
create or replace function public.sb_admin_users() returns jsonb language plpgsql security definer set search_path='' as $$
begin
 if not public.sb_is_admin() then raise exception 'Access denied' using errcode='42501'; end if;
 return (select coalesce(jsonb_agg(jsonb_build_object('id',u.id,'email',u.email,'created_at',u.created_at,'admin',coalesce(a.is_admin,false),'blocked',coalesce(a.blocked,false),'class_count',(select count(*) from public.sb_memberships m join public.sb_classes c on c.id=m.class_id where m.user_id=u.id and not c.archived)) order by u.created_at),'[]'::jsonb) from auth.users u left join public.sb_access a on a.user_id=u.id);
end $$;
commit;
