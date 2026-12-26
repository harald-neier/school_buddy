-- 0.9.1+61: one daily share snapshot, incoming shares plus own live status.
-- Existing incoming-only RPC and its callers remain unchanged.
begin;

create function public.sb_daily_share_status(p_from date,p_to date)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare incoming jsonb; own_status jsonb;
begin
  -- Same permission and bounded-date checks as the existing incoming lookup.
  incoming := public.sb_list_context_note_shares(p_from,p_to);

  -- Use the original notebook's immutable local/client ID, not its name or
  -- the recipient class's school year. This also handles recreated notebooks
  -- and notes explicitly shared to a different active class.
  select coalesce(jsonb_agg(to_jsonb(q) order by q.note_date,q.book_id),'[]'::jsonb)
  into own_status
  from (
    select distinct n.client_id as book_id,e.date as note_date
    from public.sb_note_shares s
    join public.entries e on e.id=s.entry_id and e.owner_id=s.owner_id
    join public.notebooks n on n.id=e.notebook_id and n.owner_id=e.owner_id
    where s.owner_id=auth.uid()
      and e.date between p_from and p_to
      and e.deleted_at is null and n.deleted_at is null
      and n.client_id is not null
      and public.sb_share_can_view(s.id,auth.uid())
      and exists(select 1 from public.sb_share_live_pages(s.id))
  ) q;

  -- Only minimal own notebook/date flags, no private paths, content or grants.
  return jsonb_build_object('incoming',incoming,'own',own_status);
end $$;

revoke all on function public.sb_daily_share_status(date,date) from public,anon,authenticated;
grant execute on function public.sb_daily_share_status(date,date) to authenticated;
commit;
