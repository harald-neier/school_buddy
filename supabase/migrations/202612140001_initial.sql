begin;
create table public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  display_name text not null default ''
);
create table public.notebooks (
  id uuid primary key, owner_id uuid not null references auth.users(id) on delete cascade default auth.uid(),
  name text not null, color bigint not null,
  updated_at timestamptz not null default now(), deleted_at timestamptz,
  unique(id, owner_id)
);
create table public.entries (
  id uuid primary key, owner_id uuid not null default auth.uid(), notebook_id uuid not null,
  title text not null, date date not null,
  updated_at timestamptz not null default now(), deleted_at timestamptz,
  unique(id, owner_id), foreign key(notebook_id, owner_id) references public.notebooks(id, owner_id) on delete cascade
);
create table public.pages (
  id uuid primary key, owner_id uuid not null default auth.uid(), entry_id uuid not null,
  position integer not null check(position >= 0), storage_path text not null unique,
  updated_at timestamptz not null default now(), deleted_at timestamptz,
  foreign key(entry_id, owner_id) references public.entries(id, owner_id) on delete cascade,
  check(storage_path like owner_id::text || '/%')
);
create index notebooks_owner_idx on public.notebooks(owner_id);
create index entries_parent_idx on public.entries(notebook_id, owner_id);
create index pages_parent_idx on public.pages(entry_id, owner_id);
alter table public.profiles enable row level security;
revoke all on public.profiles from anon, authenticated;
grant select, insert, update on public.profiles to authenticated;
create policy own_profile on public.profiles for all to authenticated using (id = (select auth.uid())) with check (id = (select auth.uid()));
create function public.sb_touch_updated_at() returns trigger language plpgsql set search_path = '' as $$
begin new.updated_at := now(); return new; end;
$$;
do $$ declare t text; begin
  foreach t in array array['notebooks','entries','pages'] loop
    execute format('alter table public.%I enable row level security',t);
    execute format('revoke all on public.%I from anon, authenticated',t);
    execute format('grant select, insert, update, delete on public.%I to authenticated',t);
    execute format('create policy own_rows on public.%I for all to authenticated using (owner_id = (select auth.uid())) with check (owner_id = (select auth.uid()))',t);
    execute format('create trigger sb_touch before update on public.%I for each row execute function public.sb_touch_updated_at()',t);
  end loop;
end $$;
insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types)
values ('notebook-pages','notebook-pages',false,20971520,array['image/jpeg','image/png','image/webp','image/heic','image/heif']);
create policy sb_own_objects on storage.objects for all to authenticated
using (bucket_id = 'notebook-pages' and (storage.foldername(name))[1] = (select auth.uid())::text)
with check (bucket_id = 'notebook-pages' and (storage.foldername(name))[1] = (select auth.uid())::text);
commit;
