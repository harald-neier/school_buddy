-- Read-only inspection; no direct modifications to storage.objects.
select id, public, file_size_limit, allowed_mime_types
from storage.buckets where id = 'notebook-pages';
select policyname, roles, cmd, qual, with_check
from pg_policies where schemaname = 'storage' and tablename = 'objects';
