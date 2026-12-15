-- M2-D.3 corrective follow-up: protect terminal states and repair reconciliation outcomes.
-- This migration intentionally leaves the two existing M2-D.3 migrations unchanged.
begin;

-- 1. manual_review is terminal for client-side uncertainty reporting.
create or replace function public.mark_document_storage_uncertain(p_version_id uuid,p_error_code text)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_actor uuid:=auth.uid();
  v_state text;
begin
  if v_actor is null then
    raise exception using errcode='42501',message='Authentication required';
  end if;
  if p_error_code is null or p_error_code !~ '^[a-z0-9_]{1,64}$' then
    raise exception using errcode='22023',message='Invalid error classification';
  end if;

  select o.state into v_state
  from public.document_storage_operations o
  where o.version_id=p_version_id and o.owner_user_id=v_actor
  for update;

  if not found then
    raise exception using errcode='42501',message='Storage operation not found';
  end if;

  if v_state in ('registered','cleanup_pending','compensated','manual_review') then
    return v_state;
  end if;

  update public.document_storage_operations
  set state='uncertain',
      last_error_code=p_error_code,
      last_attempt_at=pg_catalog.now(),
      attempt_count=attempt_count+1,
      updated_at=pg_catalog.now()
  where version_id=p_version_id;

  return 'uncertain';
end;
$$;

revoke all on function public.mark_document_storage_uncertain(uuid,text)
  from public, anon, service_role;
grant execute on function public.mark_document_storage_uncertain(uuid,text)
  to authenticated;


-- 2. A pre-existing document version is authoritative. Repair the durable
-- operation ledger before reporting registered.
create or replace function public.finish_document_storage_cleanup(p_version_id uuid)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_actor uuid:=auth.uid();
  v_operation public.document_storage_operations%rowtype;
  v_registered_version_number integer;
begin
  if v_actor is null then
    raise exception using errcode='42501',message='Authentication required';
  end if;

  select o.* into v_operation
  from public.document_storage_operations o
  where o.version_id=p_version_id and o.owner_user_id=v_actor
  for update;

  if not found then
    raise exception using errcode='42501',message='Storage operation not found';
  end if;

  select v.version_number into v_registered_version_number
  from public.document_versions v
  where v.id=p_version_id
    and v.document_id=v_operation.document_id;

  if found then
    update public.document_storage_operations
    set state='registered',
        version_number=v_registered_version_number,
        last_error_code=null,
        updated_at=pg_catalog.now()
    where version_id=p_version_id;

    return 'registered';
  end if;

  if v_operation.state<>'cleanup_pending' then
    raise exception using errcode='55000',message='Storage cleanup is not authorized';
  end if;

  if exists(
    select 1
    from storage.objects s
    where s.bucket_id=v_operation.storage_bucket
      and s.name=v_operation.storage_path
  ) then
    raise exception using errcode='55000',message='Storage object still exists';
  end if;

  update public.document_storage_operations
  set state='compensated',
      version_number=null,
      last_error_code=null,
      updated_at=pg_catalog.now()
  where version_id=p_version_id;

  return 'compensated';
end;
$$;

revoke all on function public.finish_document_storage_cleanup(uuid)
  from public, anon, service_role;
grant execute on function public.finish_document_storage_cleanup(uuid)
  to authenticated;


-- 3. A registered operation without its corresponding version is inconsistent.
-- Fail closed and require manual review; never return a false registered result.
create or replace function public.prepare_document_storage_cleanup(p_version_id uuid)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_actor uuid:=auth.uid();
  v_operation public.document_storage_operations%rowtype;
  v_registered_version_number integer;
begin
  if v_actor is null then
    raise exception using errcode='42501',message='Authentication required';
  end if;

  select o.* into v_operation
  from public.document_storage_operations o
  where o.version_id=p_version_id and o.owner_user_id=v_actor
  for update;

  if not found then
    raise exception using errcode='42501',message='Storage operation not found';
  end if;

  select v.version_number into v_registered_version_number
  from public.document_versions v
  where v.id=p_version_id
    and v.document_id=v_operation.document_id;

  if found then
    update public.document_storage_operations
    set state='registered',
        version_number=v_registered_version_number,
        last_error_code=null,
        updated_at=pg_catalog.now()
    where version_id=p_version_id;

    return 'registered';
  end if;

  if v_operation.state='registered' then
    update public.document_storage_operations
    set state='manual_review',
        version_number=null,
        last_error_code='registered_metadata_missing',
        updated_at=pg_catalog.now()
    where version_id=p_version_id;

    return 'manual_review';
  end if;

  if v_operation.state in ('compensated','manual_review') then
    return v_operation.state;
  end if;

  update public.document_storage_operations
  set state='cleanup_pending',
      version_number=null,
      updated_at=pg_catalog.now(),
      last_attempt_at=pg_catalog.now(),
      attempt_count=attempt_count+1
  where version_id=p_version_id;

  return 'cleanup_pending';
end;
$$;

revoke all on function public.prepare_document_storage_cleanup(uuid)
  from public, anon, service_role;
grant execute on function public.prepare_document_storage_cleanup(uuid)
  to authenticated;


-- 4. Serialize orphan-candidate registration by path and return the persisted
-- state when a terminal candidate already exists.
create or replace function public.record_document_storage_orphan_candidate(
  p_storage_path text,
  p_object_created_at timestamptz
)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_existing_state text;
begin
  if auth.role()<>'service_role' then
    raise exception using errcode='42501',message='Reconciliation worker authorization required';
  end if;

  if p_storage_path is null
     or p_storage_path !~ '^[0-9a-f-]{36}/[0-9a-f-]{36}/[0-9a-f-]{36}/source$'
     or p_object_created_at is null then
    raise exception using errcode='22023',message='Invalid orphan candidate';
  end if;

  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(p_storage_path,0)
  );

  if exists(
    select 1
    from public.document_versions v
    where v.storage_bucket='edueval-documents-private'
      and v.storage_path=p_storage_path
  ) or exists(
    select 1
    from public.document_storage_operations o
    where o.storage_bucket='edueval-documents-private'
      and o.storage_path=p_storage_path
  ) then
    return 'referenced';
  end if;

  select c.state into v_existing_state
  from public.document_storage_orphan_candidates c
  where c.storage_bucket='edueval-documents-private'
    and c.storage_path=p_storage_path
  for update;

  if found then
    if v_existing_state in ('candidate','cleanup_pending') then
      update public.document_storage_orphan_candidates
      set last_seen_at=pg_catalog.now()
      where storage_bucket='edueval-documents-private'
        and storage_path=p_storage_path;

      return v_existing_state;
    end if;

    return v_existing_state;
  end if;

  insert into public.document_storage_orphan_candidates(
    storage_path,
    object_created_at
  )
  values(
    p_storage_path,
    p_object_created_at
  );

  return 'candidate';
end;
$$;

revoke all on function public.record_document_storage_orphan_candidate(text,timestamptz)
  from public, anon, authenticated;
grant execute on function public.record_document_storage_orphan_candidate(text,timestamptz)
  to service_role;

commit;
