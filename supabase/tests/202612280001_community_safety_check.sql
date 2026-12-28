-- Run AFTER the community-safety migration, as privileged SQL editor admin.
-- All fixtures are random and transaction-local. No Storage objects/bytes
-- or existing users are modified. Actual image GET is tested with the PS script.
begin;
do $$
declare
  a uuid:=gen_random_uuid(); b uuid:=gen_random_uuid(); outsider uuid:=gen_random_uuid(); admin_id uuid:=gen_random_uuid();
  school uuid:=gen_random_uuid(); yr uuid:=gen_random_uuid(); cls uuid:=gen_random_uuid(); other_cls uuid:=gen_random_uuid();
  sub uuid:=gen_random_uuid(); book uuid:=gen_random_uuid(); entry uuid:=gen_random_uuid();
  page_id uuid:=gen_random_uuid(); share_id uuid:=gen_random_uuid(); rid uuid; report_id uuid; retry_id uuid;
  d date:=(now() at time zone 'Europe/Vienna')::date;
  object_path text; assignment jsonb; schedule jsonb; err_detail text;
begin
  d:=d-greatest(0,extract(isodow from d)::integer-5);
  object_path:=a::text||'/pages/'||page_id::text||'.webp';
  if has_table_privilege('authenticated','public.sb_community_reports','SELECT')
    or has_table_privilege('authenticated','public.sb_member_blocks','INSERT')
    or has_table_privilege('authenticated','public.sb_community_acceptance','UPDATE')
    or has_function_privilege('authenticated','public.sb_community_context(text,uuid)','EXECUTE')
    or has_function_privilege('authenticated','public.sb_admin_report_live_pages(uuid)','EXECUTE')
    or has_function_privilege('anon','public.sb_report_community_content(text,uuid,text,text,text,timestamptz)','EXECUTE') then
    raise exception 'Unexpected community data privileges';
  end if;
  insert into auth.users(id,email,raw_user_meta_data)
  select x,x::text||'@school-buddy-test.invalid',jsonb_build_object('display_name','Safety test')
  from unnest(array[a,b,outsider,admin_id]) x;
  insert into public.sb_access(user_id,is_admin) values(admin_id,true);
  insert into public.sb_schools(id,name) values(school,'Safety test '||school::text);
  insert into public.sb_years(id,school_id,name) values(yr,school,'Testjahr');
  insert into public.sb_classes(id,school_id,year_id,name,kind)
    values(cls,school,yr,'Testklasse','class'),(other_cls,school,yr,'Andere Klasse','class');
  insert into public.sb_memberships(class_id,user_id,joined_at)
    values(cls,a,(d-7)::timestamp at time zone 'Europe/Vienna'),
          (cls,b,(d-7)::timestamp at time zone 'Europe/Vienna'),
          (other_cls,outsider,(d-7)::timestamp at time zone 'Europe/Vienna');
  insert into public.sb_subjects(id,school_id,name,color,symbol)
    values(sub,school,'Testfach','#315c9b','book');
  assignment:=jsonb_build_array(jsonb_build_object('id',sub::text,'notes',true));
  select jsonb_agg(jsonb_build_array(sub::text)) into schedule from generate_series(1,5);
  insert into public.sb_week_plans(class_id,year_id,valid_from,subjects,days)
    values(cls,yr,d-7,assignment,schedule);
  insert into public.notebooks(id,owner_id,name,color) values(book,a,'Testheft',0);
  insert into public.entries(id,owner_id,notebook_id,title,date) values(entry,a,book,'Testnotiz',d);
  insert into public.pages(id,owner_id,entry_id,position,storage_path) values(page_id,a,entry,0,object_path);

  perform set_config('request.jwt.claim.sub',a::text,true);
  perform set_config('request.jwt.claims',jsonb_build_object('sub',a::text,'role','authenticated')::text,true);
  if public.sb_community_terms_status() then raise exception 'Consent already present'; end if;
  begin
    perform public.sb_open_note_request(cls,yr,sub,d);
    raise exception 'Request accepted without terms';
  exception when raise_exception then
    get stacked diagnostics err_detail=pg_exception_detail;
    if err_detail is distinct from 'SB_TERMS_REQUIRED' then raise; end if;
  end;
  begin
    insert into public.sb_note_shares(id,owner_id,entry_id,class_id,year_id,notebook_name,note_title,note_date)
      values(share_id,a,entry,cls,yr,'Testheft','Testnotiz',d);
    raise exception 'Share accepted without terms';
  exception when raise_exception then
    get stacked diagnostics err_detail=pg_exception_detail;
    if err_detail is distinct from 'SB_TERMS_REQUIRED' then raise; end if;
  end;
  perform public.sb_accept_community_terms(1);
  if not public.sb_community_terms_status() then raise exception 'Terms not recorded'; end if;
  rid:=public.sb_open_note_request(cls,yr,sub,d);
  insert into public.sb_note_shares(id,owner_id,entry_id,class_id,year_id,notebook_name,note_title,note_date)
    values(share_id,a,entry,cls,yr,'Testheft','Testnotiz',d);
  insert into public.sb_note_share_pages(share_id,page_id,storage_path,position)
    values(share_id,page_id,object_path,0);
  raise notice 'PASS: new share and request require versioned rules';

  perform set_config('request.jwt.claim.sub',outsider::text,true);
  perform set_config('request.jwt.claims',jsonb_build_object('sub',outsider::text,'role','authenticated')::text,true);
  begin
    perform public.sb_report_community_content('request',rid,'content','spam','');
    raise exception 'Outsider reported invisible request';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.sb_block_community_member('request',rid);
    raise exception 'Outsider blocked by guessed request ID';
  exception when insufficient_privilege then null;
  end;
  if public.sb_can_download_shared_page(object_path) then raise exception 'Outsider page permission'; end if;

  perform set_config('request.jwt.claim.sub',b::text,true);
  perform set_config('request.jwt.claims',jsonb_build_object('sub',b::text,'role','authenticated')::text,true);
  if public.sb_community_terms_status() then raise exception 'Terms leaked across accounts'; end if;
  if not public.sb_can_download_shared_page(object_path) or public.sb_note_request_count()<>1 then
    raise exception 'Classmate visibility unexpectedly removed';
  end if;
  report_id:=public.sb_report_community_content('request',rid,'content','spam','Dummy report');
  retry_id:=public.sb_report_community_content('request',rid,'content','spam','Dummy report');
  if report_id<>retry_id or jsonb_array_length(public.sb_my_community_reports())<>1 then
    raise exception 'Report retry duplicated';
  end if;
  begin
    perform public.sb_admin_community_reports('open',0,40);
    raise exception 'Student loaded admin queue';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.sb_admin_read_report_pages(report_id);
    raise exception 'Student accessed report preview';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.sb_admin_review_community_report(report_id,'removed');
    raise exception 'Student moderated report';
  exception when insufficient_privilege then null;
  end;
  perform public.sb_block_community_member('request',rid);
  if public.sb_can_download_shared_page(object_path) or public.sb_note_request_count()<>0
    or jsonb_array_length(public.sb_list_blocked_members())<>1 then
    raise exception 'Blocked material still visible';
  end if;
  perform set_config('request.jwt.claim.sub',a::text,true);
  perform set_config('request.jwt.claims',jsonb_build_object('sub',a::text,'role','authenticated')::text,true);
  if not public.sb_can_download_shared_page(object_path) or not public.sb_members_blocked(a,b) then
    raise exception 'Owner access or reciprocal block broken';
  end if;
  perform public.sb_unblock_community_member(b);
  if not public.sb_members_blocked(a,b) then raise exception 'Other account removed block'; end if;
  perform set_config('request.jwt.claim.sub',b::text,true);
  perform set_config('request.jwt.claims',jsonb_build_object('sub',b::text,'role','authenticated')::text,true);
  perform public.sb_unblock_community_member(a);
  if not public.sb_can_download_shared_page(object_path) or public.sb_note_request_count()<>1 then
    raise exception 'Unblock did not restore authorized access';
  end if;
  raise notice 'PASS: report authorization, private queue, block, reciprocal isolation and unblock';

  perform set_config('request.jwt.claim.sub',admin_id::text,true);
  perform set_config('request.jwt.claims',jsonb_build_object('sub',admin_id::text,'role','authenticated')::text,true);
  if not exists(select 1 from jsonb_array_elements(public.sb_admin_community_reports('open',0,100)) q
    where q->>'id'=report_id::text) then raise exception 'Report missing in operator queue'; end if;
  if public.sb_can_download_shared_page(object_path) then raise exception 'Unreported private page permission'; end if;
  perform public.sb_admin_review_community_report(report_id,'removed');
  if exists(select 1 from public.sb_note_requests where id=rid) then raise exception 'Request not removed'; end if;
  perform set_config('request.jwt.claim.sub',a::text,true);
  perform set_config('request.jwt.claims',jsonb_build_object('sub',a::text,'role','authenticated')::text,true);
  begin
    perform public.sb_open_note_request(cls,yr,sub,d);
    raise exception 'Removed request recreated';
  exception when raise_exception then
    get stacked diagnostics err_detail=pg_exception_detail;
    if err_detail is distinct from 'SB_MODERATED' then raise; end if;
  end;
  if not exists(select 1 from public.pages where id=page_id and deleted_at is null)
    or not exists(select 1 from public.sb_note_shares where id=share_id) then
    raise exception 'Unrelated original or share modified';
  end if;
  raise notice 'PASS: moderation removal, republish denial and original preservation';
end $$;
rollback;
select 'PASS: community safety fixtures rolled back' as result;
