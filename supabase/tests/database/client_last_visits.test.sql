-- Days quiet per client (GitHub #220, ticket 01), through public.client_last_visits_on(date) and
-- public.client_last_visits, asserted as the caller.
--
-- A visit is an appointment that is not cancelled and not archived. last_visit_date is the latest
-- visit before "today", next_visit_date the earliest on or after it. days_quiet is NULL while a next
-- visit exists; otherwise it counts from the last visit, else start_date, else the Toronto date of
-- created_at, and is NULL when that baseline is missing or after today. The arithmetic is pinned
-- with fixed dates through the function; the view is checked against the function at
-- business_date(). An admin sees every client; a Cleaner, even one on a client's visits, and anon
-- see nothing.
--
-- Fixtures are built here and rolled back.

begin;

create extension if not exists pgtap with schema extensions;

select plan(22);


-- Fixtures (as postgres, so RLS is bypassed) ---------------------------------------------------

insert into auth.users (id, email) values
	('a8000000-0000-4000-8000-000000000001', 'pgtap.quiet.cleaner@example.test'),
	('a8000000-0000-4000-8000-000000000002', 'pgtap.quiet.admin@example.test');

insert into public.employees (id, user_id, full_name, is_active, is_archived) values
	('e8000000-0000-4000-8000-00000000000a', 'a8000000-0000-4000-8000-000000000001', 'Quiet Cleaner', true, false);

-- Every client gets a created_at far in the past unless the case is about created_at, so only the
-- column under test decides the baseline.
insert into public.clients (id, name, is_active, is_archived, start_date, created_at) values
	('c8000000-0000-4000-8000-000000000001', 'Lapsed Client',        true,  false, '2020-01-01', '2020-01-01 12:00:00+00'),
	('c8000000-0000-4000-8000-000000000002', 'Cancelled Only',       true,  false, '2026-06-20', '2020-01-01 12:00:00+00'),
	('c8000000-0000-4000-8000-000000000003', 'Missed Clock Client',  true,  false, '2020-01-01', '2020-01-01 12:00:00+00'),
	('c8000000-0000-4000-8000-000000000004', 'Booked Today Client',  true,  false, '2020-01-01', '2020-01-01 12:00:00+00'),
	('c8000000-0000-4000-8000-000000000005', 'Booked Later Client',  true,  false, '2020-01-01', '2020-01-01 12:00:00+00'),
	('c8000000-0000-4000-8000-000000000006', 'Start Date Client',    true,  false, '2026-06-10', '2020-01-01 12:00:00+00'),
	('c8000000-0000-4000-8000-000000000007', 'Created Late Client',  true,  false, null,         '2026-11-02 03:00:00+00'),
	('c8000000-0000-4000-8000-000000000008', 'Future Start Client',  true,  false, '2026-07-15', '2020-01-01 12:00:00+00'),
	('c8000000-0000-4000-8000-000000000009', 'No Baseline Client',   true,  false, null,         null),
	('c8000000-0000-4000-8000-00000000000a', 'Archived Client',      false, true,  '2026-06-01', '2020-01-01 12:00:00+00');

insert into public.jobs (id, name, hourly_rate_cents) values
	('b8000000-0000-4000-8000-000000000001', 'pgTAP Quiet Job', 4500);

insert into public.appointments (
	id, client_id, job_id, scheduled_date, scheduled_start_time, scheduled_end_time, status, is_archived
) values
	-- Lapsed: one completed visit 30 days before 2026-06-30; later visits are cancelled or archived.
	('d8000000-0000-4000-8000-000000000001', 'c8000000-0000-4000-8000-000000000001', 'b8000000-0000-4000-8000-000000000001', '2026-05-31', '09:00', '11:00', 'completed', false),
	('d8000000-0000-4000-8000-000000000002', 'c8000000-0000-4000-8000-000000000001', 'b8000000-0000-4000-8000-000000000001', '2026-06-20', '09:00', '11:00', 'cancelled', false),
	('d8000000-0000-4000-8000-000000000003', 'c8000000-0000-4000-8000-000000000001', 'b8000000-0000-4000-8000-000000000001', '2026-06-25', '09:00', '11:00', 'completed', true),
	('d8000000-0000-4000-8000-000000000004', 'c8000000-0000-4000-8000-000000000001', 'b8000000-0000-4000-8000-000000000001', '2026-07-05', '09:00', '11:00', 'cancelled', false),
	('d8000000-0000-4000-8000-000000000005', 'c8000000-0000-4000-8000-000000000001', 'b8000000-0000-4000-8000-000000000001', '2026-07-06', '09:00', '11:00', 'scheduled', true),
	-- Cancelled Only: nothing counts, past or future.
	('d8000000-0000-4000-8000-000000000006', 'c8000000-0000-4000-8000-000000000002', 'b8000000-0000-4000-8000-000000000001', '2026-06-29', '09:00', '11:00', 'cancelled', false),
	('d8000000-0000-4000-8000-000000000007', 'c8000000-0000-4000-8000-000000000002', 'b8000000-0000-4000-8000-000000000001', '2026-07-02', '09:00', '11:00', 'scheduled', true),
	-- Missed Clock: a past visit still in_progress.
	('d8000000-0000-4000-8000-000000000008', 'c8000000-0000-4000-8000-000000000003', 'b8000000-0000-4000-8000-000000000001', '2026-06-25', '09:00', '11:00', 'in_progress', false),
	-- Booked Today: a past visit and one on 2026-06-30.
	('d8000000-0000-4000-8000-000000000009', 'c8000000-0000-4000-8000-000000000004', 'b8000000-0000-4000-8000-000000000001', '2026-01-15', '09:00', '11:00', 'completed', false),
	('d8000000-0000-4000-8000-00000000000a', 'c8000000-0000-4000-8000-000000000004', 'b8000000-0000-4000-8000-000000000001', '2026-06-30', '09:00', '11:00', 'scheduled', false),
	-- Booked Later: only future visits; the earliest is next.
	('d8000000-0000-4000-8000-00000000000b', 'c8000000-0000-4000-8000-000000000005', 'b8000000-0000-4000-8000-000000000001', '2026-08-01', '09:00', '11:00', 'scheduled', false),
	('d8000000-0000-4000-8000-00000000000c', 'c8000000-0000-4000-8000-000000000005', 'b8000000-0000-4000-8000-000000000001', '2026-09-01', '09:00', '11:00', 'scheduled', false);

-- The Cleaner works the Lapsed client's real visit and the Booked Later client's next one.
insert into public.appointment_employees (id, appointment_id, employee_id, admin_notes, is_archived) values
	('f8000000-0000-4000-8000-000000000001', 'd8000000-0000-4000-8000-000000000001', 'e8000000-0000-4000-8000-00000000000a', '', false),
	('f8000000-0000-4000-8000-000000000002', 'd8000000-0000-4000-8000-00000000000b', 'e8000000-0000-4000-8000-00000000000a', '', false);


-- As an admin: the definitions, on 2026-06-30 ---------------------------------------------------

set local role authenticated;
set local request.jwt.claims = '{"sub": "a8000000-0000-4000-8000-000000000002", "role": "authenticated", "app_metadata": {"role": "admin"}}';

select results_eq(
	$$ select last_visit_date, next_visit_date, days_quiet
		 from public.client_last_visits_on('2026-06-30')
		 where client_id = 'c8000000-0000-4000-8000-000000000001' $$,
	$$ values ('2026-05-31'::date, null::date, 30) $$,
	'cancelled and archived visits are ignored, and a last visit 30 days back gives 30 days quiet'
);

select results_eq(
	$$ select last_visit_date, next_visit_date, days_quiet
		 from public.client_last_visits_on('2026-06-30')
		 where client_id = 'c8000000-0000-4000-8000-000000000002' $$,
	$$ values (null::date, null::date, 10) $$,
	'a client whose only appointments are cancelled or archived has no visits and counts from start_date'
);

select results_eq(
	$$ select last_visit_date, days_quiet
		 from public.client_last_visits_on('2026-06-30')
		 where client_id = 'c8000000-0000-4000-8000-000000000003' $$,
	$$ values ('2026-06-25'::date, 5) $$,
	'a past in_progress visit counts as the last visit'
);

select results_eq(
	$$ select last_visit_date, next_visit_date, days_quiet
		 from public.client_last_visits_on('2026-06-30')
		 where client_id = 'c8000000-0000-4000-8000-000000000004' $$,
	$$ values ('2026-01-15'::date, '2026-06-30'::date, null::integer) $$,
	'a visit on today is the next visit, so the client is not quiet'
);

select results_eq(
	$$ select last_visit_date, next_visit_date, days_quiet
		 from public.client_last_visits_on('2026-06-30')
		 where client_id = 'c8000000-0000-4000-8000-000000000005' $$,
	$$ values (null::date, '2026-08-01'::date, null::integer) $$,
	'the earliest later visit is the next visit, so the client is not quiet'
);

select results_eq(
	$$ select last_visit_date, next_visit_date, days_quiet
		 from public.client_last_visits_on('2026-06-30')
		 where client_id = 'c8000000-0000-4000-8000-000000000006' $$,
	$$ values (null::date, null::date, 20) $$,
	'a client with no visits counts from start_date'
);

select is(
	(select days_quiet from public.client_last_visits_on('2026-11-11')
		where client_id = 'c8000000-0000-4000-8000-000000000007'),
	10,
	'with no start_date, a client created at 2026-11-02 03:00 UTC counts from Toronto 2026-11-01'
);

select is(
	(select days_quiet from public.client_last_visits_on('2026-06-30')
		where client_id = 'c8000000-0000-4000-8000-000000000008'),
	null::integer,
	'a start_date after today gives no days quiet'
);

select is(
	(select days_quiet from public.client_last_visits_on('2026-06-30')
		where client_id = 'c8000000-0000-4000-8000-000000000009'),
	null::integer,
	'a client with no visits, start_date or created_at gives no days quiet'
);

select is(
	(select days_quiet from public.client_last_visits_on('2026-06-30')
		where client_id = 'c8000000-0000-4000-8000-000000000007'),
	null::integer,
	'a client created after today gives no days quiet'
);

select results_eq(
	$$ select name, is_active, is_archived, days_quiet
		 from public.client_last_visits_on('2026-06-30')
		 where client_id = 'c8000000-0000-4000-8000-00000000000a' $$,
	$$ values ('Archived Client'::text, false, true, 29) $$,
	'an inactive, archived client is still returned, with its name and flags'
);

select results_eq(
	$$ select client_id from public.client_last_visits_on('2026-06-30')
		 where client_id::text like 'c8000000-%' order by client_id $$,
	$$ select id from public.clients where id::text like 'c8000000-%' order by id $$,
	'an admin gets one row per client from the function, archived included'
);

select results_eq(
	$$ select client_id from public.client_last_visits
		 where client_id::text like 'c8000000-%' order by client_id $$,
	$$ select id from public.clients where id::text like 'c8000000-%' order by id $$,
	'an admin gets one row per client from the view, archived included'
);

select results_eq(
	$$ select * from public.client_last_visits order by client_id $$,
	$$ select * from public.client_last_visits_on(public.business_date()) order by client_id $$,
	'the view returns the function''s rows at business_date()'
);


-- As a Cleaner on two of these clients' visits --------------------------------------------------

set local request.jwt.claims = '{"sub": "a8000000-0000-4000-8000-000000000001", "role": "authenticated"}';

select is_empty(
	$$ select * from public.client_last_visits $$,
	'a Cleaner gets no rows from the view, even for clients she works for'
);

select is_empty(
	$$ select * from public.client_last_visits_on('2026-06-30') $$,
	'a Cleaner gets no rows from the function, even for clients she works for'
);


-- As anon --------------------------------------------------------------------------------------

set local role anon;
set local request.jwt.claims = '{"role": "anon"}';

select throws_ok(
	$$ select * from public.client_last_visits $$,
	'42501',
	null,
	'anon cannot select the view'
);

select throws_ok(
	$$ select * from public.client_last_visits_on('2026-06-30') $$,
	'42501',
	null,
	'anon cannot execute the function'
);

reset role;


-- Shape ----------------------------------------------------------------------------------------

select isnt_definer('public', 'client_last_visits_on', array['date'],
	'client_last_visits_on runs with the caller''s rights');

select ok(
	(select 'security_invoker=true' = any(reloptions) from pg_class where oid = 'public.client_last_visits'::regclass),
	'client_last_visits is a security_invoker view'
);

select function_privs_are('public', 'client_last_visits_on', array['date'], 'authenticated', array['EXECUTE'],
	'authenticated can execute client_last_visits_on');

select table_privs_are('public', 'client_last_visits', 'authenticated', array['SELECT'],
	'authenticated can only select client_last_visits');

select * from finish();

rollback;
