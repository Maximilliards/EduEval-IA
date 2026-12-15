begin;
select plan(68);

create temporary table m2a1_test_users (
  label text primary key,
  user_id uuid not null default gen_random_uuid()
) on commit drop;
insert into pg_temp.m2a1_test_users (label) values ('author'), ('peer'), ('reviewer');
grant select on table pg_temp.m2a1_test_users to authenticated;

insert into auth.users (id, aud, role, email, encrypted_password, raw_app_meta_data, raw_user_meta_data)
select user_id, 'authenticated', 'authenticated',
       'm2a1-' || label || '-' || replace(user_id::text, '-', '') || '@example.test',
       '', '{}', '{}'
from pg_temp.m2a1_test_users;
insert into public.user_roles (user_id, role_code) values
  ((select user_id from pg_temp.m2a1_test_users where label = 'author'), 'teacher'),
  ((select user_id from pg_temp.m2a1_test_users where label = 'peer'), 'teacher'),
  ((select user_id from pg_temp.m2a1_test_users where label = 'reviewer'), 'system_admin');

select has_column('public', 'institutions', 'status');
select has_column('public', 'institutions', 'updated_at');
select is((select count(*)::integer from public.institutions where status is null), 0, 'existing institutions have a non-null migrated status');
select is((select count(*)::integer from public.institutions where updated_at is null), 0, 'existing institutions have a non-null migrated updated_at');
select is(
  (select count(*)::integer from public.profiles
   where id in (select user_id from pg_temp.m2a1_test_users)),
  3, 'auth.users creation trigger makes profiles with matching fixture UUIDs'
);
select is(has_table_privilege('anon', 'public.catalog_proposals', 'SELECT'), false, 'anon cannot read catalog proposals');
select is(has_table_privilege('service_role', 'public.catalog_proposals', 'SELECT'), false, 'service_role has no direct catalog proposal access');
select is(has_function_privilege('anon', 'public.submit_institution_proposal(text,text,uuid)'::regprocedure, 'EXECUTE'), false, 'anon cannot execute proposal submission');
select is(has_function_privilege('anon', 'public.approve_institution_proposal(uuid,text)'::regprocedure, 'EXECUTE'), false, 'anon cannot execute proposal approval');
select is(has_function_privilege('service_role', 'public.submit_institution_proposal(text,text,uuid)'::regprocedure, 'EXECUTE'), false, 'service_role cannot execute proposal submission');
select is(has_function_privilege('service_role', 'public.approve_institution_proposal(uuid,text)'::regprocedure, 'EXECUTE'), false, 'service_role cannot execute proposal approval');
select is(has_function_privilege('authenticated', 'public.submit_institution_proposal(text,text,uuid)'::regprocedure, 'EXECUTE'), true, 'authenticated can submit through the controlled RPC');
select is(has_function_privilege('authenticated', 'public.approve_institution_proposal(uuid,text)'::regprocedure, 'EXECUTE'), true, 'authenticated can call approval RPC subject to role validation');
select is(has_function_privilege('anon', 'public.reject_institution_proposal(uuid,text)'::regprocedure, 'EXECUTE'), false, 'anon cannot execute proposal rejection');
select is(has_function_privilege('service_role', 'public.reject_institution_proposal(uuid,text)'::regprocedure, 'EXECUTE'), false, 'service_role cannot execute proposal rejection');
select is(has_function_privilege('authenticated', 'public.reject_institution_proposal(uuid,text)'::regprocedure, 'EXECUTE'), true, 'authenticated can call rejection RPC subject to role validation');
select is(has_table_privilege('authenticated', 'public.catalog_proposals', 'INSERT'), false, 'authenticated cannot directly insert proposal state');
select is(has_table_privilege('authenticated', 'public.institutions', 'INSERT'), false, 'authenticated cannot directly create canonical institutions');
select is(has_table_privilege('authenticated', 'public.institutions', 'UPDATE'), false, 'authenticated cannot directly change canonical institution state');
select is(has_table_privilege('authenticated', 'public.catalog_proposal_results', 'INSERT'), false, 'authenticated cannot directly write canonical proposal results');
select is(has_table_privilege('authenticated', 'public.catalog_proposal_events', 'INSERT'), false, 'authenticated cannot directly write proposal audit events');
select is(has_table_privilege('authenticated', 'public.catalog_proposal_events', 'UPDATE'), false, 'authenticated cannot rewrite proposal audit events');
select is(has_table_privilege('authenticated', 'public.catalog_proposal_events', 'DELETE'), false, 'authenticated cannot delete proposal audit events');

set local role authenticated;
select set_config('request.jwt.claim.role', 'authenticated', true);
select set_config('request.jwt.claim.sub', (select user_id::text from pg_temp.m2a1_test_users where label = 'author'), true);
select set_config('test.m2a1.author_proposal', public.submit_institution_proposal(
  'EduEVAL M2-A1 University ' || (select user_id::text from pg_temp.m2a1_test_users where label = 'author'),
  'university', null
)::text, true);
select is((select count(*)::integer from public.catalog_proposals), 1, 'author sees their own submitted proposal');
select is((select count(*)::integer from public.institution_proposal_details), 1, 'author sees their typed institution detail');
select is((select count(*)::integer from public.catalog_proposal_events where proposal_id = current_setting('test.m2a1.author_proposal')::uuid and action = 'submitted'), 1, 'submission creates its audit event');
select throws_ok($$update public.catalog_proposals set status = 'approved' where id = current_setting('test.m2a1.author_proposal')::uuid$$, '42501', null, 'author cannot directly change proposal status');
select throws_ok(format('select public.approve_institution_proposal(%L::uuid, %L)', current_setting('test.m2a1.author_proposal'), 'self approval'), '42501', 'Not authorized to review catalog proposals', 'teacher cannot approve a proposal');
select throws_ok(format('select public.reject_institution_proposal(%L::uuid, %L)', current_setting('test.m2a1.author_proposal'), 'self rejection'), '42501', 'Not authorized to review catalog proposals', 'teacher cannot reject a proposal');
select throws_ok($$select public.submit_institution_proposal('   ', 'university', null)$$, '22023', 'Institution name is required', 'blank institution name is rejected');
select throws_ok($$select public.submit_institution_proposal('Unsupported type', 'academic_unit', null)$$, '22023', 'Institution kind must be university or ipes', 'unsupported proposal target type is rejected');
select ok(
  (select count(*)::integer from public.catalog_proposals where submitted_by = (select user_id from pg_temp.m2a1_test_users where label = 'author')) = 1
  and (select count(*)::integer from public.catalog_proposal_events where proposal_id = current_setting('test.m2a1.author_proposal')::uuid) = 1,
  'rejected submission and unauthorized decisions leave no partial proposal or event'
);

select set_config('request.jwt.claim.sub', (select user_id::text from pg_temp.m2a1_test_users where label = 'peer'), true);
select set_config('test.m2a1.peer_proposal', public.submit_institution_proposal(
  'EduEVAL M2-A1 Rejected Institution ' || (select user_id::text from pg_temp.m2a1_test_users where label = 'peer'),
  'ipes', null
)::text, true);
select is((select count(*)::integer from public.catalog_proposals), 1, 'second author sees only their own proposal');
select is((select count(*)::integer from public.catalog_proposals where id = current_setting('test.m2a1.author_proposal')::uuid), 0, 'second author cannot read another proposal');
select is((select count(*)::integer from public.institution_proposal_details where proposal_id = current_setting('test.m2a1.author_proposal')::uuid), 0, 'second author cannot read another proposal detail');
select is((select count(*)::integer from public.catalog_proposal_events where proposal_id = current_setting('test.m2a1.author_proposal')::uuid), 0, 'second author cannot read another proposal audit');

select set_config('request.jwt.claim.sub', (select user_id::text from pg_temp.m2a1_test_users where label = 'reviewer'), true);
select is((select count(*)::integer from public.catalog_proposals where id in (current_setting('test.m2a1.author_proposal')::uuid, current_setting('test.m2a1.peer_proposal')::uuid)), 2, 'system_admin can review these submitted institution proposals');
select set_config('test.m2a1.institution_id', public.approve_institution_proposal(
  current_setting('test.m2a1.author_proposal')::uuid, 'validated institution'
)::text, true);
select is((select status from public.catalog_proposals where id = current_setting('test.m2a1.author_proposal')::uuid), 'approved', 'approval changes proposal status');
select is((select institution_id from public.catalog_proposal_results where proposal_id = current_setting('test.m2a1.author_proposal')::uuid), current_setting('test.m2a1.institution_id')::uuid, 'result links the proposal to its canonical institution');
select ok(exists (
  select 1 from public.institutions
  where id = current_setting('test.m2a1.institution_id')::uuid
    and name = 'EduEVAL M2-A1 University ' || (select user_id::text from pg_temp.m2a1_test_users where label = 'author')
    and kind = 'university' and status = 'active' and updated_at is not null
), 'approval creates an active institution with migration metadata');
select ok(exists (
  select 1 from public.catalog_proposal_events
  where proposal_id = current_setting('test.m2a1.author_proposal')::uuid
    and actor_user_id = (select user_id from pg_temp.m2a1_test_users where label = 'reviewer')
    and action = 'approved' and from_status = 'pending' and to_status = 'approved'
    and reason = 'validated institution'
), 'approval event records reviewer, transition, and reason');
select set_config('request.jwt.claim.sub', (select user_id::text from pg_temp.m2a1_test_users where label = 'author'), true);
select is((select count(*)::integer from public.catalog_proposal_notifications where proposal_id = current_setting('test.m2a1.author_proposal')::uuid and recipient_user_id = (select user_id from pg_temp.m2a1_test_users where label = 'author')), 1, 'approval notifies the proposal author');
select is((select count(*)::integer from public.user_institutions where user_id = (select user_id from pg_temp.m2a1_test_users where label = 'author') and institution_id = current_setting('test.m2a1.institution_id')::uuid), 0, 'approval does not create an institutional affiliation');
select set_config('request.jwt.claim.sub', (select user_id::text from pg_temp.m2a1_test_users where label = 'peer'), true);
select is((select count(*)::integer from public.catalog_proposal_notifications where proposal_id = current_setting('test.m2a1.author_proposal')::uuid), 0, 'another recipient cannot read the author notification');
select set_config('request.jwt.claim.sub', (select user_id::text from pg_temp.m2a1_test_users where label = 'reviewer'), true);
select throws_ok(format('select public.approve_institution_proposal(%L::uuid, %L)', current_setting('test.m2a1.author_proposal'), 'repeat approval'), 'P0002', 'Pending institution proposal not found', 'approved proposal cannot be approved twice');
select throws_ok(format('select public.reject_institution_proposal(%L::uuid, %L)', current_setting('test.m2a1.peer_proposal'), '   '), '22023', 'A non-empty rejection reason is required', 'blank rejection reason is rejected');
select lives_ok(format('select public.reject_institution_proposal(%L::uuid, %L)', current_setting('test.m2a1.peer_proposal'), 'insufficient institution evidence'), 'system_admin rejects a pending proposal transactionally');

select is((select status from public.catalog_proposals where id = current_setting('test.m2a1.peer_proposal')::uuid), 'rejected', 'rejection changes proposal status');
select is((select count(*)::integer from public.catalog_proposal_results where proposal_id = current_setting('test.m2a1.peer_proposal')::uuid), 0, 'rejected proposal has no canonical result');
select is((select count(*)::integer from public.institutions where name = 'EduEVAL M2-A1 Rejected Institution ' || (select user_id::text from pg_temp.m2a1_test_users where label = 'peer') and kind = 'ipes'), 0, 'rejection creates no institution');
select ok(exists (
  select 1 from public.catalog_proposal_events
  where proposal_id = current_setting('test.m2a1.peer_proposal')::uuid
    and actor_user_id = (select user_id from pg_temp.m2a1_test_users where label = 'reviewer')
    and action = 'rejected' and from_status = 'pending' and to_status = 'rejected'
    and reason = 'insufficient institution evidence'
), 'rejection event preserves the reason and decision');
select set_config('request.jwt.claim.sub', (select user_id::text from pg_temp.m2a1_test_users where label = 'peer'), true);
select is((select count(*)::integer from public.catalog_proposal_notifications where proposal_id = current_setting('test.m2a1.peer_proposal')::uuid and recipient_user_id = (select user_id from pg_temp.m2a1_test_users where label = 'peer')), 1, 'rejection notifies the proposal author');
select set_config('request.jwt.claim.sub', (select user_id::text from pg_temp.m2a1_test_users where label = 'author'), true);
select is((select count(*)::integer from public.catalog_proposal_notifications where proposal_id = current_setting('test.m2a1.peer_proposal')::uuid), 0, 'notification for the rejected proposal is private to its recipient');
select is((select count(*)::integer from public.catalog_proposal_events where proposal_id = current_setting('test.m2a1.peer_proposal')::uuid), 2, 'rejected proposal has only submission and rejection events');
select set_config('request.jwt.claim.sub', (select user_id::text from pg_temp.m2a1_test_users where label = 'reviewer'), true);

insert into public.institution_brand_assets (institution_id, storage_path, mime_type, byte_size, checksum)
values (current_setting('test.m2a1.institution_id')::uuid,
        'institution-brand/' || current_setting('test.m2a1.institution_id') || '/logo-1.png',
        'image/png', 2048, 'sha256:test-brand-asset');
select is((select count(*)::integer from public.institution_brand_assets where institution_id = current_setting('test.m2a1.institution_id')::uuid), 1, 'catalog admin can add an institution brand asset');
select throws_ok(format('insert into public.institution_brand_assets (institution_id, storage_path, mime_type, byte_size, checksum) values (%L::uuid, %L, %L, %s, %L)', current_setting('test.m2a1.institution_id'), 'institution-brand/duplicate-current.png', 'image/png', '1024', 'sha256:duplicate'), '23505', null, 'only one open-ended current asset is allowed per institution');
select throws_ok(format('insert into public.institution_brand_assets (institution_id, storage_path, mime_type, byte_size, checksum) values (%L::uuid, %L, %L, %s, %L)', gen_random_uuid()::text, 'institution-brand/missing.png', 'image/png', '1024', 'sha256:missing'), '23503', null, 'brand asset institution foreign key is enforced');
select throws_ok(format('insert into public.institution_brand_assets (institution_id, storage_path, mime_type, byte_size, checksum) values (%L::uuid, %L, %L, %s, %L)', current_setting('test.m2a1.institution_id'), 'institution-brand/zero.png', 'image/png', '0', 'sha256:zero'), '23514', null, 'brand asset byte size must be positive');
select throws_ok(format('insert into public.institution_brand_assets (institution_id, storage_path, mime_type, byte_size, checksum, valid_from, valid_to) values (%L::uuid, %L, %L, %s, %L, now(), now())', current_setting('test.m2a1.institution_id'), 'institution-brand/invalid-validity.png', 'image/png', '1024', 'sha256:invalid-validity'), '23514', null, 'brand asset end must be after its start');

reset role;
select throws_ok($$insert into public.institutions (name, kind, status) values ('Invalid Status M2-A1', 'university', 'archived')$$, '23514', null, 'institution status is constrained to supported values');
select throws_ok(format('insert into public.catalog_proposals (submitted_by, proposal_kind) values (%L::uuid, %L)', (select user_id::text from pg_temp.m2a1_test_users where label = 'author'), 'academic_unit'), '23514', null, 'M2-A.1 rejects proposal kinds that depend on M2-B or M2-C');
select throws_ok(format('insert into public.catalog_proposal_results (proposal_id, proposal_kind, institution_id) values (%L::uuid, %L, gen_random_uuid())', current_setting('test.m2a1.peer_proposal'), 'institution'), '23503', null, 'proposal result institution foreign key is enforced');
select throws_ok(format('insert into public.catalog_proposal_notifications (proposal_id, decision_event_id, recipient_user_id) values (%L::uuid, (select id from public.catalog_proposal_events where proposal_id = %L::uuid limit 1), %L::uuid)', current_setting('test.m2a1.author_proposal'), current_setting('test.m2a1.peer_proposal'), (select user_id::text from pg_temp.m2a1_test_users where label = 'author')), '23503', null, 'notification cannot reference an event from another proposal');

set local role authenticated;
select set_config('request.jwt.claim.sub', (select user_id::text from pg_temp.m2a1_test_users where label = 'author'), true);
select is((select count(*)::integer from public.catalog_proposal_notifications where proposal_id = current_setting('test.m2a1.author_proposal')::uuid), 1, 'notification is visible to its recipient');
select lives_ok(format('update public.catalog_proposal_notifications set read_at = now() where proposal_id = %L::uuid', current_setting('test.m2a1.author_proposal')), 'recipient may mark their notification read');
select is((select count(*)::integer from public.catalog_proposal_notifications where proposal_id = current_setting('test.m2a1.author_proposal')::uuid and read_at is not null), 1, 'notification read state is persisted for its recipient');
select throws_ok(format('insert into public.institution_brand_assets (institution_id, storage_path, mime_type, byte_size, checksum) values (%L::uuid, %L, %L, %s, %L)', current_setting('test.m2a1.institution_id'), 'institution-brand/teacher.png', 'image/png', '512', 'sha256:teacher'), '42501', null, 'teacher cannot write brand assets');

reset role;
select lives_ok($$set constraints catalog_proposal_integrity_check, catalog_proposal_result_integrity_check immediate$$, 'deferred proposal and result integrity checks pass for the completed workflow');
select * from finish();
rollback;








