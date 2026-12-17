-- 20261218120000: private.top_up_open_ended_series(p_today) fills each open-ended Series to
-- p_today + 6 months, and pg_cron runs it nightly.
--
-- p_today is fixed at 2027-01-04, so the horizon is 2027-07-04. Fixtures are built here and rolled
-- back; the function is called as postgres, as the cron job does.

begin;

create extension if not exists pgtap with schema extensions;

select plan(24);


-- Fixtures --------------------------------------------------------------------------------------

insert into auth.users (id, email) values
	('a9100000-0000-4000-8000-000000000001', 'pgtap.topup.a@example.test'),
	('a9100000-0000-4000-8000-000000000002', 'pgtap.topup.b@example.test'),
	('a9100000-0000-4000-8000-000000000003', 'pgtap.topup.c@example.test');

-- A is active, B inactive, C archived.
insert into public.employees (id, user_id, full_name, is_active, is_archived) values
	('e9100000-0000-4000-8000-00000000000a', 'a9100000-0000-4000-8000-000000000001', 'TopUp A', true, false),
	('e9100000-0000-4000-8000-00000000000b', 'a9100000-0000-4000-8000-000000000002', 'TopUp B', false, false),
	('e9100000-0000-4000-8000-00000000000c', 'a9100000-0000-4000-8000-000000000003', 'TopUp C', true, true);

-- c1: the main client. c2: archived. c3: its Series' insert is made to fail below.
insert into public.clients (id, name, is_archived) values
	('c9100000-0000-4000-8000-000000000001', 'pgTAP TopUp Client', false),
	('c9100000-0000-4000-8000-000000000002', 'pgTAP TopUp Archived Client', true),
	('c9100000-0000-4000-8000-000000000003', 'pgTAP TopUp Failing Client', false);

insert into public.client_locations (id, client_id, label, address) values
	('c9110000-0000-4000-8000-000000000001', 'c9100000-0000-4000-8000-000000000001', 'Home', '1 TopUp Rd');

insert into public.jobs (id, name, hourly_rate_cents) values
	('b9100000-0000-4000-8000-000000000001', 'pgTAP TopUp Job', 4500);

-- Every Series is weekly from 2027-01-04 unless noted, with 09:30-11:45 defaults.
-- s01 weekly, filled to Jan 18 (today + 2 weeks). s02 monthly from Jan 31, no default notes.
-- s03 every 2 weeks. s04 every 3 days. s05 weekly with Jan 18 and Jan 25 deleted at the tail.
-- s06 weekly with a visit already on Jan 11 and an archived one on Jan 18. s07 ran dry in March 2026.
-- s10-s16 are skipped: end date, max, archived, inactive, archived client, NULL default times, NULL anchor.
-- s17 has no visits at all. s20's insert fails.
insert into public.recurrence_series (id, client_id, job_id, location_id, interval_unit, interval_count, start_date,
	end_date, max_occurrences, is_archived, is_active, anchor_date, generated_through,
	default_start_time, default_end_time, default_notes)
values
	('59100000-0000-4000-8000-000000000001', 'c9100000-0000-4000-8000-000000000001', 'b9100000-0000-4000-8000-000000000001', 'c9110000-0000-4000-8000-000000000001', 'week', 1, '2027-01-04', null, null, false, true, '2027-01-04', '2027-01-18', '09:30', '11:45', 'Bring ladder'),
	('59100000-0000-4000-8000-000000000002', 'c9100000-0000-4000-8000-000000000001', 'b9100000-0000-4000-8000-000000000001', null, 'month', 1, '2027-01-31', null, null, false, true, '2027-01-31', '2027-01-31', '09:30', '11:45', null),
	('59100000-0000-4000-8000-000000000003', 'c9100000-0000-4000-8000-000000000001', 'b9100000-0000-4000-8000-000000000001', null, 'week', 2, '2027-01-04', null, null, false, true, '2027-01-04', '2027-01-04', '09:30', '11:45', null),
	('59100000-0000-4000-8000-000000000004', 'c9100000-0000-4000-8000-000000000001', 'b9100000-0000-4000-8000-000000000001', null, 'day', 3, '2027-01-04', null, null, false, true, '2027-01-04', '2027-01-04', '09:30', '11:45', null),
	('59100000-0000-4000-8000-000000000005', 'c9100000-0000-4000-8000-000000000001', 'b9100000-0000-4000-8000-000000000001', null, 'week', 1, '2027-01-04', null, null, false, true, '2027-01-04', '2027-01-25', '09:30', '11:45', null),
	('59100000-0000-4000-8000-000000000006', 'c9100000-0000-4000-8000-000000000001', 'b9100000-0000-4000-8000-000000000001', null, 'week', 1, '2027-01-04', null, null, false, true, '2027-01-04', '2027-01-04', '09:30', '11:45', null),
	('59100000-0000-4000-8000-000000000007', 'c9100000-0000-4000-8000-000000000001', 'b9100000-0000-4000-8000-000000000001', null, 'week', 1, '2026-01-05', null, null, false, true, '2026-01-05', '2026-03-02', '09:30', '11:45', null),
	('59100000-0000-4000-8000-000000000010', 'c9100000-0000-4000-8000-000000000001', 'b9100000-0000-4000-8000-000000000001', null, 'week', 1, '2027-01-04', '2027-12-31', null, false, true, '2027-01-04', '2027-01-04', '09:30', '11:45', null),
	('59100000-0000-4000-8000-000000000011', 'c9100000-0000-4000-8000-000000000001', 'b9100000-0000-4000-8000-000000000001', null, 'week', 1, '2027-01-04', null, 30, false, true, '2027-01-04', '2027-01-04', '09:30', '11:45', null),
	('59100000-0000-4000-8000-000000000012', 'c9100000-0000-4000-8000-000000000001', 'b9100000-0000-4000-8000-000000000001', null, 'week', 1, '2027-01-04', null, null, true, true, '2027-01-04', '2027-01-04', '09:30', '11:45', null),
	('59100000-0000-4000-8000-000000000013', 'c9100000-0000-4000-8000-000000000001', 'b9100000-0000-4000-8000-000000000001', null, 'week', 1, '2027-01-04', null, null, false, false, '2027-01-04', '2027-01-04', '09:30', '11:45', null),
	('59100000-0000-4000-8000-000000000014', 'c9100000-0000-4000-8000-000000000002', 'b9100000-0000-4000-8000-000000000001', null, 'week', 1, '2027-01-04', null, null, false, true, '2027-01-04', '2027-01-04', '09:30', '11:45', null),
	('59100000-0000-4000-8000-000000000015', 'c9100000-0000-4000-8000-000000000001', 'b9100000-0000-4000-8000-000000000001', null, 'week', 1, '2027-01-04', null, null, false, true, '2027-01-04', '2027-01-04', null, null, null),
	('59100000-0000-4000-8000-000000000016', 'c9100000-0000-4000-8000-000000000001', 'b9100000-0000-4000-8000-000000000001', null, 'week', 1, '2027-01-04', null, null, false, true, null, null, '09:30', '11:45', null),
	('59100000-0000-4000-8000-000000000017', 'c9100000-0000-4000-8000-000000000001', 'b9100000-0000-4000-8000-000000000001', null, 'week', 1, '2027-01-04', null, null, false, true, '2027-01-04', '2027-01-04', '09:30', '11:45', null),
	('59100000-0000-4000-8000-000000000020', 'c9100000-0000-4000-8000-000000000003', 'b9100000-0000-4000-8000-000000000001', null, 'week', 1, '2027-01-04', null, null, false, true, '2027-01-04', '2027-01-04', '09:30', '11:45', null);

insert into public.recurrence_series_employees (series_id, employee_id) values
	('59100000-0000-4000-8000-000000000001', 'e9100000-0000-4000-8000-00000000000a'),
	('59100000-0000-4000-8000-000000000001', 'e9100000-0000-4000-8000-00000000000b'),
	('59100000-0000-4000-8000-000000000001', 'e9100000-0000-4000-8000-00000000000c');

-- The visits each Series already has (the last of its existing fill). s17 has none.
insert into public.appointments (client_id, job_id, recurrence_series_id, scheduled_date, scheduled_start_time, scheduled_end_time, status, is_archived)
select s.client_id, s.job_id, s.id, v.scheduled_date::date, '09:30', '11:45', 'scheduled', v.is_archived
from public.recurrence_series s
join (values
	('59100000-0000-4000-8000-000000000001'::uuid, '2027-01-04', false),
	('59100000-0000-4000-8000-000000000001'::uuid, '2027-01-11', false),
	('59100000-0000-4000-8000-000000000001'::uuid, '2027-01-18', false),
	('59100000-0000-4000-8000-000000000002'::uuid, '2027-01-31', false),
	('59100000-0000-4000-8000-000000000003'::uuid, '2027-01-04', false),
	('59100000-0000-4000-8000-000000000004'::uuid, '2027-01-04', false),
	('59100000-0000-4000-8000-000000000005'::uuid, '2027-01-04', false),
	('59100000-0000-4000-8000-000000000005'::uuid, '2027-01-11', false),
	('59100000-0000-4000-8000-000000000006'::uuid, '2027-01-04', false),
	('59100000-0000-4000-8000-000000000006'::uuid, '2027-01-11', false),
	('59100000-0000-4000-8000-000000000006'::uuid, '2027-01-18', true),
	('59100000-0000-4000-8000-000000000007'::uuid, '2026-03-02', false),
	('59100000-0000-4000-8000-000000000010'::uuid, '2027-01-04', false),
	('59100000-0000-4000-8000-000000000011'::uuid, '2027-01-04', false),
	('59100000-0000-4000-8000-000000000012'::uuid, '2027-01-04', false),
	('59100000-0000-4000-8000-000000000013'::uuid, '2027-01-04', false),
	('59100000-0000-4000-8000-000000000014'::uuid, '2027-01-04', false),
	('59100000-0000-4000-8000-000000000015'::uuid, '2027-01-04', false),
	('59100000-0000-4000-8000-000000000016'::uuid, '2027-01-04', false),
	('59100000-0000-4000-8000-000000000020'::uuid, '2027-01-04', false)
) as v(series_id, scheduled_date, is_archived) on v.series_id = s.id;

-- 20 visits were seeded above.
create temporary table seeded_count on commit drop as
select count(*)::int as n from public.appointments where recurrence_series_id::text like '59100000-%';

-- Any new visit for the failing client's Series is refused, as a constraint violation would be.
create function public.pgtap_refuse_failing_client() returns trigger language plpgsql as $$
begin
	if new.client_id = 'c9100000-0000-4000-8000-000000000003' then
		raise exception 'pgTAP: refused';
	end if;
	return new;
end;
$$;
create trigger pgtap_refuse_failing_client before insert on public.appointments
	for each row execute function public.pgtap_refuse_failing_client();

create temporary table skipped_before on commit drop as
select id, generated_through from public.recurrence_series
where id::text in (select '59100000-0000-4000-8000-0000000000' || x from unnest(array['10','11','12','13','14','15','16','17','20']) x);


-- Grants and schedule ---------------------------------------------------------------------------

select ok(
	not has_function_privilege('anon', 'private.top_up_open_ended_series(date)', 'execute'),
	'anon cannot execute the top-up'
);
select ok(
	not has_function_privilege('authenticated', 'private.top_up_open_ended_series(date)', 'execute'),
	'authenticated cannot execute the top-up'
);
select is(
	(select schedule from cron.job where jobname = 'top-up-open-ended-series'),
	'0 8 * * *',
	'cron.job schedules the top-up at 08:00 UTC'
);
select is(
	(select command from cron.job where jobname = 'top-up-open-ended-series'),
	'select private.top_up_open_ended_series()',
	'the cron job calls the top-up with today defaulting to the Toronto date'
);


-- The first call --------------------------------------------------------------------------------

create temporary table first_call on commit drop as
select private.top_up_open_ended_series('2027-01-04') as inserted;

select is(
	(select inserted from first_call),
	172,
	'the first call returns the number of visits it inserted'
);
select is(
	(select count(*)::int from public.appointments where recurrence_series_id::text like '59100000-%')
		- (select n from seeded_count),
	172,
	'and that many visits were added'
);

-- s01: weekly from Jan 4, filled to Jan 18, so new visits run Jan 25 to Jun 28 (Jul 5 is past the horizon).
select is(
	(select array[min(scheduled_date)::text, max(scheduled_date)::text, count(*)::text]
	 from public.appointments where recurrence_series_id = '59100000-0000-4000-8000-000000000001' and scheduled_date > '2027-01-18'),
	array['2027-01-25', '2027-06-28', '23'],
	'a weekly Series fills from the day after generated_through to the last week inside today + 6 months'
);
select is(
	(select count(distinct scheduled_date)::int from public.appointments
	 where recurrence_series_id = '59100000-0000-4000-8000-000000000001' and scheduled_date > '2027-01-18'),
	23,
	'a weekly Series gets no duplicated date'
);
select is(
	(select generated_through from public.recurrence_series where id = '59100000-0000-4000-8000-000000000001'),
	'2027-06-28'::date,
	'generated_through moves to the last stepped date inside the horizon'
);

-- s02, s03, s04: stepping.
select is(
	(select array_agg(scheduled_date::text order by scheduled_date) from public.appointments
	 where recurrence_series_id = '59100000-0000-4000-8000-000000000002' and scheduled_date > '2027-01-31'),
	array['2027-02-28', '2027-03-31', '2027-04-30', '2027-05-31', '2027-06-30'],
	'a monthly Series from Jan 31 clamps to month-end without drifting'
);
select is(
	(select array[min(scheduled_date)::text, max(scheduled_date)::text, count(*)::text] from public.appointments
	 where recurrence_series_id = '59100000-0000-4000-8000-000000000003' and scheduled_date > '2027-01-04'),
	array['2027-01-18', '2027-06-21', '12'],
	'an every-2-weeks Series steps 14 days from the anchor'
);
select is(
	(select array[min(scheduled_date)::text, max(scheduled_date)::text, count(*)::text] from public.appointments
	 where recurrence_series_id = '59100000-0000-4000-8000-000000000004' and scheduled_date > '2027-01-04'),
	array['2027-01-07', '2027-07-03', '60'],
	'an every-3-days Series steps 3 days from the anchor'
);

-- s05, s06: deleted and existing visits.
select is(
	(select count(*)::int from public.appointments
	 where recurrence_series_id = '59100000-0000-4000-8000-000000000005' and scheduled_date in ('2027-01-18', '2027-01-25')),
	0,
	'visits deleted at the tail (on or before generated_through) are not recreated'
);
select is(
	(select array[
		(select count(*) from public.appointments where recurrence_series_id = '59100000-0000-4000-8000-000000000006' and scheduled_date = '2027-01-11' and not is_archived)::text,
		(select count(*) from public.appointments where recurrence_series_id = '59100000-0000-4000-8000-000000000006' and scheduled_date = '2027-01-18' and not is_archived)::text
	]),
	array['1', '1'],
	'a date with an unarchived visit is not duplicated, and an archived visit does not block its date'
);

-- s07: ran dry long ago.
select is(
	(select min(scheduled_date) from public.appointments
	 where recurrence_series_id = '59100000-0000-4000-8000-000000000007' and scheduled_date > '2026-03-02'),
	'2027-01-04'::date,
	'no visit is dated before p_today even when generated_through is months in the past'
);
select is(
	(select generated_through from public.recurrence_series where id = '59100000-0000-4000-8000-000000000007'),
	'2027-06-28'::date,
	'generated_through ends at the last stepped date inside the horizon'
);

-- Defaults and crew, on s01's first new visit.
select results_eq(
	$$select client_id, job_id, location_id, scheduled_start_time, scheduled_end_time, notes, price_override_cents, status, is_archived
	  from public.appointments where recurrence_series_id = '59100000-0000-4000-8000-000000000001' and scheduled_date = '2027-01-25'$$,
	$$values ('c9100000-0000-4000-8000-000000000001'::uuid, 'b9100000-0000-4000-8000-000000000001'::uuid,
		'c9110000-0000-4000-8000-000000000001'::uuid, '09:30'::time, '11:45'::time, 'Bring ladder', null::int, 'scheduled', false)$$,
	'a new visit carries the Series client, Job, location, times and notes, no price override, scheduled'
);
select is(
	(select array_agg(ae.employee_id::text || ':' || ae.admin_notes) from public.appointment_employees ae
	 join public.appointments a on a.id = ae.appointment_id
	 where a.recurrence_series_id = '59100000-0000-4000-8000-000000000001' and a.scheduled_date = '2027-01-25'),
	array['e9100000-0000-4000-8000-00000000000a:'],
	'the crew is the default crew minus inactive and archived employees'
);
select is(
	(select notes from public.appointments where recurrence_series_id = '59100000-0000-4000-8000-000000000002' and scheduled_date = '2027-02-28'),
	'',
	'NULL default notes become an empty string'
);

-- Skips and failures.
select is(
	(select count(*)::int from public.recurrence_series s join skipped_before b on b.id = s.id
	 where s.generated_through is distinct from b.generated_through),
	0,
	'skipped Series (end date, max, archived, inactive, archived client, NULL defaults or anchor, no visits, failing insert) keep generated_through'
);
select is(
	(select count(*)::int from public.appointments where recurrence_series_id in (select id from skipped_before)),
	8,
	'skipped Series gain no visits (the failing Series insert was rolled back too)'
);
select is(
	(select count(*)::int from public.appointments where recurrence_series_id = '59100000-0000-4000-8000-000000000020'),
	1,
	'a Series whose insert fails is skipped while the others still fill'
);


-- The second call -------------------------------------------------------------------------------

create temporary table before_second on commit drop as
select count(*)::int as n, md5(string_agg(id::text, ',' order by id)) as ids
from public.appointments where recurrence_series_id::text like '59100000-%';

select is(private.top_up_open_ended_series('2027-01-04'), 0, 'a second call with the same p_today inserts 0');
select is(
	(select array[count(*)::text, md5(string_agg(id::text, ',' order by id))] from public.appointments where recurrence_series_id::text like '59100000-%'),
	(select array[n::text, ids] from before_second),
	'and changes no visit'
);

select * from finish();
rollback;
