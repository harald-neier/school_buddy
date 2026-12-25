-- 0.9.0+55: context lookup for already authorized classroom shares.
-- This does not change any private notebook/entry/page permission.
begin;

-- SchoolStore.managedId uses UUID v5 with the standard URL namespace.
-- uuid-ossp is installed by default in Supabase; fail closed if unavailable.
do $$ begin
  if pg_catalog.to_regprocedure('extensions.uuid_generate_v5(uuid,text)') is null then
    raise exception 'School Buddy context lookup requires extensions.uuid_generate_v5(uuid,text)';
  end if;
  if extensions.uuid_generate_v5(
    '6ba7b811-9dad-11d1-80b4-00c04fd430c8'::uuid,
    'school-buddy/11111111-1111-4111-8111-111111111111/22222222-2222-4222-8222-222222222222'
  ) <> '6d714d69-aa7a-5acc-9cda-930bffdc5fef'::uuid then
    raise exception 'Unexpected managed notebook UUID algorithm';
  end if;
end $$;

create index if not exists sb_note_shares_context_idx
  on public.sb_note_shares(class_id,year_id,note_date);

create function public.sb_list_context_note_shares(p_from date, p_to date)
returns jsonb language plpgsql stable security definer set search_path='' as $$
begin
  if not public.sb_can_use_notebooks() then
    raise exception 'Access denied' using errcode='42501';
  end if;
  if p_from is null or p_to is null or p_to < p_from or p_to - p_from > 366 then
    raise exception 'Invalid date range' using errcode='22023';
  end if;

  return coalesce((
    with recursive visible as materialized (
      select s.id,s.year_id,c.school_id,s.note_date,n.client_id,
        c.name as class_name,
        coalesce(nullif(left(btrim(u.raw_user_meta_data->>'display_name'),80),''),'Klassenmitglied') as author_name
      from public.sb_memberships m
      join public.sb_note_shares s on s.class_id=m.class_id
      join public.sb_classes c on c.id=s.class_id and c.year_id=s.year_id
      join public.entries e on e.id=s.entry_id and e.owner_id=s.owner_id
      join public.notebooks n on n.id=e.notebook_id and n.owner_id=e.owner_id
      join auth.users u on u.id=s.owner_id
      where m.user_id=auth.uid() and s.owner_id<>auth.uid()
        and s.note_date between p_from and p_to
        and n.client_id is not null
        and public.sb_share_can_view(s.id,auth.uid())
    ), scopes as (
      select distinct school_id,year_id from visible
    ), book_keys(school_id,year_id,subject_id,client_id,generation) as (
      select sc.school_id,sc.year_id,sub.id,
        extensions.uuid_generate_v5('6ba7b811-9dad-11d1-80b4-00c04fd430c8'::uuid,
          'school-buddy/'||sc.year_id::text||'/'||sub.id::text),0
      from scopes sc join public.sb_subjects sub on sub.school_id=sc.school_id
      union all
      -- Match recreated managed notebooks too, including a replacement whose
      -- predecessor never reached the cloud. Bound repeated recreation work.
      select k.school_id,k.year_id,k.subject_id,
        extensions.uuid_generate_v5('6ba7b811-9dad-11d1-80b4-00c04fd430c8'::uuid,
          'school-buddy/replacement/'||k.client_id::text),k.generation+1
      from book_keys k where k.generation < 64
    ), matched as (
      select distinct v.id,k.subject_id,v.year_id,v.note_date,v.author_name,v.class_name,
        (select count(*) from public.sb_share_live_pages(v.id)) as page_count
      from visible v
      join book_keys k on k.school_id=v.school_id and k.year_id=v.year_id and k.client_id=v.client_id
    )
    select jsonb_agg(to_jsonb(q) order by q.note_date desc,q.author_name,q.class_name,q.id)
    from matched q where q.page_count>0
  ),'[]'::jsonb);
end $$;

revoke all on function public.sb_list_context_note_shares(date,date) from public,anon,authenticated;
grant execute on function public.sb_list_context_note_shares(date,date) to authenticated;
commit;
