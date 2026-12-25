-- School Buddy 0.9.0+54
-- Allow the authenticated object-info check for explicitly shared pages.
-- Keep the existing private-bucket and per-share authorization restrictions.
begin;

alter policy sb_shared_page_download on storage.objects
  to authenticated
  using (
    bucket_id = 'notebook-pages'
    and (
      storage.allow_only_operation('object.get_authenticated')
      or storage.allow_only_operation('object.get_authenticated_info')
    )
    and public.sb_can_download_shared_page(name)
  );

commit;
