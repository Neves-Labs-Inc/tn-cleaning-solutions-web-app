-- delete_appointments refuses a visit outside the Series it was given (#155 item 6).
--
-- Replaces delete_appointments (20261014235000); its contract still holds except as written here.
--
-- CONTRACT
--
--   * When p_series_id is not null, every requested visit that still exists (archived ones too)
--     must have recurrence_series_id = p_series_id. Otherwise the call raises SQLSTATE 22023,
--     'A visit is not in the series.', and nothing is deleted: no visit, crew row, invoice line,
--     invoice or Series changes. Requested ids that no longer exist are still ignored.
--   * The check runs after private.invoice_lock_visits, so the Series id it reads can't change
--     before the delete.
--   * Signature, SECURITY DEFINER, search_path, owner and grants are unchanged.
--
-- Live data: replaces the function only; no row is read or written.
--
-- DOWN. Re-run the delete_appointments CREATE OR REPLACE and COMMENT blocks of 20261014235000
-- (section 2).


CREATE OR REPLACE FUNCTION "public"."delete_appointments"("p_appointment_ids" "uuid"[], "p_series_id" "uuid",
    "p_series_change" "text", "p_end_before" "date") RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
DECLARE
	requested_ids uuid[] := coalesce(p_appointment_ids, '{}');
	paid_pay_run_ids uuid[];
	paid_invoice_ids uuid[];
	pay_run_skipped_ids uuid[];
	deleted_ids uuid[];
	touched_invoice_ids uuid[];
BEGIN
	IF public.get_user_role() IS DISTINCT FROM 'admin' THEN
		PERFORM public.invoice_error('not_admin');
	END IF;

	IF p_series_change IS NULL OR p_series_change NOT IN ('none', 'end_before', 'delete') THEN
		RAISE EXCEPTION USING MESSAGE = 'Unknown series change: ' || coalesce(p_series_change, 'null'),
			ERRCODE = '22023';
	END IF;
	IF p_series_change <> 'none' AND p_series_id IS NULL THEN
		RAISE EXCEPTION USING MESSAGE = 'A series change needs a series id.', ERRCODE = '22023';
	END IF;
	IF p_series_change = 'end_before' AND p_end_before IS NULL THEN
		RAISE EXCEPTION USING MESSAGE = 'Ending a series needs a date.', ERRCODE = '22023';
	END IF;

	-- Crew rows first, the order employee_clock and correct_session_clocks lock in; the cascade
	-- below would otherwise take them after the appointment and could deadlock a Cleaner clocking.
	PERFORM appointment_employees.id
	FROM public.appointment_employees
	WHERE appointment_employees.appointment_id = ANY (requested_ids)
	ORDER BY appointment_employees.id
	FOR UPDATE;

	PERFORM private.invoice_lock_visits(requested_ids);

	-- After the lock, so no visit can move between Series before the delete. An id that no longer
	-- exists has no row here and stays ignored.
	IF p_series_id IS NOT NULL AND EXISTS (
		SELECT 1
		FROM public.appointments
		WHERE appointments.id = ANY (requested_ids)
			AND appointments.recurrence_series_id IS DISTINCT FROM p_series_id
	) THEN
		RAISE EXCEPTION USING MESSAGE = 'A visit is not in the series.', ERRCODE = '22023';
	END IF;

	-- No line can join these visits now: every line writer locks the visit first.
	PERFORM invoices.id
	FROM public.invoices
	WHERE invoices.id IN (
		SELECT invoice_appointments.invoice_id
		FROM public.invoice_appointments
		WHERE invoice_appointments.appointment_id = ANY (requested_ids)
	)
	ORDER BY invoices.id
	FOR UPDATE;

	-- After the visits, as correct_session_clocks does: no run can be paid until this commits.
	paid_pay_run_ids := private.lock_paid_pay_run_visits(requested_ids);

	-- Separate statements from the locks, so they see everything committed while the locks waited.
	-- Any line on a paid invoice skips, Cancelled or released too: the delete would cascade it off.
	SELECT coalesce(array_agg(appointments.id ORDER BY appointments.id), '{}')
	INTO paid_invoice_ids
	FROM public.appointments
	WHERE appointments.id = ANY (requested_ids)
		AND NOT coalesce(appointments.is_archived, false)
		AND EXISTS (
			SELECT 1
			FROM public.invoice_appointments
			JOIN public.invoices ON invoices.id = invoice_appointments.invoice_id
			WHERE invoice_appointments.appointment_id = appointments.id
				AND invoices.status = 'paid'
		);

	-- Paid amounts are frozen, so a visit with a paid session stays whole.
	SELECT coalesce(array_agg(appointments.id ORDER BY appointments.id), '{}')
	INTO pay_run_skipped_ids
	FROM public.appointments
	WHERE appointments.id = ANY (paid_pay_run_ids)
		AND NOT coalesce(appointments.is_archived, false)
		AND appointments.id <> ALL (paid_invoice_ids);

	SELECT coalesce(array_agg(appointments.id ORDER BY appointments.id), '{}')
	INTO deleted_ids
	FROM public.appointments
	WHERE appointments.id = ANY (requested_ids)
		AND NOT coalesce(appointments.is_archived, false)
		AND appointments.id <> ALL (paid_invoice_ids)
		AND appointments.id <> ALL (pay_run_skipped_ids);

	SELECT coalesce(array_agg(DISTINCT invoice_appointments.invoice_id), '{}')
	INTO touched_invoice_ids
	FROM public.invoice_appointments
	WHERE invoice_appointments.appointment_id = ANY (deleted_ids);

	-- Only unpaid runs point at these sessions now. Their RESTRICT FKs would refuse the crew
	-- cascade: the claim is released, the Adjustment keeps its amount without the session.
	DELETE FROM public.pay_run_lines
	WHERE pay_run_lines.appointment_employee_id IN (
		SELECT appointment_employees.id
		FROM public.appointment_employees
		WHERE appointment_employees.appointment_id = ANY (deleted_ids)
	);

	UPDATE public.pay_adjustments
	SET appointment_employee_id = NULL
	WHERE pay_adjustments.appointment_employee_id IN (
		SELECT appointment_employees.id
		FROM public.appointment_employees
		WHERE appointment_employees.appointment_id = ANY (deleted_ids)
	);

	-- Their RESTRICT FKs would refuse the crew cascade, so the audit rows go first.
	PERFORM set_config('app.deleting_appointments', 'on', true);

	DELETE FROM public.clock_corrections
	WHERE clock_corrections.appointment_employee_id IN (
		SELECT appointment_employees.id
		FROM public.appointment_employees
		WHERE appointment_employees.appointment_id = ANY (deleted_ids)
	);

	DELETE FROM public.odd_duration_acknowledgements
	WHERE odd_duration_acknowledgements.appointment_employee_id IN (
		SELECT appointment_employees.id
		FROM public.appointment_employees
		WHERE appointment_employees.appointment_id = ANY (deleted_ids)
	);

	PERFORM set_config('app.deleting_appointments', 'off', true);

	-- The appointment goes before its crew rows (by cascade): the crew trigger then finds no
	-- appointment to re-derive, so no status update can join an Automatic draft or run the cancel
	-- path. Deleting the crew first would re-derive the dying visit's status.
	DELETE FROM public.appointments
	WHERE appointments.id = ANY (deleted_ids);

	-- An archived draft's lines were all released when it was archived, so it holds no live line
	-- and would be deleted whole, other visits' lines with it; it is left as it is.
	PERFORM private.invoice_delete_if_empty(invoices.id)
	FROM public.invoices
	WHERE invoices.id = ANY (touched_invoice_ids)
		AND NOT invoices.is_archived;

	-- Nothing left to charge: void it and release its lines, as the status trigger does when an
	-- issued invoice's last line is cancelled. An issued invoice carries no Payment to clear.
	WITH emptied AS (
		UPDATE public.invoices
		SET status = 'void'
		WHERE invoices.id = ANY (touched_invoice_ids)
			AND invoices.status = 'issued'
			AND NOT EXISTS (
				SELECT 1
				FROM public.invoice_appointments
				WHERE invoice_appointments.invoice_id = invoices.id
					AND NOT invoice_appointments.is_archived
					AND invoice_appointments.cancelled_at IS NULL
			)
		RETURNING invoices.id
	)
	UPDATE public.invoice_appointments
	SET is_archived = true
	WHERE invoice_appointments.invoice_id IN (SELECT emptied.id FROM emptied)
		AND NOT invoice_appointments.is_archived;

	-- A call that deleted nothing changes nothing, so the admin's "void the invoice first" holds.
	IF cardinality(deleted_ids) > 0 THEN
		IF p_series_change = 'end_before' THEN
			UPDATE public.recurrence_series
			SET end_date = least(coalesce(recurrence_series.end_date, p_end_before - 1), p_end_before - 1)
			WHERE recurrence_series.id = p_series_id;
		ELSIF p_series_change = 'delete' THEN
			DELETE FROM public.recurrence_series
			WHERE recurrence_series.id = p_series_id;
		END IF;
	END IF;

	RETURN jsonb_build_object(
		'deleted', to_jsonb(deleted_ids),
		'skipped', coalesce(
			(SELECT jsonb_agg(jsonb_build_object('id', skipped.id, 'reason', skipped.reason) ORDER BY skipped.id)
			FROM (
				SELECT paid_invoice.id, 'paid_invoice' AS reason FROM unnest(paid_invoice_ids) AS paid_invoice(id)
				UNION ALL
				SELECT paid_run.id, 'paid_pay_run' FROM unnest(pay_run_skipped_ids) AS paid_run(id)
			) AS skipped),
			'[]'::jsonb),
		'invoice_ids', to_jsonb(touched_invoice_ids)
	);
END;
$$;

ALTER FUNCTION "public"."delete_appointments"("uuid"[], "uuid", "text", "date") OWNER TO "postgres";

COMMENT ON FUNCTION "public"."delete_appointments"("uuid"[], "uuid", "text", "date") IS 'Admin only. Permanently deletes the named unarchived visits with their crew rows, clocks, Clock corrections, Odd duration acknowledgements and invoice lines, skipping any with a line on a paid invoice (paid_invoice) or a session on a paid Pay run (paid_pay_run). Releases unpaid Pay run claims on their sessions and unlinks unpaid Adjustments. Deletes a draft left with no live line, voids an issued one, then applies the Series change (none, end_before, delete) when anything was deleted. Refuses the whole call (22023, A visit is not in the series.) when a series id is given and any named visit that exists is not in that Series. Returns { deleted, skipped, invoice_ids }.';

GRANT ALL ON FUNCTION "public"."delete_appointments"("uuid"[], "uuid", "text", "date") TO "anon";
GRANT ALL ON FUNCTION "public"."delete_appointments"("uuid"[], "uuid", "text", "date") TO "authenticated";
GRANT ALL ON FUNCTION "public"."delete_appointments"("uuid"[], "uuid", "text", "date") TO "service_role";
