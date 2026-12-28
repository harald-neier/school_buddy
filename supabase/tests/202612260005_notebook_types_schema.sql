-- Read-only schema/access regression checks for Build 62; run as SQL editor admin.
-- This does not create test accounts, modify actual notes or publish shares.
do $$
begin
  if not (select relrowsecurity from pg_catalog.pg_class where oid='public.sb_notebook_types'::regclass) then
    raise exception 'Notebook-type RLS missing';
  end if;
  if has_table_privilege('anon','public.sb_notebook_types','select')
    or has_table_privilege('authenticated','public.sb_notebook_types','select')
    or has_table_privilege('authenticated','public.sb_notebook_types','insert')
    or has_table_privilege('authenticated','public.sb_notebook_types','update')
    or has_table_privilege('authenticated','public.sb_notebook_types','delete') then
    raise exception 'Unexpected direct notebook-type table access';
  end if;
  if has_function_privilege('anon','public.sb_my_notebook_types()','execute')
    or not has_function_privilege('authenticated','public.sb_my_notebook_types()','execute')
    or has_function_privilege('anon','public.sb_own_note_shares(uuid,uuid,date)','execute')
    or not has_function_privilege('authenticated','public.sb_own_note_shares(uuid,uuid,date)','execute')
    or has_function_privilege('anon','public.sb_admin_save_notebook_type(uuid,uuid,uuid,text,text,text,boolean)','execute') then
    raise exception 'Unexpected RPC permissions';
  end if;
  if extensions.uuid_generate_v5(
    '6ba7b811-9dad-11d1-80b4-00c04fd430c8'::uuid,
    'school-buddy/11111111-1111-4111-8111-111111111111/22222222-2222-4222-8222-222222222222'
  ) <> '6d714d69-aa7a-5acc-9cda-930bffdc5fef'::uuid
  or extensions.uuid_generate_v5(
    '6ba7b811-9dad-11d1-80b4-00c04fd430c8'::uuid,
    'school-buddy/11111111-1111-4111-8111-111111111111/22222222-2222-4222-8222-222222222222/33333333-3333-4333-8333-333333333333'
  ) <> '4b4de560-85b9-5287-b963-12702ba96c3d'::uuid then
    raise exception 'Managed notebook identity regression';
  end if;
end $$;
select 'PASS: notebook-type schema, RPC grants and UUID contract' as result;
