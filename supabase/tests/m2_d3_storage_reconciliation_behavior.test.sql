begin;
select plan(34);

create temporary table m2d3_reconciliation_fixture (
  label text primary key,
  id uuid not null default gen_random_uuid()
) on commit drop;
insert into pg_temp.m2d3_reconciliation_fixture(label) values ('teacher'),('document'),('version_1'),('version_2'),('version_orphan');
insert into auth.users(id,aud,role,email,encrypted_password,raw_app_meta_data,raw_user_meta_data)
select id,'authenticated','authenticated','m2d3-reconcile-'||pg_catalog.replace(id::text,'-','')||'@example.test','','{}','{}'
from pg_temp.m2d3_reconciliation_fixture where label='teacher';
insert into public.user_roles(user_id,role_code) select id,'teacher' from pg_temp.m2d3_reconciliation_fixture where label='teacher';
insert into public.documents(id,owner_user_id,title)
select d.id,u.id,'M2-D.3 reconciliation fixture'
from pg_temp.m2d3_reconciliation_fixture d cross join pg_temp.m2d3_reconciliation_fixture u
where d.label='document' and u.label='teacher';

select set_config('request.jwt.claim.role','authenticated',true);
select set_config('request.jwt.claim.sub',(select id::text from pg_temp.m2d3_reconciliation_fixture where label='teacher'),true);
select set_config('test.m2d3.owner',(select id::text from pg_temp.m2d3_reconciliation_fixture where label='teacher'),true);
select set_config('test.m2d3.document',(select id::text from pg_temp.m2d3_reconciliation_fixture where label='document'),true);
select set_config('test.m2d3.version_1',(select id::text from pg_temp.m2d3_reconciliation_fixture where label='version_1'),true);
select set_config('test.m2d3.version_2',(select id::text from pg_temp.m2d3_reconciliation_fixture where label='version_2'),true);
select set_config('test.m2d3.orphan',(select id::text from pg_temp.m2d3_reconciliation_fixture where label='version_orphan'),true);

insert into storage.objects(bucket_id,name,metadata) values
  ('edueval-documents-private',current_setting('test.m2d3.owner')||'/'||current_setting('test.m2d3.document')||'/'||current_setting('test.m2d3.version_1')||'/source','{"size":1200,"mimetype":"application/pdf"}'::jsonb);
select is((select operation_state from public.begin_document_storage_operation(current_setting('test.m2d3.version_1')::uuid,current_setting('test.m2d3.document')::uuid,repeat('1',64),'one.pdf','application/pdf','pdf',1200,repeat('a',64))),'reserved','first idempotent request durably reserves the version before upload');
select is(public.mark_document_storage_uploaded(current_setting('test.m2d3.version_1')::uuid),'uploaded','uploaded object advances the durable operation');
select is((select operation_state from public.begin_document_storage_operation(current_setting('test.m2d3.version_1')::uuid,current_setting('test.m2d3.document')::uuid,repeat('1',64),'one.pdf','application/pdf','pdf',1200,repeat('a',64))),'uploaded','same key and content resumes the existing operation');
select is((select count(*)::integer from public.document_storage_operations where version_id=current_setting('test.m2d3.version_1')::uuid),1,'same key retries do not create duplicate operation rows');
select throws_ok(format('select * from public.begin_document_storage_operation(%L::uuid,%L::uuid,%L,%L,%L,%L,1200,%L)',current_setting('test.m2d3.version_1'),current_setting('test.m2d3.document'),repeat('1',64),'one.pdf','application/pdf','pdf',repeat('b',64)),'23505','Idempotency key was reused with different upload data','same key with different content is refused');
select is(public.register_document_version(current_setting('test.m2d3.document')::uuid,current_setting('test.m2d3.version_1')::uuid,'one.pdf','application/pdf','pdf',1200,repeat('a',64)),1,'first registered upload receives version one');
select is((select operation_state from public.begin_document_storage_operation(current_setting('test.m2d3.version_1')::uuid,current_setting('test.m2d3.document')::uuid,repeat('1',64),'one.pdf','application/pdf','pdf',1200,repeat('a',64))),'registered','retry after SQL commit discovers the committed result');
select is(public.register_document_version(current_setting('test.m2d3.document')::uuid,current_setting('test.m2d3.version_1')::uuid,'one.pdf','application/pdf','pdf',1200,repeat('a',64)),1,'same operation registration is idempotent');
select is((select count(*)::integer from public.document_versions where document_id=current_setting('test.m2d3.document')::uuid),1,'same-key replay does not create another document version');

select is((select operation_state from public.begin_document_storage_operation(current_setting('test.m2d3.version_2')::uuid,current_setting('test.m2d3.document')::uuid,repeat('2',64),'two.pdf','application/pdf','pdf',2200,repeat('c',64))),'reserved','distinct request receives a separate durable operation');
update public.document_storage_operations
set state='uploaded'
where version_id=current_setting('test.m2d3.version_2')::uuid;

select is(
  (select state from public.document_storage_operations
   where version_id=current_setting('test.m2d3.version_2')::uuid),
  'uploaded',
  'test fixture simulates an uploaded operation whose Storage object has disappeared'
);
select is(public.prepare_document_storage_cleanup(current_setting('test.m2d3.version_2')::uuid),'cleanup_pending','confirmed rejected registration can enter locked compensation');
select throws_ok(format('select public.register_document_version(%L::uuid,%L::uuid,%L,%L,%L,2200,%L)',current_setting('test.m2d3.document'),current_setting('test.m2d3.version_2'),'two.pdf','application/pdf','pdf',repeat('c',64)),'55000','Storage operation is not ready for registration','operation under compensation cannot be registered');

select is(public.finish_document_storage_cleanup(current_setting('test.m2d3.version_2')::uuid),'compensated','compensation finalizes only after the exact object is absent');
select is((select count(*)::integer from public.document_versions where document_id=current_setting('test.m2d3.document')::uuid and is_current),1,'compensation leaves the historical current version intact');
select is((select operation_state from public.begin_document_storage_operation(current_setting('test.m2d3.version_2')::uuid,current_setting('test.m2d3.document')::uuid,repeat('2',64),'two.pdf','application/pdf','pdf',2200,repeat('c',64))),'reserved','same key can retry after completed compensation');
insert into storage.objects(bucket_id,name,metadata) values('edueval-documents-private',current_setting('test.m2d3.owner')||'/'||current_setting('test.m2d3.document')||'/'||current_setting('test.m2d3.version_2')||'/source','{"size":2200,"mimetype":"application/pdf"}'::jsonb);
select is(public.mark_document_storage_uploaded(current_setting('test.m2d3.version_2')::uuid),'uploaded','retried Storage object advances the same operation');
select is(public.register_document_version(current_setting('test.m2d3.document')::uuid,current_setting('test.m2d3.version_2')::uuid,'two.pdf','application/pdf','pdf',2200,repeat('c',64)),2,'second distinct upload receives the next version number');
select is((select count(*)::integer from public.document_versions where document_id=current_setting('test.m2d3.document')::uuid and is_current),1,'second registration preserves the one-current-version invariant');
select is((select is_current from public.document_versions where id=current_setting('test.m2d3.version_1')::uuid),false,'new registration does not revive or delete the historical version');

select set_config('request.jwt.claim.role','service_role',true);
select is(public.record_document_storage_orphan_candidate(current_setting('test.m2d3.owner')||'/'||current_setting('test.m2d3.document')||'/'||current_setting('test.m2d3.orphan')||'/source',pg_catalog.now()-interval '2 hours'),'candidate','untracked object is durably recorded as a candidate');
select is(public.prepare_untracked_orphan_cleanup(current_setting('test.m2d3.owner')||'/'||current_setting('test.m2d3.document')||'/'||current_setting('test.m2d3.orphan')||'/source',pg_catalog.now()-interval '1 hour'),'too_recent','newly discovered orphan is protected by the second observation delay');
select is(public.record_document_storage_orphan_candidate(current_setting('test.m2d3.owner')||'/'||current_setting('test.m2d3.document')||'/'||current_setting('test.m2d3.version_1')||'/source',pg_catalog.now()-interval '2 hours'),'referenced','historical version object is never classified as an orphan');
update public.document_storage_orphan_candidates set first_seen_at=pg_catalog.now()-interval '2 hours'
where storage_bucket='edueval-documents-private' and storage_path=current_setting('test.m2d3.owner')||'/'||current_setting('test.m2d3.document')||'/'||current_setting('test.m2d3.orphan')||'/source';
select is(public.prepare_untracked_orphan_cleanup(current_setting('test.m2d3.owner')||'/'||current_setting('test.m2d3.document')||'/'||current_setting('test.m2d3.orphan')||'/source',pg_catalog.now()-interval '1 hour'),'cleanup_pending','old orphan passes the safety delay only after durable observation');

select is(public.finish_untracked_orphan_cleanup(current_setting('test.m2d3.owner')||'/'||current_setting('test.m2d3.document')||'/'||current_setting('test.m2d3.orphan')||'/source'),'removed','orphan deletion is finalized after a second reference check');
select is((select count(*)::integer from public.document_versions where document_id=current_setting('test.m2d3.document')::uuid),2,'orphan cleanup preserves all registered historical versions');
-- If a version row exists, cleanup completion repairs the operation ledger.
update public.document_storage_operations
set state='cleanup_pending', version_number=null
where version_id=current_setting('test.m2d3.version_2')::uuid;

select is(
  public.finish_document_storage_cleanup(
    current_setting('test.m2d3.version_2')::uuid
  ),
  'registered',
  'cleanup completion recognizes an already registered version'
);
select is(
  (select version_number
   from public.document_storage_operations
   where version_id=current_setting('test.m2d3.version_2')::uuid),
  (select version_number
   from public.document_versions
   where id=current_setting('test.m2d3.version_2')::uuid),
  'cleanup completion repairs the registered version number in the ledger'
);
select is(
  (select state from public.document_storage_operations
   where version_id=current_setting('test.m2d3.version_2')::uuid),
  'registered',
  'cleanup completion repairs the operation state in the ledger'
);

-- A registered operation without a document_versions row must fail closed.
insert into pg_temp.m2d3_reconciliation_fixture(label)
values ('version_inconsistent');

select set_config(
  'test.m2d3.version_inconsistent',
  (select id::text from pg_temp.m2d3_reconciliation_fixture
   where label='version_inconsistent'),
  true
);

select *
from public.begin_document_storage_operation(
  current_setting('test.m2d3.version_inconsistent')::uuid,
  current_setting('test.m2d3.document')::uuid,
  repeat('4',64),
  'inconsistent.pdf',
  'application/pdf',
  'pdf',
  1000,
  repeat('d',64)
);

update public.document_storage_operations
set state='registered', version_number=77
where version_id=current_setting('test.m2d3.version_inconsistent')::uuid;

select is(
  public.prepare_document_storage_cleanup(
    current_setting('test.m2d3.version_inconsistent')::uuid
  ),
  'manual_review',
  'registered operation without a version is sent to manual review'
);
select is(
  (select last_error_code from public.document_storage_operations
   where version_id=current_setting('test.m2d3.version_inconsistent')::uuid),
  'registered_metadata_missing',
  'missing registered version is recorded with an explicit error code'
);

-- Restore the worker JWT context for service-role-only orphan RPCs.
select set_config('request.jwt.claim.role','service_role',true);
select set_config('request.jwt.claim.sub','',true);

-- Re-recording a terminal orphan candidate must report its persisted state.
select is(
  public.record_document_storage_orphan_candidate(
    current_setting('test.m2d3.owner')||'/'||
    current_setting('test.m2d3.document')||'/'||
    current_setting('test.m2d3.orphan')||'/source',
    pg_catalog.now()-interval '2 hours'
  ),
  'removed',
  'removed orphan candidate is not falsely reopened as candidate'
);

insert into pg_temp.m2d3_reconciliation_fixture(label)
values ('version_terminal');

select set_config(
  'test.m2d3.version_terminal',
  (select id::text from pg_temp.m2d3_reconciliation_fixture
   where label='version_terminal'),
  true
);

select is(
  public.record_document_storage_orphan_candidate(
    current_setting('test.m2d3.owner')||'/'||
    current_setting('test.m2d3.document')||'/'||
    current_setting('test.m2d3.version_terminal')||'/source',
    pg_catalog.now()-interval '2 hours'
  ),
  'candidate',
  'new untracked object path is recorded as a candidate'
);

update public.document_storage_orphan_candidates
set state='manual_review'
where storage_bucket='edueval-documents-private'
  and storage_path=current_setting('test.m2d3.owner')||'/'||
    current_setting('test.m2d3.document')||'/'||
    current_setting('test.m2d3.version_terminal')||'/source';

select is(
  public.record_document_storage_orphan_candidate(
    current_setting('test.m2d3.owner')||'/'||
    current_setting('test.m2d3.document')||'/'||
    current_setting('test.m2d3.version_terminal')||'/source',
    pg_catalog.now()-interval '2 hours'
  ),
  'manual_review',
  'manual-review orphan candidate remains terminal when rediscovered'
);

select * from finish();
rollback;
