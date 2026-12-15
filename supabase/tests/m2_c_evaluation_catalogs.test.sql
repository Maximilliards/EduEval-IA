begin;
select plan(37);

create temporary table m2c_fixtures (
  label text primary key,
  id uuid not null default gen_random_uuid()
) on commit drop;
insert into pg_temp.m2c_fixtures(label) values
  ('teacher_a'), ('teacher_b'), ('catalog_admin'), ('institution_a'), ('institution_b'),
  ('global_type'), ('inactive_global_type'), ('local_a_type'), ('local_b_type'),
  ('global_session'), ('inactive_global_session'), ('local_a_session'), ('local_b_session');
grant select on table pg_temp.m2c_fixtures to authenticated;

insert into auth.users(id, aud, role, email, encrypted_password, raw_app_meta_data, raw_user_meta_data)
select id, 'authenticated', 'authenticated', 'm2c-' || label || '-' || replace(id::text, '-', '') || '@example.test', '', '{}', '{}'
from pg_temp.m2c_fixtures where label in ('teacher_a', 'teacher_b', 'catalog_admin');
insert into public.user_roles(user_id, role_code)
select id, 'teacher' from pg_temp.m2c_fixtures where label in ('teacher_a', 'teacher_b');
insert into public.user_roles(user_id, role_code)
select id, 'system_admin' from pg_temp.m2c_fixtures where label = 'catalog_admin';
insert into public.institutions(id, name, kind, status)
select id, 'M2-C Test ' || label, 'university', 'active'
from pg_temp.m2c_fixtures where label in ('institution_a', 'institution_b');
insert into public.user_institutions(user_id, institution_id)
select u.id, i.id
from pg_temp.m2c_fixtures u cross join pg_temp.m2c_fixtures i
where (u.label = 'teacher_a' and i.label = 'institution_a')
   or (u.label = 'teacher_b' and i.label = 'institution_b');

select has_table('public', 'evaluation_types', 'evaluation type catalogue exists');
select has_table('public', 'evaluation_sessions', 'evaluation session catalogue exists');
select is((select count(*)::integer from pg_catalog.pg_class c join pg_catalog.pg_namespace n on n.oid=c.relnamespace where n.nspname='public' and c.relname in ('evaluation_types','evaluation_sessions') and c.relrowsecurity), 2, 'RLS is enabled on both independent catalogues');
select is(has_table_privilege('anon','public.evaluation_types','SELECT'), false, 'anon cannot read evaluation types');
select is(has_table_privilege('service_role','public.evaluation_sessions','SELECT'), false, 'service_role has no direct session-catalogue grant');
select is(has_table_privilege('authenticated','public.evaluation_types','DELETE'), false, 'authenticated cannot physically delete evaluation types');
select is(has_column_privilege('authenticated','public.evaluation_types','code','UPDATE'), false, 'catalogue codes are immutable through API grants');

set local role authenticated;
select set_config('request.jwt.claim.role','authenticated',true);
select set_config('request.jwt.claim.sub',(select id::text from pg_temp.m2c_fixtures where label='catalog_admin'),true);
select set_config('test.m2c.shared_code','cc-' || replace((select id::text from pg_temp.m2c_fixtures where label='global_type'),'-',''),true);
select set_config('test.m2c.local_a_session','makeup-' || replace((select id::text from pg_temp.m2c_fixtures where label='local_a_session'),'-',''),true);
select set_config('test.m2c.local_b_type','local-' || replace((select id::text from pg_temp.m2c_fixtures where label='local_b_type'),'-',''),true);
select set_config('test.m2c.local_b_session','local-' || replace((select id::text from pg_temp.m2c_fixtures where label='local_b_session'),'-',''),true);

insert into public.evaluation_types(id,institution_id,code,label,created_by)
select (select id from pg_temp.m2c_fixtures where label='global_type'),null,current_setting('test.m2c.shared_code'),'Global CC',(select id from pg_temp.m2c_fixtures where label='catalog_admin');
insert into public.evaluation_types(id,institution_id,code,label,status,created_by)
select (select id from pg_temp.m2c_fixtures where label='inactive_global_type'),null,'archive-' || replace((select id::text from pg_temp.m2c_fixtures where label='inactive_global_type'),'-',''),'Historical global type','inactive',(select id from pg_temp.m2c_fixtures where label='catalog_admin');
insert into public.evaluation_types(id,institution_id,code,label,created_by)
select (select id from pg_temp.m2c_fixtures where label='local_a_type'),(select id from pg_temp.m2c_fixtures where label='institution_a'),current_setting('test.m2c.shared_code'),'Institution A CC',(select id from pg_temp.m2c_fixtures where label='catalog_admin');
insert into public.evaluation_types(id,institution_id,code,label,status,created_by)
select (select id from pg_temp.m2c_fixtures where label='local_b_type'),(select id from pg_temp.m2c_fixtures where label='institution_b'),current_setting('test.m2c.local_b_type'),'Institution B type','active',(select id from pg_temp.m2c_fixtures where label='catalog_admin');

insert into public.evaluation_sessions(id,institution_id,code,label,created_by)
select (select id from pg_temp.m2c_fixtures where label='global_session'),null,current_setting('test.m2c.shared_code'),'Normal session',(select id from pg_temp.m2c_fixtures where label='catalog_admin');
insert into public.evaluation_sessions(id,institution_id,code,label,status,created_by)
select (select id from pg_temp.m2c_fixtures where label='inactive_global_session'),null,'archive-' || replace((select id::text from pg_temp.m2c_fixtures where label='inactive_global_session'),'-',''),'Historical session','inactive',(select id from pg_temp.m2c_fixtures where label='catalog_admin');
insert into public.evaluation_sessions(id,institution_id,code,label,created_by)
select (select id from pg_temp.m2c_fixtures where label='local_a_session'),(select id from pg_temp.m2c_fixtures where label='institution_a'),current_setting('test.m2c.local_a_session'),'Institution A makeup',(select id from pg_temp.m2c_fixtures where label='catalog_admin');
insert into public.evaluation_sessions(id,institution_id,code,label,created_by)
select (select id from pg_temp.m2c_fixtures where label='local_b_session'),(select id from pg_temp.m2c_fixtures where label='institution_b'),current_setting('test.m2c.local_b_session'),'Institution B session',(select id from pg_temp.m2c_fixtures where label='catalog_admin');

select is((select count(*)::integer from public.evaluation_types where id in (select id from pg_temp.m2c_fixtures where label in ('global_type','inactive_global_type','local_a_type','local_b_type'))),4,'catalogue administrator sees its isolated type fixtures');
select is((select count(*)::integer from public.evaluation_sessions where id in (select id from pg_temp.m2c_fixtures where label in ('global_session','inactive_global_session','local_a_session','local_b_session'))),4,'catalogue administrator sees its isolated session fixtures');
select is((select count(*)::integer from public.evaluation_types where code=current_setting('test.m2c.shared_code')),2,'institution can use a local type code without changing the global entry');
select is((select label from public.evaluation_types where id=(select id from pg_temp.m2c_fixtures where label='global_type')),'Global CC','creating a local type leaves the global catalogue row unchanged');
select is((select count(*)::integer from public.evaluation_sessions where code=current_setting('test.m2c.shared_code')),1,'session catalogue is independent from evaluation-type codes');
select is((select created_by from public.evaluation_types where id=(select id from pg_temp.m2c_fixtures where label='global_type')),(select id from pg_temp.m2c_fixtures where label='catalog_admin'),'catalogue creator is retained');
select is((select count(*)::integer from public.active_evaluation_types where id in (select id from pg_temp.m2c_fixtures where label in ('global_type','inactive_global_type','local_a_type','local_b_type'))),3,'active type view omits inactive references');
select is((select count(*)::integer from public.active_evaluation_sessions where id in (select id from pg_temp.m2c_fixtures where label in ('global_session','inactive_global_session','local_a_session','local_b_session'))),3,'active session view omits inactive references');
select throws_ok(format('insert into public.evaluation_types(institution_id,code,label,created_by) values (null,%L,%L,%L::uuid)',current_setting('test.m2c.shared_code'),'Duplicate global',(select id from pg_temp.m2c_fixtures where label='catalog_admin')),'23505',null,'global type code is unique case-insensitively');
select throws_ok(format('insert into public.evaluation_types(institution_id,code,label,created_by) values (%L::uuid,%L,%L,%L::uuid)',(select id from pg_temp.m2c_fixtures where label='institution_a'),current_setting('test.m2c.shared_code'),'Duplicate local',(select id from pg_temp.m2c_fixtures where label='catalog_admin')),'23505',null,'local type code is unique within its institution');
select throws_ok(format('insert into public.evaluation_sessions(institution_id,code,label,created_by) values (%L::uuid,%L,%L,%L::uuid)',(select id from pg_temp.m2c_fixtures where label='institution_a'),current_setting('test.m2c.local_a_session'),'Duplicate session',(select id from pg_temp.m2c_fixtures where label='catalog_admin')),'23505',null,'local session code is unique within its institution');
select throws_ok(format('insert into public.evaluation_types(institution_id,code,label,created_by) values (%L::uuid,%L,%L,%L::uuid)',(select id from pg_temp.m2c_fixtures where label='institution_b'),current_setting('test.m2c.local_b_type'),'Duplicate other institution',(select id from pg_temp.m2c_fixtures where label='catalog_admin')),'23505',null,'local type code is also unique within institution B');
select throws_ok($$insert into public.evaluation_types(code,label,status,created_by) values ('bad-status','Bad status','archived',auth.uid())$$,'23514',null,'catalogue status is restricted to active or inactive');
select throws_ok(format('insert into public.evaluation_sessions(institution_id,code,label,created_by) values (%L::uuid,%L,%L,%L::uuid)',gen_random_uuid(),'orphan','No institution',(select id from pg_temp.m2c_fixtures where label='catalog_admin')),'23503',null,'local session institution foreign key is enforced');
select lives_ok(format('update public.evaluation_types set status=''inactive'' where id=%L::uuid',(select id from pg_temp.m2c_fixtures where label='local_b_type')),'catalogue administrator can deactivate a local type');
select is((select count(*)::integer from public.active_evaluation_types where id=(select id from pg_temp.m2c_fixtures where label='local_b_type')),0,'deactivated type is absent from new-configuration selector view');
select is((select count(*)::integer from public.evaluation_types where id=(select id from pg_temp.m2c_fixtures where label='local_b_type')),1,'deactivated type remains in the historical catalogue');

select set_config('request.jwt.claim.sub',(select id::text from pg_temp.m2c_fixtures where label='teacher_a'),true);
select is((select count(*)::integer from public.evaluation_types where id in (select id from pg_temp.m2c_fixtures where label in ('global_type','inactive_global_type','local_a_type','local_b_type'))),3,'institution A reads global entries and its own local entries only');
select is((select count(*)::integer from public.active_evaluation_types where id in (select id from pg_temp.m2c_fixtures where label in ('global_type','inactive_global_type','local_a_type','local_b_type'))),2,'institution A selector includes only active global and local types');
select is((select count(*)::integer from public.evaluation_types where id=(select id from pg_temp.m2c_fixtures where label='inactive_global_type')),1,'inactive global type remains readable for historical references');
select is((select count(*)::integer from public.evaluation_types where id=(select id from pg_temp.m2c_fixtures where label='local_b_type')),0,'institution A cannot read institution B type');
select is((select count(*)::integer from public.evaluation_sessions where id in (select id from pg_temp.m2c_fixtures where label in ('global_session','inactive_global_session','local_a_session','local_b_session'))),3,'session access independently follows global and institution scope');
select is((select count(*)::integer from public.active_evaluation_sessions where id in (select id from pg_temp.m2c_fixtures where label in ('global_session','inactive_global_session','local_a_session','local_b_session'))),2,'institution A session selector omits inactive and other-institution rows');
select is((select count(*)::integer from public.evaluation_sessions where id=(select id from pg_temp.m2c_fixtures where label='local_b_session')),0,'institution A cannot read institution B session');
select throws_ok(format('insert into public.evaluation_types(institution_id,code,label,created_by) values (%L::uuid,%L,%L,auth.uid())',(select id from pg_temp.m2c_fixtures where label='institution_a'),'teacher-entry','Teacher entry'),'42501',null,'teacher cannot mutate canonical evaluation types');
select throws_ok(format('update public.evaluation_sessions set status=''inactive'' where id=%L::uuid',(select id from pg_temp.m2c_fixtures where label='local_a_session')),'42501',null,'teacher cannot deactivate a catalogue session');

select set_config('request.jwt.claim.sub',(select id::text from pg_temp.m2c_fixtures where label='teacher_b'),true);
select is((select count(*)::integer from public.evaluation_types where id=(select id from pg_temp.m2c_fixtures where label='local_b_type')),1,'institution B retains access to its own inactive type');
select is((select count(*)::integer from public.active_evaluation_types where id=(select id from pg_temp.m2c_fixtures where label='local_b_type')),0,'institution B cannot select its inactive type for new configuration');
select is((select count(*)::integer from public.evaluation_sessions where id=(select id from pg_temp.m2c_fixtures where label='local_b_session')),1,'institution B reads its local session');
select is(has_table_privilege('authenticated','public.evaluation_sessions','DELETE'),false,'authenticated cannot physically delete evaluation sessions');

reset role;
select * from finish();
rollback;
