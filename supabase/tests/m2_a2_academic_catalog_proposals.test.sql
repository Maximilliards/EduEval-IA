begin;
select extensions.plan(82);

create temporary table m2a2_fixtures (
  label text primary key,
  id uuid not null default gen_random_uuid()
) on commit drop;
insert into pg_temp.m2a2_fixtures(label) values
  ('teacher_a'),('teacher_b'),('reviewer'),('member_without_teacher'),('institution_a'),('institution_b'),
  ('parent_unit'),('unit_a2'),('unit_b'),('existing_program'),('level'),('program_level'),('year');
grant select on table pg_temp.m2a2_fixtures to authenticated;

insert into auth.users(id,aud,role,email,encrypted_password,raw_app_meta_data,raw_user_meta_data)
select id,'authenticated','authenticated','m2a2-'||label||'-'||replace(id::text,'-','')||'@example.test','','{}','{}'
from pg_temp.m2a2_fixtures where label in ('teacher_a','teacher_b','reviewer','member_without_teacher');
insert into public.user_roles(user_id,role_code)
select id,'teacher' from pg_temp.m2a2_fixtures where label in ('teacher_a','teacher_b');
insert into public.user_roles(user_id,role_code)
select id,'system_admin' from pg_temp.m2a2_fixtures where label='reviewer';
insert into public.institutions(id,name,kind,status)
select id,'M2-A2 Test '||label,'university','active'
from pg_temp.m2a2_fixtures where label in ('institution_a','institution_b');
insert into public.user_institutions(user_id,institution_id)
select u.id,i.id from pg_temp.m2a2_fixtures u cross join pg_temp.m2a2_fixtures i
where (u.label='teacher_a' and i.label='institution_a') or (u.label='teacher_b' and i.label='institution_b');

insert into public.academic_units(id,institution_id,unit_type,name,status)
select (select id from pg_temp.m2a2_fixtures where label='parent_unit'),(select id from pg_temp.m2a2_fixtures where label='institution_a'),'faculty','Existing parent','active';
insert into public.academic_units(id,institution_id,unit_type,name,status)
select (select id from pg_temp.m2a2_fixtures where label='unit_b'),(select id from pg_temp.m2a2_fixtures where label='institution_b'),'department','Other institution unit','active';
insert into public.academic_units(id,institution_id,unit_type,name,status)
select (select id from pg_temp.m2a2_fixtures where label='unit_a2'),(select id from pg_temp.m2a2_fixtures where label='institution_a'),'department','Second existing unit','active';
insert into public.academic_levels(code,label,sort_order,status)
select 'm2a2-'||replace(id::text,'-',''),'M2-A2 level',1,'active' from pg_temp.m2a2_fixtures where label='level';
insert into public.programs(id,institution_id,name,code,status)
select (select id from pg_temp.m2a2_fixtures where label='existing_program'),(select id from pg_temp.m2a2_fixtures where label='institution_a'),'Existing program','M2A2-'||replace((select id::text from pg_temp.m2a2_fixtures where label='existing_program'),'-',''),'active';
insert into public.program_levels(id,program_id,institution_id,level_code)
select (select id from pg_temp.m2a2_fixtures where label='program_level'),(select id from pg_temp.m2a2_fixtures where label='existing_program'),(select id from pg_temp.m2a2_fixtures where label='institution_a'),'m2a2-'||replace((select id::text from pg_temp.m2a2_fixtures where label='level'),'-','');
insert into public.academic_years(id,institution_id,label,starts_on,ends_on,status)
select (select id from pg_temp.m2a2_fixtures where label='year'),(select id from pg_temp.m2a2_fixtures where label='institution_a'),'M2-A2 year','2026-09-01','2027-08-31','active';

select extensions.has_table('public','academic_unit_proposal_details','typed academic-unit details table exists');
select extensions.has_table('public','program_proposal_details','typed program details table exists');
select extensions.has_table('public','program_proposal_academic_units','program proposal unit bridge exists');
select extensions.has_table('public','course_proposal_details','typed course details table exists');
select extensions.has_table('public','evaluation_type_proposal_details','typed evaluation-type details table exists');
select extensions.has_table('public','evaluation_session_proposal_details','typed evaluation-session details table exists');
select extensions.has_column('public','catalog_proposals','justification','catalog_proposals has justification column');
select extensions.has_column('public','catalog_proposals','possible_duplicate','catalog_proposals has possible_duplicate column');
select extensions.has_column('public','catalog_proposal_results','academic_unit_id','catalog_proposal_results has academic_unit_id column');
select extensions.has_column('public','catalog_proposal_results','program_id','catalog_proposal_results has program_id column');
select extensions.has_column('public','catalog_proposal_results','course_id','catalog_proposal_results has course_id column');
select extensions.has_column('public','catalog_proposal_results','evaluation_type_id','catalog_proposal_results has evaluation_type_id column');
select extensions.has_column('public','catalog_proposal_results','evaluation_session_id','catalog_proposal_results has evaluation_session_id column');
select extensions.is((select count(*)::integer from pg_catalog.pg_class c join pg_catalog.pg_namespace n on n.oid=c.relnamespace where n.nspname='public' and c.relname in ('academic_unit_proposal_details','program_proposal_details','program_proposal_academic_units','course_proposal_details','evaluation_type_proposal_details','evaluation_session_proposal_details') and c.relrowsecurity),6,'RLS is enabled on every new details table');
select extensions.is((select bool_and(not has_table_privilege(role_name,table_name,'SELECT')) from (values('anon'),('service_role')) as roles(role_name) cross join unnest(array['public.academic_unit_proposal_details','public.program_proposal_details','public.program_proposal_academic_units','public.course_proposal_details','public.evaluation_type_proposal_details','public.evaluation_session_proposal_details']) as tables(table_name)),true,'anon and service_role have no direct access to proposal details');
select extensions.is(has_table_privilege('authenticated','public.catalog_proposals','INSERT'),false,'API cannot insert proposal state directly');
select extensions.is(has_table_privilege('authenticated','public.catalog_proposal_results','INSERT'),false,'API cannot write proposal results directly');
select extensions.is(has_table_privilege('authenticated','public.catalog_proposal_events','UPDATE'),false,'API cannot rewrite proposal audit events');
select extensions.is(has_table_privilege('authenticated','public.program_proposal_details','INSERT'),false,'API cannot write typed proposal details directly');
select extensions.is((select bool_and(not has_table_privilege('authenticated',table_name,'DELETE')) from unnest(array['public.academic_units','public.programs','public.courses','public.evaluation_types','public.evaluation_sessions']) as tables(table_name)),true,'API cannot physically delete historical canonical references');
select extensions.is((select bool_and(not has_function_privilege('anon',signature::regprocedure,'EXECUTE')) from unnest(array[
  'public.submit_academic_unit_proposal(uuid,text,text,uuid,text,text,text)',
  'public.submit_program_proposal(uuid,text,text,text,uuid[],text)',
  'public.submit_course_proposal(uuid,text,text,text,uuid,uuid,text)',
  'public.submit_evaluation_type_proposal(uuid,text,text,text,text)',
  'public.submit_evaluation_session_proposal(uuid,text,text,text,text)',
  'public.approve_catalog_proposal(uuid,text)','public.reject_catalog_proposal(uuid,text)'
]) as functions(signature)),true,'anon cannot execute M2-A.2 RPCs');
select extensions.is((select bool_and(not has_function_privilege('service_role',signature::regprocedure,'EXECUTE')) from unnest(array[
  'public.submit_academic_unit_proposal(uuid,text,text,uuid,text,text,text)',
  'public.submit_program_proposal(uuid,text,text,text,uuid[],text)',
  'public.submit_course_proposal(uuid,text,text,text,uuid,uuid,text)',
  'public.submit_evaluation_type_proposal(uuid,text,text,text,text)',
  'public.submit_evaluation_session_proposal(uuid,text,text,text,text)',
  'public.approve_catalog_proposal(uuid,text)','public.reject_catalog_proposal(uuid,text)'
]) as functions(signature)),true,'service_role has no M2-A.2 RPC execute grant');
select extensions.is((select bool_and(has_function_privilege('authenticated',signature::regprocedure,'EXECUTE')) from unnest(array[
  'public.submit_academic_unit_proposal(uuid,text,text,uuid,text,text,text)',
  'public.submit_program_proposal(uuid,text,text,text,uuid[],text)',
  'public.submit_course_proposal(uuid,text,text,text,uuid,uuid,text)',
  'public.submit_evaluation_type_proposal(uuid,text,text,text,text)',
  'public.submit_evaluation_session_proposal(uuid,text,text,text,text)',
  'public.approve_catalog_proposal(uuid,text)','public.reject_catalog_proposal(uuid,text)',
  'public.submit_institution_proposal(text,text,uuid)'
]) as functions(signature)),true,'authenticated retains all new and institution proposal RPCs');

set local role authenticated;
select set_config('request.jwt.claim.role','authenticated',true);
select set_config('request.jwt.claim.sub',(select id::text from pg_temp.m2a2_fixtures where label='teacher_a'),true);
select set_config('test.m2a2.institution_id',(select id::text from pg_temp.m2a2_fixtures where label='institution_a'),true);
select set_config('test.m2a2.parent_unit',(select id::text from pg_temp.m2a2_fixtures where label='parent_unit'),true);
select set_config('test.m2a2.program_level',(select id::text from pg_temp.m2a2_fixtures where label='program_level'),true);
select set_config('test.m2a2.year',(select id::text from pg_temp.m2a2_fixtures where label='year'),true);
select set_config('test.m2a2.existing_program',(select id::text from pg_temp.m2a2_fixtures where label='existing_program'),true);
select set_config('test.m2a2.existing_program_code','M2A2-'||replace((select id::text from pg_temp.m2a2_fixtures where label='existing_program'),'-',''),true);
select set_config('test.m2a2.unit_proposal',public.submit_academic_unit_proposal(current_setting('test.m2a2.institution_id')::uuid,'Proposed department','department',current_setting('test.m2a2.parent_unit')::uuid,null,'Submitted unit description','Unit needed for new course')::text,true);
select set_config('test.m2a2.program_proposal',public.submit_program_proposal(current_setting('test.m2a2.institution_id')::uuid,'Existing program',current_setting('test.m2a2.existing_program_code'),'Program description',array[(select id from pg_temp.m2a2_fixtures where label='parent_unit'),(select id from pg_temp.m2a2_fixtures where label='unit_a2')],'Program needed')::text,true);
select set_config('test.m2a2.course_proposal',public.submit_course_proposal(current_setting('test.m2a2.institution_id')::uuid,'New course',null,'Course description',current_setting('test.m2a2.program_level')::uuid,current_setting('test.m2a2.year')::uuid,'Course needed')::text,true);
select set_config('test.m2a2.type_proposal',public.submit_evaluation_type_proposal(current_setting('test.m2a2.institution_id')::uuid,'Project assessment',null,'Type description','Missing evaluation type')::text,true);
select set_config('test.m2a2.session_proposal',public.submit_evaluation_session_proposal(current_setting('test.m2a2.institution_id')::uuid,'Make-up session',null,'Session description','Missing session')::text,true);
select set_config('test.m2a2.rejected_proposal',public.submit_academic_unit_proposal(current_setting('test.m2a2.institution_id')::uuid,'Proposed lab','laboratory',null,null,null,'Review needed')::text,true);
select set_config('test.m2a2.institution_proposal',public.submit_institution_proposal('M2-A2 Institution Proposal '||replace(gen_random_uuid()::text,'-',''),'university',null)::text,true);
select set_config('test.m2a2.institution_reuse_proposal',public.submit_institution_proposal('M2-A2 Test institution_a','university',null)::text,true);
select set_config('test.m2a2.institution_rejection_proposal',public.submit_institution_proposal('M2-A2 Rejected Institution '||replace(gen_random_uuid()::text,'-',''),'ipes',null)::text,true);

select extensions.is((select count(*)::integer from public.catalog_proposals where submitted_by=(select id from pg_temp.m2a2_fixtures where label='teacher_a') and id in (current_setting('test.m2a2.unit_proposal')::uuid,current_setting('test.m2a2.program_proposal')::uuid,current_setting('test.m2a2.course_proposal')::uuid,current_setting('test.m2a2.type_proposal')::uuid,current_setting('test.m2a2.session_proposal')::uuid,current_setting('test.m2a2.rejected_proposal')::uuid,current_setting('test.m2a2.institution_proposal')::uuid)),7,'teacher can submit five new kinds while institution proposal still works');
select extensions.is((select count(*)::integer from public.academic_unit_proposal_details where proposal_id=current_setting('test.m2a2.unit_proposal')::uuid),1,'unit request stores typed fields and its optional parent');
select extensions.is((select count(*)::integer from public.program_proposal_details d join public.program_proposal_academic_units u using(proposal_id) where d.proposal_id=current_setting('test.m2a2.program_proposal')::uuid),2,'program request stores multiple many-to-many unit associations');
select extensions.is((select count(*)::integer from public.course_proposal_details where proposal_id=current_setting('test.m2a2.course_proposal')::uuid and proposed_program_level_id=current_setting('test.m2a2.program_level')::uuid and proposed_academic_year_id=current_setting('test.m2a2.year')::uuid),1,'course request stores coherent program-level and required academic-year context');
select extensions.is((select count(*)::integer from public.evaluation_type_proposal_details where proposal_id=current_setting('test.m2a2.type_proposal')::uuid and proposed_code is null),1,'evaluation type may omit its code');
select extensions.is((select count(*)::integer from public.evaluation_session_proposal_details where proposal_id=current_setting('test.m2a2.session_proposal')::uuid),1,'evaluation session uses its independent typed details table');
select extensions.is((select possible_duplicate from public.catalog_proposals where id=current_setting('test.m2a2.program_proposal')::uuid),true,'existing canonical program is flagged as a possible duplicate without blocking submission');
select extensions.is((select institution_context_id from public.catalog_proposals where id=current_setting('test.m2a2.unit_proposal')::uuid),current_setting('test.m2a2.institution_id')::uuid,'proposal records the explicitly selected institution');
select extensions.is((select count(*)::integer from public.catalog_proposal_events where proposal_id=current_setting('test.m2a2.type_proposal')::uuid and action='submitted' and to_status='pending'),1,'submission creates its audit event');
select set_config('request.jwt.claim.sub',(select id::text from pg_temp.m2a2_fixtures where label='teacher_b'),true);
select extensions.throws_ok(format('select public.submit_evaluation_type_proposal(%L::uuid,%L,%L,%L,%L)',(select id from pg_temp.m2a2_fixtures where label='institution_a'),'No affiliation','NOAFF',null,null),'42501','Institution affiliation required','user without institution affiliation cannot submit for it');
select set_config('request.jwt.claim.sub',(select id::text from pg_temp.m2a2_fixtures where label='member_without_teacher'),true);
select extensions.throws_ok($$select public.submit_evaluation_type_proposal(current_setting('test.m2a2.institution_id')::uuid,'No teacher role','NOTEACH',null,null)$$,'42501','Teacher role required','authenticated account without teacher role cannot submit academic proposals');
select set_config('request.jwt.claim.sub',(select id::text from pg_temp.m2a2_fixtures where label='teacher_a'),true);
select extensions.throws_ok(format('select public.submit_academic_unit_proposal(%L::uuid,%L,%L,%L::uuid,null,null,null)',current_setting('test.m2a2.institution_id'),'Cross institution parent','department',(select id from pg_temp.m2a2_fixtures where label='unit_b')),'23503','Academic unit parent must be active in the selected institution','unit proposal rejects a parent from another institution');
select extensions.throws_ok(format('select public.submit_program_proposal(%L::uuid,%L,null,null,array[%L::uuid],null)',current_setting('test.m2a2.institution_id'),'Cross institution program',(select id from pg_temp.m2a2_fixtures where label='unit_b')),'23503','Program unit must be active in the selected institution','program proposal rejects an associated unit from another institution');
select extensions.throws_ok(format('select public.submit_course_proposal(%L::uuid,%L,null,null,%L::uuid,null,null)',current_setting('test.m2a2.institution_id'),'Course missing year',current_setting('test.m2a2.program_level')),'22023','Program level and academic year must be provided together','course context rejects an incomplete program-level/year pair');
select extensions.is((select count(*)::integer from public.catalog_proposals where submitted_by=(select id from pg_temp.m2a2_fixtures where label='teacher_b')),0,'failed un-affiliated submission leaves no proposal');
select extensions.is((select count(*)::integer from public.catalog_proposals where submitted_by=(select id from pg_temp.m2a2_fixtures where label='teacher_a')),9,'all successful submissions persist without partial rejected-submission rows');
select extensions.throws_ok(format('select public.approve_catalog_proposal(%L::uuid,null)',current_setting('test.m2a2.unit_proposal')),'42501','Not authorized to review catalog proposals','teacher cannot approve a proposal');
select extensions.throws_ok(format('update public.catalog_proposal_results set institution_id=%L::uuid where proposal_id=%L::uuid',(select id from pg_temp.m2a2_fixtures where label='institution_a'),current_setting('test.m2a2.unit_proposal')),'42501',null,'owner cannot modify results directly');
select extensions.throws_ok(format('update public.catalog_proposal_events set reason=%L where proposal_id=%L::uuid','silent change',current_setting('test.m2a2.unit_proposal')),'42501',null,'owner cannot rewrite audit events directly');

set local role anon;
select set_config('request.jwt.claim.sub','',true);
select extensions.throws_ok($$select public.submit_evaluation_session_proposal(current_setting('test.m2a2.institution_id')::uuid,'Anonymous session','ANON',null,null)$$,'42501',null,'unauthenticated caller cannot submit a proposal');
reset role;
select extensions.throws_ok(format('insert into public.catalog_proposals(submitted_by,proposal_kind,institution_context_id) values (%L::uuid,%L,%L::uuid)',(select id from pg_temp.m2a2_fixtures where label='teacher_a'),'unknown_kind',(select id from pg_temp.m2a2_fixtures where label='institution_a')),'23514',null,'unknown proposal kinds are rejected by the database constraint');
select extensions.throws_ok(format('insert into public.catalog_proposal_results(proposal_id,proposal_kind,institution_id,academic_unit_id) values (%L::uuid,%L,%L::uuid,%L::uuid)',current_setting('test.m2a2.rejected_proposal'),'academic_unit',(select id from pg_temp.m2a2_fixtures where label='institution_a'),(select id from pg_temp.m2a2_fixtures where label='unit_b')),'23503',null,'typed result FK rejects a canonical row from another institution');
select extensions.throws_ok(format('insert into public.catalog_proposal_results(proposal_id,proposal_kind,institution_id,program_id) values (%L::uuid,%L,%L::uuid,%L::uuid)',current_setting('test.m2a2.rejected_proposal'),'program',(select id from pg_temp.m2a2_fixtures where label='institution_a'),current_setting('test.m2a2.existing_program')),'23503',null,'typed result parent FK rejects a target kind different from its proposal');

set local role authenticated;
select set_config('request.jwt.claim.role','authenticated',true);
select set_config('request.jwt.claim.sub',(select id::text from pg_temp.m2a2_fixtures where label='teacher_b'),true);
select extensions.is((select count(*)::integer from public.catalog_proposals where id=current_setting('test.m2a2.unit_proposal')::uuid),0,'another teacher cannot read this proposal');
select extensions.is((select count(*)::integer from public.academic_unit_proposal_details where proposal_id=current_setting('test.m2a2.unit_proposal')::uuid),0,'another teacher cannot read typed proposal details');

select set_config('request.jwt.claim.sub',(select id::text from pg_temp.m2a2_fixtures where label='reviewer'),true);
select set_config('test.m2a2.unit_id',public.approve_catalog_proposal(current_setting('test.m2a2.unit_proposal')::uuid,'reviewed unit')::text,true);
select extensions.is(current_setting('test.m2a2.unit_id')::uuid,(select id from public.academic_units where institution_id=current_setting('test.m2a2.institution_id')::uuid and name='Proposed department'),'admin creates and returns the canonical academic unit');
select extensions.is(public.approve_catalog_proposal(current_setting('test.m2a2.program_proposal')::uuid,'reused program'),current_setting('test.m2a2.existing_program')::uuid,'admin reuses an equivalent active canonical program');
select set_config('test.m2a2.course_id',public.approve_catalog_proposal(current_setting('test.m2a2.course_proposal')::uuid,'approved course')::text,true);
select set_config('test.m2a2.type_id',public.approve_catalog_proposal(current_setting('test.m2a2.type_proposal')::uuid,'approved type')::text,true);
select set_config('test.m2a2.session_id',public.approve_catalog_proposal(current_setting('test.m2a2.session_proposal')::uuid,'approved session')::text,true);
select extensions.is((select count(*)::integer from public.program_academic_units where program_id=current_setting('test.m2a2.existing_program')::uuid and academic_unit_id in (current_setting('test.m2a2.parent_unit')::uuid,(select id from pg_temp.m2a2_fixtures where label='unit_a2')) and valid_to is null),2,'approval applies multiple program-unit associations idempotently');
select extensions.is((select count(*)::integer from public.course_offerings where course_id=current_setting('test.m2a2.course_id')::uuid and program_level_id=current_setting('test.m2a2.program_level')::uuid and academic_year_id=current_setting('test.m2a2.year')::uuid and status='active'),1,'course approval creates the requested canonical offering');
select extensions.is((select count(*)::integer from public.courses where id=current_setting('test.m2a2.course_id')::uuid and institution_id=current_setting('test.m2a2.institution_id')::uuid and code like 'proposal-%'),1,'course with optional code receives a stable internal canonical code');
select extensions.is((select count(*)::integer from public.evaluation_types where id=current_setting('test.m2a2.type_id')::uuid and institution_id=current_setting('test.m2a2.institution_id')::uuid and code like 'proposal-%'),1,'evaluation type with optional code receives a stable internal canonical code');
select extensions.is((select count(*)::integer from public.evaluation_sessions where id=current_setting('test.m2a2.session_id')::uuid and institution_id=current_setting('test.m2a2.institution_id')::uuid),1,'session approval creates a local canonical session');
select extensions.is((select count(*)::integer from public.evaluation_sessions where id=current_setting('test.m2a2.session_id')::uuid and code like 'proposal-%'),1,'session with omitted code receives a stable internal canonical code');
select extensions.is((select count(*)::integer from public.catalog_proposal_results where proposal_id=current_setting('test.m2a2.unit_proposal')::uuid and proposal_kind='academic_unit' and academic_unit_id is not null and program_id is null and course_id is null and evaluation_type_id is null and evaluation_session_id is null),1,'typed result points to exactly the academic-unit target');
select extensions.is((select count(*)::integer from public.catalog_proposal_results where proposal_id=current_setting('test.m2a2.program_proposal')::uuid and program_id=current_setting('test.m2a2.existing_program')::uuid and institution_id=current_setting('test.m2a2.institution_id')::uuid),1,'program result references the reused program in the selected institution');
select extensions.is((select count(*)::integer from public.catalog_proposals where id in (current_setting('test.m2a2.unit_proposal')::uuid,current_setting('test.m2a2.program_proposal')::uuid,current_setting('test.m2a2.course_proposal')::uuid,current_setting('test.m2a2.type_proposal')::uuid,current_setting('test.m2a2.session_proposal')::uuid) and status='approved'),5,'all five new categories transition to approved');
select extensions.is((select count(*)::integer from public.catalog_proposal_events where proposal_id=current_setting('test.m2a2.course_proposal')::uuid),2,'approval appends a decision event after submission');
select set_config('request.jwt.claim.sub',(select id::text from pg_temp.m2a2_fixtures where label='teacher_b'),true);
select extensions.is((select count(*)::integer from public.catalog_proposal_results where proposal_id=current_setting('test.m2a2.unit_proposal')::uuid),0,'another teacher cannot read a proposal result');
select extensions.is((select count(*)::integer from public.catalog_proposal_events where proposal_id=current_setting('test.m2a2.unit_proposal')::uuid),0,'another teacher cannot read proposal audit events');
select set_config('request.jwt.claim.sub',(select id::text from pg_temp.m2a2_fixtures where label='reviewer'),true);
select set_config('request.jwt.claim.sub',(select id::text from pg_temp.m2a2_fixtures where label='teacher_a'),true);
select extensions.is((select count(*)::integer from public.catalog_proposal_notifications where proposal_id=current_setting('test.m2a2.course_proposal')::uuid and recipient_user_id=(select id from pg_temp.m2a2_fixtures where label='teacher_a')),1,'approval notifies the proposal author');
select set_config('request.jwt.claim.sub',(select id::text from pg_temp.m2a2_fixtures where label='reviewer'),true);
select extensions.lives_ok(format('select public.reject_catalog_proposal(%L::uuid,%L)',current_setting('test.m2a2.rejected_proposal'),'insufficient catalogue detail'),'authorized admin rejects a pending proposal transactionally');
select extensions.is((select status from public.catalog_proposals where id=current_setting('test.m2a2.rejected_proposal')::uuid),'rejected','rejection changes proposal state');
select extensions.is((select count(*)::integer from public.catalog_proposal_results where proposal_id=current_setting('test.m2a2.rejected_proposal')::uuid),0,'rejected proposal has no canonical result');
select extensions.is((select count(*)::integer from public.catalog_proposal_events where proposal_id=current_setting('test.m2a2.rejected_proposal')::uuid and action='rejected' and reason='insufficient catalogue detail'),1,'rejection audit retains actor action and reason');
select extensions.throws_ok(format('select public.approve_catalog_proposal(%L::uuid,null)',current_setting('test.m2a2.program_proposal')),'P0002','Pending academic catalog proposal not found','second decision on an approved proposal is refused');
select extensions.throws_ok(format('select public.reject_catalog_proposal(%L::uuid,%L)',current_setting('test.m2a2.rejected_proposal'),'second decision'),'P0002','Pending academic catalog proposal not found','second decision on a rejected proposal is refused');

select set_config('request.jwt.claim.sub',(select id::text from pg_temp.m2a2_fixtures where label='teacher_a'),true);
select extensions.is((select count(*)::integer from public.user_institutions where user_id=(select id from pg_temp.m2a2_fixtures where label='teacher_a') and institution_id=current_setting('test.m2a2.institution_id')::uuid),1,'academic approvals do not create duplicate or implicit affiliations');
select set_config('request.jwt.claim.sub',(select id::text from pg_temp.m2a2_fixtures where label='reviewer'),true);
select set_config('test.m2a2.new_institution_id',public.approve_catalog_proposal(current_setting('test.m2a2.institution_proposal')::uuid,'institution still works')::text,true);
select set_config('request.jwt.claim.sub',(select id::text from pg_temp.m2a2_fixtures where label='teacher_a'),true);
select extensions.is((select count(*)::integer from public.catalog_proposal_results where proposal_id=current_setting('test.m2a2.institution_proposal')::uuid and proposal_kind='institution' and institution_id=current_setting('test.m2a2.new_institution_id')::uuid and academic_unit_id is null and program_id is null and course_id is null and evaluation_type_id is null and evaluation_session_id is null),1,'M2-A.1 institution approval still returns its original typed result');
select extensions.is((select count(*)::integer from public.user_institutions where user_id=(select id from pg_temp.m2a2_fixtures where label='teacher_a') and institution_id=current_setting('test.m2a2.new_institution_id')::uuid),0,'institution proposal approval does not add affiliation');
select extensions.is((select status from public.catalog_proposals where id=current_setting('test.m2a2.institution_proposal')::uuid),'approved','generic workflow approves a newly created institution proposal');
select extensions.is((select count(*)::integer from public.catalog_proposal_events where proposal_id=current_setting('test.m2a2.institution_proposal')::uuid and action='approved' and from_status='pending' and to_status='approved' and reason='institution still works'),1,'institution approval records its decision event and reason');
select extensions.is((select count(*)::integer from public.catalog_proposal_notifications where proposal_id=current_setting('test.m2a2.institution_proposal')::uuid and recipient_user_id=(select id from pg_temp.m2a2_fixtures where label='teacher_a')),1,'institution approval notifies the submitter');
select set_config('request.jwt.claim.sub',(select id::text from pg_temp.m2a2_fixtures where label='reviewer'),true);
select extensions.is(public.approve_catalog_proposal(current_setting('test.m2a2.institution_reuse_proposal')::uuid,'reuse institution'),(select id from pg_temp.m2a2_fixtures where label='institution_a'),'generic institution workflow reuses a matching active institution');
select set_config('request.jwt.claim.sub',(select id::text from pg_temp.m2a2_fixtures where label='teacher_a'),true);
select extensions.is((select count(*)::integer from public.catalog_proposal_results where proposal_id=current_setting('test.m2a2.institution_reuse_proposal')::uuid and institution_id=(select id from pg_temp.m2a2_fixtures where label='institution_a')),1,'reused institution is recorded as the typed proposal result');
select set_config('request.jwt.claim.sub',(select id::text from pg_temp.m2a2_fixtures where label='reviewer'),true);
select extensions.lives_ok(format('select public.reject_catalog_proposal(%L::uuid,%L)',current_setting('test.m2a2.institution_rejection_proposal'),'institution not accepted'),'generic workflow rejects an institution proposal');
select set_config('request.jwt.claim.sub',(select id::text from pg_temp.m2a2_fixtures where label='teacher_a'),true);
select extensions.is((select status from public.catalog_proposals where id=current_setting('test.m2a2.institution_rejection_proposal')::uuid),'rejected','institution rejection transitions proposal status');
select extensions.is((select count(*)::integer from public.catalog_proposal_events where proposal_id=current_setting('test.m2a2.institution_rejection_proposal')::uuid and action='rejected' and reason='institution not accepted'),1,'institution rejection records its reason in the audit event');
select extensions.is((select count(*)::integer from public.catalog_proposal_notifications where proposal_id=current_setting('test.m2a2.institution_rejection_proposal')::uuid and recipient_user_id=(select id from pg_temp.m2a2_fixtures where label='teacher_a')),1,'institution rejection notifies the submitter');
select extensions.is((select count(*)::integer from public.catalog_proposal_results where proposal_id=current_setting('test.m2a2.institution_rejection_proposal')::uuid),0,'rejected institution proposal has no canonical result');

select * from extensions.finish();
rollback;
