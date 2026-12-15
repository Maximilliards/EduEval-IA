-- M2-D.3: private Storage bucket, owner-only object reads and verified version registration.
begin;

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values (
  'edueval-documents-private',
  'edueval-documents-private',
  false,
  52428800,
  array[
    'application/pdf',
    'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
    'application/vnd.openxmlformats-officedocument.presentationml.presentation',
    'text/plain'
  ]::text[]
)
on conflict (id) do nothing;

do $$
begin
  if not exists (
    select 1 from storage.buckets b
    where b.id = 'edueval-documents-private'
      and b.name = 'edueval-documents-private'
      and b.public = false
      and b.file_size_limit = 52428800
      and b.allowed_mime_types @> array[
        'application/pdf',
        'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
        'application/vnd.openxmlformats-officedocument.presentationml.presentation',
        'text/plain'
      ]::text[]
      and pg_catalog.cardinality(b.allowed_mime_types) = 4
  ) then
    raise exception 'Existing document bucket has settings that do not match M2-D.3';
  end if;
end;
$$;

-- Restrictive guards make these rules hold even if another permissive Storage policy exists.
create policy edueval_document_objects_select_guard on storage.objects
  as restrictive for select to public
  using (
    bucket_id <> 'edueval-documents-private'
    or exists (
      select 1
      from public.document_versions v
      join public.documents d on d.id = v.document_id
      where v.storage_bucket = storage.objects.bucket_id
        and v.storage_path = storage.objects.name
        and d.owner_user_id = (select auth.uid())
    )
  );

create policy edueval_document_objects_select_owner on storage.objects
  for select to authenticated
  using (
    bucket_id = 'edueval-documents-private'
    and exists (
      select 1
      from public.document_versions v
      join public.documents d on d.id = v.document_id
      where v.storage_bucket = storage.objects.bucket_id
        and v.storage_path = storage.objects.name
        and d.owner_user_id = (select auth.uid())
    )
  );

create policy edueval_document_objects_insert_guard on storage.objects
  as restrictive for insert to public
  with check (bucket_id <> 'edueval-documents-private');

create policy edueval_document_objects_update_guard on storage.objects
  as restrictive for update to public
  using (bucket_id <> 'edueval-documents-private')
  with check (bucket_id <> 'edueval-documents-private');

create policy edueval_document_objects_delete_guard on storage.objects
  as restrictive for delete to public
  using (bucket_id <> 'edueval-documents-private');

create or replace function public.register_document_version(
  p_document_id uuid,p_version_id uuid,p_original_filename text,p_mime_type text,p_file_extension text,
  p_file_size_bytes bigint,p_sha256_checksum text
)
returns integer language plpgsql security definer set search_path = '' as $$
declare
  v_actor uuid;
  v_version_number integer;
  v_archived_at timestamptz;
  v_extension text := pg_catalog.lower(pg_catalog.ltrim(pg_catalog.btrim(p_file_extension), '.'));
  v_mime text := pg_catalog.lower(pg_catalog.btrim(p_mime_type));
  v_checksum text := pg_catalog.lower(pg_catalog.btrim(p_sha256_checksum));
  v_storage_path text;
begin
  v_actor := private.assert_document_teacher(p_document_id);
  if p_version_id is null then raise exception using errcode='22004',message='Version ID is required'; end if;
  if p_original_filename is null or pg_catalog.btrim(p_original_filename)='' or pg_catalog.char_length(p_original_filename)>255 then
    raise exception using errcode='22023',message='A valid original filename is required';
  end if;
  if p_file_size_bytes is null or p_file_size_bytes<=0 or p_file_size_bytes>52428800 then
    raise exception using errcode='22023',message='File size is outside the configured limit';
  end if;
  if v_checksum is null or v_checksum !~ '^[0-9a-f]{64}$' then raise exception using errcode='22023',message='A valid SHA-256 checksum is required'; end if;
  if not coalesce(
    (v_extension='pdf' and v_mime='application/pdf')
    or (v_extension='docx' and v_mime='application/vnd.openxmlformats-officedocument.wordprocessingml.document')
    or (v_extension='pptx' and v_mime='application/vnd.openxmlformats-officedocument.presentationml.presentation')
    or (v_extension='txt' and v_mime='text/plain'), false
  ) then raise exception using errcode='22023',message='File type is not supported or MIME and extension do not match'; end if;

  v_storage_path := v_actor::text||'/'||p_document_id::text||'/'||p_version_id::text||'/source';
  select d.archived_at into v_archived_at from public.documents d where d.id=p_document_id for update;
  if v_archived_at is not null then raise exception using errcode='23514',message='Archived documents cannot receive new versions'; end if;

  if not exists (
    select 1 from storage.objects o
    where o.bucket_id='edueval-documents-private' and o.name=v_storage_path
  ) then
    raise exception using errcode='23503',message='Uploaded Storage object was not found';
  end if;

  select coalesce(pg_catalog.max(v.version_number),0)+1 into v_version_number
    from public.document_versions v where v.document_id=p_document_id;
  update public.document_versions set is_current=false where document_id=p_document_id and is_current;
  insert into public.document_versions(
    id,document_id,version_number,original_filename,mime_type,file_extension,file_size_bytes,
    storage_bucket,storage_path,sha256_checksum,uploaded_by,status,is_current
  ) values(
    p_version_id,p_document_id,v_version_number,pg_catalog.btrim(p_original_filename),v_mime,v_extension,p_file_size_bytes,
    'edueval-documents-private',v_storage_path,v_checksum,v_actor,'available',true
  );
  return v_version_number;
end;
$$;

revoke all on function public.register_document_version(uuid,uuid,text,text,text,bigint,text) from public, anon, service_role;
grant execute on function public.register_document_version(uuid,uuid,text,text,text,bigint,text) to authenticated;
comment on function public.register_document_version(uuid,uuid,text,text,text,bigint,text) is
  'Registers immutable metadata only after confirming the exact private Storage object exists; retains M2-D.2 owner, type, checksum and version checks.';

commit;
