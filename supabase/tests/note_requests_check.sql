-- OPTIONAL integration test after migration 202612260003, in a privileged SQL editor.
-- Fixtures are random, transaction-local and rolled back. No live notes,
-- actual user accounts or Storage objects are touched.
begin;
do $$
declare
  a uuid:=gen_random_uuid(); b uuid:=gen_random_uuid(); outsider uuid:=gen_random_uuid();
  school uuid:=gen_random_uuid(); yr uuid:=gen_random_uuid();
  cls uuid:=gen_random_uuid(); other_cls uuid:=gen_random_uuid();
  sub uuid:=gen_random_uuid(); optional_sub uuid:=gen_random_uuid();
  extra_sub uuid:=gen_random_uuid(); optional_id uuid;
  d date:=(now() at time zone 'Europe/Vienna')::date;
  rid uuid; retry uuid; v jsonb; assignment jsonb; schedule jsonb;
begin
  d:=d-greatest(0,extract(isodow from d)::integer-5);
  insert into auth.users(id,email,raw_user_meta_data)
    values(a,a::text||'@school-buddy-test.invalid','{"display_name":"Test A"}'),
          (b,b::text||'@school-buddy-test.invalid','{"display_name":"Test B"}'),
          (outsider,outsider::text||'@school-buddy-test.invalid','{"display_name":"Test C"}');
  insert into public.sb_schools(id,name) values(school,'Test '||school::text);
  insert into public.sb_years(id,school_id,name) values(yr,school,'Testjahr');
  insert into public.sb_classes(id,school_id,year_id,name,kind)
    values(cls,school,yr,'Testklasse','class'),(other_cls,school,yr,'Andere Klasse','class');
  insert into public.sb_memberships(class_id,user_id,joined_at)
    values(cls,a,(d-7)::timestamp at time zone 'Europe/Vienna'),
          (cls,b,(d-7)::timestamp at time zone 'Europe/Vienna'),
          (other_cls,outsider,(d-7)::timestamp at time zone 'Europe/Vienna');
  insert into public.sb_subjects(id,school_id,name,color,symbol)
    values(sub,school,'Testfach','#315c9b','book'),
          (optional_sub,school,'Optional','#315c9b','book'),
          (extra_sub,school,'Nicht eingeplant','#315c9b','book');
  assignment:=jsonb_build_array(jsonb_build_object('id',sub::text,'notes',true),
    jsonb_build_object('id',optional_sub::text,'notes',false),
    jsonb_build_object('id',extra_sub::text,'notes',false));
  select jsonb_agg(jsonb_build_array(sub::text,optional_sub::text)) into schedule from generate_series(1,5);
  insert into public.sb_week_plans(class_id,year_id,valid_from,subjects,days)
    values(cls,yr,d-7,assignment,schedule),(other_cls,yr,d-7,assignment,schedule);
  if has_table_privilege('authenticated','public.sb_note_requests','SELECT') or
     has_table_privilege('authenticated','public.sb_note_requests','INSERT') or
     has_function_privilege('anon','public.sb_list_note_requests(boolean,integer,integer)','EXECUTE') or
     has_function_privilege('authenticated','public.sb_visible_note_requests(uuid)','EXECUTE') then
    raise exception 'Unexpected request privilege';
  end if;
  perform set_config('request.jwt.claim.sub',a::text,true);
  perform set_config('request.jwt.claims',jsonb_build_object('sub',a::text,'role','authenticated')::text,true);
  if pg_catalog.to_regprocedure('public.sb_accept_community_terms(integer)') is not null then
    perform public.sb_accept_community_terms(1);
  end if;
  v:=public.sb_note_request_targets(sub,yr,d);
  if jsonb_array_length(v)<>1 or v->0->>'class_id'<>cls::text then raise exception 'Wrong target'; end if;
  rid:=public.sb_open_note_request(cls,yr,sub,d);
  retry:=public.sb_open_note_request(cls,yr,sub,d);
  if rid is null or rid is distinct from retry then raise exception 'Duplicate request'; end if;
  if public.sb_note_request_count()<>0 then raise exception 'Own request counted as incoming'; end if;
  if jsonb_array_length(public.sb_list_note_requests(true,0,40))<>1 then raise exception 'Own request missing'; end if;
  v:=public.sb_note_request_targets(optional_sub,yr,d);
  if jsonb_array_length(v)<>1 or v->0->>'class_id'<>cls::text then
    raise exception 'Optional target missing';
  end if;
  optional_id:=public.sb_open_note_request(cls,yr,optional_sub,d);
  retry:=public.sb_open_note_request(cls,yr,optional_sub,d);
  if optional_id is null or optional_id is distinct from retry then
    raise exception 'Optional request missing or duplicated';
  end if;
  if jsonb_array_length(public.sb_list_note_requests(true,0,40))<>2 then
    raise exception 'Optional own request missing';
  end if;
  if jsonb_array_length(public.sb_note_request_targets(extra_sub,yr,d))<>0 then
    raise exception 'Unscheduled target accepted';
  end if;
  begin
    perform public.sb_open_note_request(cls,yr,extra_sub,d);
    raise exception 'Unscheduled lesson accepted';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.sb_open_note_request(other_cls,yr,sub,d);
    raise exception 'Other class request accepted';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.sb_open_note_request(cls,yr,sub,(now() at time zone 'Europe/Vienna')::date+1);
    raise exception 'Future request accepted';
  exception when insufficient_privilege then null;
  end;
  perform set_config('request.jwt.claim.sub',b::text,true);
  perform set_config('request.jwt.claims',jsonb_build_object('sub',b::text,'role','authenticated')::text,true);
  if public.sb_note_request_count()<>2 then raise exception 'Incoming count incorrect'; end if;
  v:=public.sb_read_note_request(optional_id);
  if v->>'subject_id'<>optional_sub::text or v->>'is_mine'<>'false' then
    raise exception 'Optional request not visible to classmate';
  end if;
  v:=public.sb_read_note_request(rid);
  if v->>'requester_name'<>'Test A' or v->>'subject_id'<>sub::text or
     v ? 'requester_id' or v ? 'storage_path' or v ? 'email' then raise exception 'Unexpected request manifest'; end if;
  if public.sb_close_note_request(rid) or public.sb_close_note_request(optional_id) then raise exception 'Classmate closed another request'; end if;
  perform set_config('request.jwt.claim.sub',outsider::text,true);
  perform set_config('request.jwt.claims',jsonb_build_object('sub',outsider::text,'role','authenticated')::text,true);
  if public.sb_note_request_count()<>0 or jsonb_array_length(public.sb_list_note_requests(false,0,40))<>0 then
    raise exception 'Other class can see request';
  end if;
  begin
    perform public.sb_read_note_request(rid);
    raise exception 'Outsider read request by ID';
  exception when insufficient_privilege then null;
  end;
  perform set_config('request.jwt.claim.sub',a::text,true);
  perform set_config('request.jwt.claims',jsonb_build_object('sub',a::text,'role','authenticated')::text,true);
  if not public.sb_close_note_request(rid) or not public.sb_close_note_request(optional_id) then raise exception 'Requester cannot close'; end if;
  rid:=public.sb_open_note_request(cls,yr,sub,d);
  delete from public.sb_memberships where user_id=a and class_id=cls;
  if exists(select 1 from public.sb_note_requests r where r.id=rid) then
    raise exception 'Request survived membership removal';
  end if;
  raise notice 'PASS: required and optional requests, unscheduled denial, idempotency, privacy, counts, close and lifecycle';
end $$;
rollback;
