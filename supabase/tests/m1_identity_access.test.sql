begin;
select plan(17);

-- Deterministic fixtures are created with database-owner privileges. The auth trigger
-- must create profiles; the test transaction is rolled back at the end.
insert into auth.users (id, aud, role, email, encrypted_password, raw_app_meta_data, raw_user_meta_data)
values
  ('10000000-0000-4000-8000-000000000001', 'authenticated', 'authenticated', 'm1-a@example.test', '', '{}', '{"display_name":"Teacher A"}'),
  ('10000000-0000-4000-8000-000000000002', 'authenticated', 'authenticated', 'm1-b@example.test', '', '{}', '{}'),
  ('10000000-0000-4000-8000-000000000003', 'authenticated', 'authenticated', 'm1-system@example.test', '', '{}', '{}'),
  ('10000000-0000-4000-8000-000000000004', 'authenticated', 'authenticated', 'm1-super@example.test', '', '{}', '{}');

insert into public.user_roles (user_id, role_code)
values
  ('10000000-0000-4000-8000-000000000003', 'system_admin'),
  ('10000000-0000-4000-8000-000000000004', 'super_admin');
insert into public.institutions (id, name, kind)
values ('20000000-0000-4000-8000-000000000001', 'M1 Test University', 'university');
insert into public.user_institutions (user_id, institution_id)
values ('10000000-0000-4000-8000-000000000001', '20000000-0000-4000-8000-000000000001');
update public.profiles set professional_identifier = 'M1-UNIQUE-001'
where id = '10000000-0000-4000-8000-000000000001';

select ok(
  exists (select 1 from public.profiles where id = '10000000-0000-4000-8000-000000000001'),
  'Auth user creation creates one linked profile'
);
select is(
  (select display_name from public.profiles where id = '10000000-0000-4000-8000-000000000001'),
  'Teacher A', 'Untrusted metadata is accepted only as display profile data'
);
select throws_ok(
  $$update public.profiles set professional_identifier = 'M1-UNIQUE-001'
    where id = '10000000-0000-4000-8000-000000000002'$$,
  '23505', null, 'Professional identifier is globally unique'
);

set local role authenticated;
select set_config('request.jwt.claim.sub', '10000000-0000-4000-8000-000000000001', true);
select set_config('request.jwt.claim.role', 'authenticated', true);
select is((select count(*)::integer from public.profiles), 1, 'User can read only their own profile');
select is((select count(*)::integer from public.profiles where id = '10000000-0000-4000-8000-000000000002'), 0,
  'Profile of another user is hidden');
update public.profiles set display_name = 'Updated Teacher A'
where id = '10000000-0000-4000-8000-000000000001';
select is((select display_name from public.profiles where id = '10000000-0000-4000-8000-000000000001'),
  'Updated Teacher A', 'User can update allowed fields on their own profile');
update public.profiles set display_name = 'Attempted change'
where id = '10000000-0000-4000-8000-000000000002';
reset role;
select is((select display_name from public.profiles where id = '10000000-0000-4000-8000-000000000002'),
  null, 'User cannot update another profile');

set local role authenticated;
select set_config('request.jwt.claim.sub', '10000000-0000-4000-8000-000000000002', true);
select set_config('request.jwt.claim.role', 'authenticated', true);
select lives_ok(
  $$insert into public.user_institutions (user_id, institution_id)
    values ('10000000-0000-4000-8000-000000000002', '20000000-0000-4000-8000-000000000001')$$,
  'User can declare their own institutional affiliation'
);
select is((select count(*)::integer from public.user_institutions), 1,
  'Institutional affiliation does not reveal another user affiliation');
select throws_ok(
  $$insert into public.user_institutions (user_id, institution_id)
    values ('10000000-0000-4000-8000-000000000001', '20000000-0000-4000-8000-000000000001')$$,
  '42501', null, 'User cannot create an affiliation for another user'
);
select throws_ok(
  $$insert into public.user_roles (user_id, role_code)
    values ('10000000-0000-4000-8000-000000000002', 'super_admin')$$,
  '42501', null, 'Authenticated users cannot write role assignments directly'
);

select set_config('request.jwt.claim.sub', '10000000-0000-4000-8000-000000000003', true);
select throws_ok(
  $$select public.manage_user_role(
    '10000000-0000-4000-8000-000000000002', 'super_admin', 'grant', 'test escalation attempt'
  )$$,
  '42501', 'Not authorized to manage roles', 'System admin cannot assign super_admin'
);
select throws_ok(
  $$select public.manage_user_role(
    '10000000-0000-4000-8000-000000000002', 'support_admin', 'grant', 'approved support onboarding'
  )$$,
  '42501', 'Not authorized to manage roles', 'System admin cannot grant support_admin'
);

select set_config('request.jwt.claim.sub', '10000000-0000-4000-8000-000000000004', true);
select lives_ok(
  $$select public.manage_user_role(
    '10000000-0000-4000-8000-000000000002', 'technical_admin', 'grant', 'approved technical assignment'
  )$$,
  'Super admin can grant a privileged role'
);
select is((select count(*)::integer from public.role_change_events), 1,
  'Only the successful super_admin role change is audited');
select throws_ok(
  $$select public.manage_user_role(
    '10000000-0000-4000-8000-000000000004', 'super_admin', 'revoke', 'test last governor protection'
  )$$,
  '23514', 'At least one super_admin must remain active', 'Last super_admin cannot revoke their own final assignment'
);
reset role;
select throws_ok(
  $$delete from auth.users where id = '10000000-0000-4000-8000-000000000004'$$,
  '23514', 'Cannot delete the last active super_admin account', 'Last super_admin account cannot be deleted'
);

select * from finish();
rollback;
