-- M2-D.2: private document library metadata, immutable versions and processing history.
-- The private Storage bucket and upload pipeline are configured in M2-D.3.
begin;

create table public.documents (
  id uuid primary key default gen_random_uuid(),
  owner_user_id uuid not null references public.profiles(id) on delete restrict,
  title text not null,
  description text,
  document_category text,
  institution_id uuid references public.institutions(id) on delete restrict,
  created_at timestamptz not null default pg_catalog.now(),
  updated_at timestamptz not null default pg_catalog.now(),
  archived_at timestamptz,
  constraint documents_title_nonblank check (pg_catalog.btrim(title) <> ''),
  constraint documents_description_nonblank check (description is null or pg_catalog.btrim(description) <> ''),
  constraint documents_category_nonblank check (document_category is null or pg_catalog.btrim(document_category) <> '')
);
create index documents_owner_created_idx on public.documents(owner_user_id, created_at desc, id);
create index documents_owner_active_idx on public.documents(owner_user_id, updated_at desc, id)
  where archived_at is null;
create index documents_institution_idx on public.documents(institution_id, owner_user_id)
  where institution_id is not null;

create table public.document_versions (
  id uuid primary key,
  document_id uuid not null references public.documents(id) on delete restrict,
  version_number integer not null,
  original_filename text not null,
  mime_type text not null,
  file_extension text not null,
  file_size_bytes bigint not null,
  storage_bucket text not null,
  storage_path text not null,
  sha256_checksum text not null,
  uploaded_by uuid not null references public.profiles(id) on delete restrict,
  uploaded_at timestamptz not null default pg_catalog.now(),
  status text not null default 'available',
  is_current boolean not null default true,
  created_at timestamptz not null default pg_catalog.now(),
  constraint document_versions_number_positive check (version_number > 0),
  constraint document_versions_number_unique unique(document_id, version_number),
  constraint document_versions_filename_nonblank check (pg_catalog.btrim(original_filename) <> ''),
  constraint document_versions_filename_length check (pg_catalog.char_length(original_filename) <= 255),
  constraint document_versions_extension_check check (file_extension in ('pdf','docx','pptx','txt')),
  constraint document_versions_mime_extension_check check (
    (file_extension='pdf' and mime_type='application/pdf')
    or (file_extension='docx' and mime_type='application/vnd.openxmlformats-officedocument.wordprocessingml.document')
    or (file_extension='pptx' and mime_type='application/vnd.openxmlformats-officedocument.presentationml.presentation')
    or (file_extension='txt' and mime_type='text/plain')
  ),
  constraint document_versions_size_positive check (file_size_bytes > 0),
  constraint document_versions_bucket_nonblank check (pg_catalog.btrim(storage_bucket) <> ''),
  constraint document_versions_private_bucket_check check (storage_bucket='edueval-documents-private'),
  constraint document_versions_path_nonblank check (pg_catalog.btrim(storage_path) <> ''),
  constraint document_versions_storage_object_unique unique(storage_bucket,storage_path),
  constraint document_versions_checksum_format check (sha256_checksum ~ '^[0-9a-f]{64}$'),
  constraint document_versions_status_check check (status in ('available','deletion_pending')),
  constraint document_versions_current_status_check check (not is_current or status='available'),
  constraint document_versions_id_document_unique unique(id, document_id)
);
create unique index document_versions_one_current_per_document
  on public.document_versions(document_id) where is_current;
create index document_versions_by_document_idx on public.document_versions(document_id, version_number desc);
create index document_versions_by_checksum_idx on public.document_versions(sha256_checksum);
create index document_versions_by_uploader_idx on public.document_versions(uploaded_by, uploaded_at desc);

create table public.document_processing_jobs (
  id uuid primary key default gen_random_uuid(),
  document_version_id uuid not null references public.document_versions(id) on delete restrict,
  processing_type text not null,
  status text not null default 'pending',
  requested_by uuid not null references public.profiles(id) on delete restrict,
  idempotency_key uuid not null,
  created_at timestamptz not null default pg_catalog.now(),
  updated_at timestamptz not null default pg_catalog.now(),
  completed_at timestamptz,
  metadata jsonb not null default '{}'::jsonb,
  constraint document_processing_jobs_type_nonblank check (pg_catalog.btrim(processing_type) <> ''),
  constraint document_processing_jobs_status_check check (status in ('pending','processing','completed','failed','cancelled')),
  constraint document_processing_jobs_metadata_object check (pg_catalog.jsonb_typeof(metadata)='object'),
  constraint document_processing_jobs_time_check check (
    (status in ('pending','processing') and completed_at is null)
    or (status in ('completed','failed','cancelled') and completed_at is not null)
  ),
  constraint document_processing_jobs_id_version_unique unique(id, document_version_id),
  constraint document_processing_jobs_idempotency_unique unique(document_version_id, idempotency_key)
);
create index document_processing_jobs_by_version_idx
  on public.document_processing_jobs(document_version_id, created_at desc, id);
create index document_processing_jobs_by_status_idx
  on public.document_processing_jobs(status, updated_at, id);
create index document_processing_jobs_by_requester_idx
  on public.document_processing_jobs(requested_by, created_at desc);

create table public.document_processing_attempts (
  id uuid primary key default gen_random_uuid(),
  processing_job_id uuid not null,
  document_version_id uuid not null,
  attempt_number integer not null,
  status text not null default 'processing',
  processor_version text,
  started_at timestamptz not null default pg_catalog.now(),
  completed_at timestamptz,
  error_code text,
  error_message text,
  result_metadata jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default pg_catalog.now(),
  constraint document_processing_attempts_job_version_fk
    foreign key(processing_job_id, document_version_id)
    references public.document_processing_jobs(id, document_version_id) on delete restrict,
  constraint document_processing_attempts_number_positive check (attempt_number > 0),
  constraint document_processing_attempts_number_unique unique(processing_job_id, attempt_number),
  constraint document_processing_attempts_status_check check (status in ('processing','completed','failed','cancelled')),
  constraint document_processing_attempts_time_check check (
    (status='processing' and completed_at is null)
    or (status in ('completed','failed','cancelled') and completed_at is not null)
  ),
  constraint document_processing_attempts_metadata_object check (pg_catalog.jsonb_typeof(result_metadata)='object'),
  constraint document_processing_attempts_error_code_nonblank check (error_code is null or pg_catalog.btrim(error_code)<>''),
  constraint document_processing_attempts_id_version_unique unique(id, document_version_id)
);
create index document_processing_attempts_by_job_idx
  on public.document_processing_attempts(processing_job_id, attempt_number desc);
create index document_processing_attempts_by_version_idx
  on public.document_processing_attempts(document_version_id, started_at desc);
create index document_processing_attempts_processing_idx
  on public.document_processing_attempts(status, started_at) where status='processing';

create table public.document_segments (
  id uuid primary key default gen_random_uuid(),
  document_version_id uuid not null references public.document_versions(id) on delete restrict,
  processing_attempt_id uuid not null,
  segment_index integer not null,
  content text not null,
  page_start integer,
  page_end integer,
  section_title text,
  heading_path text[],
  source_metadata jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default pg_catalog.now(),
  constraint document_segments_attempt_version_fk
    foreign key(processing_attempt_id, document_version_id)
    references public.document_processing_attempts(id, document_version_id) on delete restrict,
  constraint document_segments_index_nonnegative check (segment_index >= 0),
  constraint document_segments_content_nonblank check (pg_catalog.btrim(content)<>''),
  constraint document_segments_page_start_positive check (page_start is null or page_start > 0),
  constraint document_segments_page_end_positive check (page_end is null or page_end > 0),
  constraint document_segments_page_range_check check (page_start is null or page_end is null or page_end >= page_start),
  constraint document_segments_section_nonblank check (section_title is null or pg_catalog.btrim(section_title)<>''),
  constraint document_segments_metadata_object check (pg_catalog.jsonb_typeof(source_metadata)='object'),
  constraint document_segments_attempt_index_unique unique(processing_attempt_id, segment_index),
  constraint document_segments_id_version_unique unique(id, document_version_id)
);
create index document_segments_by_version_order_idx
  on public.document_segments(document_version_id, processing_attempt_id, segment_index);
create index document_segments_by_attempt_idx
  on public.document_segments(processing_attempt_id, segment_index);

alter table public.documents enable row level security;
alter table public.document_versions enable row level security;
alter table public.document_processing_jobs enable row level security;
alter table public.document_processing_attempts enable row level security;
alter table public.document_segments enable row level security;

revoke all on public.documents, public.document_versions, public.document_processing_jobs,
  public.document_processing_attempts, public.document_segments
  from public, anon, authenticated, service_role;
grant select on public.documents, public.document_versions, public.document_processing_jobs,
  public.document_processing_attempts, public.document_segments to authenticated;
grant update(title, description, document_category, institution_id)
  on public.documents to authenticated;

create policy documents_select_owner on public.documents
  for select to authenticated using(owner_user_id=(select auth.uid()));
create policy documents_update_owner_teacher on public.documents
  for update to authenticated
  using(owner_user_id=(select auth.uid()) and (select private.has_role('teacher')))
  with check(owner_user_id=(select auth.uid()) and (select private.has_role('teacher')));
create policy document_versions_select_owner on public.document_versions
  for select to authenticated using(exists(
    select 1 from public.documents d where d.id=document_versions.document_id and d.owner_user_id=(select auth.uid())
  ));
create policy document_processing_jobs_select_owner on public.document_processing_jobs
  for select to authenticated using(exists(
    select 1 from public.document_versions v join public.documents d on d.id=v.document_id
    where v.id=document_processing_jobs.document_version_id and d.owner_user_id=(select auth.uid())
  ));
create policy document_processing_attempts_select_owner on public.document_processing_attempts
  for select to authenticated using(exists(
    select 1 from public.document_versions v join public.documents d on d.id=v.document_id
    where v.id=document_processing_attempts.document_version_id and d.owner_user_id=(select auth.uid())
  ));
create policy document_segments_select_owner on public.document_segments
  for select to authenticated using(exists(
    select 1 from public.document_versions v join public.documents d on d.id=v.document_id
    where v.id=document_segments.document_version_id and d.owner_user_id=(select auth.uid())
  ));

create or replace function private.touch_document_updated_at()
returns trigger language plpgsql set search_path = '' as $$
begin
  new.updated_at := pg_catalog.now();
  return new;
end;
$$;
revoke all on function private.touch_document_updated_at() from public, anon, authenticated, service_role;
create trigger documents_touch_updated_at before update on public.documents
  for each row execute function private.touch_document_updated_at();

create or replace function private.guard_document_version_immutability()
returns trigger language plpgsql set search_path = '' as $$
begin
  if tg_op='DELETE' then
    raise exception using errcode='23514',message='Document versions are retained; physical purge requires a controlled process';
  end if;
  if (pg_catalog.to_jsonb(new)-'is_current') is distinct from (pg_catalog.to_jsonb(old)-'is_current') then
    raise exception using errcode='23514',message='Document version metadata is immutable';
  end if;
  if old.is_current is false and new.is_current is true then
    raise exception using errcode='23514',message='A historical document version cannot become current again';
  end if;
  return new;
end;
$$;
revoke all on function private.guard_document_version_immutability() from public, anon, authenticated, service_role;
create trigger document_versions_immutable before update or delete on public.document_versions
  for each row execute function private.guard_document_version_immutability();

create or replace function private.guard_document_segment_immutability()
returns trigger language plpgsql set search_path = '' as $$
begin
  raise exception using errcode='23514',message='Document segments are append-only';
end;
$$;
revoke all on function private.guard_document_segment_immutability() from public, anon, authenticated, service_role;
create trigger document_segments_immutable before update or delete on public.document_segments
  for each row execute function private.guard_document_segment_immutability();

create or replace function private.guard_document_attempt_immutability()
returns trigger language plpgsql set search_path = '' as $$
begin
  if tg_op='DELETE' then
    raise exception using errcode='23514',message='Processing attempts are retained as history';
  end if;
  if old.status<>'processing' then
    raise exception using errcode='23514',message='Completed processing attempts are immutable';
  end if;
  return new;
end;
$$;
revoke all on function private.guard_document_attempt_immutability() from public, anon, authenticated, service_role;
create trigger document_attempts_immutable before update or delete on public.document_processing_attempts
  for each row execute function private.guard_document_attempt_immutability();

create or replace function private.assert_document_processing_state(p_job_id uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare
  v_job_status text;
  v_latest_status text;
  v_active_count integer;
  v_attempt_count integer;
begin
  select j.status into v_job_status from public.document_processing_jobs j where j.id=p_job_id;
  if not found then return; end if;
  select count(*)::integer,count(*) filter(where a.status='processing')::integer
    into v_attempt_count,v_active_count
    from public.document_processing_attempts a where a.processing_job_id=p_job_id;
  select a.status into v_latest_status from public.document_processing_attempts a
    where a.processing_job_id=p_job_id order by a.attempt_number desc limit 1;
  if v_job_status='pending' and (v_attempt_count<>0 or v_active_count<>0) then
    raise exception using errcode='23514',message='Pending processing job cannot have attempts';
  elsif v_job_status='processing' and (v_active_count<>1 or v_latest_status<>'processing') then
    raise exception using errcode='23514',message='Processing job requires exactly one active latest attempt';
  elsif v_job_status='completed' and (v_active_count<>0 or v_latest_status is distinct from 'completed') then
    raise exception using errcode='23514',message='Completed processing job requires a completed latest attempt';
  elsif v_job_status='failed' and (v_active_count<>0 or v_latest_status is distinct from 'failed') then
    raise exception using errcode='23514',message='Failed processing job requires a failed latest attempt';
  elsif v_job_status='cancelled' and (v_active_count<>0 or (v_attempt_count>0 and v_latest_status is distinct from 'cancelled')) then
    raise exception using errcode='23514',message='Cancelled processing job cannot have an active attempt';
  end if;
end;
$$;
revoke all on function private.assert_document_processing_state(uuid) from public, anon, authenticated, service_role;

create or replace function private.check_document_processing_state()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if tg_table_name='document_processing_jobs' then
    if tg_op='DELETE' then perform private.assert_document_processing_state(old.id);
    else perform private.assert_document_processing_state(new.id); end if;
  else
    if tg_op='DELETE' then perform private.assert_document_processing_state(old.processing_job_id);
    else perform private.assert_document_processing_state(new.processing_job_id); end if;
  end if;
  return null;
end;
$$;
revoke all on function private.check_document_processing_state() from public, anon, authenticated, service_role;
create constraint trigger document_jobs_state_check after insert or update on public.document_processing_jobs
  deferrable initially deferred for each row execute function private.check_document_processing_state();
create constraint trigger document_attempts_state_check after insert or update or delete on public.document_processing_attempts
  deferrable initially deferred for each row execute function private.check_document_processing_state();

create or replace function private.assert_document_teacher(p_document_id uuid)
returns uuid language plpgsql stable security definer set search_path = '' as $$
declare v_actor uuid:=auth.uid();
begin
  if v_actor is null then raise exception using errcode='42501',message='Authentication required'; end if;
  if not private.has_role('teacher') then raise exception using errcode='42501',message='Teacher role required'; end if;
  if not exists(select 1 from public.documents d where d.id=p_document_id and d.owner_user_id=v_actor) then
    raise exception using errcode='42501',message='Document owner access required';
  end if;
  return v_actor;
end;
$$;
revoke all on function private.assert_document_teacher(uuid) from public, anon, authenticated, service_role;

create or replace function public.create_document(
  p_title text,p_description text default null,p_document_category text default null,p_institution_id uuid default null
)
returns uuid language plpgsql security definer set search_path = '' as $$
declare v_actor uuid:=auth.uid(); v_document_id uuid;
begin
  if v_actor is null then raise exception using errcode='42501',message='Authentication required'; end if;
  if not private.has_role('teacher') then raise exception using errcode='42501',message='Teacher role required'; end if;
  if p_title is null or pg_catalog.btrim(p_title)='' then raise exception using errcode='22023',message='Document title is required'; end if;
  if p_description is not null and pg_catalog.btrim(p_description)='' then raise exception using errcode='22023',message='Description cannot be blank'; end if;
  if p_document_category is not null and pg_catalog.btrim(p_document_category)='' then raise exception using errcode='22023',message='Document category cannot be blank'; end if;
  insert into public.documents(owner_user_id,title,description,document_category,institution_id)
    values(v_actor,pg_catalog.btrim(p_title),nullif(pg_catalog.btrim(p_description),''),
      nullif(pg_catalog.btrim(p_document_category),''),p_institution_id)
    returning id into v_document_id;
  return v_document_id;
end;
$$;
revoke all on function public.create_document(text,text,text,uuid) from public, anon, service_role;
grant execute on function public.create_document(text,text,text,uuid) to authenticated;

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
begin
  v_actor:=private.assert_document_teacher(p_document_id);
  if p_version_id is null then raise exception using errcode='22004',message='Version ID is required'; end if;
  if p_original_filename is null or pg_catalog.btrim(p_original_filename)='' or pg_catalog.char_length(p_original_filename)>255 then
    raise exception using errcode='22023',message='A valid original filename is required';
  end if;
  if p_file_size_bytes is null or p_file_size_bytes<=0 then raise exception using errcode='22023',message='File size must be positive'; end if;
  if v_checksum is null or v_checksum !~ '^[0-9a-f]{64}$' then raise exception using errcode='22023',message='A valid SHA-256 checksum is required'; end if;
  if not coalesce((
    (v_extension='pdf' and v_mime='application/pdf')
    or (v_extension='docx' and v_mime='application/vnd.openxmlformats-officedocument.wordprocessingml.document')
    or (v_extension='pptx' and v_mime='application/vnd.openxmlformats-officedocument.presentationml.presentation')
    or (v_extension='txt' and v_mime='text/plain')
  ),false) then raise exception using errcode='22023',message='File type is not supported or MIME and extension do not match'; end if;

  select d.archived_at into v_archived_at from public.documents d where d.id=p_document_id for update;
  if v_archived_at is not null then raise exception using errcode='23514',message='Archived documents cannot receive new versions'; end if;
  select coalesce(pg_catalog.max(v.version_number),0)+1 into v_version_number
    from public.document_versions v where v.document_id=p_document_id;

  -- Current-version switch and insert are one transaction under the parent-document row lock.
  update public.document_versions set is_current=false
    where document_id=p_document_id and is_current;
  insert into public.document_versions(
    id,document_id,version_number,original_filename,mime_type,file_extension,file_size_bytes,
    storage_bucket,storage_path,sha256_checksum,uploaded_by,status,is_current
  ) values(
    p_version_id,p_document_id,v_version_number,pg_catalog.btrim(p_original_filename),v_mime,v_extension,p_file_size_bytes,
    'edueval-documents-private',v_actor::text||'/'||p_document_id::text||'/'||p_version_id::text||'/source',
    v_checksum,v_actor,'available',true
  );
  return v_version_number;
end;
$$;
revoke all on function public.register_document_version(uuid,uuid,text,text,text,bigint,text) from public, anon, service_role;
grant execute on function public.register_document_version(uuid,uuid,text,text,text,bigint,text) to authenticated;

create or replace function public.create_document_processing_job(
  p_document_version_id uuid,p_processing_type text,p_idempotency_key uuid,p_metadata jsonb default '{}'::jsonb
)
returns uuid language plpgsql security definer set search_path = '' as $$
declare
  v_actor uuid:=auth.uid();
  v_document_id uuid;
  v_status text;
  v_archived_at timestamptz;
  v_job_id uuid;
  v_existing_type text;
  v_existing_metadata jsonb;
  v_existing_requester uuid;
begin
  if v_actor is null then raise exception using errcode='42501',message='Authentication required'; end if;
  if not private.has_role('teacher') then raise exception using errcode='42501',message='Teacher role required'; end if;
  if p_processing_type is null or pg_catalog.btrim(p_processing_type)='' then raise exception using errcode='22023',message='Processing type is required'; end if;
  if p_idempotency_key is null then raise exception using errcode='22004',message='Idempotency key is required'; end if;
  if p_metadata is null or pg_catalog.jsonb_typeof(p_metadata)<>'object' then raise exception using errcode='22023',message='Job metadata must be a JSON object'; end if;
  select v.document_id,v.status into v_document_id,v_status
    from public.document_versions v where v.id=p_document_version_id;
  if not found or v_status<>'available' then raise exception using errcode='23503',message='Available document version not found'; end if;
  perform private.assert_document_teacher(v_document_id);
  select d.archived_at into v_archived_at from public.documents d where d.id=v_document_id for update;
  if v_archived_at is not null then
    raise exception using errcode='23514',message='Archived document cannot receive a processing job';
  end if;
  insert into public.document_processing_jobs(document_version_id,processing_type,requested_by,idempotency_key,metadata)
    values(p_document_version_id,pg_catalog.btrim(p_processing_type),v_actor,p_idempotency_key,p_metadata)
    on conflict(document_version_id,idempotency_key) do nothing returning id into v_job_id;
  if v_job_id is null then
    select j.id,j.processing_type,j.metadata,j.requested_by into v_job_id,v_existing_type,v_existing_metadata,v_existing_requester
      from public.document_processing_jobs j where j.document_version_id=p_document_version_id
        and j.idempotency_key=p_idempotency_key for update;
    if v_existing_type<>pg_catalog.btrim(p_processing_type) or v_existing_metadata<>p_metadata or v_existing_requester<>v_actor then
      raise exception using errcode='23505',message='Idempotency key was already used for a different processing request';
    end if;
  end if;
  return v_job_id;
end;
$$;
revoke all on function public.create_document_processing_job(uuid,text,uuid,jsonb) from public, anon, service_role;
grant execute on function public.create_document_processing_job(uuid,text,uuid,jsonb) to authenticated;

create or replace function public.start_document_processing_attempt(p_processing_job_id uuid,p_processor_version text default null)
returns uuid language plpgsql security definer set search_path = '' as $$
declare
  v_actor uuid:=auth.uid();
  v_job public.document_processing_jobs%rowtype;
  v_attempt_number integer;
  v_attempt_id uuid:=gen_random_uuid();
  v_is_worker boolean:=(auth.role()='service_role');
begin
  select j.* into v_job from public.document_processing_jobs j where j.id=p_processing_job_id for update;
  if not found then raise exception using errcode='P0002',message='Processing job not found'; end if;
  if not v_is_worker then
    if v_actor is null then raise exception using errcode='42501',message='Authentication required'; end if;
    if not private.has_role('teacher') then raise exception using errcode='42501',message='Teacher role required'; end if;
    perform private.assert_document_teacher((select v.document_id from public.document_versions v where v.id=v_job.document_version_id));
  end if;
  if v_job.status not in ('pending','failed') then raise exception using errcode='55000',message='Processing job is not eligible for another attempt'; end if;
  select coalesce(pg_catalog.max(a.attempt_number),0)+1 into v_attempt_number
    from public.document_processing_attempts a where a.processing_job_id=p_processing_job_id;
  insert into public.document_processing_attempts(id,processing_job_id,document_version_id,attempt_number,status,processor_version)
    values(v_attempt_id,p_processing_job_id,v_job.document_version_id,v_attempt_number,'processing',nullif(pg_catalog.btrim(p_processor_version),''));
  update public.document_processing_jobs set status='processing',updated_at=pg_catalog.now(),completed_at=null
    where id=p_processing_job_id;
  return v_attempt_id;
end;
$$;
revoke all on function public.start_document_processing_attempt(uuid,text) from public, anon, authenticated;
grant execute on function public.start_document_processing_attempt(uuid,text) to service_role;

create or replace function public.finish_document_processing_attempt(
  p_processing_attempt_id uuid,p_status text,p_error_code text default null,p_error_message text default null,
  p_result_metadata jsonb default '{}'::jsonb
)
returns void language plpgsql security definer set search_path = '' as $$
declare
  v_attempt public.document_processing_attempts%rowtype;
  v_is_worker boolean:=(auth.role()='service_role');
  v_actor uuid:=auth.uid();
begin
  if not v_is_worker then raise exception using errcode='42501',message='Processing worker authorization required'; end if;
  if p_status is null or p_status not in ('completed','failed') then raise exception using errcode='22023',message='Attempt status must be completed or failed'; end if;
  if p_result_metadata is null or pg_catalog.jsonb_typeof(p_result_metadata)<>'object' then
    raise exception using errcode='22023',message='Attempt result metadata must be a JSON object';
  end if;
  select a.* into v_attempt from public.document_processing_attempts a
    where a.id=p_processing_attempt_id for update;
  if not found then raise exception using errcode='P0002',message='Processing attempt not found'; end if;
  if v_attempt.status<>'processing' then raise exception using errcode='55000',message='Completed processing attempts are immutable'; end if;
  update public.document_processing_attempts set status=p_status,completed_at=pg_catalog.now(),
      error_code=nullif(pg_catalog.btrim(p_error_code),''),error_message=nullif(pg_catalog.btrim(p_error_message),''),
      result_metadata=p_result_metadata
    where id=p_processing_attempt_id;
  update public.document_processing_jobs set status=p_status,updated_at=pg_catalog.now(),completed_at=pg_catalog.now()
    where id=v_attempt.processing_job_id and status='processing';
  if not found then raise exception using errcode='23514',message='Attempt and processing job states are inconsistent'; end if;
end;
$$;
revoke all on function public.finish_document_processing_attempt(uuid,text,text,text,jsonb) from public, anon, authenticated;
grant execute on function public.finish_document_processing_attempt(uuid,text,text,text,jsonb) to service_role;

create or replace function public.cancel_document_processing_job(p_processing_job_id uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare
  v_actor uuid:=auth.uid();
  v_job public.document_processing_jobs%rowtype;
begin
  select j.* into v_job from public.document_processing_jobs j where j.id=p_processing_job_id for update;
  if not found then raise exception using errcode='P0002',message='Processing job not found'; end if;
  if v_actor is null then raise exception using errcode='42501',message='Authentication required'; end if;
  if not private.has_role('teacher') then raise exception using errcode='42501',message='Teacher role required'; end if;
  perform private.assert_document_teacher((select v.document_id from public.document_versions v where v.id=v_job.document_version_id));
  if v_job.status not in ('pending','processing') then raise exception using errcode='55000',message='Processing job cannot be cancelled in its current state'; end if;
  update public.document_processing_attempts set status='cancelled',completed_at=pg_catalog.now(),error_code='cancelled'
    where processing_job_id=p_processing_job_id and status='processing';
  update public.document_processing_jobs set status='cancelled',updated_at=pg_catalog.now(),completed_at=pg_catalog.now()
    where id=p_processing_job_id;
end;
$$;
revoke all on function public.cancel_document_processing_job(uuid) from public, anon, service_role;
grant execute on function public.cancel_document_processing_job(uuid) to authenticated;

create or replace function public.create_document_segment(
  p_document_version_id uuid,p_processing_attempt_id uuid,p_segment_index integer,p_content text,
  p_page_start integer default null,p_page_end integer default null,p_section_title text default null,
  p_heading_path text[] default null,p_source_metadata jsonb default '{}'::jsonb
)
returns uuid language plpgsql security definer set search_path = '' as $$
declare
  v_segment_id uuid:=gen_random_uuid();
  v_is_worker boolean:=(auth.role()='service_role');
  v_actor uuid:=auth.uid();
  v_document_id uuid;
begin
  if not v_is_worker then raise exception using errcode='42501',message='Processing worker authorization required'; end if;
  if p_source_metadata is null or pg_catalog.jsonb_typeof(p_source_metadata)<>'object' then
    raise exception using errcode='22023',message='Segment source metadata must be a JSON object';
  end if;
  select v.document_id into v_document_id from public.document_versions v where v.id=p_document_version_id;
  if not found then raise exception using errcode='23503',message='Document version not found'; end if;
  if not exists(select 1 from public.document_processing_attempts a
      join public.document_processing_jobs j on j.id=a.processing_job_id and j.document_version_id=a.document_version_id
      where a.id=p_processing_attempt_id and a.document_version_id=p_document_version_id
        and a.status='processing' and j.status='processing') then
    raise exception using errcode='23503',message='Processing attempt does not belong to the supplied document version or is not active';
  end if;
  insert into public.document_segments(id,document_version_id,processing_attempt_id,segment_index,content,
      page_start,page_end,section_title,heading_path,source_metadata)
    values(v_segment_id,p_document_version_id,p_processing_attempt_id,p_segment_index,p_content,
      p_page_start,p_page_end,nullif(pg_catalog.btrim(p_section_title),''),p_heading_path,p_source_metadata);
  return v_segment_id;
end;
$$;
revoke all on function public.create_document_segment(uuid,uuid,integer,text,integer,integer,text,text[],jsonb) from public, anon, authenticated;
grant execute on function public.create_document_segment(uuid,uuid,integer,text,integer,integer,text,text[],jsonb) to service_role;

create or replace function public.archive_document(p_document_id uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare v_actor uuid;
begin
  v_actor:=private.assert_document_teacher(p_document_id);
  update public.documents set archived_at=coalesce(archived_at,pg_catalog.now()),updated_at=pg_catalog.now()
    where id=p_document_id and owner_user_id=v_actor;
end;
$$;
revoke all on function public.archive_document(uuid) from public, anon, service_role;
grant execute on function public.archive_document(uuid) to authenticated;

comment on table public.documents is
  'Personal document library. institution_id is a classification attribute and grants no shared access.';
comment on table public.document_versions is
  'Immutable imported-file metadata. Current means latest successfully registered import, independent of extraction status.';
comment on column public.document_versions.storage_bucket is
  'Reserved for the private edueval-documents-private bucket to be configured in M2-D.3; no bucket is created by M2-D.2.';
comment on table public.document_processing_jobs is
  'Idempotent logical processing requests for a specific immutable document version.';
comment on table public.document_processing_attempts is
  'Append-only execution history. A retry adds an attempt to its job.';
comment on table public.document_segments is
  'Immutable content segments linked by composite FK to the exact version and processing attempt that produced them.';
comment on function public.register_document_version(uuid,uuid,text,text,text,bigint,text) is
  'Registers metadata after the server has successfully stored the object; creates a new current version atomically. Storage verification and policies are deferred to M2-D.3.';


-- ============================================================
-- M2-D.2 CORRECTIONS
-- Renforcement des verrous et de l'immuabilité des tentatives
-- ============================================================

-- 1. Historique des tentatives : seule la transition
-- processing -> completed / failed / cancelled est autorisée.
create or replace function private.guard_document_attempt_immutability()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if tg_op = 'DELETE' then
    raise exception using
      errcode = '23514',
      message = 'Processing attempts are retained as history';
  end if;

  if old.status <> 'processing' then
    raise exception using
      errcode = '23514',
      message = 'Completed processing attempts are immutable';
  end if;

  if new.status not in ('completed', 'failed', 'cancelled')
     or new.completed_at is null then
    raise exception using
      errcode = '23514',
      message = 'Invalid processing attempt state transition';
  end if;

  if (pg_catalog.to_jsonb(new)
        - array['status', 'completed_at', 'error_code',
                'error_message', 'result_metadata'])
     is distinct from
     (pg_catalog.to_jsonb(old)
        - array['status', 'completed_at', 'error_code',
                'error_message', 'result_metadata']) then
    raise exception using
      errcode = '23514',
      message = 'Processing attempt identity and execution data are immutable';
  end if;

  return new;
end;
$$;


-- 2. Démarrage d'une tentative :
-- verrouiller d'abord le document, puis le job.
-- Un document archivé ne peut plus être traité.
create or replace function public.start_document_processing_attempt(
  p_processing_job_id uuid,
  p_processor_version text default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_document_id uuid;
  v_archived_at timestamptz;
  v_job public.document_processing_jobs%rowtype;
  v_attempt_number integer;
  v_attempt_id uuid := gen_random_uuid();
  v_is_worker boolean := (auth.role() = 'service_role');
begin
  select v.document_id
    into v_document_id
    from public.document_processing_jobs j
    join public.document_versions v on v.id = j.document_version_id
   where j.id = p_processing_job_id;

  if not found then
    raise exception using errcode = 'P0002',
      message = 'Processing job not found';
  end if;

  select d.archived_at
    into v_archived_at
    from public.documents d
   where d.id = v_document_id
   for update;

  if not found then
    raise exception using errcode = 'P0002',
      message = 'Document not found';
  end if;

  if v_archived_at is not null then
    raise exception using errcode = '55000',
      message = 'Archived documents cannot be processed';
  end if;

  select j.*
    into v_job
    from public.document_processing_jobs j
   where j.id = p_processing_job_id
   for update;

  if not found then
    raise exception using errcode = 'P0002',
      message = 'Processing job not found';
  end if;

  if not v_is_worker then
    if v_actor is null then
      raise exception using errcode = '42501',
        message = 'Authentication required';
    end if;

    if not private.has_role('teacher') then
      raise exception using errcode = '42501',
        message = 'Teacher role required';
    end if;

    perform private.assert_document_teacher(v_document_id);
  end if;

  if v_job.status not in ('pending', 'failed') then
    raise exception using errcode = '55000',
      message = 'Processing job is not eligible for another attempt';
  end if;

  select coalesce(pg_catalog.max(a.attempt_number), 0) + 1
    into v_attempt_number
    from public.document_processing_attempts a
   where a.processing_job_id = p_processing_job_id;

  insert into public.document_processing_attempts(
    id, processing_job_id, document_version_id,
    attempt_number, status, processor_version
  )
  values (
    v_attempt_id, p_processing_job_id, v_job.document_version_id,
    v_attempt_number, 'processing',
    nullif(pg_catalog.btrim(p_processor_version), '')
  );

  update public.document_processing_jobs
     set status = 'processing',
         updated_at = pg_catalog.now(),
         completed_at = null
   where id = p_processing_job_id;

  return v_attempt_id;
end;
$$;


-- 3. Fin de tentative :
-- verrouiller le job avant la tentative, comme dans l'annulation.
create or replace function public.finish_document_processing_attempt(
  p_processing_attempt_id uuid,
  p_status text,
  p_error_code text default null,
  p_error_message text default null,
  p_result_metadata jsonb default '{}'::jsonb
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_attempt public.document_processing_attempts%rowtype;
  v_job_status text;
  v_is_worker boolean := (auth.role() = 'service_role');
begin
  if not v_is_worker then
    raise exception using errcode = '42501',
      message = 'Processing worker authorization required';
  end if;

  if p_status is null or p_status not in ('completed', 'failed') then
    raise exception using errcode = '22023',
      message = 'Attempt status must be completed or failed';
  end if;

  if p_result_metadata is null
     or pg_catalog.jsonb_typeof(p_result_metadata) <> 'object' then
    raise exception using errcode = '22023',
      message = 'Attempt result metadata must be a JSON object';
  end if;

  select j.status
    into v_job_status
    from public.document_processing_jobs j
    join public.document_processing_attempts a
      on a.processing_job_id = j.id
   where a.id = p_processing_attempt_id
   for update of j;

  if not found then
    raise exception using errcode = 'P0002',
      message = 'Processing attempt or job not found';
  end if;

  select a.*
    into v_attempt
    from public.document_processing_attempts a
   where a.id = p_processing_attempt_id
   for update;

  if not found then
    raise exception using errcode = 'P0002',
      message = 'Processing attempt not found';
  end if;

  if v_attempt.status <> 'processing' or v_job_status <> 'processing' then
    raise exception using errcode = '55000',
      message = 'Processing attempt or job is not active';
  end if;

  update public.document_processing_attempts
     set status = p_status,
         completed_at = pg_catalog.now(),
         error_code = nullif(pg_catalog.btrim(p_error_code), ''),
         error_message = nullif(pg_catalog.btrim(p_error_message), ''),
         result_metadata = p_result_metadata
   where id = p_processing_attempt_id;

  update public.document_processing_jobs
     set status = p_status,
         updated_at = pg_catalog.now(),
         completed_at = pg_catalog.now()
   where id = v_attempt.processing_job_id
     and status = 'processing';

  if not found then
    raise exception using errcode = '23514',
      message = 'Attempt and processing job states are inconsistent';
  end if;
end;
$$;


-- 4. Création de segments :
-- verrouiller le job puis la tentative avant l'insertion.
-- La clôture ou l'annulation ne peut donc pas se produire
-- simultanément avec l'ajout d'un segment.
create or replace function public.create_document_segment(
  p_document_version_id uuid,
  p_processing_attempt_id uuid,
  p_segment_index integer,
  p_content text,
  p_page_start integer default null,
  p_page_end integer default null,
  p_section_title text default null,
  p_heading_path text[] default null,
  p_source_metadata jsonb default '{}'::jsonb
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_segment_id uuid := gen_random_uuid();
  v_is_worker boolean := (auth.role() = 'service_role');
  v_job_id uuid;
  v_job_status text;
  v_attempt_status text;
begin
  if not v_is_worker then
    raise exception using errcode = '42501',
      message = 'Processing worker authorization required';
  end if;

  if p_source_metadata is null
     or pg_catalog.jsonb_typeof(p_source_metadata) <> 'object' then
    raise exception using errcode = '22023',
      message = 'Segment source metadata must be a JSON object';
  end if;

  select a.processing_job_id
    into v_job_id
    from public.document_processing_attempts a
   where a.id = p_processing_attempt_id
     and a.document_version_id = p_document_version_id;

  if not found then
    raise exception using errcode = '23503',
      message = 'Processing attempt does not belong to the supplied document version';
  end if;

  select j.status
    into v_job_status
    from public.document_processing_jobs j
   where j.id = v_job_id
   for update;

  if not found then
    raise exception using errcode = '23503',
      message = 'Processing job not found';
  end if;

  select a.status
    into v_attempt_status
    from public.document_processing_attempts a
   where a.id = p_processing_attempt_id
   for update;

  if not found
     or v_attempt_status <> 'processing'
     or v_job_status <> 'processing' then
    raise exception using errcode = '23503',
      message = 'Processing attempt or job is not active';
  end if;

  insert into public.document_segments(
    id, document_version_id, processing_attempt_id,
    segment_index, content, page_start, page_end,
    section_title, heading_path, source_metadata
  )
  values (
    v_segment_id, p_document_version_id, p_processing_attempt_id,
    p_segment_index, p_content, p_page_start, p_page_end,
    nullif(pg_catalog.btrim(p_section_title), ''),
    p_heading_path, p_source_metadata
  );

  return v_segment_id;
end;
$$;



commit;
