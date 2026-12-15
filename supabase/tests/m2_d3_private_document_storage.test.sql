begin;
select plan(15);

select ok(
  exists(select 1 from storage.buckets where id='edueval-documents-private' and public=false),
  'document bucket exists and is private'
);
select is(
  (select file_size_limit::bigint from storage.buckets where id='edueval-documents-private'),
  52428800::bigint,
  'document bucket has the configured 50 MiB technical limit'
);
select ok(
  (select allowed_mime_types @> array['application/pdf','application/vnd.openxmlformats-officedocument.wordprocessingml.document','application/vnd.openxmlformats-officedocument.presentationml.presentation','text/plain']::text[] and pg_catalog.cardinality(allowed_mime_types)=4 from storage.buckets where id='edueval-documents-private'),
  'bucket allows only the documented MIME set'
);
select ok(exists(select 1 from pg_catalog.pg_policies where schemaname='storage' and tablename='objects' and policyname='edueval_document_objects_select_guard' and permissive='RESTRICTIVE'), 'private bucket read guard is restrictive');
select ok(exists(select 1 from pg_catalog.pg_policies where schemaname='storage' and tablename='objects' and policyname='edueval_document_objects_select_owner' and cmd='SELECT'), 'owner metadata-backed select policy exists');
select ok(exists(select 1 from pg_catalog.pg_policies where schemaname='storage' and tablename='objects' and policyname='edueval_document_objects_insert_guard' and permissive='RESTRICTIVE'), 'direct client insert is denied for this bucket');
select ok(exists(select 1 from pg_catalog.pg_policies where schemaname='storage' and tablename='objects' and policyname='edueval_document_objects_update_guard' and permissive='RESTRICTIVE'), 'direct client update is denied for this bucket');
select ok(exists(select 1 from pg_catalog.pg_policies where schemaname='storage' and tablename='objects' and policyname='edueval_document_objects_delete_guard' and permissive='RESTRICTIVE'), 'direct client delete is denied for this bucket');
select has_function('public','register_document_version',array['uuid','uuid','text','text','text','bigint','text'], 'replacement version registration function exists');
select ok((select p.prosecdef from pg_catalog.pg_proc p where p.oid='public.register_document_version(uuid,uuid,text,text,text,bigint,text)'::regprocedure), 'version registration remains SECURITY DEFINER');
select ok((select p.proconfig @> array['search_path=""'] from pg_catalog.pg_proc p where p.oid='public.register_document_version(uuid,uuid,text,text,text,bigint,text)'::regprocedure), 'version registration has an empty search_path');
select ok(has_function_privilege('authenticated','public.register_document_version(uuid,uuid,text,text,text,bigint,text)','EXECUTE'), 'authenticated can call the owner-checked registration function');
select ok(not has_function_privilege('anon','public.register_document_version(uuid,uuid,text,text,text,bigint,text)','EXECUTE'), 'anon cannot call version registration');
select ok(not has_function_privilege('service_role','public.register_document_version(uuid,uuid,text,text,text,bigint,text)','EXECUTE'), 'service_role cannot call version registration directly');
select ok(position('storage.objects' in pg_catalog.pg_get_functiondef('public.register_document_version(uuid,uuid,text,text,text,bigint,text)'::regprocedure))>0, 'registration checks for the Storage object before inserting metadata');

select * from finish();
rollback;
