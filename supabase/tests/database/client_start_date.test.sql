-- 20261220120000: every client gets an optional start date (GitHub #221). Pins the column,
-- private.backfill_clients_start_date(), and that a Cleaner still sees only id and name.
--
-- Clients are inserted with chosen created_at and start_date values, then the backfill runs.
-- Fixtures are built here and rolled back.

begin;

create extension if not exists pgtap with schema extensions;

select plan(16);


-- Column ---------------------------------------------------------------------------------------

select col_type_is('public', 'clients', 'start_date', 'date', 'clients.start_date is a date');
select col_is_null('public', 'clients', 'start_date', 'clients.start_date is nullable');
select col_hasnt_default('public', 'clients', 'start_date', 'clients.start_date has no default');


-- Fixtures (as postgres) -----------------------------------------------------------------------

insert into auth.users (id, email) values
	('a7000000-0000-4000-8000-000000000001', 'pgtap.startdate.cleaner@example.test');

insert into public.employees (id, user_id, full_name, is_active, is_archived) values
	('e7000000-0000-4000-8000-00000000000a', 'a7000000-0000-4000-8000-000000000001', 'Start Date Cleaner', true, false);

-- c1: 22:00 Eastern on Feb 28. c2: daytime. c3: no created_at. c4: start date already chosen.
insert into public.clients (id, name, created_at, updated_at, start_date) values
	('c7000000-0000-4000-8000-000000000001', 'Late Evening Client', '2026-03-01 03:00:00+00', '2026-04-01 12:00:00+00', null),
	('c7000000-0000-4000-8000-000000000002', 'Daytime Client',      '2026-06-15 16:00:00+00', '2026-07-01 12:00:00+00', null),
	('c7000000-0000-4000-8000-000000000003', 'No Created Client',   null,                     '2026-08-01 12:00:00+00', null),
	('c7000000-0000-4000-8000-000000000004', 'Chosen Date Client',  '2026-06-15 16:00:00+00', '2026-09-01 12:00:00+00', '2020-01-02');

insert into public.jobs (id, name, hourly_rate_cents) values
	('b7000000-0000-4000-8000-000000000001', 'pgTAP Start Date Job', 4500);

insert into public.appointments (
	id, client_id, job_id, scheduled_date, scheduled_start_time, scheduled_end_time
) values
	('d7000000-0000-4000-8000-000000000001', 'c7000000-0000-4000-8000-000000000001', 'b7000000-0000-4000-8000-000000000001', '2099-01-06', '09:00', '11:00');

insert into public.appointment_employees (id, appointment_id, employee_id, admin_notes, is_archived) values
	('f7000000-0000-4000-8000-000000000001', 'd7000000-0000-4000-8000-000000000001', 'e7000000-0000-4000-8000-00000000000a', '', false);


-- Backfill -------------------------------------------------------------------------------------

select is(
	private.backfill_clients_start_date(),
	2,
	'the backfill fills the two clients with a created_at and no start date'
);

select is(
	(select start_date from public.clients where id = 'c7000000-0000-4000-8000-000000000001'),
	'2026-02-28'::date,
	'a client created at 22:00 Toronto keeps that Toronto day'
);

select is(
	(select start_date from public.clients where id = 'c7000000-0000-4000-8000-000000000002'),
	'2026-06-15'::date,
	'a client created in the daytime gets that day'
);

select is(
	(select start_date from public.clients where id = 'c7000000-0000-4000-8000-000000000003'),
	null::date,
	'a client with no created_at keeps no start date'
);

select is(
	(select start_date from public.clients where id = 'c7000000-0000-4000-8000-000000000004'),
	'2020-01-02'::date,
	'a client that already has a start date keeps it'
);

select results_eq(
	$$ select updated_at from public.clients where id::text like 'c7000000-%' order by id $$,
	$$ values
		('2026-04-01 12:00:00+00'::timestamptz),
		('2026-07-01 12:00:00+00'::timestamptz),
		('2026-08-01 12:00:00+00'::timestamptz),
		('2026-09-01 12:00:00+00'::timestamptz) $$,
	'the backfill leaves updated_at unchanged'
);

select is(
	private.backfill_clients_start_date(),
	0,
	'running the backfill again fills nothing'
);

select results_eq(
	$$ select start_date from public.clients where id::text like 'c7000000-%' order by id $$,
	$$ values ('2026-02-28'::date), ('2026-06-15'::date), (null::date), ('2020-01-02'::date) $$,
	'running the backfill again changes no start date'
);

-- The set_updated_at trigger is back on after the backfill.
update public.clients set name = 'Daytime Client Renamed' where id = 'c7000000-0000-4000-8000-000000000002';

select isnt(
	(select updated_at from public.clients where id = 'c7000000-0000-4000-8000-000000000002'),
	'2026-07-01 12:00:00+00'::timestamptz,
	'an ordinary update after the backfill still bumps updated_at'
);


-- Grants ---------------------------------------------------------------------------------------

select ok(
	not has_function_privilege('anon', 'private.backfill_clients_start_date()', 'EXECUTE'),
	'anon cannot execute the backfill'
);

select ok(
	not has_function_privilege('authenticated', 'private.backfill_clients_start_date()', 'EXECUTE'),
	'authenticated cannot execute the backfill'
);


-- As a Cleaner ---------------------------------------------------------------------------------

set local role authenticated;
set local request.jwt.claims = '{"sub": "a7000000-0000-4000-8000-000000000001", "role": "authenticated"}';

select is(
	(select string_agg(column_name::text, ',' order by column_name::text)
		from information_schema.columns
		where table_schema = 'public' and table_name = 'clients_employee_view'),
	'id,name',
	'a Cleaner''s client view still has exactly id and name'
);

select throws_ok(
	$$ select start_date from public.clients_employee_view $$,
	'42703',
	null,
	'a Cleaner cannot select start_date from the client view'
);

reset role;

select * from finish();

rollback;
