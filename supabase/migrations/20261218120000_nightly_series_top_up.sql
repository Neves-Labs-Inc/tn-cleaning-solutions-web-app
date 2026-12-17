-- Nightly top-up of open-ended Series: every night at 03:00 Toronto a pg_cron job fills each
-- open-ended Series to today + 6 months from its stored defaults.
--
-- CONTRACT
--   * private.top_up_open_ended_series(p_today date) -> integer: the number of visits inserted.
--     SECURITY DEFINER, search_path pinned, EXECUTE revoked from public, anon, authenticated and
--     service_role (only the cron job, running as postgres, calls it).
--   * Eligible Series: end_date and max_occurrences NULL, not archived, active, client not archived,
--     anchor_date / generated_through / default times NOT NULL, has at least one visit (a Series left
--     with none, e.g. a failed create, is not revived), and generated_through < p_today + 6 months.
--   * Steps k = 1, 2, ... from anchor_date (always an offset from the anchor, so month-end clamps
--     never drift, like recurrence.ts occurrenceAt). Dates <= generated_through or < p_today are
--     skipped; a date with an unarchived visit in the Series is not duplicated. Visits deleted at the
--     tail stay deleted because generated_through already covers them.
--   * Each Series runs in its own sub-transaction; a failure raises a WARNING and the rest continue.
--   * Idempotent for a given p_today.
--   * pg_cron: 'top-up-open-ended-series' at '0 8 * * *' UTC (03:00 EST / 04:00 EDT). Scheduling by
--     name upserts, so re-applying is safe. pg_cron is preloaded on hosted Supabase and the
--     supabase/postgres image (local, CI, self-hosted).
--
-- DOWN
--   SELECT cron.unschedule('top-up-open-ended-series');
--   DROP FUNCTION "private"."top_up_open_ended_series"("date");
--   (the pg_cron extension is left installed)


-- 1. The job -------------------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION "private"."top_up_open_ended_series"(
    "p_today" "date" DEFAULT (("now"() AT TIME ZONE 'America/Toronto'))::"date"
) RETURNS integer
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
DECLARE
	horizon date := (p_today + interval '6 months')::date;
	series_id uuid;
	series record;
	step integer;
	step_date date;
	last_step_date date;
	new_appointment_id uuid;
	series_inserted integer;
	total_inserted integer := 0;
BEGIN
	FOR series_id IN
		SELECT s.id
		FROM "public"."recurrence_series" s
		WHERE s.end_date IS NULL AND s.max_occurrences IS NULL
		ORDER BY s.id
	LOOP
		BEGIN
			series_inserted := 0;

			-- The lock and the full eligibility check in one query: a Series edited since the id scan
			-- is re-judged on its current row.
			SELECT s.* INTO series
			FROM "public"."recurrence_series" s
			JOIN "public"."clients" c ON c.id = s.client_id
			WHERE s.id = series_id
				AND s.end_date IS NULL AND s.max_occurrences IS NULL
				AND NOT s.is_archived AND s.is_active AND NOT c.is_archived
				AND s.anchor_date IS NOT NULL AND s.generated_through IS NOT NULL
				AND s.default_start_time IS NOT NULL AND s.default_end_time IS NOT NULL
				AND s.generated_through < horizon
				AND EXISTS (SELECT 1 FROM "public"."appointments" a WHERE a.recurrence_series_id = s.id)
			FOR UPDATE OF s;
			CONTINUE WHEN NOT FOUND;

			last_step_date := NULL;
			step := 0;
			LOOP
				step := step + 1;
				step_date := CASE series.interval_unit
					WHEN 'month' THEN (series.anchor_date + (step * series.interval_count) * interval '1 month')::date
					WHEN 'week' THEN series.anchor_date + step * series.interval_count * 7
					ELSE series.anchor_date + step * series.interval_count
				END;
				EXIT WHEN step_date > horizon;
				last_step_date := step_date;
				CONTINUE WHEN step_date <= series.generated_through OR step_date < p_today;
				CONTINUE WHEN EXISTS (
					SELECT 1 FROM "public"."appointments" a
					WHERE a.recurrence_series_id = series.id AND a.scheduled_date = step_date AND NOT a.is_archived
				);

				INSERT INTO "public"."appointments" (
					client_id, job_id, location_id, recurrence_series_id, scheduled_date,
					scheduled_start_time, scheduled_end_time, status, notes, price_override_cents
				) VALUES (
					series.client_id, series.job_id, series.location_id, series.id, step_date,
					series.default_start_time, series.default_end_time, 'scheduled',
					coalesce(series.default_notes, ''), NULL
				) RETURNING id INTO new_appointment_id;

				INSERT INTO "public"."appointment_employees" (appointment_id, employee_id, admin_notes)
				SELECT new_appointment_id, e.id, ''
				FROM "public"."recurrence_series_employees" rse
				JOIN "public"."employees" e ON e.id = rse.employee_id
				WHERE rse.series_id = series.id AND e.is_active AND NOT e.is_archived;

				series_inserted := series_inserted + 1;
			END LOOP;

			-- greatest(): a re-anchored Series can already be past its last stepped date.
			UPDATE "public"."recurrence_series"
			SET generated_through = greatest(generated_through, last_step_date)
			WHERE id = series.id AND last_step_date IS NOT NULL;

			total_inserted := total_inserted + series_inserted;
		EXCEPTION WHEN OTHERS THEN
			RAISE WARNING 'top_up_open_ended_series: Series % skipped: %', series_id, SQLERRM;
		END;
	END LOOP;

	RETURN total_inserted;
END;
$$;

ALTER FUNCTION "private"."top_up_open_ended_series"("date") OWNER TO "postgres";

COMMENT ON FUNCTION "private"."top_up_open_ended_series"("date") IS 'Fills every open-ended Series to p_today + 6 months from its defaults and returns the number of visits inserted. Run nightly by pg_cron.';

REVOKE ALL ON FUNCTION "private"."top_up_open_ended_series"("date") FROM PUBLIC, "anon", "authenticated", "service_role";


-- 2. Schedule ------------------------------------------------------------------------------------

-- Supabase's documented form; the extension creates the cron schema itself.
CREATE EXTENSION IF NOT EXISTS "pg_cron" WITH SCHEMA "pg_catalog";

-- Same name upserts the job, so re-applying this migration is safe.
SELECT "cron"."schedule"(
    'top-up-open-ended-series',
    '0 8 * * *',
    $job$select private.top_up_open_ended_series()$job$
);
