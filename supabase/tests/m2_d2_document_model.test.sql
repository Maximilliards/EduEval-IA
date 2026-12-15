begin;
select plan(67);

create temporary table m2d2_fixtures (
  label text primary key,
  id uuid not null default gen_random_uuid()
) on commit drop;

insert into pg_temp.m2d2_fixtures(label) values
  ('teacher_a'),('teacher_b'),('system_admin'),('member_without_teacher'),
  ('institution_a'),('version_1'),('version_2'),('version_3'),('job_main'),('job_cancel'),
  ('attempt_1'),('attempt_2'),('attempt_other'),('segment_1'),('segment_2');

grant select on table pg_temp.m2d2_fixtures to authenticated,service_role;

insert into auth.users(id,aud,role,email,encrypted_password,raw_app_meta_data,raw_user_meta_data)
select id,'authenticated','authenticated','m2d2-'||label||'-'||pg_catalog.replace(id::text,'-','')||'@example.test','','{}','{}'
from pg_temp.m2d2_fixtures
where label in ('teacher_a','teacher_b','system_admin','member_without_teacher');

insert into public.user_roles(user_id,role_code)
select id,'teacher'
from pg_temp.m2d2_fixtures
where label in ('teacher_a','teacher_b');

insert into public.user_roles(user_id,role_code)
select id,'system_admin'
from pg_temp.m2d2_fixtures
where label='system_admin';

insert into public.institutions(id,name,kind,status)
select id,'M2-D2 Test Institution','university','active'
from pg_temp.m2d2_fixtures
where label='institution_a';

insert into public.user_institutions(user_id,institution_id)
select u.id,i.id
from pg_temp.m2d2_fixtures u
cross join pg_temp.m2d2_fixtures i
where u.label='teacher_b' and i.label='institution_a';


-- 1. Structure des tables et colonnes

select has_table('public','documents','personal documents table exists');
select has_table('public','document_versions','immutable document versions table exists');
select has_table('public','document_processing_jobs','logical processing jobs table exists');
select has_table('public','document_processing_attempts','processing attempt history table exists');
select has_table('public','document_segments','versioned source segments table exists');

select has_column('public','document_versions','is_current','current version flag exists');
select has_column('public','document_versions','sha256_checksum','SHA-256 checksum exists');
select has_column('public','document_processing_jobs','idempotency_key','idempotency key exists');
select has_column('public','document_processing_attempts','attempt_number','attempt number exists');
select has_column('public','document_segments','processing_attempt_id','processing attempt reference exists');


-- 2. RLS et privilÃ¨ges

select is(
  (
    select count(*)::integer
    from pg_catalog.pg_class c
    join pg_catalog.pg_namespace n on n.oid=c.relnamespace
    where n.nspname='public'
      and c.relname in (
        'documents',
        'document_versions',
        'document_processing_jobs',
        'document_processing_attempts',
        'document_segments'
      )
      and c.relrowsecurity
  ),
  5,
  'RLS is enabled on all five documentary tables'
);

select is(
  (
    select bool_and(
      not has_table_privilege('anon',t,'SELECT')
      and not has_table_privilege('service_role',t,'SELECT')
      and not has_table_privilege('service_role',t,'INSERT')
      and not has_table_privilege('service_role',t,'UPDATE')
      and not has_table_privilege('service_role',t,'DELETE')
    )
    from unnest(array[
      'public.documents',
      'public.document_versions',
      'public.document_processing_jobs',
      'public.document_processing_attempts',
      'public.document_segments'
    ]) as x(t)
  ),
  true,
  'anon cannot read and service_role has no direct table privileges'
);

select is(
  (
    select bool_and(
      not has_table_privilege('authenticated',t,'INSERT')
      and not has_table_privilege('authenticated',t,'DELETE')
      and (t='public.documents' or not has_table_privilege('authenticated',t,'UPDATE'))
    )
    from unnest(array[
      'public.documents',
      'public.document_versions',
      'public.document_processing_jobs',
      'public.document_processing_attempts',
      'public.document_segments'
    ]) as x(t)
  ),
  true,
  'authenticated writes only approved document metadata directly'
);

select is(
  (
    select bool_and(
      has_column_privilege('authenticated','public.documents',column_name,'UPDATE')
    )
    from unnest(array[
      'title',
      'description',
      'document_category',
      'institution_id'
    ]) as x(column_name)
  ),
  true,
  'authenticated can update approved document metadata columns'
);


-- 3. PrivilÃ¨ges des fonctions RPC

select is(
  (
    select bool_and(has_function_privilege('authenticated',f::regprocedure,'EXECUTE'))
    from unnest(array[
      'public.create_document(text,text,text,uuid)',
      'public.register_document_version(uuid,uuid,text,text,text,bigint,text)',
      'public.create_document_processing_job(uuid,text,uuid,jsonb)',
      'public.cancel_document_processing_job(uuid)',
      'public.archive_document(uuid)'
    ]) as x(f)
  ),
  true,
  'authenticated can execute owner-scoped document operations'
);

select is(
  (
    select bool_and(not has_function_privilege('authenticated',f::regprocedure,'EXECUTE'))
    from unnest(array[
      'public.start_document_processing_attempt(uuid,text)',
      'public.finish_document_processing_attempt(uuid,text,text,text,jsonb)',
      'public.create_document_segment(uuid,uuid,integer,text,integer,integer,text,text[],jsonb)'
    ]) as x(f)
  ),
  true,
  'authenticated cannot forge worker attempts or segments'
);

select is(
  (
    select bool_and(has_function_privilege('service_role',f::regprocedure,'EXECUTE'))
    from unnest(array[
      'public.start_document_processing_attempt(uuid,text)',
      'public.finish_document_processing_attempt(uuid,text,text,text,jsonb)',
      'public.create_document_segment(uuid,uuid,integer,text,integer,integer,text,text[],jsonb)'
    ]) as x(f)
  ),
  true,
  'service_role receives only the narrow worker RPC surface'
);

select is(
  (
    select bool_and(not has_function_privilege('anon',f::regprocedure,'EXECUTE'))
    from unnest(array[
      'public.create_document(text,text,text,uuid)',
      'public.register_document_version(uuid,uuid,text,text,text,bigint,text)',
      'public.create_document_processing_job(uuid,text,uuid,jsonb)',
      'public.start_document_processing_attempt(uuid,text)',
      'public.finish_document_processing_attempt(uuid,text,text,text,jsonb)',
      'public.create_document_segment(uuid,uuid,integer,text,integer,integer,text,text[],jsonb)',
      'public.cancel_document_processing_job(uuid)',
      'public.archive_document(uuid)'
    ]) as x(f)
  ),
  true,
  'anon cannot execute document RPCs'
);


-- 4. CrÃ©ation du document et contrÃ´le du propriÃ©taire

set local role authenticated;

select set_config('request.jwt.claim.role','authenticated',true);

select set_config(
  'request.jwt.claim.sub',
  (select id::text from pg_temp.m2d2_fixtures where label='teacher_a'),
  true
);

select set_config(
  'test.m2d2.document_id',
  public.create_document(
    'Database fundamentals',
    'Personal lecture notes',
    'course',
    (select id from pg_temp.m2d2_fixtures where label='institution_a')
  )::text,
  true
);

select is(
  (
    select owner_user_id
    from public.documents
    where id=current_setting('test.m2d2.document_id')::uuid
  ),
  (select id from pg_temp.m2d2_fixtures where label='teacher_a'),
  'document owner is derived from the authenticated identity'
);

select lives_ok(
  format(
    'update public.documents set title=%L where id=%L::uuid',
    'Database fundamentals revised',
    current_setting('test.m2d2.document_id')
  ),
  'owner may update document metadata'
);

select is(
  (
    select title
    from public.documents
    where id=current_setting('test.m2d2.document_id')::uuid
  ),
  'Database fundamentals revised',
  'metadata update preserves the logical document'
);

select set_config(
  'request.jwt.claim.sub',
  (select id::text from pg_temp.m2d2_fixtures where label='member_without_teacher'),
  true
);

select throws_ok(
  $$select public.create_document('No teacher role',null,null,null)$$,
  '42501',
  'Teacher role required',
  'an authenticated account without teacher role cannot create a library document'
);

select set_config(
  'request.jwt.claim.sub',
  (select id::text from pg_temp.m2d2_fixtures where label='teacher_a'),
  true
);


-- 5. Enregistrement des versions documentaires
-- Le tÃ©lÃ©versement physique et son registre sont hors pÃ©rimÃ¨tre M2-D.2.

select is(
  public.register_document_version(
    current_setting('test.m2d2.document_id')::uuid,
    (select id from pg_temp.m2d2_fixtures where label='version_1'),
    'lecture.pdf',
    'application/pdf',
    'pdf',
    1200,
    repeat('a',64)
  ),
  1,
  'first successful registration receives version number one'
);

select is(
  (
    select count(*)::integer
    from public.document_versions
    where document_id=current_setting('test.m2d2.document_id')::uuid
      and is_current
      and version_number=1
  ),
  1,
  'first imported version becomes current'
);

select is(
  (
    select count(*)::integer
    from public.document_versions
    where id=(select id from pg_temp.m2d2_fixtures where label='version_1')
      and storage_bucket='edueval-documents-private'
      and storage_path=
        (select id::text from pg_temp.m2d2_fixtures where label='teacher_a')
        ||'/'||current_setting('test.m2d2.document_id')
        ||'/'||(select id::text from pg_temp.m2d2_fixtures where label='version_1')
        ||'/source'
  ),
  1,
  'bucket and object path are fixed by the database function'
);

select is(
  public.register_document_version(
    current_setting('test.m2d2.document_id')::uuid,
    (select id from pg_temp.m2d2_fixtures where label='version_2'),
    'lecture-v2.docx',
    'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
    'docx',
    2200,
    repeat('b',64)
  ),
  2,
  'second successful registration increments the version number'
);

select is(
  (
    select count(*)::integer
    from public.document_versions
    where document_id=current_setting('test.m2d2.document_id')::uuid
      and is_current
  ),
  1,
  'exactly one current version remains after registration'
);

select is(
  (
    select is_current
    from public.document_versions
    where id=(select id from pg_temp.m2d2_fixtures where label='version_2')
  ),
  true,
  'new successful import atomically becomes current'
);

select is(
  (
    select is_current
    from public.document_versions
    where id=(select id from pg_temp.m2d2_fixtures where label='version_1')
  ),
  false,
  'previous version remains stored but is no longer current'
);


-- 6. CrÃ©ation et idempotence des jobs de traitement

select set_config(
  'test.m2d2.job_id',
  public.create_document_processing_job(
    (select id from pg_temp.m2d2_fixtures where label='version_2'),
    'text_extraction',
    (select id from pg_temp.m2d2_fixtures where label='job_main'),
    '{}'::jsonb
  )::text,
  true
);

select is(
  (
    select status
    from public.document_processing_jobs
    where id=current_setting('test.m2d2.job_id')::uuid
  ),
  'pending',
  'job starts pending for the exact version'
);

select is(
  public.create_document_processing_job(
    (select id from pg_temp.m2d2_fixtures where label='version_2'),
    'text_extraction',
    (select id from pg_temp.m2d2_fixtures where label='job_main'),
    '{}'::jsonb
  ),
  current_setting('test.m2d2.job_id')::uuid,
  'idempotent repeat returns the existing logical job'
);

select throws_ok(
  format(
    'select public.create_document_processing_job(%L::uuid,%L,%L::uuid,%L::jsonb)',
    (select id from pg_temp.m2d2_fixtures where label='version_2'),
    'ocr',
    (select id from pg_temp.m2d2_fixtures where label='job_main'),
    '{}'
  ),
  '23505',
  'Idempotency key was already used for a different processing request',
  'idempotency key cannot be reused for a different job'
);

select set_config(
  'test.m2d2.cancel_job_id',
  public.create_document_processing_job(
    (select id from pg_temp.m2d2_fixtures where label='version_1'),
    'segmentation',
    (select id from pg_temp.m2d2_fixtures where label='job_cancel'),
    '{}'::jsonb
  )::text,
  true
);

select lives_ok(
  format(
    'select public.cancel_document_processing_job(%L::uuid)',
    current_setting('test.m2d2.cancel_job_id')
  ),
  'owner can cancel a pending job'
);

select is(
  (
    select status
    from public.document_processing_jobs
    where id=current_setting('test.m2d2.cancel_job_id')::uuid
  ),
  'cancelled',
  'cancellation transition is recorded on the job'
);


-- 7. Tentatives de traitement et segments (worker)

set local role service_role;

select set_config('request.jwt.claim.role','service_role',true);
select set_config('request.jwt.claim.sub','',true);

select set_config(
  'test.m2d2.attempt_1',
  public.start_document_processing_attempt(
    current_setting('test.m2d2.job_id')::uuid,
    'extractor-1'
  )::text,
  true
);

reset role;

select is(
  (
    select status
    from public.document_processing_jobs
    where id=current_setting('test.m2d2.job_id')::uuid
  ),
  'processing',
  'starting an attempt and job transition are atomic'
);

set local role service_role;

select set_config('request.jwt.claim.role','service_role',true);
select set_config('request.jwt.claim.sub','',true);

select throws_ok(
  format(
    'select public.start_document_processing_attempt(%L::uuid,%L)',
    current_setting('test.m2d2.job_id'),
    'extractor-1'
  ),
  '55000',
  'Processing job is not eligible for another attempt',
  'a second attempt is refused while one is active'
);

select set_config(
  'test.m2d2.segment_1',
  public.create_document_segment(
    (select id from pg_temp.m2d2_fixtures where label='version_2'),
    current_setting('test.m2d2.attempt_1')::uuid,
    0,
    'Extracted paragraph',
    1,
    1,
    'Introduction',
    array['Chapter 1','Introduction'],
    '{}'::jsonb
  )::text,
  true
);

select throws_ok(
  format(
    'select public.create_document_segment(%L::uuid,%L::uuid,1,%L)',
    (select id from pg_temp.m2d2_fixtures where label='version_1'),
    current_setting('test.m2d2.attempt_1'),
    'Wrong version passage'
  ),
  '23503',
  'Processing attempt does not belong to the supplied document version',
  'worker cannot attach an attempt to another version'
);

select lives_ok(
  format(
    'select public.finish_document_processing_attempt(%L::uuid,%L,%L,%L,%L::jsonb)',
    current_setting('test.m2d2.attempt_1'),
    'failed',
    'extract_failed',
    'Text extraction failed',
    '{}'
  ),
  'worker closes an attempt as failed'
);

reset role;

select is(
  (
    select j.status||':'||a.status
    from public.document_processing_jobs j
    join public.document_processing_attempts a on a.processing_job_id=j.id
    where j.id=current_setting('test.m2d2.job_id')::uuid
      and a.id=current_setting('test.m2d2.attempt_1')::uuid
  ),
  'failed:failed',
  'job and failed attempt states stay coherent'
);

select is(
  (
    select is_current
    from public.document_versions
    where id=(select id from pg_temp.m2d2_fixtures where label='version_2')
  ),
  true,
  'extraction failure does not change the current imported version'
);

set local role service_role;

select set_config('request.jwt.claim.role','service_role',true);
select set_config('request.jwt.claim.sub','',true);

select set_config(
  'test.m2d2.attempt_2',
  public.start_document_processing_attempt(
    current_setting('test.m2d2.job_id')::uuid,
    'extractor-2'
  )::text,
  true
);

reset role;

select is(
  (
    select attempt_number
    from public.document_processing_attempts
    where id=current_setting('test.m2d2.attempt_2')::uuid
  ),
  2,
  'retry increments the attempt number within the same job'
);

select is(
  (
    select count(*)::integer
    from public.document_processing_attempts
    where processing_job_id=current_setting('test.m2d2.job_id')::uuid
  ),
  2,
  'previous attempt remains in history after retry'
);

set local role service_role;

select set_config('request.jwt.claim.role','service_role',true);
select set_config('request.jwt.claim.sub','',true);

select set_config(
  'test.m2d2.segment_2',
  public.create_document_segment(
    (select id from pg_temp.m2d2_fixtures where label='version_2'),
    current_setting('test.m2d2.attempt_2')::uuid,
    0,
    'Validated source paragraph',
    1,
    2,
    'Introduction',
    array['Chapter 1','Introduction'],
    '{}'::jsonb
  )::text,
  true
);

select lives_ok(
  format(
    'select public.finish_document_processing_attempt(%L::uuid,%L,null,null,%L::jsonb)',
    current_setting('test.m2d2.attempt_2'),
    'completed',
    '{"segment_count":1}'
  ),
  'worker closes the retry as completed'
);

reset role;

select is(
  (
    select j.status||':'||a.status
    from public.document_processing_jobs j
    join public.document_processing_attempts a on a.processing_job_id=j.id
    where j.id=current_setting('test.m2d2.job_id')::uuid
      and a.id=current_setting('test.m2d2.attempt_2')::uuid
  ),
  'completed:completed',
  'completed job and latest attempt agree'
);

-- 8. ImmutabilitÃ© et contraintes d'intÃ©gritÃ©

reset role;

select throws_ok(
  format(
    'update public.document_versions set original_filename=%L where id=%L::uuid',
    'tampered.pdf',
    (select id from pg_temp.m2d2_fixtures where label='version_2')
  ),
  '23514',
  'Document version metadata is immutable',
  'imported version metadata cannot be rewritten'
);

select throws_ok(
  format(
    'delete from public.document_versions where id=%L::uuid',
    (select id from pg_temp.m2d2_fixtures where label='version_2')
  ),
  '23514',
  'Document versions are retained; physical purge requires a controlled process',
  'document version cannot be physically deleted through an ordinary operation'
);

select throws_ok(
  format(
    'update public.document_processing_attempts set result_metadata=%L::jsonb where id=%L::uuid',
    '{"tampered":true}',
    current_setting('test.m2d2.attempt_2')
  ),
  '23514',
  'Completed processing attempts are immutable',
  'completed attempt cannot be rewritten'
);

select throws_ok(
  format(
    'delete from public.document_segments where id=%L::uuid',
    current_setting('test.m2d2.segment_2')
  ),
  '23514',
  'Document segments are append-only',
  'segment history cannot be physically deleted'
);

select throws_ok(
  format(
    'insert into public.document_processing_attempts(processing_job_id,document_version_id,attempt_number,status,started_at,completed_at) values (%L::uuid,%L::uuid,2,%L,now(),now())',
    current_setting('test.m2d2.job_id'),
    (select id from pg_temp.m2d2_fixtures where label='version_2'),
    'completed'
  ),
  '23505',
  null,
  'attempt numbers are unique within a job'
);

select throws_ok(
  format(
    'insert into public.document_segments(document_version_id,processing_attempt_id,segment_index,content) values (%L::uuid,%L::uuid,99,%L)',
    (select id from pg_temp.m2d2_fixtures where label='version_1'),
    current_setting('test.m2d2.attempt_2'),
    'cross-version segment'
  ),
  '23503',
  null,
  'composite foreign key prevents a segment from referencing another version attempt'
);

select throws_ok(
  format(
    'insert into public.document_segments(document_version_id,processing_attempt_id,segment_index,content) values (%L::uuid,%L::uuid,0,%L)',
    (select id from pg_temp.m2d2_fixtures where label='version_2'),
    current_setting('test.m2d2.attempt_2'),
    'duplicate segment index'
  ),
  '23505',
  null,
  'segment order is unique within a processing attempt'
);

select throws_ok(
  format(
    'insert into public.document_versions(id,document_id,version_number,original_filename,mime_type,file_extension,file_size_bytes,storage_bucket,storage_path,sha256_checksum,uploaded_by,status,is_current) values (%L::uuid,%L::uuid,3,%L,%L,%L,100,%L,%L,%L,%L::uuid,%L,true)',
    (select id from pg_temp.m2d2_fixtures where label='version_3'),
    current_setting('test.m2d2.document_id'),
    'third.pdf',
    'application/pdf',
    'pdf',
    'edueval-documents-private',
    'forbidden/path',
    repeat('d',64),
    (select id from pg_temp.m2d2_fixtures where label='teacher_a'),
    'available'
  ),
  '23505',
  null,
  'database unique index prevents multiple current versions'
);

select throws_ok(
  format(
    'insert into public.document_versions(id,document_id,version_number,original_filename,mime_type,file_extension,file_size_bytes,storage_bucket,storage_path,sha256_checksum,uploaded_by,status,is_current) values (%L::uuid,%L::uuid,2,%L,%L,%L,100,%L,%L,%L,%L::uuid,%L,false)',
    (select id from pg_temp.m2d2_fixtures where label='version_3'),
    current_setting('test.m2d2.document_id'),
    'duplicate.pdf',
    'application/pdf',
    'pdf',
    'edueval-documents-private',
    'duplicate/path',
    repeat('e',64),
    (select id from pg_temp.m2d2_fixtures where label='teacher_a'),
    'available'
  ),
  '23505',
  null,
  'version numbers are unique within a document'
);


-- 9. Isolation des documents entre propriÃ©taires et archivage

set local role authenticated;

select set_config('request.jwt.claim.role','authenticated',true);

select set_config(
  'request.jwt.claim.sub',
  (select id::text from pg_temp.m2d2_fixtures where label='teacher_b'),
  true
);

select is(
  (
    select count(*)::integer
    from public.documents
    where id=current_setting('test.m2d2.document_id')::uuid
  ),
  0,
  'affiliation does not grant access to another teacher document'
);

select is(
  (
    select count(*)::integer
    from public.document_versions
    where document_id=current_setting('test.m2d2.document_id')::uuid
  ),
  0,
  'another teacher cannot read document versions'
);

select is(
  (
    select count(*)::integer
    from public.document_processing_jobs
    where id=current_setting('test.m2d2.job_id')::uuid
  ),
  0,
  'another teacher cannot read processing jobs'
);

select is(
  (
    select count(*)::integer
    from public.document_processing_attempts
    where id=current_setting('test.m2d2.attempt_2')::uuid
  ),
  0,
  'another teacher cannot read processing attempts'
);

select is(
  (
    select count(*)::integer
    from public.document_segments
    where id=current_setting('test.m2d2.segment_2')::uuid
  ),
  0,
  'another teacher cannot read segments'
);

select throws_ok(
  format(
    'select public.register_document_version(%L::uuid,%L::uuid,%L,%L,%L,100,%L)',
    current_setting('test.m2d2.document_id'),
    (select id from pg_temp.m2d2_fixtures where label='version_3'),
    'forbidden.pdf',
    'application/pdf',
    'pdf',
    repeat('f',64)
  ),
  '42501',
  'Document owner access required',
  'affiliated user cannot add a version to another owner document'
);

select set_config(
  'request.jwt.claim.sub',
  (select id::text from pg_temp.m2d2_fixtures where label='system_admin'),
  true
);

select is(
  (
    select count(*)::integer
    from public.documents
    where id=current_setting('test.m2d2.document_id')::uuid
  ),
  0,
  'system administrator role does not grant document content access'
);

select set_config(
  'request.jwt.claim.sub',
  (select id::text from pg_temp.m2d2_fixtures where label='teacher_a'),
  true
);

select lives_ok(
  format(
    'select public.archive_document(%L::uuid)',
    current_setting('test.m2d2.document_id')
  ),
  'owner can archive the logical document'
);

select is(
  (
    select archived_at is not null
    from public.documents
    where id=current_setting('test.m2d2.document_id')::uuid
  ),
  true,
  'archive is a logical document state'
);

select is(
  (
    select count(*)::integer
    from public.document_versions
    where document_id=current_setting('test.m2d2.document_id')::uuid
  ),
  2,
  'archiving preserves all versions'
);

select is(
  (
    select count(*)::integer
    from public.document_segments
    where document_version_id=(select id from pg_temp.m2d2_fixtures where label='version_2')
  ),
  2,
  'archiving preserves source segments and attempt history'
);

select throws_ok(
  format(
    'select public.create_document_processing_job(%L::uuid,%L,%L::uuid,%L::jsonb)',
    (select id from pg_temp.m2d2_fixtures where label='version_2'),
    'new_job',
    (select id from pg_temp.m2d2_fixtures where label='attempt_other'),
    '{}'
  ),
  '23514',
  'Archived document cannot receive a processing job',
  'archived document cannot start new processing'
);

select is(
  (
    select count(*)::integer
    from public.documents
    where id=current_setting('test.m2d2.document_id')::uuid
      and archived_at is not null
  ),
  1,
  'owner retains access to the archived logical document'
);

select is(
  (
    select count(*)::integer
    from public.document_versions
    where document_id=current_setting('test.m2d2.document_id')::uuid
  ),
  2,
  'owner retains access to archived document versions'
);
select * from finish();
rollback;
