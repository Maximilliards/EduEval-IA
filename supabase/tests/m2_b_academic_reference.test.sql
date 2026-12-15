begin;
select plan(40);

create temporary table m2b_fixtures (
  label text primary key,
  id uuid not null default gen_random_uuid()
) on commit drop;
insert into pg_temp.m2b_fixtures(label) values
  ('teacher_a'), ('teacher_b'), ('catalog_admin'), ('institution_a'), ('institution_b'),
  ('unit_root'), ('unit_child'), ('unit_other'), ('program_a'), ('program_no_unit'),
  ('level'), ('program_level'), ('course'), ('year'), ('period'), ('offering'), ('program_unit_1'), ('program_unit_2');
grant select on table pg_temp.m2b_fixtures to authenticated;

insert into auth.users(id, aud, role, email, encrypted_password, raw_app_meta_data, raw_user_meta_data)
select id, 'authenticated', 'authenticated', 'm2b-' || label || '-' || replace(id::text, '-', '') || '@example.test', '', '{}', '{}'
from pg_temp.m2b_fixtures where label in ('teacher_a', 'teacher_b', 'catalog_admin');
insert into public.user_roles(user_id, role_code)
select id, 'teacher' from pg_temp.m2b_fixtures where label in ('teacher_a', 'teacher_b');
insert into public.user_roles(user_id, role_code)
select id, 'system_admin' from pg_temp.m2b_fixtures where label = 'catalog_admin';

insert into public.institutions(id, name, kind, status)
select id, 'M2-B Test ' || label, 'university', 'active'
from pg_temp.m2b_fixtures where label in ('institution_a', 'institution_b');
insert into public.user_institutions(user_id, institution_id)
select u.id, i.id
from pg_temp.m2b_fixtures u cross join pg_temp.m2b_fixtures i
where (u.label = 'teacher_a' and i.label = 'institution_a')
   or (u.label = 'teacher_b' and i.label = 'institution_b');

select has_table('public', 'academic_units', 'academic units table exists');
select has_table('public', 'programs', 'programmes table exists');
select has_table('public', 'academic_levels', 'global academic levels table exists');
select has_table('public', 'program_levels', 'programme-level relation exists');
select has_table('public', 'program_academic_units', 'programme-unit relation exists');
select has_table('public', 'courses', 'UE and subject share one course table');
select has_table('public', 'academic_years', 'academic years table exists');
select has_table('public', 'academic_periods', 'academic periods table exists');
select has_table('public', 'course_offerings', 'academic course offerings table exists');
select is((select count(*)::integer from pg_temp.m2b_fixtures where label in ('teacher_a','teacher_b','catalog_admin') and id in (select id from public.profiles)), 3, 'auth fixtures receive matching profiles');
select is((select count(*)::integer from pg_catalog.pg_class c join pg_catalog.pg_namespace n on n.oid=c.relnamespace where n.nspname='public' and c.relname in ('academic_units','programs','academic_levels','program_levels','program_academic_units','courses','academic_years','academic_periods','course_offerings') and c.relrowsecurity), 9, 'RLS is enabled on every M2-B table');
select is(has_table_privilege('anon','public.academic_units','SELECT'), false, 'anon has no academic catalogue access');
select is(has_table_privilege('service_role','public.academic_units','SELECT'), false, 'service_role has no direct academic catalogue grant');
select is(has_table_privilege('authenticated','public.academic_units','DELETE'), false, 'authenticated cannot delete academic units');
select is(has_table_privilege('authenticated','public.program_levels','UPDATE'), false, 'programme-level assignments are immutable through direct API grants');

set local role authenticated;
select set_config('request.jwt.claim.role','authenticated',true);
select set_config('request.jwt.claim.sub',(select id::text from pg_temp.m2b_fixtures where label='catalog_admin'),true);

insert into public.academic_levels(code,label,sort_order) values
  ('m2b-' || replace((select id::text from pg_temp.m2b_fixtures where label='level'),'-',''), 'Test level', 1);
select set_config('test.m2b.level_code','m2b-' || replace((select id::text from pg_temp.m2b_fixtures where label='level'),'-',''),true);
insert into public.academic_units(id,institution_id,unit_type,name)
select (select id from pg_temp.m2b_fixtures where label='unit_root'), (select id from pg_temp.m2b_fixtures where label='institution_a'), 'division_extensible', 'Root unit';
insert into public.academic_units(id,institution_id,parent_unit_id,unit_type,name)
select (select id from pg_temp.m2b_fixtures where label='unit_child'), (select id from pg_temp.m2b_fixtures where label='institution_a'), (select id from pg_temp.m2b_fixtures where label='unit_root'), 'department', 'Child unit';
insert into public.academic_units(id,institution_id,unit_type,name)
select (select id from pg_temp.m2b_fixtures where label='unit_other'), (select id from pg_temp.m2b_fixtures where label='institution_b'), 'laboratory', 'Other institution unit';
insert into public.programs(id,institution_id,name)
select (select id from pg_temp.m2b_fixtures where label='program_a'), (select id from pg_temp.m2b_fixtures where label='institution_a'), 'Programme A';
insert into public.programs(id,institution_id,name)
select (select id from pg_temp.m2b_fixtures where label='program_no_unit'), (select id from pg_temp.m2b_fixtures where label='institution_a'), 'Programme without unit';
insert into public.program_levels(id,program_id,institution_id,level_code)
select (select id from pg_temp.m2b_fixtures where label='program_level'), (select id from pg_temp.m2b_fixtures where label='program_a'), (select id from pg_temp.m2b_fixtures where label='institution_a'), current_setting('test.m2b.level_code');
insert into public.program_academic_units(program_id,academic_unit_id,institution_id)
select (select id from pg_temp.m2b_fixtures where label='program_a'), (select id from pg_temp.m2b_fixtures where label='unit_root'), (select id from pg_temp.m2b_fixtures where label='institution_a');
insert into public.program_academic_units(program_id,academic_unit_id,institution_id)
select (select id from pg_temp.m2b_fixtures where label='program_a'), (select id from pg_temp.m2b_fixtures where label='unit_child'), (select id from pg_temp.m2b_fixtures where label='institution_a');
insert into public.courses(id,institution_id,code,title)
select (select id from pg_temp.m2b_fixtures where label='course'), (select id from pg_temp.m2b_fixtures where label='institution_a'), 'UE-001', 'Course title';
insert into public.academic_years(id,institution_id,label,starts_on,ends_on)
select (select id from pg_temp.m2b_fixtures where label='year'), (select id from pg_temp.m2b_fixtures where label='institution_a'), '2026-2027', '2026-09-01', '2027-08-31';
insert into public.academic_periods(id,academic_year_id,code,label,position,starts_on,ends_on)
select (select id from pg_temp.m2b_fixtures where label='period'), (select id from pg_temp.m2b_fixtures where label='year'), 'S1','Semester 1',1,'2026-09-01','2027-01-31';
insert into public.course_offerings(id,institution_id,course_id,program_level_id,academic_year_id)
select (select id from pg_temp.m2b_fixtures where label='offering'), (select id from pg_temp.m2b_fixtures where label='institution_a'), (select id from pg_temp.m2b_fixtures where label='course'), (select id from pg_temp.m2b_fixtures where label='program_level'), (select id from pg_temp.m2b_fixtures where label='year');
select is((select count(*)::integer from public.program_academic_units where program_id=(select id from pg_temp.m2b_fixtures where label='program_a')),2,'a programme may be associated with multiple academic units');
select is((select count(*)::integer from public.program_academic_units where program_id=(select id from pg_temp.m2b_fixtures where label='program_no_unit')),0,'a programme does not require a primary or any unit');
select is((select count(*)::integer from public.course_offerings where id=(select id from pg_temp.m2b_fixtures where label='offering')),1,'offering joins the course, programme level and academic year');
select throws_ok(format('insert into public.academic_units(institution_id,parent_unit_id,unit_type,name) values (%L::uuid,%L::uuid,%L,%L)',(select id from pg_temp.m2b_fixtures where label='institution_b'),(select id from pg_temp.m2b_fixtures where label='unit_root'),'department','Cross institution child'),'23503',null,'unit parent must belong to the same institution');
select throws_ok(format('insert into public.program_academic_units(program_id,academic_unit_id,institution_id) values (%L::uuid,%L::uuid,%L::uuid)',(select id from pg_temp.m2b_fixtures where label='program_a'),(select id from pg_temp.m2b_fixtures where label='unit_other'),(select id from pg_temp.m2b_fixtures where label='institution_a')),'23503',null,'programme-unit relation cannot cross institutions');
select throws_ok(format('insert into public.program_levels(program_id,institution_id,level_code) values (%L::uuid,%L::uuid,%L)',(select id from pg_temp.m2b_fixtures where label='program_a'),(select id from pg_temp.m2b_fixtures where label='institution_b'),current_setting('test.m2b.level_code')),'23503',null,'programme-level relation cannot use another institution id');
select throws_ok(format('update public.academic_units set parent_unit_id=%L::uuid where id=%L::uuid',(select id from pg_temp.m2b_fixtures where label='unit_child'),(select id from pg_temp.m2b_fixtures where label='unit_root')),'23514','Academic unit hierarchy cannot contain a cycle','unit hierarchy cycle is rejected');
select throws_ok(format('insert into public.courses(institution_id,code,title) values (%L::uuid,%L,%L)',(select id from pg_temp.m2b_fixtures where label='institution_a'),'UE-001','Duplicate'),'23505',null,'course code is unique within institution');
select throws_ok(format('insert into public.program_levels(program_id,institution_id,level_code) values (%L::uuid,%L::uuid,%L)',(select id from pg_temp.m2b_fixtures where label='program_a'),(select id from pg_temp.m2b_fixtures where label='institution_a'),'unknown-level'),'23503',null,'programme level requires a known global level');
select throws_ok(format('insert into public.course_offerings(institution_id,course_id,program_level_id,academic_year_id) values (%L::uuid,%L::uuid,%L::uuid,%L::uuid)',(select id from pg_temp.m2b_fixtures where label='institution_b'),(select id from pg_temp.m2b_fixtures where label='course'),(select id from pg_temp.m2b_fixtures where label='program_level'),(select id from pg_temp.m2b_fixtures where label='year')),'23503',null,'offering cannot mix institutions');
select throws_ok(format('insert into public.academic_periods(academic_year_id,code,label,position,starts_on,ends_on) values (%L::uuid,%L,%L,2,%L,%L)',(select id from pg_temp.m2b_fixtures where label='year'),'OUT','Outside period','2026-08-01','2026-09-30'),'23514','Academic period dates must fall within the academic year','period dates must remain inside the academic year');
select throws_ok(format('insert into public.course_offerings(institution_id,course_id,program_level_id,academic_year_id) values (%L::uuid,%L::uuid,%L::uuid,%L::uuid)',(select id from pg_temp.m2b_fixtures where label='institution_a'),(select id from pg_temp.m2b_fixtures where label='course'),(select id from pg_temp.m2b_fixtures where label='program_level'),(select id from pg_temp.m2b_fixtures where label='year')),'23505',null,'duplicate offering for same course, level and year is rejected');
select lives_ok(format('update public.program_academic_units set valid_to=valid_from+1 where program_id=%L::uuid and academic_unit_id=%L::uuid',(select id from pg_temp.m2b_fixtures where label='program_a'),(select id from pg_temp.m2b_fixtures where label='unit_root')),'programme-unit link can be closed without deleting its history');
select throws_ok(format('update public.program_academic_units set valid_to=%L::date where program_id=%L::uuid and academic_unit_id=%L::uuid','1900-01-01',(select id from pg_temp.m2b_fixtures where label='program_a'),(select id from pg_temp.m2b_fixtures where label='unit_child')),'23514',null,'association end must follow its start');
select lives_ok(format('update public.courses set status=''inactive'' where id=%L::uuid',(select id from pg_temp.m2b_fixtures where label='course')),'catalogue entries can be deactivated');
select throws_ok($$insert into public.academic_levels(code,label,sort_order) values ('   ','Bad level',0)$$,'23514',null,'global level code cannot be blank');
select throws_ok(format('insert into public.academic_years(institution_id,label,starts_on,ends_on) values (%L::uuid,%L,%L,%L)',(select id from pg_temp.m2b_fixtures where label='institution_a'),'bad-year','2027-01-01','2026-01-01'),'23514',null,'academic year end must follow its start');

select set_config('request.jwt.claim.sub',(select id::text from pg_temp.m2b_fixtures where label='teacher_a'),true);
select is((select count(*)::integer from public.academic_units),2,'teacher reads only affiliated institution units');
select is((select count(*)::integer from public.programs),2,'teacher reads only affiliated institution programmes');
select is((select count(*)::integer from public.courses),1,'teacher reads only affiliated institution courses');
select is((select count(*)::integer from public.academic_levels),1,'academic levels are globally readable to authenticated users');
select is((select count(*)::integer from public.course_offerings),1,'teacher reads affiliated institution offers');
select throws_ok(format('insert into public.courses(institution_id,code,title) values (%L::uuid,%L,%L)',(select id from pg_temp.m2b_fixtures where label='institution_a'),'TEACHER','Forbidden'),'42501',null,'teacher cannot write the canonical catalogue');
select is((select count(*)::integer from public.academic_units where institution_id=(select id from pg_temp.m2b_fixtures where label='institution_b')),0,'tenant cannot read another institution academic units');

reset role;
select ok(not exists (select 1 from public.catalog_proposals where proposal_kind <> 'institution'),'M2-B does not activate proposal kinds without typed proposal dependencies');
select * from finish();
rollback;
