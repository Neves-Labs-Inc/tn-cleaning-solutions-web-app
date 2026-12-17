-- A Series stores what a later top-up needs: its default times, notes and crew, the date its cadence
-- steps from (anchor_date) and the date it has been filled to (generated_through).
--
-- CONTRACT
--   * recurrence_series gains five nullable columns: anchor_date, generated_through (date),
--     default_start_time, default_end_time (time) and default_notes (text). Nothing is NOT NULL, so
--     existing rows stay valid and appointments is not touched.
--   * recurrence_series_employees (series_id, employee_id) is the Series' default crew. Admin-only
--     RLS like recurrence_series; Cleaners and anon get no grant.
--   * private.backfill_recurrence_series_defaults() -> integer fills every Series whose anchor_date is
--     still NULL, and returns how many it filled. It runs once here and is kept so pgTAP can pin the
--     rule. Re-running it touches only Series created without an anchor, so it is idempotent.
--       - Source visit: the latest unarchived non-cancelled visit, else the latest unarchived visit.
--       - anchor_date = source visit date, else start_date.
--       - generated_through = greatest(latest unarchived visit date, start_date + 6 months).
--       - default times and notes, job_id and location_id come from the source visit; the default
--         crew is its unarchived appointment_employees. A Series with no visits keeps NULL defaults.
--
-- DOWN
--   DROP FUNCTION "private"."backfill_recurrence_series_defaults"();
--   DROP TABLE "public"."recurrence_series_employees";
--   ALTER TABLE "public"."recurrence_series"
--     DROP COLUMN "anchor_date", DROP COLUMN "generated_through", DROP COLUMN "default_start_time",
--     DROP COLUMN "default_end_time", DROP COLUMN "default_notes";


-- 1. Columns -------------------------------------------------------------------------------------

ALTER TABLE "public"."recurrence_series"
  ADD COLUMN IF NOT EXISTS "anchor_date" date,
  ADD COLUMN IF NOT EXISTS "generated_through" date,
  ADD COLUMN IF NOT EXISTS "default_start_time" time without time zone,
  ADD COLUMN IF NOT EXISTS "default_end_time" time without time zone,
  ADD COLUMN IF NOT EXISTS "default_notes" text;


-- 2. Default crew --------------------------------------------------------------------------------

CREATE TABLE IF NOT EXISTS "public"."recurrence_series_employees" (
    "series_id" uuid NOT NULL REFERENCES "public"."recurrence_series"("id") ON DELETE CASCADE,
    "employee_id" uuid NOT NULL REFERENCES "public"."employees"("id"),
    "created_at" timestamp with time zone DEFAULT "now"(),
    PRIMARY KEY ("series_id", "employee_id")
);

ALTER TABLE "public"."recurrence_series_employees" OWNER TO "postgres";

-- The primary key leads with series_id; this serves the employees FK.
CREATE INDEX IF NOT EXISTS "idx_recurrence_series_employees_employee_id"
  ON "public"."recurrence_series_employees" ("employee_id");

ALTER TABLE "public"."recurrence_series_employees" ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Admin full access on recurrence_series_employees" ON "public"."recurrence_series_employees";
CREATE POLICY "Admin full access on recurrence_series_employees" ON "public"."recurrence_series_employees"
  TO "authenticated"
  USING ((( SELECT "public"."get_user_role"() AS "get_user_role") = 'admin'::"text"))
  WITH CHECK ((( SELECT "public"."get_user_role"() AS "get_user_role") = 'admin'::"text"));

-- No anon grant: the policy is the only way in for authenticated, and anon has no way in at all.
REVOKE ALL ON TABLE "public"."recurrence_series_employees" FROM PUBLIC, "anon";
GRANT ALL ON TABLE "public"."recurrence_series_employees" TO "authenticated";
GRANT ALL ON TABLE "public"."recurrence_series_employees" TO "service_role";


-- 3. Backfill ------------------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION "private"."backfill_recurrence_series_defaults"() RETURNS integer
    LANGUAGE "plpgsql"
    SET "search_path" TO ''
    AS $$
DECLARE
	filled_count integer;
BEGIN
	WITH source_visit AS (
		SELECT DISTINCT ON (a.recurrence_series_id)
			a.recurrence_series_id AS series_id,
			a.id,
			a.scheduled_date,
			a.scheduled_start_time,
			a.scheduled_end_time,
			a.notes,
			a.job_id,
			a.location_id
		FROM public.appointments AS a
		JOIN public.recurrence_series AS s ON s.id = a.recurrence_series_id
		WHERE NOT a.is_archived AND s.anchor_date IS NULL
		-- Non-cancelled first, then latest date; id breaks a same-day tie the same way every run.
		ORDER BY a.recurrence_series_id, (a.status = 'cancelled'), a.scheduled_date DESC, a.id DESC
	), latest_visit AS (
		SELECT a.recurrence_series_id AS series_id, max(a.scheduled_date) AS scheduled_date
		FROM public.appointments AS a
		WHERE NOT a.is_archived
		GROUP BY a.recurrence_series_id
	), crew AS (
		INSERT INTO public.recurrence_series_employees (series_id, employee_id)
		SELECT source.series_id, ae.employee_id
		FROM source_visit AS source
		JOIN public.appointment_employees AS ae ON ae.appointment_id = source.id AND NOT ae.is_archived
		ON CONFLICT DO NOTHING
		RETURNING series_id
	), filled AS (
		UPDATE public.recurrence_series AS s
		SET anchor_date = COALESCE(source.scheduled_date, s.start_date),
			generated_through = greatest(latest.scheduled_date, (s.start_date + interval '6 months')::date),
			default_start_time = source.scheduled_start_time,
			default_end_time = source.scheduled_end_time,
			default_notes = source.notes,
			job_id = COALESCE(source.job_id, s.job_id),
			location_id = CASE WHEN source.id IS NULL THEN s.location_id ELSE source.location_id END
		FROM public.recurrence_series AS target
		LEFT JOIN source_visit AS source ON source.series_id = target.id
		LEFT JOIN latest_visit AS latest ON latest.series_id = target.id
		WHERE s.id = target.id AND s.anchor_date IS NULL
		RETURNING s.id
	)
	SELECT count(*) INTO filled_count FROM filled;

	RETURN filled_count;
END;
$$;

ALTER FUNCTION "private"."backfill_recurrence_series_defaults"() OWNER TO "postgres";

REVOKE ALL ON FUNCTION "private"."backfill_recurrence_series_defaults"() FROM PUBLIC, "anon", "authenticated";

COMMENT ON FUNCTION "private"."backfill_recurrence_series_defaults"() IS 'One-off backfill from 20261217120000, kept so pgTAP can pin the rule: fills anchor_date, generated_through, default times, notes and crew of every Series whose anchor_date is NULL, and returns the count filled. Idempotent.';

SELECT "private"."backfill_recurrence_series_defaults"();
