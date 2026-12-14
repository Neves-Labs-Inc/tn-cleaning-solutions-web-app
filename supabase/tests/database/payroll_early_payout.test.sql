-- Finalize early, Adjustments while a Pay period runs, and the early paid-date rule (20261214120000).
--
-- These tests pin the refusal codes (DETAIL), the stored runs and claims and what the pay view and
-- pay_runs_with_payout_parts report, never how the functions are written.
--
-- Fixtures are built here and rolled back. payroll_settings() is replaced (inside this transaction)
-- with a Payroll start two periods back from today's: "the ended period" E is the one just ended,
-- "the running period" R is today's, F follows it and the one before E is before the Payroll start.
-- now() can't be moved, so paid-date rules for a run finalized early are tested on runs stored in E
-- with a finalized_at on a day inside it (the state a real early finalize leaves once E is over); the
-- real finalize-early flow in R is only paid on today, which is always accepted.

begin;

create extension if not exists pgtap with schema extensions;

select plan(74);


-- Helpers (as postgres) ------------------------------------------------------------------------

do $$
declare
	start_day date := public.pay_period_start((now() at time zone 'America/Toronto')::date) - 14;
begin
	execute format($sql$
		create or replace function public.payroll_settings(out pay_period_anchor date, out payroll_start date)
			language sql immutable
			set search_path to ''
			as $body$ select %L::date, %L::date; $body$
	$sql$, start_day, start_day);
end;
$$;

create function public.pgtap_ended() returns date
	language sql stable
	as $$ select (public.payroll_settings()).payroll_start; $$;

create function public.pgtap_running() returns date
	language sql stable
	as $$ select public.pgtap_ended() + 14; $$;

create function public.pgtap_future() returns date
	language sql stable
	as $$ select public.pgtap_ended() + 28; $$;

create function public.pgtap_before_start() returns date
	language sql stable
	as $$ select public.pgtap_ended() - 14; $$;

create function public.pgtap_today() returns date
	language sql stable
	as $$ select (now() at time zone 'America/Toronto')::date; $$;

-- An instant on day day_index of the ended period (14 and up are in the running one).
create function public.pgtap_at(day_index integer, wall_time time) returns timestamptz
	language sql stable
	as $$ select ((public.pgtap_ended() + day_index) + wall_time) at time zone 'America/Toronto'; $$;

create function public.pgtap_refusal(statement text) returns text
	language plpgsql
	as $$
declare
	raised_detail text;
begin
	execute statement;
	return null;
exception when others then
	get stacked diagnostics raised_detail = pg_exception_detail;
	return raised_detail;
end;
$$;

-- The hint of the refusal a statement raises (blocked: the counts as JSON).
create function public.pgtap_refusal_hint(statement text) returns text
	language plpgsql
	as $$
declare
	raised_hint text;
begin
	execute statement;
	return null;
exception when others then
	get stacked diagnostics raised_hint = pg_exception_hint;
	return raised_hint;
end;
$$;

create function public.pgtap_admin_claims() returns text
	language sql immutable
	as $$ select '{"sub": "a0000000-0000-4000-8000-000000000001", "role": "authenticated", "app_metadata": {"role": "admin"}}'; $$;

create function public.pgtap_emp(suffix text) returns uuid
	language sql immutable
	as $$ select ('e0000000-0000-4000-8000-0000000000' || suffix)::uuid; $$;

create function public.pgtap_run(employee_id uuid, period date, kind text default 'regular') returns public.pay_runs
	language sql stable security definer
	as $$
	select * from public.pay_runs
	where pay_runs.employee_id = pgtap_run.employee_id and pay_runs.period_start = period and pay_runs.kind = pgtap_run.kind;
$$;

create function public.pgtap_claims(run_id uuid) returns uuid[]
	language sql stable security definer
	as $$
	select coalesce(array_agg(appointment_employee_id order by appointment_employee_id), '{}')
	from public.pay_run_lines where pay_run_id = run_id;
$$;

-- One visit and one session per row: session id, employee, day index from E's start, times, clocks.
create function public.pgtap_shift(session_id uuid, employee_id uuid, day_index integer, starts time, ends time,
	clock_in timestamptz, clock_out timestamptz) returns void
	language sql
	as $$
	insert into public.appointments (
		id, client_id, job_id, location_id, scheduled_date, scheduled_start_time, scheduled_end_time, status, is_archived
	) values (
		('d' || substr(session_id::text, 2))::uuid, 'c0000000-0000-4000-8000-000000000001',
		'b0000000-0000-4000-8000-000000000001', 'c1000000-0000-4000-8000-000000000001',
		public.pgtap_ended() + day_index, starts, ends, 'scheduled', false
	);
	insert into public.appointment_employees (id, appointment_id, employee_id, is_archived, clocked_in_at, clocked_out_at)
	values (session_id, ('d' || substr(session_id::text, 2))::uuid, employee_id, false, clock_in, clock_out);
$$;


-- Fixtures (as postgres) -----------------------------------------------------------------------
--
-- Running period R: A has two closed shifts, an in-progress and an upcoming session. B: a closed
-- shift with no Pay rate. C: an Open shift and a Missing clock. D: nothing. F: a stored draft with a
-- negative Adjustment. G: a closed shift, finalized early and paid. H: a stored draft with an
-- Adjustment and a paid early run's twin for run_paid.
-- Ended period E: runs finalized on a day inside it, for the paid-date rules: 21 single method, 22
-- parts, 23 and 24 bulk, 25 Edit payout, 26 finalized after E ended, 27 finalized with no
-- finalized_at, 28 an early run with a straggler.

insert into auth.users (id, email) values ('a0000000-0000-4000-8000-000000000001', 'pgtap.admin@example.test');

insert into auth.users (id, email)
select ('a0000000-0000-4000-8000-0000000002' || suffix)::uuid, 'pgtap.employee.' || suffix || '@example.test'
from unnest(array['0a', '0b', '0c', '0d', '0f', '10', '11', '21', '22', '23', '24', '25', '26', '27', '28']) as suffix;

insert into public.employees (id, user_id, full_name, is_active, is_archived)
select public.pgtap_emp(suffix), ('a0000000-0000-4000-8000-0000000002' || suffix)::uuid, 'Employee ' || suffix, true, false
from unnest(array['0a', '0b', '0c', '0d', '0f', '10', '11', '21', '22', '23', '24', '25', '26', '27', '28']) as suffix;

insert into public.clients (id, name) values ('c0000000-0000-4000-8000-000000000001', 'Smith Residence');

insert into public.client_locations (id, client_id, label, address) values
	('c1000000-0000-4000-8000-000000000001', 'c0000000-0000-4000-8000-000000000001', 'Home', '10 Client Rd');

insert into public.jobs (id, name, hourly_rate_cents, is_archived) values
	('b0000000-0000-4000-8000-000000000001', 'Standard Clean', 4500, false);

-- Everyone but B has a Pay rate.
insert into public.pay_rates (employee_id, hourly_rate_cents, effective_from)
select public.pgtap_emp(suffix), 2300, public.pgtap_ended()
from unnest(array['0a', '0c', '0d', '0f', '10', '11', '28']) as suffix;

-- A (running period, days 14+): two closed shifts, one in progress and one upcoming (both on the
-- period's last day in the evening, so neither is past grace while the period runs).
select public.pgtap_shift('f0000000-0000-4000-8000-0000000000a1', public.pgtap_emp('0a'), 14, '09:00', '12:00',
	public.pgtap_at(14, '09:00'), public.pgtap_at(14, '12:00'));
select public.pgtap_shift('f0000000-0000-4000-8000-0000000000a2', public.pgtap_emp('0a'), 15, '09:00', '10:00',
	public.pgtap_at(15, '09:00'), public.pgtap_at(15, '10:00'));
select public.pgtap_shift('f0000000-0000-4000-8000-0000000000a3', public.pgtap_emp('0a'), 27, '22:00', '23:00',
	public.pgtap_at(27, '22:00'), null);
select public.pgtap_shift('f0000000-0000-4000-8000-0000000000a4', public.pgtap_emp('0a'), 27, '22:00', '23:00',
	null, null);
select public.pgtap_shift('f0000000-0000-4000-8000-0000000000b1', public.pgtap_emp('0b'), 14, '09:00', '10:00',
	public.pgtap_at(14, '09:00'), public.pgtap_at(14, '10:00'));
-- C: early on the period's first day, so both are past grace unless the suite runs just after midnight.
select public.pgtap_shift('f0000000-0000-4000-8000-0000000000c1', public.pgtap_emp('0c'), 14, '00:00', '00:05',
	public.pgtap_at(14, '00:00'), null);
select public.pgtap_shift('f0000000-0000-4000-8000-0000000000c2', public.pgtap_emp('0c'), 14, '00:10', '00:15',
	null, null);
select public.pgtap_shift('f0000000-0000-4000-8000-000000000010', public.pgtap_emp('10'), 14, '09:00', '11:00',
	public.pgtap_at(14, '09:00'), public.pgtap_at(14, '11:00'));
-- 28 (ended period): a shift claimed by the early run and a straggler worked after it.
select public.pgtap_shift('f0000000-0000-4000-8000-000000000281', public.pgtap_emp('28'), 1, '09:00', '10:00',
	public.pgtap_at(1, '09:00'), public.pgtap_at(1, '10:00'));
select public.pgtap_shift('f0000000-0000-4000-8000-000000000282', public.pgtap_emp('28'), 8, '09:00', '10:00',
	public.pgtap_at(8, '09:00'), public.pgtap_at(8, '10:00'));

insert into public.pay_runs (id, employee_id, period_start, kind, status, finalized_at, created_by) values
	('70000000-0000-4000-8000-0000000000f0', public.pgtap_emp('0f'), public.pgtap_running(), 'regular', 'draft', null, 'a0000000-0000-4000-8000-000000000001'),
	('70000000-0000-4000-8000-000000000021', public.pgtap_emp('21'), public.pgtap_ended(), 'regular', 'finalized', public.pgtap_at(3, '23:30'), 'a0000000-0000-4000-8000-000000000001'),
	('70000000-0000-4000-8000-000000000022', public.pgtap_emp('22'), public.pgtap_ended(), 'regular', 'finalized', public.pgtap_at(3, '09:00'), 'a0000000-0000-4000-8000-000000000001'),
	('70000000-0000-4000-8000-000000000023', public.pgtap_emp('23'), public.pgtap_ended(), 'regular', 'finalized', public.pgtap_at(3, '09:00'), 'a0000000-0000-4000-8000-000000000001'),
	('70000000-0000-4000-8000-000000000024', public.pgtap_emp('24'), public.pgtap_ended(), 'regular', 'finalized', public.pgtap_at(3, '09:00'), 'a0000000-0000-4000-8000-000000000001'),
	('70000000-0000-4000-8000-000000000025', public.pgtap_emp('25'), public.pgtap_ended(), 'regular', 'finalized', public.pgtap_at(3, '09:00'), 'a0000000-0000-4000-8000-000000000001'),
	('70000000-0000-4000-8000-000000000026', public.pgtap_emp('26'), public.pgtap_ended(), 'regular', 'finalized', public.pgtap_at(14, '00:30'), 'a0000000-0000-4000-8000-000000000001'),
	('70000000-0000-4000-8000-000000000027', public.pgtap_emp('27'), public.pgtap_ended(), 'regular', 'finalized', null, 'a0000000-0000-4000-8000-000000000001'),
	('70000000-0000-4000-8000-000000000028', public.pgtap_emp('28'), public.pgtap_ended(), 'regular', 'finalized', public.pgtap_at(3, '09:00'), 'a0000000-0000-4000-8000-000000000001');

insert into public.pay_run_lines (pay_run_id, appointment_employee_id) values
	('70000000-0000-4000-8000-000000000028', 'f0000000-0000-4000-8000-000000000281');

insert into public.pay_adjustments (pay_run_id, amount_cents, reason, created_by)
select run_id, amount, 'Gas', 'a0000000-0000-4000-8000-000000000001'
from (values
	('70000000-0000-4000-8000-0000000000f0'::uuid, -500),
	('70000000-0000-4000-8000-000000000021'::uuid, 5000),
	('70000000-0000-4000-8000-000000000022'::uuid, 5000),
	('70000000-0000-4000-8000-000000000023'::uuid, 5000),
	('70000000-0000-4000-8000-000000000024'::uuid, 5000),
	('70000000-0000-4000-8000-000000000025'::uuid, 5000),
	('70000000-0000-4000-8000-000000000026'::uuid, 5000),
	('70000000-0000-4000-8000-000000000027'::uuid, 5000)
) as adjustment(run_id, amount);


-- As an employee and as anon -------------------------------------------------------------------

set local role authenticated;
set local request.jwt.claims = '{"sub": "a0000000-0000-4000-8000-000000000211", "role": "authenticated"}';

select is(public.pgtap_refusal(format('select public.finalize_pay_run_early(%L, %L)', public.pgtap_emp('0a'), public.pgtap_running())),
	'not_admin', 'an employee can''t finalize early');

reset role;
set local role anon;
set local request.jwt.claims = '{"role": "anon"}';

select is(public.pgtap_refusal(format('select public.finalize_pay_run_early(%L, %L)', public.pgtap_emp('0a'), public.pgtap_running())),
	'not_admin', 'anon can''t finalize early');

reset role;

select is((select count(*) from public.pay_runs where employee_id = public.pgtap_emp('0a')), 0::bigint,
	'the employee and anon stored no run');


-- As admin: refusals, in order -----------------------------------------------------------------

set local role authenticated;
select set_config('request.jwt.claims', public.pgtap_admin_claims(), true);

select is(public.pgtap_refusal(format('select public.finalize_pay_run_early(%L, %L)', public.pgtap_emp('0a'), public.pgtap_before_start())),
	'before_payroll_start', 'Finalize early is refused before the Payroll start');
select is(public.pgtap_refusal(format('select public.finalize_pay_run_early(%L, %L)', public.pgtap_emp('0a'), public.pgtap_ended())),
	'period_not_running', 'Finalize early is refused for a period that has ended');
select is(public.pgtap_refusal(format('select public.finalize_pay_run_early(%L, %L)', public.pgtap_emp('0a'), public.pgtap_future())),
	'period_not_running', 'Finalize early is refused for a period that hasn''t started');
select is(public.pgtap_refusal(format('select public.finalize_pay_run_early(%L, %L)', public.pgtap_emp('0d'), public.pgtap_ended())),
	'period_not_running', 'the period is checked before there is anything to finalize');
select is(public.pgtap_refusal(format('select public.finalize_pay_run_early(%L, %L)', public.pgtap_emp('0d'), public.pgtap_running())),
	'nothing_to_finalize', 'a Cleaner with no draft line, problem session or stored draft has nothing to finalize');
select is(public.pgtap_refusal(format('select public.finalize_pay_run_early(%L, %L)', public.pgtap_emp('0b'), public.pgtap_running())),
	'blocked', 'a closed shift with no Pay rate blocks');
select is(public.pgtap_refusal_hint(format('select public.finalize_pay_run_early(%L, %L)', public.pgtap_emp('0b'), public.pgtap_running()))::jsonb,
	'{"open_shift": 0, "missing_clock": 0, "no_rate": 1}'::jsonb, 'blocked carries the no-rate count');
select is(public.pgtap_refusal_hint(format('select public.finalize_pay_run_early(%L, %L)', public.pgtap_emp('0c'), public.pgtap_running()))::jsonb,
	'{"open_shift": 1, "missing_clock": 1, "no_rate": 0}'::jsonb, 'blocked carries the Open shift and Missing clock counts');
select is((select count(*) from public.pay_runs where employee_id in (public.pgtap_emp('0b'), public.pgtap_emp('0c'), public.pgtap_emp('0d'))),
	0::bigint, 'a refused Finalize early stores no run');


-- Finalize early claims her closed shifts only -------------------------------------------------

create temporary table pgtap_early_a on commit drop as
select public.finalize_pay_run_early(public.pgtap_emp('0a'), public.pgtap_running()) as run_id;

select is((select run_id from pgtap_early_a),
	(public.pgtap_run(public.pgtap_emp('0a'), public.pgtap_running())).id, 'Finalize early returns the run id');
select is((public.pgtap_run(public.pgtap_emp('0a'), public.pgtap_running())).status, 'finalized', 'her regular run is stored as finalized');
select isnt((public.pgtap_run(public.pgtap_emp('0a'), public.pgtap_running())).finalized_at, null, 'Finalize early stamps finalized_at');
select is(public.pgtap_claims((public.pgtap_run(public.pgtap_emp('0a'), public.pgtap_running())).id),
	array['f0000000-0000-4000-8000-0000000000a1', 'f0000000-0000-4000-8000-0000000000a2']::uuid[],
	'it claims her closed shifts and leaves the in-progress and upcoming sessions unclaimed');
select is(public.pgtap_refusal(format('select public.finalize_pay_run_early(%L, %L)', public.pgtap_emp('0a'), public.pgtap_running())),
	'nothing_to_finalize', 'an already finalized regular run has nothing to finalize');
select is((select kind from public.pay_runs where employee_id = public.pgtap_emp('0a') and period_start = public.pgtap_running()),
	'regular', 'only the regular run is stored');

-- The normal bulk finalize and the other gates still refuse a running period.
select results_eq(format($$
	select code from public.finalize_pay_runs(jsonb_build_array(jsonb_build_object('employee_id', %L, 'period_start', %L)))
$$, public.pgtap_emp('10'), public.pgtap_running()), $$ values ('period_not_ended'::text) $$,
	'finalize_pay_runs still refuses a running period');
select is(public.pgtap_refusal(format('select public.add_cleaner_to_pay_period(%L, %L)', public.pgtap_emp('0d'), public.pgtap_running())),
	'period_not_ended', 'Add Cleaner still refuses a running period');
select is(public.pgtap_refusal(format('select public.start_off_cycle_run(%L, %L)', public.pgtap_emp('0a'), public.pgtap_running())),
	'period_not_ended', 'Off-cycle run still refuses a running period');

-- A shift she closes after the early finalize stays unclaimed.
reset role;
select public.pgtap_shift('f0000000-0000-4000-8000-0000000000a5', public.pgtap_emp('0a'), 16, '09:00', '10:00',
	public.pgtap_at(16, '09:00'), public.pgtap_at(16, '10:00'));
set local role authenticated;
select set_config('request.jwt.claims', public.pgtap_admin_claims(), true);

select is((select pay_run_id from public.pay_period_sessions where appointment_employee_id = 'f0000000-0000-4000-8000-0000000000a5'),
	null::uuid, 'a shift closed after Finalize early is unclaimed');
select is(public.pgtap_refusal(format('select public.start_off_cycle_run(%L, %L)', public.pgtap_emp('0a'), public.pgtap_running())),
	'period_not_ended', 'Off-cycle run refuses the straggler until the period ends');
select is(public.pgtap_refusal(format('select public.finalize_pay_run_early(%L, %L)', public.pgtap_emp('0a'), public.pgtap_running())),
	'nothing_to_finalize', 'Finalize early can''t pick the straggler up again');

-- Once the period has ended the same state (early run, straggler) starts an Off-cycle run.
select is(public.pgtap_refusal(format('select public.start_off_cycle_run(%L, %L)', public.pgtap_emp('28'), public.pgtap_ended())),
	null, 'after the period ends an Off-cycle run starts for the shifts worked after the early finalize');
select is(public.pgtap_claims((public.pgtap_run(public.pgtap_emp('28'), public.pgtap_ended())).id),
	array['f0000000-0000-4000-8000-000000000281']::uuid[], 'the early run keeps its own claim');


-- Adjustments while the period runs ------------------------------------------------------------

select is(public.pgtap_refusal(format('select public.add_pay_adjustment(%L, %L, 1500, %L, null)', public.pgtap_emp('0a'), public.pgtap_running(), 'Gas')),
	null, 'an Adjustment is accepted on her early-finalized unpaid run');
select is((select count(*) from public.pay_adjustments where pay_run_id = (public.pgtap_run(public.pgtap_emp('0a'), public.pgtap_running())).id),
	1::bigint, 'it lands on the early run');
select is(public.pgtap_refusal(format('select public.add_pay_adjustment(%L, %L, 700, %L, %L)', public.pgtap_emp('0a'), public.pgtap_running(), 'Supplies',
	'f0000000-0000-4000-8000-0000000000a1')), null, 'it can point at one of the run''s claimed shifts');
select is(public.pgtap_refusal(format('select public.add_pay_adjustment(%L, %L, 700, %L, %L)', public.pgtap_emp('0a'), public.pgtap_running(), 'Supplies',
	'f0000000-0000-4000-8000-0000000000a5')), 'appointment_not_on_run', 'it can''t point at a shift the run doesn''t hold');
select is(public.pgtap_refusal(format('select public.add_pay_adjustment(%L, %L, 500, %L, null)', public.pgtap_emp('0d'), public.pgtap_running(), 'Gas')),
	null, 'an Adjustment is accepted for a Cleaner with no stored run');
select is((public.pgtap_run(public.pgtap_emp('0d'), public.pgtap_running())).status, 'draft', 'it stores a regular draft');
select is(public.pgtap_refusal(format('select public.add_pay_adjustment(%L, %L, 500, %L, null)', public.pgtap_emp('0d'), public.pgtap_future(), 'Gas')),
	'period_not_ended', 'an Adjustment is still refused for a period that hasn''t started');
select is(public.pgtap_refusal(format('select public.add_pay_adjustment(%L, %L, 500, %L, null)', public.pgtap_emp('0d'), public.pgtap_before_start(), 'Gas')),
	'before_payroll_start', 'an Adjustment is still refused before the Payroll start');
select is(public.pgtap_refusal(format('select public.delete_pay_adjustment(%L)',
	(select id from public.pay_adjustments where pay_run_id = (public.pgtap_run(public.pgtap_emp('0d'), public.pgtap_running())).id))),
	null, 'an Adjustment can be deleted in the running period');
select is(public.pgtap_refusal(format('select public.add_pay_adjustment(%L, %L, 500, %L, null)', public.pgtap_emp('0d'), public.pgtap_running(), 'Gas')),
	null, 'an Adjustment is added again to the stored draft');

-- Adjustment-only and negative drafts finalize.
select is(public.pgtap_refusal(format('select public.finalize_pay_run_early(%L, %L)', public.pgtap_emp('0d'), public.pgtap_running())),
	null, 'Finalize early works on a stored Adjustment-only draft');
select is(public.pgtap_claims((public.pgtap_run(public.pgtap_emp('0d'), public.pgtap_running())).id), '{}'::uuid[], 'an Adjustment-only run claims nothing');
select is(public.pgtap_refusal(format('select public.finalize_pay_run_early(%L, %L)', public.pgtap_emp('0f'), public.pgtap_running())),
	null, 'a run with a negative total finalizes');


-- Undo finalize ----------------------------------------------------------------------------------

select is(public.pgtap_refusal(format('select public.undo_finalize_pay_run(%L)', (public.pgtap_run(public.pgtap_emp('0a'), public.pgtap_running())).id)),
	null, 'Undo finalize works on an early-finalized unpaid run');
select is((public.pgtap_run(public.pgtap_emp('0a'), public.pgtap_running())).status, 'draft', 'it returns the run to draft');
select is((public.pgtap_run(public.pgtap_emp('0a'), public.pgtap_running())).finalized_at, null, 'it clears finalized_at');
select is(public.pgtap_claims((public.pgtap_run(public.pgtap_emp('0a'), public.pgtap_running())).id), '{}'::uuid[], 'it releases the claims');
select is((select count(*) from public.pay_adjustments where pay_run_id = (public.pgtap_run(public.pgtap_emp('0a'), public.pgtap_running())).id),
	2::bigint, 'it keeps the Adjustments');
select is(public.pgtap_refusal(format('select public.finalize_pay_run_early(%L, %L)', public.pgtap_emp('0a'), public.pgtap_running())),
	null, 'the draft finalizes early again');
select is(public.pgtap_claims((public.pgtap_run(public.pgtap_emp('0a'), public.pgtap_running())).id),
	array['f0000000-0000-4000-8000-0000000000a1', 'f0000000-0000-4000-8000-0000000000a2', 'f0000000-0000-4000-8000-0000000000a5']::uuid[],
	'finalizing again claims every closed shift she has by then');


-- Mark paid on a run finalized early, in the running period ---------------------------------------

select is(public.pgtap_refusal(format('select public.finalize_pay_run_early(%L, %L)', public.pgtap_emp('10'), public.pgtap_running())),
	null, 'G is finalized early');
select results_eq(format($$
	select code from public.mark_pay_runs_paid(jsonb_build_array(jsonb_build_object('run_id', %L, 'payout_method', 'Cash')), %L)
$$, (public.pgtap_run(public.pgtap_emp('10'), public.pgtap_running())).id, public.pgtap_today()), $$ values ('ok'::text) $$,
	'an early run is paid with today''s date');
select results_eq(format($$
	select count(*) filter (where amount_cents is not null), count(*) from public.pay_run_lines where pay_run_id = %L
$$, (public.pgtap_run(public.pgtap_emp('10'), public.pgtap_running())).id), $$ values (1::bigint, 1::bigint) $$,
	'its lines are frozen like any paid run');
select is(public.pgtap_refusal($$
	select public.correct_session_clocks('f0000000-0000-4000-8000-000000000010', public.pgtap_at(14, '09:00'), public.pgtap_at(14, '10:30'), 'Left late')
$$), 'paid_pay_run', 'its clocks are locked like any paid run');
select is(public.pgtap_refusal(format('select public.add_pay_adjustment(%L, %L, 500, %L, null)', public.pgtap_emp('10'), public.pgtap_running(), 'Gas')),
	'run_paid', 'an Adjustment is refused on a paid early run');
select is(public.pgtap_refusal(format('select public.undo_finalize_pay_run(%L)', (public.pgtap_run(public.pgtap_emp('10'), public.pgtap_running())).id)),
	'not_finalized', 'a paid early run can''t go back to draft');
select is((public.pgtap_run(public.pgtap_emp('10'), public.pgtap_running())).finalized_at is not null, true,
	'Mark paid leaves finalized_at alone');


-- The paid-date rule on a run finalized inside its period (single method) ----------------------------

select results_eq(format($$
	select code from public.mark_pay_runs_paid(jsonb_build_array(jsonb_build_object('run_id', %L, 'payout_method', 'Cash')), %L)
$$, '70000000-0000-4000-8000-000000000021', public.pgtap_ended() + 2), $$ values ('paid_on_before_finalized'::text) $$,
	'Mark paid refuses a date before the Toronto day the run was finalized');
select results_eq(format($$
	select code from public.mark_pay_runs_paid(jsonb_build_array(jsonb_build_object('run_id', %L, 'payout_method', 'Cash')), %L)
$$, '70000000-0000-4000-8000-000000000021', public.pgtap_ended() + 3), $$ values ('ok'::text) $$,
	'it accepts the finalized day itself, read in Toronto time (finalized at 23:30 local)');
select results_eq($$ select paid_on, finalized_at is not null from public.pay_runs where id = '70000000-0000-4000-8000-000000000021' $$,
	format('values (%L::date, true)', public.pgtap_ended() + 3), 'it stores that paid date and keeps finalized_at');

-- Bulk: two early runs in one call.
select results_eq(format($$
	select pay_run_id, code from public.mark_pay_runs_paid(jsonb_build_array(
		jsonb_build_object('run_id', %L, 'payout_method', 'Cash'), jsonb_build_object('run_id', %L, 'payout_method', 'Cash')), %L)
	order by pay_run_id
$$, '70000000-0000-4000-8000-000000000023', '70000000-0000-4000-8000-000000000024', public.pgtap_ended() + 2),
	$$ values ('70000000-0000-4000-8000-000000000023'::uuid, 'paid_on_before_finalized'::text), ('70000000-0000-4000-8000-000000000024'::uuid, 'paid_on_before_finalized') $$,
	'bulk Mark paid refuses a date before the finalized day for each run');
select results_eq(format($$
	select code from public.mark_pay_runs_paid(jsonb_build_array(
		jsonb_build_object('run_id', %L, 'payout_method', 'Cash'), jsonb_build_object('run_id', %L, 'payout_method', 'Cash')), %L)
$$, '70000000-0000-4000-8000-000000000023', '70000000-0000-4000-8000-000000000024', public.pgtap_today()),
	$$ values ('ok'::text), ('ok') $$, 'bulk Mark paid accepts a date from the finalized day through today');

-- With parts.
select is(public.pgtap_refusal(format('select public.mark_pay_run_paid_with_parts(%L, %L, %L)', '70000000-0000-4000-8000-000000000022',
	'[{"method": "Cash", "amount_cents": 2000}, {"method": "E-transfer", "amount_cents": 3000}]', public.pgtap_ended() + 2)),
	'paid_on_before_finalized', 'Mark paid with parts refuses a date before the finalized day');
select is(public.pgtap_refusal(format('select public.mark_pay_run_paid_with_parts(%L, %L, %L)', '70000000-0000-4000-8000-000000000022',
	'[{"method": "Cash", "amount_cents": 2000}, {"method": "E-transfer", "amount_cents": 3000}]', public.pgtap_ended() + 3)),
	null, 'it accepts the finalized day');

-- Edit payout.
select results_eq(format($$
	select code from public.mark_pay_runs_paid(jsonb_build_array(jsonb_build_object('run_id', %L, 'payout_method', 'Cash')), %L)
$$, '70000000-0000-4000-8000-000000000025', public.pgtap_ended() + 5), $$ values ('ok'::text) $$, 'Edit payout fixture: paid on day 5');
select is(public.pgtap_refusal(format('select public.update_pay_run_payout(%L, %L, %L)', '70000000-0000-4000-8000-000000000025',
	'Cash', public.pgtap_ended() + 2)), 'paid_on_before_finalized', 'Edit payout refuses a date before the finalized day');
select is(public.pgtap_refusal(format('select public.update_pay_run_payout(%L, %L, %L)', '70000000-0000-4000-8000-000000000025',
	'Cash', public.pgtap_ended() + 3)), null, 'Edit payout accepts the finalized day');
select is(public.pgtap_refusal(format('select public.update_pay_run_payout(%L, null, %L, %L)', '70000000-0000-4000-8000-000000000025',
	public.pgtap_ended() + 2, '[{"method": "Cash", "amount_cents": 2000}, {"method": "E-transfer", "amount_cents": 3000}]')),
	'paid_on_before_finalized', 'Edit payout to a split refuses a date before the finalized day');
select is(public.pgtap_refusal(format('select public.update_pay_run_payout(%L, null, %L, %L)', '70000000-0000-4000-8000-000000000025',
	public.pgtap_ended() + 4, '[{"method": "Cash", "amount_cents": 2000}, {"method": "E-transfer", "amount_cents": 3000}]')),
	null, 'Edit payout to a split accepts a date after the finalized day');
select is((select finalized_at is not null from public.pay_runs where id = '70000000-0000-4000-8000-000000000025'), true,
	'Edit payout leaves finalized_at alone');

-- The other checks keep their codes and order.
select is(public.pgtap_refusal(format('select public.update_pay_run_payout(%L, %L, %L)', '70000000-0000-4000-8000-000000000025',
	'Cash', public.pgtap_today() + 1)), 'paid_on_future', 'a future date is still refused first');
select is(public.pgtap_refusal(format('select public.update_pay_run_payout(%L, %L, null)', '70000000-0000-4000-8000-000000000025', 'Cash')),
	'paid_on_required', 'a missing date is still refused');


-- A run finalized after its period ended keeps today's rule -------------------------------------------

select results_eq(format($$
	select code from public.mark_pay_runs_paid(jsonb_build_array(jsonb_build_object('run_id', %L, 'payout_method', 'Cash')), %L)
$$, '70000000-0000-4000-8000-000000000026', public.pgtap_ended() + 12), $$ values ('paid_on_before_period_end'::text) $$,
	'a run finalized after its period ended is refused before the last day');
select results_eq(format($$
	select code from public.mark_pay_runs_paid(jsonb_build_array(jsonb_build_object('run_id', %L, 'payout_method', 'Cash')), %L)
$$, '70000000-0000-4000-8000-000000000026', public.pgtap_ended() + 13), $$ values ('ok'::text) $$,
	'it accepts the last day');
select results_eq(format($$
	select code from public.mark_pay_runs_paid(jsonb_build_array(jsonb_build_object('run_id', %L, 'payout_method', 'Cash')), %L)
$$, '70000000-0000-4000-8000-000000000027', public.pgtap_ended() + 12), $$ values ('paid_on_before_period_end'::text) $$,
	'a run with no finalized_at keeps the period end rule');


-- The view -----------------------------------------------------------------------------------------

select is((select finalized_at from public.pay_runs_with_payout_parts where id = '70000000-0000-4000-8000-000000000028'),
	public.pgtap_at(3, '09:00'), 'pay_runs_with_payout_parts returns finalized_at');
select is((select array_agg(column_name::text order by ordinal_position) from information_schema.columns
	where table_schema = 'public' and table_name = 'pay_runs_with_payout_parts'),
	array['id', 'employee_id', 'period_start', 'kind', 'status', 'paid_on', 'payout_method', 'payout_parts', 'finalized_at'],
	'finalized_at is appended after the existing columns');

reset role;
set local role authenticated;
set local request.jwt.claims = '{"sub": "a0000000-0000-4000-8000-000000000211", "role": "authenticated"}';

select is((select count(*) from public.pay_runs_with_payout_parts), 0::bigint, 'the view stays admin-only');

select * from finish();

rollback;
