-- Payroll: Finalize early. An admin finalizes one Cleaner's regular Pay run while its Pay period is
-- still running, adds Adjustments to her run while the period runs, and pays it with a paid date
-- from the day it was finalized.
--
-- GitHub #219, .scratch/early-payout/spec.md and ticket 01; CONTEXT.md "Pay period", "Pay run",
-- "Off-cycle run", "Finalize early". Builds on 20261014231000 (finalize, Adjustments, lock order) and
-- 20261123100000 (check_paid_on, payroll_error, pay_runs_with_payout_parts). Business time is
-- America/Toronto.
--
-- LIVE DATA. Functions are replaced and one view column is appended, nothing else: no table, column,
-- constraint, index or backfill. Existing runs are untouched. A run finalized after its period ended
-- keeps today's paid-date rule exactly; only a run finalized before its last day gets the new one.
--
-- CONTRACT
--
--   * finalize_pay_run_early follows the 20261014231000 contract: SECURITY DEFINER, search_path '',
--     owner postgres, the first step refuses a non-admin with payroll_error('not_admin'), EXECUTE
--     stays granted (revoking it crashes the PG 17.6 image, see 20260917120000), lock order through
--     private.lock_pay_period.
--   * A period_start is taken as the Pay period that contains it.
--   * Every other Payroll gate stays: finalize_pay_runs, start_off_cycle_run and
--     add_cleaner_to_pay_period still refuse a running period with period_not_ended;
--     delete_pay_adjustment has no period check and still has none.
--
-- FUNCTIONS
--
--   finalize_pay_run_early(employee_id, period_start) -> uuid. Finalizes the Cleaner's regular run in
--     the running period, exactly like a normal finalize: inserts the regular row when none is stored,
--     sets finalized with finalized_at, claims every unclaimed, payable, closed session. Upcoming and
--     in-progress sessions are no blockers and stay unclaimed; later shifts of the period become
--     stragglers for an Off-cycle run once the period ends. A $0 or negative total finalizes. Only
--     the regular run. Refusals, in this order: not_admin, before_payroll_start, period_not_running
--     (the period has ended, or hasn't started), nothing_to_finalize (her regular run is already
--     finalized or paid, or there is no stored regular draft and no draft line or problem session),
--     blocked (detail { open_shift, missing_clock, no_rate } counts, as in finalize_pay_runs).
--   add_pay_adjustment: accepts any period that has started from the Payroll start on, running or
--     ended. A period that hasn't started still raises period_not_ended. Target run and every other
--     rule are unchanged: the current run is her unpaid off-cycle run, else her regular run (stored
--     as a new draft when none exists), which in a running period is the draft or the early-finalized
--     unpaid run.
--   private.check_paid_on (shared by mark_pay_runs_paid, mark_pay_run_paid_with_parts and
--     update_pay_run_payout): the minimum paid date is least(period end, finalized day), the
--     finalized day being the Toronto date of finalized_at; with no finalized_at it is the period end.
--     Below it: paid_on_before_finalized when the finalized day is before the period end, else
--     paid_on_before_period_end. paid_on_required and paid_on_future and the order of checks are
--     unchanged. Mark paid and Edit payout never clear finalized_at.
--   payroll_error: adds period_not_running and paid_on_before_finalized. Its CASE block stays the
--     only WHEN '...' THEN in its body; src/lib/payroll/errors.ts mirrors this, the newest definition.
--   pay_runs_with_payout_parts: same columns, finalized_at appended last. Grants and security_invoker
--     are unchanged.
--
-- HELPERS, in the private schema:
-- private.payroll_running_period (before_payroll_start, period_not_running),
-- private.payroll_started_period (before_payroll_start, period_not_ended for a period that hasn't
-- started) and private.finalize_pay_run(employee, period, early), whose 2-argument form is now a
-- wrapper (early = false) so finalize_pay_runs is unchanged.
--
-- DOWN. Runs finalized early and their claims stay as they are.
--
--   DROP FUNCTION "public"."finalize_pay_run_early"("uuid", "date");
--   DROP FUNCTION "private"."finalize_pay_run"("uuid", "date", boolean);
--   re-run private.finalize_pay_run (the 2-argument body) from 20261014231000 section 2, with CREATE OR REPLACE.
--   DROP FUNCTION "private"."payroll_running_period"("date");
--   DROP FUNCTION "private"."payroll_started_period"("date");   (after add_pay_adjustment is restored)
--   re-run add_pay_adjustment (section 5) from 20261014231000 and private.check_paid_on and payroll_error
--   (section 1) from 20261123100000, with CREATE OR REPLACE.
--   CREATE OR REPLACE VIEW "public"."pay_runs_with_payout_parts" WITH ("security_invoker" = 'true') AS
--    SELECT "id", "employee_id", "period_start", "kind", "status", "paid_on", "payout_method",
--      "private"."pay_run_payout_parts"("pay_runs") AS "payout_parts" FROM "public"."pay_runs";
--   (Postgres can't drop a view column with CREATE OR REPLACE: DROP VIEW and CREATE VIEW it, then
--   re-apply its REVOKE and GRANTs from 20261123100000.)


-- 1. payroll_error -------------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION "public"."payroll_error"("code" "text", "hint" "text" DEFAULT NULL) RETURNS "void"
    LANGUAGE "plpgsql"
    -- VOLATILE (the default) on purpose: a constant-folded call would raise at plan time.
    SET "search_path" TO ''
    AS $$
DECLARE
	error_message text;
BEGIN
	error_message := CASE code
		WHEN 'not_admin' THEN 'Only an admin can change payroll.'
		WHEN 'period_not_ended' THEN 'This Pay period hasn''t ended yet.'
		WHEN 'period_not_running' THEN 'Finalize early is only for the running Pay period.'
		WHEN 'before_payroll_start' THEN 'This Pay period is before the Payroll start.'
		WHEN 'nothing_to_finalize' THEN 'There''s no draft Pay run to finalize.'
		WHEN 'blocked' THEN 'Fix this Cleaner''s problem sessions and Pay rate to finalize.'
		WHEN 'run_not_found' THEN 'This Pay run no longer exists.'
		WHEN 'not_finalized' THEN 'This Pay run isn''t finalized, or it''s already paid.'
		WHEN 'has_later_run' THEN 'This Cleaner has an off-cycle run in this period, so this run can''t go back to draft.'
		WHEN 'run_paid' THEN 'This Pay run is paid and can''t change.'
		WHEN 'amount_required' THEN 'An Adjustment needs an amount other than $0.'
		WHEN 'reason_required' THEN 'An Adjustment needs a reason.'
		WHEN 'appointment_not_on_run' THEN 'That appointment isn''t on this Pay run.'
		WHEN 'adjustment_not_found' THEN 'This Adjustment no longer exists.'
		WHEN 'already_in_period' THEN 'This Cleaner already has a Pay run in this period.'
		WHEN 'run_not_empty' THEN 'This Pay run has shifts, Adjustments or problem sessions, so it can''t be removed.'
		WHEN 'no_stragglers' THEN 'This Cleaner has no unpaid shifts after finalize in this period.'
		WHEN 'draft_exists' THEN 'This Cleaner already has an unpaid off-cycle run in this period.'
		WHEN 'method_required' THEN 'Enter a Payout method.'
		WHEN 'paid_on_required' THEN 'Enter the paid date.'
		WHEN 'paid_on_future' THEN 'The paid date can''t be in the future.'
		WHEN 'paid_on_before_period_end' THEN 'The paid date can''t be before the Pay period ends.'
		WHEN 'paid_on_before_finalized' THEN 'The paid date can''t be before the day this Pay run was finalized.'
		WHEN 'not_paid' THEN 'Only a paid Pay run''s payout can be edited.'
		WHEN 'split_too_few_parts' THEN 'A split payout needs at least two parts.'
		WHEN 'split_part_not_positive' THEN 'Each part of a split payout needs an amount above $0.'
		WHEN 'split_duplicate_method' THEN 'Each part of a split payout needs a different Payout method.'
		WHEN 'split_sum_mismatch' THEN 'The parts of a split payout must add up to the run''s total.'
		WHEN 'split_not_allowed' THEN 'A Pay run with a total of $0 or less can''t be split.'
	END;

	-- A typo in a caller's code must fail loudly, not raise a blank message.
	IF error_message IS NULL THEN
		RAISE EXCEPTION USING MESSAGE = 'Unknown payroll error: ' || coalesce(code, 'null'),
			DETAIL = 'unknown_payroll_error', ERRCODE = 'P0001';
	END IF;

	-- RAISE refuses a null option, so the hint is only attached when there is one.
	IF hint IS NULL THEN
		RAISE EXCEPTION USING MESSAGE = error_message, DETAIL = code, ERRCODE = 'P0001';
	END IF;
	RAISE EXCEPTION USING MESSAGE = error_message, DETAIL = code, HINT = hint, ERRCODE = 'P0001';
END;
$$;


-- 2. Period helpers ------------------------------------------------------------------------------

-- Finalize early: the period must be running, i.e. started and not yet ended.
CREATE FUNCTION "private"."payroll_running_period"("p_period_start" "date") RETURNS "date"
    LANGUAGE "plpgsql"
    SET "search_path" TO ''
    AS $$
DECLARE
	period_start date := public.pay_period_start(p_period_start);
BEGIN
	IF period_start < (public.payroll_settings()).payroll_start THEN
		PERFORM public.payroll_error('before_payroll_start');
	END IF;
	IF public.pay_period_has_ended(period_start) OR period_start > (now() AT TIME ZONE 'America/Toronto')::date THEN
		PERFORM public.payroll_error('period_not_running');
	END IF;
	RETURN period_start;
END;
$$;

ALTER FUNCTION "private"."payroll_running_period"("date") OWNER TO "postgres";

REVOKE ALL ON FUNCTION "private"."payroll_running_period"("date") FROM PUBLIC;

COMMENT ON FUNCTION "private"."payroll_running_period"("date") IS 'The start of the Pay period containing the date, refusing before_payroll_start and period_not_running (the period has ended or hasn''t started).';


-- Adjustments: any period that has started, running or ended.
CREATE FUNCTION "private"."payroll_started_period"("p_period_start" "date") RETURNS "date"
    LANGUAGE "plpgsql"
    SET "search_path" TO ''
    AS $$
DECLARE
	period_start date := public.pay_period_start(p_period_start);
BEGIN
	IF period_start < (public.payroll_settings()).payroll_start THEN
		PERFORM public.payroll_error('before_payroll_start');
	END IF;
	IF period_start > (now() AT TIME ZONE 'America/Toronto')::date THEN
		PERFORM public.payroll_error('period_not_ended');
	END IF;
	RETURN period_start;
END;
$$;

ALTER FUNCTION "private"."payroll_started_period"("date") OWNER TO "postgres";

REVOKE ALL ON FUNCTION "private"."payroll_started_period"("date") FROM PUBLIC;

COMMENT ON FUNCTION "private"."payroll_started_period"("date") IS 'The start of the Pay period containing the date, refusing before_payroll_start and, for a period that hasn''t started yet, period_not_ended.';


-- 3. Finalize ------------------------------------------------------------------------------------

-- p_early swaps the period check (running, not ended) and limits the target to the regular run.
CREATE FUNCTION "private"."finalize_pay_run"("p_employee_id" "uuid", "p_period_start" "date", "p_early" boolean) RETURNS "uuid"
    LANGUAGE "plpgsql"
    SET "search_path" TO ''
    AS $$
DECLARE
	run_period date;
	regular_run public.pay_runs;
	draft_run public.pay_runs;
	counts record;
BEGIN
	IF p_early THEN
		run_period := private.payroll_running_period(p_period_start);
	ELSE
		run_period := private.payroll_period(p_period_start);
	END IF;

	PERFORM private.lock_pay_period(p_employee_id, run_period);

	SELECT * INTO regular_run
	FROM public.pay_runs
	WHERE pay_runs.employee_id = p_employee_id
		AND pay_runs.period_start = run_period
		AND pay_runs.kind = 'regular';

	IF regular_run.id IS NULL OR regular_run.status = 'draft' THEN
		draft_run := regular_run;
	ELSIF p_early THEN
		-- Finalize early never touches an off-cycle run.
		PERFORM public.payroll_error('nothing_to_finalize');
	ELSE
		SELECT * INTO draft_run
		FROM public.pay_runs
		WHERE pay_runs.employee_id = p_employee_id
			AND pay_runs.period_start = run_period
			AND pay_runs.kind = 'off_cycle'
			AND pay_runs.status = 'draft';

		IF draft_run.id IS NULL THEN
			PERFORM public.payroll_error('nothing_to_finalize');
		END IF;
	END IF;

	counts := private.count_pay_period_sessions(p_employee_id, run_period);

	-- An unstored regular draft exists only while it has a line or a problem session.
	IF draft_run.id IS NULL AND counts.line_count + counts.open_shift + counts.missing_clock = 0 THEN
		PERFORM public.payroll_error('nothing_to_finalize');
	END IF;

	IF counts.open_shift + counts.missing_clock + counts.no_rate > 0 THEN
		PERFORM public.payroll_error('blocked', jsonb_build_object(
			'open_shift', counts.open_shift, 'missing_clock', counts.missing_clock, 'no_rate', counts.no_rate
		)::text);
	END IF;

	IF draft_run.id IS NULL THEN
		INSERT INTO public.pay_runs (employee_id, period_start, kind, created_by)
		VALUES (p_employee_id, run_period, 'regular', auth.uid())
		RETURNING * INTO draft_run;
	END IF;

	UPDATE public.pay_runs
	SET status = 'finalized', finalized_at = now()
	WHERE pay_runs.id = draft_run.id;

	INSERT INTO public.pay_run_lines (pay_run_id, appointment_employee_id)
	SELECT draft_run.id, sessions.appointment_employee_id
	FROM public.pay_period_sessions AS sessions
	WHERE sessions.employee_id = p_employee_id
		AND sessions.period_start = run_period
		AND sessions.pay_run_id IS NULL
		AND sessions.is_payable
		AND sessions.state = 'closed';

	RETURN draft_run.id;
END;
$$;

ALTER FUNCTION "private"."finalize_pay_run"("uuid", "date", boolean) OWNER TO "postgres";

REVOKE ALL ON FUNCTION "private"."finalize_pay_run"("uuid", "date", boolean) FROM PUBLIC;

COMMENT ON FUNCTION "private"."finalize_pay_run"("uuid", "date", boolean) IS 'Finalizes one Cleaner''s current draft in a period and claims its draft lines, raising payroll_error on a refusal. p_early finalizes only her regular run, in a running period, instead of an ended one. Called by finalize_pay_runs (via the 2-argument form) and finalize_pay_run_early.';


-- The ended-period form finalize_pay_runs calls: same behaviour as before.
CREATE OR REPLACE FUNCTION "private"."finalize_pay_run"("p_employee_id" "uuid", "p_period_start" "date") RETURNS "uuid"
    LANGUAGE "sql"
    SET "search_path" TO ''
    AS $$
	SELECT private.finalize_pay_run(p_employee_id, p_period_start, false);
$$;


CREATE FUNCTION "public"."finalize_pay_run_early"("p_employee_id" "uuid", "p_period_start" "date") RETURNS "uuid"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
BEGIN
	IF public.get_user_role() IS DISTINCT FROM 'admin' THEN
		PERFORM public.payroll_error('not_admin');
	END IF;

	RETURN private.finalize_pay_run(p_employee_id, p_period_start, true);
END;
$$;

ALTER FUNCTION "public"."finalize_pay_run_early"("uuid", "date") OWNER TO "postgres";

COMMENT ON FUNCTION "public"."finalize_pay_run_early"("uuid", "date") IS 'Finalizes one Cleaner''s regular Pay run while its Pay period is still running and claims her closed, payable, unclaimed shifts so far; later shifts become stragglers for an Off-cycle run. Returns the run id. Admin only.';


-- 4. add_pay_adjustment --------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION "public"."add_pay_adjustment"("p_employee_id" "uuid", "p_period_start" "date", "p_amount_cents" integer,
    "p_reason" "text", "p_appointment_employee_id" "uuid") RETURNS "uuid"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
DECLARE
	run_period date;
	run public.pay_runs;
	adjustment_id uuid;
BEGIN
	IF public.get_user_role() IS DISTINCT FROM 'admin' THEN
		PERFORM public.payroll_error('not_admin');
	END IF;

	run_period := private.payroll_started_period(p_period_start);

	IF coalesce(p_amount_cents, 0) = 0 THEN
		PERFORM public.payroll_error('amount_required');
	END IF;
	IF coalesce(btrim(p_reason), '') = '' THEN
		PERFORM public.payroll_error('reason_required');
	END IF;

	PERFORM private.lock_pay_period(p_employee_id, run_period);

	-- The current run: an unpaid off-cycle run when there is one, else the unpaid regular run.
	SELECT * INTO run
	FROM public.pay_runs
	WHERE pay_runs.employee_id = p_employee_id
		AND pay_runs.period_start = run_period
		AND pay_runs.status <> 'paid'
	ORDER BY pay_runs.kind = 'off_cycle' DESC
	LIMIT 1;

	IF run.id IS NULL THEN
		IF EXISTS (
			SELECT 1 FROM public.pay_runs
			WHERE pay_runs.employee_id = p_employee_id
				AND pay_runs.period_start = run_period
		) THEN
			PERFORM public.payroll_error('run_paid');
		END IF;

		INSERT INTO public.pay_runs (employee_id, period_start, kind, created_by)
		VALUES (p_employee_id, run_period, 'regular', auth.uid())
		RETURNING * INTO run;
	END IF;

	-- A run's lines are its claims; a draft's are also the draft lines it would claim.
	IF p_appointment_employee_id IS NOT NULL AND NOT (
		EXISTS (
			SELECT 1 FROM public.pay_run_lines
			WHERE pay_run_lines.pay_run_id = run.id
				AND pay_run_lines.appointment_employee_id = p_appointment_employee_id
		)
		OR (run.status = 'draft' AND EXISTS (
			SELECT 1 FROM public.pay_period_sessions AS sessions
			WHERE sessions.appointment_employee_id = p_appointment_employee_id
				AND sessions.employee_id = p_employee_id
				AND sessions.period_start = run_period
				AND sessions.pay_run_id IS NULL
				AND sessions.is_payable
				AND sessions.state = 'closed'
		))
	) THEN
		PERFORM public.payroll_error('appointment_not_on_run');
	END IF;

	INSERT INTO public.pay_adjustments (pay_run_id, amount_cents, reason, appointment_employee_id, created_by)
	VALUES (run.id, p_amount_cents, btrim(p_reason), p_appointment_employee_id, auth.uid())
	RETURNING id INTO adjustment_id;

	RETURN adjustment_id;
END;
$$;

COMMENT ON FUNCTION "public"."add_pay_adjustment"("uuid", "date", integer, "text", "uuid") IS 'Adds an Adjustment to a Cleaner''s current unpaid run in a Pay period that has started, running or ended (an unpaid off-cycle run first, else the regular run, created as a draft when none is stored), optionally pointing at one of its lines. Returns the new id. Admin only.';


-- 5. check_paid_on -------------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION "private"."check_paid_on"("p_run" "public"."pay_runs", "p_paid_on" "date")
    RETURNS "void"
    LANGUAGE "plpgsql"
    SET "search_path" TO ''
    AS $$
DECLARE
	-- A period ends 13 days after it starts; paying on its last day is fine.
	period_end date := p_run.period_start + 13;
	finalized_day date := (p_run.finalized_at AT TIME ZONE 'America/Toronto')::date;
BEGIN
	IF p_paid_on IS NULL THEN
		PERFORM public.payroll_error('paid_on_required');
	END IF;
	IF p_paid_on > (now() AT TIME ZONE 'America/Toronto')::date THEN
		PERFORM public.payroll_error('paid_on_future');
	END IF;
	-- A run finalized early (before the period's last day) may be paid from its finalized day.
	IF p_paid_on < least(period_end, coalesce(finalized_day, period_end)) THEN
		IF finalized_day < period_end THEN
			PERFORM public.payroll_error('paid_on_before_finalized');
		END IF;
		PERFORM public.payroll_error('paid_on_before_period_end');
	END IF;
END;
$$;

COMMENT ON FUNCTION "private"."check_paid_on"("public"."pay_runs", "date") IS 'Refuses a paid date that is missing, after the Toronto Business date or before the earlier of the run''s Pay period end and the Toronto day it was finalized.';


-- 6. Reader --------------------------------------------------------------------------------------

-- finalized_at is appended last: CREATE OR REPLACE VIEW can only add columns at the end.
CREATE OR REPLACE VIEW "public"."pay_runs_with_payout_parts" WITH ("security_invoker" = 'true') AS
 SELECT "id",
    "employee_id",
    "period_start",
    "kind",
    "status",
    "paid_on",
    "payout_method",
    "private"."pay_run_payout_parts"("pay_runs") AS "payout_parts",
    "finalized_at"
   FROM "public"."pay_runs";

COMMENT ON VIEW "public"."pay_runs_with_payout_parts" IS 'Admin-only. Pay runs with payout_parts: for a paid run the ordered array of { method, amount_cents } (one part holding the total for a single-method run), NULL otherwise. payout_method is NULL on a split run. finalized_at tells an early finalize from a normal one.';
