-- What a Cleaner can read about clients (GitHub #70, data part), asserted as the caller.
--
-- A Cleaner gets no rows from public.clients, so no email, phone, notes or address. Through
-- public.clients_employee_view she gets the id and name of the non-archived clients on her own live
-- visits, past and upcoming, and through the computed relationship the schedule pages embed. An
-- admin keeps every client, archived ones included. These tests pin what each role gets back, never
-- how the view is built.
--
-- Fixtures are built here and rolled back; nothing depends on seed.sql or test-data.sql.

begin;

create extension if not exists pgtap with schema extensions;

select plan(18);


-- Fixtures (as postgres, so RLS is bypassed) ---------------------------------------------------

insert into auth.users (id, email) values
	('a5000000-0000-4000-8000-000000000001', 'pgtap.clients.ana@example.test'),
	('a5000000-0000-4000-8000-000000000002', 'pgtap.clients.bea@example.test'),
	('a5000000-0000-4000-8000-000000000003', 'pgtap.clients.admin@example.test');

insert into public.employees (id, user_id, full_name, is_active, is_archived) values
	('e5000000-0000-4000-8000-00000000000a', 'a5000000-0000-4000-8000-000000000001', 'Ana Clients', true, false),
	('e5000000-0000-4000-8000-00000000000b', 'a5000000-0000-4000-8000-000000000002', 'Bea Clients', true, false);

insert into public.clients (id, name, email, phone, notes, address, is_active, is_archived) values
	('c5000000-0000-4000-8000-000000000001', 'Past Client',     'past@example.test',     '555-0001', 'gate code 1', '1 Past St',     true,  false),
	('c5000000-0000-4000-8000-000000000002', 'Upcoming Client', 'upcoming@example.test', '555-0002', 'gate code 2', '2 Upcoming St', true,  false),
	('c5000000-0000-4000-8000-000000000003', 'Bea Only Client', 'bea@example.test',      '555-0003', 'gate code 3', '3 Bea St',      true,  false),
	('c5000000-0000-4000-8000-000000000004', 'Archived Client', 'archived@example.test', '555-0004', 'gate code 4', '4 Archived St', true,  true),
	('c5000000-0000-4000-8000-000000000005', 'Removed Client',  'removed@example.test',  '555-0005', 'gate code 5', '5 Removed St',  true,  false),
	('c5000000-0000-4000-8000-000000000006', 'Inactive Client', 'inactive@example.test', '555-0006', 'gate code 6', '6 Inactive St', false, false);

insert into public.jobs (id, name, hourly_rate_cents) values
	('b5000000-0000-4000-8000-000000000001', 'pgTAP Clients Job', 4500);

insert into public.appointments (
	id, client_id, job_id, scheduled_date, scheduled_start_time, scheduled_end_time
) values
	('d5000000-0000-4000-8000-000000000001', 'c5000000-0000-4000-8000-000000000001', 'b5000000-0000-4000-8000-000000000001', '2020-01-06', '09:00', '11:00'),
	('d5000000-0000-4000-8000-000000000002', 'c5000000-0000-4000-8000-000000000002', 'b5000000-0000-4000-8000-000000000001', '2099-01-06', '09:00', '11:00'),
	('d5000000-0000-4000-8000-000000000003', 'c5000000-0000-4000-8000-000000000003', 'b5000000-0000-4000-8000-000000000001', '2099-01-07', '09:00', '11:00'),
	('d5000000-0000-4000-8000-000000000004', 'c5000000-0000-4000-8000-000000000004', 'b5000000-0000-4000-8000-000000000001', '2099-01-08', '09:00', '11:00'),
	('d5000000-0000-4000-8000-000000000005', 'c5000000-0000-4000-8000-000000000005', 'b5000000-0000-4000-8000-000000000001', '2099-01-09', '09:00', '11:00'),
	('d5000000-0000-4000-8000-000000000006', 'c5000000-0000-4000-8000-000000000006', 'b5000000-0000-4000-8000-000000000001', '2099-01-10', '09:00', '11:00');

-- Ana is on every visit but Bea's and the one she was removed from (archived assignment).
insert into public.appointment_employees (id, appointment_id, employee_id, admin_notes, is_archived) values
	('f5000000-0000-4000-8000-000000000001', 'd5000000-0000-4000-8000-000000000001', 'e5000000-0000-4000-8000-00000000000a', '', false),
	('f5000000-0000-4000-8000-000000000002', 'd5000000-0000-4000-8000-000000000002', 'e5000000-0000-4000-8000-00000000000a', '', false),
	('f5000000-0000-4000-8000-000000000003', 'd5000000-0000-4000-8000-000000000003', 'e5000000-0000-4000-8000-00000000000b', '', false),
	('f5000000-0000-4000-8000-000000000004', 'd5000000-0000-4000-8000-000000000004', 'e5000000-0000-4000-8000-00000000000a', '', false),
	('f5000000-0000-4000-8000-000000000005', 'd5000000-0000-4000-8000-000000000005', 'e5000000-0000-4000-8000-00000000000a', '', true),
	('f5000000-0000-4000-8000-000000000006', 'd5000000-0000-4000-8000-000000000006', 'e5000000-0000-4000-8000-00000000000a', '', false);


-- As Ana ---------------------------------------------------------------------------------------

set local role authenticated;
set local request.jwt.claims = '{"sub": "a5000000-0000-4000-8000-000000000001", "role": "authenticated"}';

select is_empty(
	$$ select * from public.clients $$,
	'a Cleaner gets no row from clients, so no email, phone, notes or address'
);

select results_eq(
	$$ select id from public.clients_employee_view order by id $$,
	$$ values
		('c5000000-0000-4000-8000-000000000001'::uuid),
		('c5000000-0000-4000-8000-000000000002'::uuid),
		('c5000000-0000-4000-8000-000000000006'::uuid) $$,
	'a Cleaner sees the clients on her live past and upcoming visits, an inactive one included'
);

select is_empty(
	$$ select id from public.clients_employee_view where id = 'c5000000-0000-4000-8000-000000000003' $$,
	'a Cleaner does not see a client whose visit only a colleague is assigned to'
);

select is_empty(
	$$ select id from public.clients_employee_view where id = 'c5000000-0000-4000-8000-000000000004' $$,
	'a Cleaner does not see an archived client, even on her own visit'
);

select is_empty(
	$$ select id from public.clients_employee_view where id = 'c5000000-0000-4000-8000-000000000005' $$,
	'a Cleaner does not see the client of a visit she was removed from'
);

select results_eq(
	$$ select name from public.clients_employee_view where id = 'c5000000-0000-4000-8000-000000000001' $$,
	$$ values ('Past Client'::text) $$,
	'the view returns the client name'
);

select results_eq(
	$$ select a.id, (public.clients(a)).name
		 from public.appointments_employee_view a
		 where a.id in ('d5000000-0000-4000-8000-000000000001', 'd5000000-0000-4000-8000-000000000002')
		 order by a.id $$,
	$$ values
		('d5000000-0000-4000-8000-000000000001'::uuid, 'Past Client'::text),
		('d5000000-0000-4000-8000-000000000002'::uuid, 'Upcoming Client'::text) $$,
	'the schedule embed returns the client name for her past and upcoming visits'
);

select is_empty(
	$$ select c.id
		 from public.appointments_employee_view a
		 cross join lateral public.clients(a) c
		 where a.id = 'd5000000-0000-4000-8000-000000000004' $$,
	'the schedule embed returns no client for a visit whose client is archived'
);

select throws_ok(
	$$ select email from public.clients_employee_view $$,
	'42703',
	null,
	'a Cleaner cannot ask the view for the email column'
);


-- As Bea ---------------------------------------------------------------------------------------

set local request.jwt.claims = '{"sub": "a5000000-0000-4000-8000-000000000002", "role": "authenticated"}';

select results_eq(
	$$ select id from public.clients_employee_view $$,
	$$ values ('c5000000-0000-4000-8000-000000000003'::uuid) $$,
	'a Cleaner sees only her own client, not the ones Ana works for'
);


-- As an admin ----------------------------------------------------------------------------------

set local request.jwt.claims = '{"sub": "a5000000-0000-4000-8000-000000000003", "role": "authenticated", "app_metadata": {"role": "admin"}}';

select results_eq(
	$$ select count(*)::int from public.clients where id::text like 'c5000000-%' $$,
	$$ values (6) $$,
	'an admin still reads every client from clients, archived included'
);

select results_eq(
	$$ select email, phone, notes, address from public.clients where id = 'c5000000-0000-4000-8000-000000000004' $$,
	$$ values ('archived@example.test'::text, '555-0004'::text, 'gate code 4'::text, '4 Archived St'::text) $$,
	'an admin still reads every column of an archived client'
);

select results_eq(
	$$ select count(*)::int from public.clients_employee_view where id::text like 'c5000000-%' $$,
	$$ values (6) $$,
	'an admin gets every client through the view'
);


-- As anon --------------------------------------------------------------------------------------

set local role anon;
set local request.jwt.claims = '{"role": "anon"}';

select throws_ok(
	$$ select id from public.clients_employee_view $$,
	'42501',
	null,
	'anon cannot select the clients view'
);

reset role;


-- Shape ----------------------------------------------------------------------------------------

select columns_are('public', 'clients_employee_view', array['id', 'name'],
	'the clients view exposes only id and name');

select is(
	(select prosecdef from pg_proc where oid = 'private.clients_employee_view()'::regprocedure),
	true,
	'private.clients_employee_view() runs with definer rights'
);

select isnt_definer('public', 'clients', array['appointments_employee_view'],
	'computed relationship appointment -> client is SECURITY INVOKER');

select is(
	(select proconfig from pg_proc where oid = 'public.clients(public.appointments_employee_view)'::regprocedure),
	null,
	'the client embed carries no SET clause, so it stays inlinable'
);

select * from finish();

rollback;
