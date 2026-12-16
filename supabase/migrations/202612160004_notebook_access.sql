begin;
create function public.sb_can_use_notebooks() returns boolean language sql stable security definer set search_path='' as $$
 select auth.uid() is not null and not exists(select 1 from public.sb_access where user_id=auth.uid() and blocked) and exists(select 1 from public.sb_memberships m join public.sb_classes c on c.id=m.class_id where m.user_id=auth.uid() and not c.archived);
$$;
revoke all on function public.sb_can_use_notebooks() from public, anon;
grant execute on function public.sb_can_use_notebooks() to authenticated;
do $$ declare t text; begin
 foreach t in array array['notebooks','entries','pages'] loop
 execute format('alter policy sb_access_gate on public.%I using ((select public.sb_can_use_notebooks())) with check ((select public.sb_can_use_notebooks()))',t);
 end loop;
end $$;
alter policy sb_access_gate on storage.objects using (bucket_id <> 'notebook-pages' or (select public.sb_can_use_notebooks()) or (select public.sb_is_admin())) with check (bucket_id <> 'notebook-pages' or (select public.sb_can_use_notebooks()) or (select public.sb_is_admin()));
commit;
