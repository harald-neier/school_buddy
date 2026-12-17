begin;
create or replace function public.sb_admin_members(target uuid) returns jsonb language plpgsql security definer set search_path='' as $$
begin
 if not public.sb_is_admin() then raise exception 'Access denied' using errcode='42501'; end if;
 return jsonb_build_object('code',(select code from public.sb_invites where class_id=target),'members',(select coalesce(jsonb_agg(jsonb_build_object('id',u.id,'email',u.email,'display_name',nullif(left(u.raw_user_meta_data->>'display_name',80),''),'joined_at',m.joined_at) order by u.email),'[]'::jsonb) from public.sb_memberships m join auth.users u on u.id=m.user_id where m.class_id=target));
end $$;
create or replace function public.sb_admin_users() returns jsonb language plpgsql security definer set search_path='' as $$
begin
 if not public.sb_is_admin() then raise exception 'Access denied' using errcode='42501'; end if;
 return (select coalesce(jsonb_agg(jsonb_build_object('id',u.id,'email',u.email,'display_name',nullif(left(u.raw_user_meta_data->>'display_name',80),''),'last_sign_in_at',u.last_sign_in_at,'classes',(select coalesce(jsonb_agg(jsonb_build_object('name',c.name,'school',s.name)),'[]'::jsonb) from public.sb_memberships m join public.sb_classes c on c.id=m.class_id join public.sb_schools s on s.id=c.school_id where m.user_id=u.id),'created_at',u.created_at,'admin',coalesce(a.is_admin,false),'blocked',coalesce(a.blocked,false),'class_count',(select count(*) from public.sb_memberships m join public.sb_classes c on c.id=m.class_id where m.user_id=u.id and not c.archived)) order by u.created_at),'[]'::jsonb) from auth.users u left join public.sb_access a on a.user_id=u.id);
end $$;
commit;
