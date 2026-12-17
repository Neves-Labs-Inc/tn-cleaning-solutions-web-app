-- 20261217120000: a Series stores default times, notes, crew, a cadence anchor and a generated-through
-- date. Pins the new columns, RLS on recurrence_series_employees, and
-- private.backfill_recurrence_series_defaults().
--
-- Series are inserted with no anchor (as every live Series is before the migration), then the backfill
-- runs. Fixtures are built here and rolled back.

begin;

create extension if not exists pgtap with schema extensions;

select plan(21);


-- Fixtures (as postgres) -----------------------------------------------------------------------

insert into auth.users (id, email) values
	('a9000000-0000-4000-8000-000000000001', 'pgtap.series.admin@example.test'),
	('a9000000-0000-4000-8000-000000000002', 'pgtap.series.cleaner@example.test'),
	('a9000000-0000-4000-8000-000000000003', 'pgtap.series.other@example.test');

insert into public.employees (id, user_id, full_name, is_active, is_archived) values
	('e9000000-0000-4000-8000-00000000000a', 'a9000000-0000-4000-8000-000000000002', 'Cleaner A', true, false),
	('e9000000-0000-4000-8000-00000000000b', 'a9000000-0000-4000-8000-000000000003', 'Cleaner B', true, false);

insert into public.clients (id, name) values
	('c9000000-0000-4000-8000-000000000001', 'pgTAP Series Defaults Client');

insert into public.client_locations (id, client_id, label, address) values
	('c9100000-0000-4000-8000-000000000001', 'c9000000-0000-4000-8000-000000000001', 'Home', '1 Series Rd'),
	('c9100000-0000-4000-8000-000000000002', 'c9000000-0000-4000-8000-000000000001', 'Cottage', '2 Series Rd');

insert into public.jobs (id, name, hourly_rate_cents) values
	('b9000000-0000-4000-8000-000000000001', 'Standard', 4500),
	('b9000000-0000-4000-8000-000000000002', 'Deep', 6000);

-- s1: latest non-cancelled visit is not the latest visit. s2: only cancelled visits.
-- s3: a visit past start + 6 months. s4: no visits.
insert into public.recurrence_series (id, interval_unit, interval_count, start_date, client_id, job_id, location_id, is_active) values
	('59000000-0000-4000-8000-000000000001', 'week', 1, '2026-03-02', 'c9000000-0000-4000-8000-000000000001', 'b9000000-0000-4000-8000-000000000001', 'c9100000-0000-4000-8000-000000000001', true),
	('59000000-0000-4000-8000-000000000002', 'week', 1, '2026-05-04', 'c9000000-0000-4000-8000-000000000001', 'b9000000-0000-4000-8000-000000000001', null, true),
	('59000000-0000-4000-8000-000000000003', 'week', 1, '2026-01-05', 'c9000000-0000-4000-8000-000000000001', 'b9000000-0000-4000-8000-000000000001', null, true),
	('59000000-0000-4000-8000-000000000004', 'week', 1, '2026-06-01', 'c9000000-0000-4000-8000-000000000001', 'b9000000-0000-4000-8000-000000000001', 'c9100000-0000-4000-8000-000000000001', true);

insert into public.appointments (
	id, client_id, job_id, location_id, recurrence_series_id, scheduled_date, scheduled_start_time, scheduled_end_time, notes, status, is_archived
) values
	-- s1: d1 early, d2 the source (Deep job, Cottage), d3 cancelled and later, d4 archived and latest.
	('d9000000-0000-4000-8000-000000000001', 'c9000000-0000-4000-8000-000000000001', 'b9000000-0000-4000-8000-000000000001', 'c9100000-0000-4000-8000-000000000001', '59000000-0000-4000-8000-000000000001', '2026-03-02', '09:00', '11:00', 'early', 'scheduled', false),
	('d9000000-0000-4000-8000-000000000002', 'c9000000-0000-4000-8000-000000000001', 'b9000000-0000-4000-8000-000000000002', 'c9100000-0000-4000-8000-000000000002', '59000000-0000-4000-8000-000000000001', '2026-03-09', '10:00', '12:00', 'source', 'scheduled', false),
	('d9000000-0000-4000-8000-000000000003', 'c9000000-0000-4000-8000-000000000001', 'b9000000-0000-4000-8000-000000000001', 'c9100000-0000-4000-8000-000000000001', '59000000-0000-4000-8000-000000000001', '2026-03-16', '13:00', '14:00', 'cancelled one', 'cancelled', false),
	('d9000000-0000-4000-8000-000000000004', 'c9000000-0000-4000-8000-000000000001', 'b9000000-0000-4000-8000-000000000001', 'c9100000-0000-4000-8000-000000000001', '59000000-0000-4000-8000-000000000001', '2026-04-20', '15:00', '16:00', 'archived one', 'scheduled', true),
	-- s2: two cancelled visits; the later one is the source.
	('d9000000-0000-4000-8000-000000000005', 'c9000000-0000-4000-8000-000000000001', 'b9000000-0000-4000-8000-000000000001', null, '59000000-0000-4000-8000-000000000002', '2026-05-04', '08:00', '09:00', 'first cancelled', 'cancelled', false),
	('d9000000-0000-4000-8000-000000000006', 'c9000000-0000-4000-8000-000000000001', 'b9000000-0000-4000-8000-000000000001', null, '59000000-0000-4000-8000-000000000002', '2026-05-11', '08:30', '09:30', 'last cancelled', 'cancelled', false),
	-- s3: a first visit and one far past start + 6 months.
	('d9000000-0000-4000-8000-000000000007', 'c9000000-0000-4000-8000-000000000001', 'b9000000-0000-4000-8000-000000000001', null, '59000000-0000-4000-8000-000000000003', '2026-01-05', '09:00', '10:00', null, 'scheduled', false),
	('d9000000-0000-4000-8000-000000000008', 'c9000000-0000-4000-8000-000000000001', 'b9000000-0000-4000-8000-000000000001', null, '59000000-0000-4000-8000-000000000003', '2026-12-28', '09:30', '10:30', 'far tail', 'scheduled', false);

-- The source of s1 has Cleaner A live and Cleaner B archived.
insert into public.appointment_employees (appointment_id, employee_id, admin_notes, is_archived) values
	('d9000000-0000-4000-8000-000000000002', 'e9000000-0000-4000-8000-00000000000a', '', false),
	('d9000000-0000-4000-8000-000000000002', 'e9000000-0000-4000-8000-00000000000b', '', true),
	('d9000000-0000-4000-8000-000000000001', 'e9000000-0000-4000-8000-00000000000b', '', false);


-- Schema ---------------------------------------------------------------------------------------

select has_column('public', 'recurrence_series', 'anchor_date', 'recurrence_series has anchor_date');
select has_column('public', 'recurrence_series', 'generated_through', 'recurrence_series has generated_through');
select has_column('public', 'recurrence_series', 'default_start_time', 'recurrence_series has default_start_time');
select has_column('public', 'recurrence_series', 'default_end_time', 'recurrence_series has default_end_time');
select has_column('public', 'recurrence_series', 'default_notes', 'recurrence_series has default_notes');

select results_eq(
	$$ select count(*)::int from pg_attribute
	   where attrelid = 'public.recurrence_series'::regclass
	     and attname in ('anchor_date', 'generated_through', 'default_start_time', 'default_end_time', 'default_notes')
	     and attnotnull $$,
	$$ values (0) $$,
	'none of the new columns is NOT NULL'
);

select results_eq(
	$$ select relrowsecurity from pg_class where oid = 'public.recurrence_series_employees'::regclass $$,
	$$ values (true) $$,
	'recurrence_series_employees has RLS on'
);


-- Backfill -------------------------------------------------------------------------------------

select results_eq(
	$$ select private.backfill_recurrence_series_defaults() >= 4 $$,
	$$ values (true) $$,
	'the backfill fills at least the four Series here'
);

select results_eq(
	$$ select anchor_date, generated_through, default_start_time, default_end_time, default_notes, job_id, location_id
	   from public.recurrence_series where id = '59000000-0000-4000-8000-000000000001' $$,
	$$ values ('2026-03-09'::date, '2026-09-02'::date, '10:00'::time, '12:00'::time, 'source'::text,
	           'b9000000-0000-4000-8000-000000000002'::uuid, 'c9100000-0000-4000-8000-000000000002'::uuid) $$,
	'a Series takes its anchor, defaults, Job and location from its latest non-cancelled visit; generated_through is start + 6 months when no visit is later'
);

select set_eq(
	$$ select employee_id from public.recurrence_series_employees where series_id = '59000000-0000-4000-8000-000000000001' $$,
	array['e9000000-0000-4000-8000-00000000000a']::uuid[],
	'the default crew is the source visit''s unarchived crew only'
);

select results_eq(
	$$ select anchor_date, generated_through, default_start_time, default_notes
	   from public.recurrence_series where id = '59000000-0000-4000-8000-000000000002' $$,
	$$ values ('2026-05-11'::date, '2026-11-04'::date, '08:30'::time, 'last cancelled'::text) $$,
	'a Series with only cancelled visits falls back to its latest visit of any status'
);

select results_eq(
	$$ select anchor_date, generated_through, default_end_time, default_notes
	   from public.recurrence_series where id = '59000000-0000-4000-8000-000000000003' $$,
	$$ values ('2026-12-28'::date, '2026-12-28'::date, '10:30'::time, 'far tail'::text) $$,
	'generated_through is the latest visit when it is past start + 6 months'
);

select results_eq(
	$$ select anchor_date, generated_through, default_start_time, default_end_time, default_notes, job_id, location_id
	   from public.recurrence_series where id = '59000000-0000-4000-8000-000000000004' $$,
	$$ values ('2026-06-01'::date, '2026-12-01'::date, null::time, null::time, null::text,
	           'b9000000-0000-4000-8000-000000000001'::uuid, 'c9100000-0000-4000-8000-000000000001'::uuid) $$,
	'a Series with no visits gets start_date as anchor, start + 6 months, NULL defaults and keeps its Job and location'
);

select results_eq(
	$$ select count(*)::int from public.recurrence_series_employees
	   where series_id in ('59000000-0000-4000-8000-000000000002', '59000000-0000-4000-8000-000000000003', '59000000-0000-4000-8000-000000000004') $$,
	$$ values (0) $$,
	'a Series whose source visit has no crew gets no default crew'
);

select results_eq(
	$$ select private.backfill_recurrence_series_defaults() $$,
	$$ values (0) $$,
	'a second run fills nothing'
);

select results_eq(
	$$ select count(*)::int from public.appointments where recurrence_series_id::text like '59000000-%' $$,
	$$ values (8) $$,
	'the backfill adds and removes no visits'
);


-- RLS on recurrence_series_employees -----------------------------------------------------------

set local role authenticated;
set local request.jwt.claims = '{"sub": "a9000000-0000-4000-8000-000000000001", "role": "authenticated", "app_metadata": {"role": "admin"}}';

select results_eq(
	$$ select count(*)::int from public.recurrence_series_employees where series_id = '59000000-0000-4000-8000-000000000001' $$,
	$$ values (1) $$,
	'an admin reads the default crew'
);

select lives_ok(
	$$ insert into public.recurrence_series_employees (series_id, employee_id)
	   values ('59000000-0000-4000-8000-000000000002', 'e9000000-0000-4000-8000-00000000000b') $$,
	'an admin writes the default crew'
);

set local request.jwt.claims = '{"sub": "a9000000-0000-4000-8000-000000000002", "role": "authenticated"}';

select results_eq(
	$$ select count(*)::int from public.recurrence_series_employees $$,
	$$ values (0) $$,
	'a Cleaner reads no default crew'
);

select throws_ok(
	$$ insert into public.recurrence_series_employees (series_id, employee_id)
	   values ('59000000-0000-4000-8000-000000000003', 'e9000000-0000-4000-8000-00000000000a') $$,
	'42501',
	null,
	'a Cleaner cannot write the default crew'
);

set local role anon;
set local request.jwt.claims = '{"role": "anon"}';

select throws_ok(
	$$ select * from public.recurrence_series_employees $$,
	'42501',
	null,
	'anon cannot read the default crew'
);

reset role;

select * from finish();

rollback;
