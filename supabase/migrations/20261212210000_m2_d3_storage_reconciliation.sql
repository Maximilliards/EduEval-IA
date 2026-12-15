-- M2-D.3 corrective: durable upload operations and fail-closed cleanup/reconciliation.
begin;

create table public.document_storage_operations (
  version_id uuid primary key,
  owner_user_id uuid not null references public.profiles(id) on delete restrict,
  document_id uuid not null references public.documents(id) on delete restrict,
  storage_bucket text not null default 'edueval-documents-private',
  storage_path text not null,
  idempotency_key_hash text not null,
  original_filename text not null,
  mime_type text not null,
  file_extension text not null,
  file_size_bytes bigint not null,
  sha256_checksum text not null,
  state text not null default 'reserved',
  attempt_count integer not null default 0,
  last_attempt_at timestamptz,
  last_error_code text,
  created_at timestamptz not null default pg_catalog.now(),
  updated_at timestamptz not null default pg_catalog.now(),
  version_number integer,
  constraint document_storage_operations_owner_doc_version_unique unique(owner_user_id, document_id, version_id),
  constraint document_storage_operations_idempotency_unique unique(owner_user_id, document_id, idempotency_key_hash),
  constraint document_storage_operations_path_unique unique(storage_bucket, storage_path),
  constraint document_storage_operations_bucket_check check(storage_bucket='edueval-documents-private'),
  constraint document_storage_operations_path_check check(storage_path=owner_user_id::text||'/'||document_id::text||'/'||version_id::text||'/source'),
  constraint document_storage_operations_idempotency_hash_check check(idempotency_key_hash ~ '^[0-9a-f]{64}$'),
  constraint document_storage_operations_checksum_check check(sha256_checksum ~ '^[0-9a-f]{64}$'),
  constraint document_storage_operations_filename_check check(pg_catalog.btrim(original_filename)<>'' and pg_catalog.char_length(original_filename)<=255),
  constraint document_storage_operations_size_check check(file_size_bytes between 1 and 52428800),
  constraint document_storage_operations_file_type_check check(
    (file_extension='pdf' and mime_type='application/pdf') or
    (file_extension='docx' and mime_type='application/vnd.openxmlformats-officedocument.wordprocessingml.document') or
    (file_extension='pptx' and mime_type='application/vnd.openxmlformats-officedocument.presentationml.presentation') or
    (file_extension='txt' and mime_type='text/plain')
  ),
  constraint document_storage_operations_state_check check(state in ('reserved','uploaded','uncertain','cleanup_pending','registered','compensated','manual_review')),
  constraint document_storage_operations_attempts_check check(attempt_count>=0),
  constraint document_storage_operations_version_number_check check((state='registered')=(version_number is not null)),
  constraint document_storage_operations_error_code_check check(last_error_code is null or last_error_code ~ '^[a-z0-9_]{1,64}$')
);
create index document_storage_operations_reconcile_idx
  on public.document_storage_operations(state, updated_at, version_id)
  where state in ('reserved','uploaded','uncertain','cleanup_pending');
alter table public.document_storage_operations enable row level security;
revoke all on public.document_storage_operations from public, anon, authenticated, service_role;
grant select on public.document_storage_operations to authenticated;
create policy document_storage_operations_select_owner on public.document_storage_operations
  for select to authenticated using(owner_user_id=(select auth.uid()));

create table public.document_storage_orphan_candidates (
  storage_bucket text not null default 'edueval-documents-private',
  storage_path text not null,
  object_created_at timestamptz not null,
  first_seen_at timestamptz not null default pg_catalog.now(),
  last_seen_at timestamptz not null default pg_catalog.now(),
  state text not null default 'candidate',
  attempt_count integer not null default 0,
  last_error_code text,
  primary key(storage_bucket, storage_path),
  constraint document_storage_orphan_bucket_check check(storage_bucket='edueval-documents-private'),
  constraint document_storage_orphan_path_check check(storage_path ~ '^[0-9a-f-]{36}/[0-9a-f-]{36}/[0-9a-f-]{36}/source$'),
  constraint document_storage_orphan_state_check check(state in ('candidate','cleanup_pending','removed','manual_review')),
  constraint document_storage_orphan_attempts_check check(attempt_count>=0),
  constraint document_storage_orphan_error_check check(last_error_code is null or last_error_code ~ '^[a-z0-9_]{1,64}$')
);
alter table public.document_storage_orphan_candidates enable row level security;
revoke all on public.document_storage_orphan_candidates from public, anon, authenticated, service_role;

create or replace function public.begin_document_storage_operation(
  p_version_id uuid,p_document_id uuid,p_idempotency_key_hash text,p_original_filename text,
  p_mime_type text,p_file_extension text,p_file_size_bytes bigint,p_sha256_checksum text
)
returns table(operation_state text,registered_version_number integer)
language plpgsql security definer set search_path = '' as $$
declare
  v_actor uuid:=auth.uid();
  v_archived_at timestamptz;
  v_operation public.document_storage_operations%rowtype;
  v_path text;
  v_orphan_state text;
begin
  if v_actor is null then raise exception using errcode='42501',message='Authentication required'; end if;
  if not private.has_role('teacher') then raise exception using errcode='42501',message='Teacher role required'; end if;
  perform private.assert_document_teacher(p_document_id);
  if p_version_id is null or p_idempotency_key_hash is null or p_idempotency_key_hash !~ '^[0-9a-f]{64}$' then
    raise exception using errcode='22023',message='Invalid storage operation identifier';
  end if;
  if p_original_filename is null or pg_catalog.btrim(p_original_filename)='' or pg_catalog.char_length(p_original_filename)>255 then
    raise exception using errcode='22023',message='A valid original filename is required';
  end if;
  if p_file_size_bytes is null or p_file_size_bytes not between 1 and 52428800 then raise exception using errcode='22023',message='File size is outside the configured limit'; end if;
  if p_sha256_checksum is null or p_sha256_checksum !~ '^[0-9a-f]{64}$' then raise exception using errcode='22023',message='A valid SHA-256 checksum is required'; end if;
  v_path:=v_actor::text||'/'||p_document_id::text||'/'||p_version_id::text||'/source';
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(v_path,0));
  select c.state into v_orphan_state from public.document_storage_orphan_candidates c
    where c.storage_bucket='edueval-documents-private' and c.storage_path=v_path for update;
  if v_orphan_state in ('cleanup_pending','manual_review') then
    raise exception using errcode='55000',message='Storage path is reserved for orphan reconciliation';
  end if;
  if v_orphan_state in ('candidate','removed') then
    delete from public.document_storage_orphan_candidates where storage_bucket='edueval-documents-private' and storage_path=v_path;
  end if;
  select d.archived_at into v_archived_at from public.documents d where d.id=p_document_id and d.owner_user_id=v_actor;
  if not found then raise exception using errcode='42501',message='Document owner access required'; end if;
  if v_archived_at is not null then raise exception using errcode='23514',message='Archived documents cannot receive new versions'; end if;

  select o.* into v_operation from public.document_storage_operations o
    where o.owner_user_id=v_actor and o.document_id=p_document_id and o.idempotency_key_hash=p_idempotency_key_hash for update;
  if found then
    if v_operation.version_id<>p_version_id or v_operation.original_filename<>pg_catalog.btrim(p_original_filename)
      or v_operation.mime_type<>p_mime_type or v_operation.file_extension<>p_file_extension
      or v_operation.file_size_bytes<>p_file_size_bytes or v_operation.sha256_checksum<>p_sha256_checksum then
      raise exception using errcode='23505',message='Idempotency key was reused with different upload data';
    end if;
    if v_operation.state='cleanup_pending' or v_operation.state='manual_review' then
      raise exception using errcode='55000',message='Storage operation requires reconciliation';
    end if;
    if v_operation.state='compensated' then
      update public.document_storage_operations set state='reserved',version_number=null,last_error_code=null,updated_at=pg_catalog.now()
        where version_id=v_operation.version_id;
      operation_state:='reserved'; registered_version_number:=null; return next; return;
    end if;
    update public.document_storage_operations o set attempt_count=o.attempt_count+1,last_attempt_at=pg_catalog.now(),updated_at=pg_catalog.now()
      where o.version_id=v_operation.version_id;
    operation_state:=v_operation.state; registered_version_number:=v_operation.version_number; return next; return;
  end if;

  insert into public.document_storage_operations(
    version_id,owner_user_id,document_id,storage_path,idempotency_key_hash,original_filename,
    mime_type,file_extension,file_size_bytes,sha256_checksum
  ) values(
    p_version_id,v_actor,p_document_id,v_path,p_idempotency_key_hash,pg_catalog.btrim(p_original_filename),
    p_mime_type,p_file_extension,p_file_size_bytes,p_sha256_checksum
  ) on conflict(owner_user_id,document_id,idempotency_key_hash) do nothing returning * into v_operation;
  if not found then
    select o.* into v_operation from public.document_storage_operations o
      where o.owner_user_id=v_actor and o.document_id=p_document_id and o.idempotency_key_hash=p_idempotency_key_hash for update;
    if not found then raise exception using errcode='40001',message='Storage operation reservation must be retried'; end if;
    if v_operation.version_id<>p_version_id or v_operation.original_filename<>pg_catalog.btrim(p_original_filename)
      or v_operation.mime_type<>p_mime_type or v_operation.file_extension<>p_file_extension
      or v_operation.file_size_bytes<>p_file_size_bytes or v_operation.sha256_checksum<>p_sha256_checksum then
      raise exception using errcode='23505',message='Idempotency key was reused with different upload data';
    end if;
    if v_operation.state in ('cleanup_pending','manual_review') then raise exception using errcode='55000',message='Storage operation requires reconciliation'; end if;
    if v_operation.state='compensated' then
      update public.document_storage_operations set state='reserved',version_number=null,last_error_code=null,updated_at=pg_catalog.now()
        where version_id=v_operation.version_id;
      operation_state:='reserved'; registered_version_number:=null; return next; return;
    end if;
    update public.document_storage_operations set attempt_count=attempt_count+1,last_attempt_at=pg_catalog.now(),updated_at=pg_catalog.now()
      where version_id=v_operation.version_id;
    operation_state:=v_operation.state; registered_version_number:=v_operation.version_number; return next; return;
  end if;
  operation_state:='reserved'; registered_version_number:=null; return next;
end;
$$;
revoke all on function public.begin_document_storage_operation(uuid,uuid,text,text,text,text,bigint,text) from public, anon, service_role;
grant execute on function public.begin_document_storage_operation(uuid,uuid,text,text,text,text,bigint,text) to authenticated;

create or replace function public.mark_document_storage_uploaded(p_version_id uuid)
returns text language plpgsql security definer set search_path = '' as $$
declare v_actor uuid:=auth.uid(); v_operation public.document_storage_operations%rowtype;
begin
  if v_actor is null then raise exception using errcode='42501',message='Authentication required'; end if;
  select o.* into v_operation from public.document_storage_operations o where o.version_id=p_version_id and o.owner_user_id=v_actor for update;
  if not found then raise exception using errcode='42501',message='Storage operation not found'; end if;
  if v_operation.state='registered' then return v_operation.state; end if;
  if v_operation.state not in ('reserved','uploaded','uncertain') then raise exception using errcode='55000',message='Storage operation is not uploadable'; end if;
  if not exists(select 1 from storage.objects s where s.bucket_id=v_operation.storage_bucket and s.name=v_operation.storage_path) then
    raise exception using errcode='23503',message='Uploaded Storage object was not found';
  end if;
  update public.document_storage_operations set state='uploaded',last_attempt_at=pg_catalog.now(),attempt_count=attempt_count+1,updated_at=pg_catalog.now(),last_error_code=null
    where version_id=p_version_id;
  return 'uploaded';
end;
$$;
revoke all on function public.mark_document_storage_uploaded(uuid) from public, anon, service_role;
grant execute on function public.mark_document_storage_uploaded(uuid) to authenticated;

create or replace function public.mark_document_storage_uncertain(p_version_id uuid,p_error_code text)
returns text language plpgsql security definer set search_path = '' as $$
declare v_actor uuid:=auth.uid(); v_state text;
begin
  if v_actor is null then raise exception using errcode='42501',message='Authentication required'; end if;
  if p_error_code is null or p_error_code !~ '^[a-z0-9_]{1,64}$' then raise exception using errcode='22023',message='Invalid error classification'; end if;
  select o.state into v_state from public.document_storage_operations o where o.version_id=p_version_id and o.owner_user_id=v_actor for update;
  if not found then raise exception using errcode='42501',message='Storage operation not found'; end if;
  if v_state in ('registered','cleanup_pending','compensated') then return v_state; end if;
  update public.document_storage_operations set state='uncertain',last_error_code=p_error_code,last_attempt_at=pg_catalog.now(),attempt_count=attempt_count+1,updated_at=pg_catalog.now()
    where version_id=p_version_id;
  return 'uncertain';
end;
$$;
revoke all on function public.mark_document_storage_uncertain(uuid,text) from public, anon, service_role;
grant execute on function public.mark_document_storage_uncertain(uuid,text) to authenticated;

create or replace function public.register_document_version(
  p_document_id uuid,p_version_id uuid,p_original_filename text,p_mime_type text,p_file_extension text,
  p_file_size_bytes bigint,p_sha256_checksum text
)
returns integer language plpgsql security definer set search_path = '' as $$
declare
  v_actor uuid;
  v_version_number integer;
  v_archived_at timestamptz;
  v_extension text:=pg_catalog.lower(pg_catalog.ltrim(pg_catalog.btrim(p_file_extension),'.'));
  v_mime text:=pg_catalog.lower(pg_catalog.btrim(p_mime_type));
  v_checksum text:=pg_catalog.lower(pg_catalog.btrim(p_sha256_checksum));
  v_operation public.document_storage_operations%rowtype;
begin
  v_actor:=private.assert_document_teacher(p_document_id);
  select o.* into v_operation from public.document_storage_operations o where o.version_id=p_version_id and o.owner_user_id=v_actor for update;
  if not found or v_operation.document_id<>p_document_id then raise exception using errcode='42501',message='Storage operation not found'; end if;
  if v_operation.state='registered' then
    select v.version_number into v_version_number from public.document_versions v where v.id=p_version_id and v.document_id=p_document_id and v.sha256_checksum=v_checksum;
    if not found then raise exception using errcode='23514',message='Registered operation metadata is inconsistent'; end if;
    return v_version_number;
  end if;
  if v_operation.state not in ('uploaded','uncertain') then raise exception using errcode='55000',message='Storage operation is not ready for registration'; end if;
  if v_operation.original_filename<>pg_catalog.btrim(p_original_filename) or v_operation.mime_type<>v_mime
    or v_operation.file_extension<>v_extension or v_operation.file_size_bytes<>p_file_size_bytes or v_operation.sha256_checksum<>v_checksum then
    raise exception using errcode='23505',message='Registration metadata does not match the reserved operation';
  end if;
  if p_file_size_bytes is null or p_file_size_bytes not between 1 and 52428800 then raise exception using errcode='22023',message='File size is outside the configured limit'; end if;
  if v_checksum is null or v_checksum !~ '^[0-9a-f]{64}$' then raise exception using errcode='22023',message='A valid SHA-256 checksum is required'; end if;
  if not coalesce((v_extension='pdf' and v_mime='application/pdf') or (v_extension='docx' and v_mime='application/vnd.openxmlformats-officedocument.wordprocessingml.document') or (v_extension='pptx' and v_mime='application/vnd.openxmlformats-officedocument.presentationml.presentation') or (v_extension='txt' and v_mime='text/plain'),false) then
    raise exception using errcode='22023',message='File type is not supported or MIME and extension do not match';
  end if;
  select d.archived_at into v_archived_at from public.documents d where d.id=p_document_id for update;
  if v_archived_at is not null then raise exception using errcode='23514',message='Archived documents cannot receive new versions'; end if;
  if not exists(select 1 from storage.objects s where s.bucket_id=v_operation.storage_bucket and s.name=v_operation.storage_path) then
    raise exception using errcode='23503',message='Uploaded Storage object was not found';
  end if;
  select coalesce(pg_catalog.max(v.version_number),0)+1 into v_version_number from public.document_versions v where v.document_id=p_document_id;
  update public.document_versions set is_current=false where document_id=p_document_id and is_current;
  insert into public.document_versions(id,document_id,version_number,original_filename,mime_type,file_extension,file_size_bytes,storage_bucket,storage_path,sha256_checksum,uploaded_by,status,is_current)
  values(p_version_id,p_document_id,v_version_number,pg_catalog.btrim(p_original_filename),v_mime,v_extension,p_file_size_bytes,v_operation.storage_bucket,v_operation.storage_path,v_checksum,v_actor,'available',true);
  update public.document_storage_operations set state='registered',version_number=v_version_number,last_error_code=null,updated_at=pg_catalog.now()
    where version_id=p_version_id;
  return v_version_number;
end;
$$;
revoke all on function public.register_document_version(uuid,uuid,text,text,text,bigint,text) from public, anon, service_role;
grant execute on function public.register_document_version(uuid,uuid,text,text,text,bigint,text) to authenticated;
comment on function public.register_document_version(uuid,uuid,text,text,text,bigint,text) is
  'Locks the durable upload operation and document, then atomically records the version and operation state after checking exact Storage object existence.';

create or replace function public.prepare_document_storage_cleanup(p_version_id uuid)
returns text language plpgsql security definer set search_path = '' as $$
declare v_actor uuid:=auth.uid(); v_operation public.document_storage_operations%rowtype;
begin
  if v_actor is null then raise exception using errcode='42501',message='Authentication required'; end if;
  select o.* into v_operation from public.document_storage_operations o where o.version_id=p_version_id and o.owner_user_id=v_actor for update;
  if not found then raise exception using errcode='42501',message='Storage operation not found'; end if;
  if v_operation.state='registered' or exists(select 1 from public.document_versions v where v.id=p_version_id and v.document_id=v_operation.document_id) then
    update public.document_storage_operations set state='registered',version_number=(select v.version_number from public.document_versions v where v.id=p_version_id and v.document_id=v_operation.document_id),last_error_code=null,updated_at=pg_catalog.now()
      where version_id=p_version_id and exists(select 1 from public.document_versions v where v.id=p_version_id and v.document_id=v_operation.document_id);
    return 'registered';
  end if;
  if v_operation.state in ('compensated','manual_review') then return v_operation.state; end if;
  update public.document_storage_operations set state='cleanup_pending',updated_at=pg_catalog.now(),last_attempt_at=pg_catalog.now(),attempt_count=attempt_count+1
    where version_id=p_version_id;
  return 'cleanup_pending';
end;
$$;
revoke all on function public.prepare_document_storage_cleanup(uuid) from public, anon, service_role;
grant execute on function public.prepare_document_storage_cleanup(uuid) to authenticated;

create or replace function public.finish_document_storage_cleanup(p_version_id uuid)
returns text language plpgsql security definer set search_path = '' as $$
declare v_actor uuid:=auth.uid(); v_operation public.document_storage_operations%rowtype;
begin
  if v_actor is null then raise exception using errcode='42501',message='Authentication required'; end if;
  select o.* into v_operation from public.document_storage_operations o where o.version_id=p_version_id and o.owner_user_id=v_actor for update;
  if not found then raise exception using errcode='42501',message='Storage operation not found'; end if;
  if exists(select 1 from public.document_versions v where v.id=p_version_id and v.document_id=v_operation.document_id) then return 'registered'; end if;
  if v_operation.state<>'cleanup_pending' then raise exception using errcode='55000',message='Storage cleanup is not authorized'; end if;
  if exists(select 1 from storage.objects s where s.bucket_id=v_operation.storage_bucket and s.name=v_operation.storage_path) then
    raise exception using errcode='55000',message='Storage object still exists';
  end if;
  update public.document_storage_operations set state='compensated',last_error_code=null,updated_at=pg_catalog.now() where version_id=p_version_id;
  return 'compensated';
end;
$$;
revoke all on function public.finish_document_storage_cleanup(uuid) from public, anon, service_role;
grant execute on function public.finish_document_storage_cleanup(uuid) to authenticated;

create or replace function public.note_document_storage_operation_error(p_version_id uuid,p_error_code text)
returns void language plpgsql security definer set search_path = '' as $$
declare v_actor uuid:=auth.uid();
begin
  if p_error_code is null or p_error_code !~ '^[a-z0-9_]{1,64}$' then raise exception using errcode='22023',message='Invalid error classification'; end if;
  if auth.role()<>'service_role' then
    if v_actor is null or not exists(select 1 from public.document_storage_operations o where o.version_id=p_version_id and o.owner_user_id=v_actor) then
      raise exception using errcode='42501',message='Storage operation not found';
    end if;
  end if;
  update public.document_storage_operations set last_error_code=p_error_code,last_attempt_at=pg_catalog.now(),attempt_count=attempt_count+1,updated_at=pg_catalog.now()
    where version_id=p_version_id and state in ('reserved','uploaded','uncertain','cleanup_pending');
end;
$$;
revoke all on function public.note_document_storage_operation_error(uuid,text) from public, anon, authenticated, service_role;
grant execute on function public.note_document_storage_operation_error(uuid,text) to authenticated, service_role;

create or replace function public.list_document_storage_reconciliation_candidates(p_before timestamptz,p_limit integer default 100)
returns table(version_id uuid,storage_path text,state text,created_at timestamptz,owner_user_id uuid,document_id uuid)
language sql security definer set search_path = '' as $$
  select o.version_id,o.storage_path,o.state,o.created_at,o.owner_user_id,o.document_id
  from public.document_storage_operations o
  where o.state in ('reserved','uploaded','uncertain','cleanup_pending') and o.updated_at<=p_before
  order by o.updated_at,o.version_id limit least(greatest(p_limit,1),500)
$$;
revoke all on function public.list_document_storage_reconciliation_candidates(timestamptz,integer) from public, anon, authenticated;
grant execute on function public.list_document_storage_reconciliation_candidates(timestamptz,integer) to service_role;

create or replace function public.prepare_stale_document_storage_cleanup(p_version_id uuid,p_before timestamptz)
returns text language plpgsql security definer set search_path = '' as $$
declare v_operation public.document_storage_operations%rowtype;
begin
  if auth.role()<>'service_role' then raise exception using errcode='42501',message='Reconciliation worker authorization required'; end if;
  select o.* into v_operation from public.document_storage_operations o where o.version_id=p_version_id for update;
  if not found then raise exception using errcode='P0002',message='Storage operation not found'; end if;
  if v_operation.updated_at>p_before then return 'too_recent'; end if;
  if exists(select 1 from public.document_versions v where v.id=p_version_id and v.document_id=v_operation.document_id) then
    update public.document_storage_operations set state='registered',version_number=(select v.version_number from public.document_versions v where v.id=p_version_id),last_error_code=null,updated_at=pg_catalog.now() where version_id=p_version_id;
    return 'registered';
  end if;
  if v_operation.state='registered' then update public.document_storage_operations set state='manual_review',last_error_code='registered_metadata_missing',updated_at=pg_catalog.now() where version_id=p_version_id; return 'manual_review'; end if;
  if v_operation.state='compensated' or v_operation.state='manual_review' then return v_operation.state; end if;
  update public.document_storage_operations set state='cleanup_pending',last_attempt_at=pg_catalog.now(),attempt_count=attempt_count+1,updated_at=pg_catalog.now()
    where version_id=p_version_id;
  return 'cleanup_pending';
end;
$$;
revoke all on function public.prepare_stale_document_storage_cleanup(uuid,timestamptz) from public, anon, authenticated;
grant execute on function public.prepare_stale_document_storage_cleanup(uuid,timestamptz) to service_role;

create or replace function public.finish_stale_document_storage_cleanup(p_version_id uuid)
returns text language plpgsql security definer set search_path = '' as $$
declare v_operation public.document_storage_operations%rowtype;
begin
  if auth.role()<>'service_role' then raise exception using errcode='42501',message='Reconciliation worker authorization required'; end if;
  select o.* into v_operation from public.document_storage_operations o where o.version_id=p_version_id for update;
  if not found then raise exception using errcode='P0002',message='Storage operation not found'; end if;
  if exists(select 1 from public.document_versions v where v.id=p_version_id and v.document_id=v_operation.document_id) then
    update public.document_storage_operations set state='registered',version_number=(select v.version_number from public.document_versions v where v.id=p_version_id),last_error_code=null,updated_at=pg_catalog.now() where version_id=p_version_id;
    return 'registered';
  end if;
  if v_operation.state<>'cleanup_pending' then raise exception using errcode='55000',message='Storage cleanup is not authorized'; end if;
  if exists(select 1 from storage.objects s where s.bucket_id=v_operation.storage_bucket and s.name=v_operation.storage_path) then raise exception using errcode='55000',message='Storage object still exists'; end if;
  update public.document_storage_operations set state='compensated',last_error_code=null,updated_at=pg_catalog.now() where version_id=p_version_id;
  return 'compensated';
end;
$$;
revoke all on function public.finish_stale_document_storage_cleanup(uuid) from public, anon, authenticated;
grant execute on function public.finish_stale_document_storage_cleanup(uuid) to service_role;

create or replace function public.record_document_storage_orphan_candidate(p_storage_path text,p_object_created_at timestamptz)
returns text language plpgsql security definer set search_path = '' as $$
begin
  if auth.role()<>'service_role' then raise exception using errcode='42501',message='Reconciliation worker authorization required'; end if;
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(p_storage_path,0));
  if p_storage_path !~ '^[0-9a-f-]{36}/[0-9a-f-]{36}/[0-9a-f-]{36}/source$' or p_object_created_at is null then
    raise exception using errcode='22023',message='Invalid orphan candidate';
  end if;
  if exists(select 1 from public.document_versions v where v.storage_bucket='edueval-documents-private' and v.storage_path=p_storage_path)
    or exists(select 1 from public.document_storage_operations o where o.storage_bucket='edueval-documents-private' and o.storage_path=p_storage_path) then
    return 'referenced';
  end if;
  insert into public.document_storage_orphan_candidates(storage_path,object_created_at)
  values(p_storage_path,p_object_created_at)
  on conflict(storage_bucket,storage_path) do update set last_seen_at=pg_catalog.now()
    where public.document_storage_orphan_candidates.state in ('candidate','cleanup_pending');
  return 'candidate';
end;
$$;
revoke all on function public.record_document_storage_orphan_candidate(text,timestamptz) from public, anon, authenticated;
grant execute on function public.record_document_storage_orphan_candidate(text,timestamptz) to service_role;

create or replace function public.list_stale_document_storage_orphan_candidates(p_before timestamptz,p_limit integer default 100)
returns table(storage_path text,state text,object_created_at timestamptz,first_seen_at timestamptz)
language sql security definer set search_path = '' as $$
  select c.storage_path,c.state,c.object_created_at,c.first_seen_at
  from public.document_storage_orphan_candidates c
  where c.state in ('candidate','cleanup_pending') and c.object_created_at<=p_before and c.first_seen_at<=p_before
  order by c.first_seen_at,c.storage_path limit least(greatest(p_limit,1),500)
$$;
revoke all on function public.list_stale_document_storage_orphan_candidates(timestamptz,integer) from public, anon, authenticated;
grant execute on function public.list_stale_document_storage_orphan_candidates(timestamptz,integer) to service_role;

create or replace function public.prepare_untracked_orphan_cleanup(p_storage_path text,p_before timestamptz)
returns text language plpgsql security definer set search_path = '' as $$
declare v_candidate public.document_storage_orphan_candidates%rowtype;
begin
  if auth.role()<>'service_role' then raise exception using errcode='42501',message='Reconciliation worker authorization required'; end if;
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(p_storage_path,0));
  select c.* into v_candidate from public.document_storage_orphan_candidates c where c.storage_bucket='edueval-documents-private' and c.storage_path=p_storage_path for update;
  if not found then raise exception using errcode='P0002',message='Orphan candidate not found'; end if;
  if v_candidate.state in ('removed','manual_review') then return v_candidate.state; end if;
  if v_candidate.object_created_at>p_before or v_candidate.first_seen_at>p_before then return 'too_recent'; end if;
  if exists(select 1 from public.document_versions v where v.storage_bucket=v_candidate.storage_bucket and v.storage_path=v_candidate.storage_path)
    or exists(select 1 from public.document_storage_operations o where o.storage_bucket=v_candidate.storage_bucket and o.storage_path=v_candidate.storage_path) then
    update public.document_storage_orphan_candidates set state='manual_review',last_error_code='reference_detected',last_seen_at=pg_catalog.now()
      where storage_bucket=v_candidate.storage_bucket and storage_path=p_storage_path;
    return 'referenced';
  end if;
  update public.document_storage_orphan_candidates set state='cleanup_pending',attempt_count=attempt_count+1,last_seen_at=pg_catalog.now()
    where storage_bucket=v_candidate.storage_bucket and storage_path=p_storage_path;
  return 'cleanup_pending';
end;
$$;
revoke all on function public.prepare_untracked_orphan_cleanup(text,timestamptz) from public, anon, authenticated;
grant execute on function public.prepare_untracked_orphan_cleanup(text,timestamptz) to service_role;

create or replace function public.finish_untracked_orphan_cleanup(p_storage_path text)
returns text language plpgsql security definer set search_path = '' as $$
declare v_candidate public.document_storage_orphan_candidates%rowtype;
begin
  if auth.role()<>'service_role' then raise exception using errcode='42501',message='Reconciliation worker authorization required'; end if;
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(p_storage_path,0));
  select c.* into v_candidate from public.document_storage_orphan_candidates c where c.storage_bucket='edueval-documents-private' and c.storage_path=p_storage_path for update;
  if not found then raise exception using errcode='P0002',message='Orphan candidate not found'; end if;
  if exists(select 1 from public.document_versions v where v.storage_bucket=v_candidate.storage_bucket and v.storage_path=p_storage_path)
    or exists(select 1 from public.document_storage_operations o where o.storage_bucket=v_candidate.storage_bucket and o.storage_path=p_storage_path) then
    update public.document_storage_orphan_candidates set state='manual_review',last_error_code='reference_detected',last_seen_at=pg_catalog.now()
      where storage_bucket=v_candidate.storage_bucket and storage_path=p_storage_path;
    return 'referenced';
  end if;
  if v_candidate.state<>'cleanup_pending' then raise exception using errcode='55000',message='Orphan cleanup is not authorized'; end if;
  if exists(select 1 from storage.objects s where s.bucket_id=v_candidate.storage_bucket and s.name=p_storage_path) then
    raise exception using errcode='55000',message='Storage object still exists';
  end if;
  update public.document_storage_orphan_candidates set state='removed',last_error_code=null,last_seen_at=pg_catalog.now()
    where storage_bucket=v_candidate.storage_bucket and storage_path=p_storage_path;
  return 'removed';
end;
$$;
revoke all on function public.finish_untracked_orphan_cleanup(text) from public, anon, authenticated;
grant execute on function public.finish_untracked_orphan_cleanup(text) to service_role;

create or replace function public.note_document_storage_orphan_error(p_storage_path text,p_error_code text)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if auth.role()<>'service_role' then raise exception using errcode='42501',message='Reconciliation worker authorization required'; end if;
  if p_error_code is null or p_error_code !~ '^[a-z0-9_]{1,64}$' then raise exception using errcode='22023',message='Invalid error classification'; end if;
  update public.document_storage_orphan_candidates set last_error_code=p_error_code,attempt_count=attempt_count+1,last_seen_at=pg_catalog.now()
    where storage_bucket='edueval-documents-private' and storage_path=p_storage_path and state in ('candidate','cleanup_pending');
end;
$$;
revoke all on function public.note_document_storage_orphan_error(text,text) from public, anon, authenticated;
grant execute on function public.note_document_storage_orphan_error(text,text) to service_role;

commit;
