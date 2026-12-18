-- Days quiet per client: how long since each client's last visit (GitHub #220, ticket 01).
--
-- CONTRACT
--   * A visit is an appointment with status <> 'cancelled' and NOT coalesce(is_archived, false):
--     scheduled, in_progress (a past one is a Missed clock) and completed all count.
--   * public.client_last_visits_on(p_today date) returns one row per client, inactive and archived
--     included (callers filter):
--       client_id, name, is_active, is_archived (coalesced to false)
--       last_visit_date  the latest visit with scheduled_date < p_today, else NULL
--       next_visit_date  the earliest visit with scheduled_date >= p_today, else NULL
--       days_quiet       NULL when next_visit_date is set; otherwise p_today - baseline, where
--                        baseline = coalesce(last_visit_date, start_date, Toronto date of
--                        created_at); NULL when the baseline is NULL or after p_today.
--     scheduled_date is already a business-local date, so only created_at needs converting.
--   * public.client_last_visits is that function at public.business_date(). The app reads the view;
--     the date parameter exists so pgTAP can pin the arithmetic.
--   * Both run with the caller's rights (SECURITY INVOKER, security_invoker view): RLS on clients
--     and appointments decides. Admins see every client. Non-admins have no policy on either table
--     (20261216120000), so a Cleaner gets 0 rows and gains no access.
--   * anon and PUBLIC lose every privilege; authenticated and service_role may select the view and
--     execute the function.
--
-- DOWN. The view goes first because it depends on the function; no data is touched.
--   DROP VIEW "public"."client_last_visits";
--   DROP FUNCTION "public"."client_last_visits_on"(date);
--   Then remove client_last_visits and client_last_visits_on from src/types/database.ts.


-- 1. The function ------------------------------------------------------------------------------

CREATE FUNCTION "public"."client_last_visits_on"("p_today" date)
    RETURNS TABLE (
        "client_id" "uuid",
        "name" "text",
        "is_active" boolean,
        "is_archived" boolean,
        "last_visit_date" date,
        "next_visit_date" date,
        "days_quiet" integer
    )
    LANGUAGE "sql" STABLE SECURITY INVOKER
    SET "search_path" TO ''
    AS $$
    SELECT "c"."id",
        "c"."name",
        "c"."is_active",
        COALESCE("c"."is_archived", false),
        "v"."last_visit_date",
        "v"."next_visit_date",
        CASE
            WHEN "v"."next_visit_date" IS NULL AND "b"."baseline" <= "p_today"
                THEN "p_today" - "b"."baseline"
        END
      FROM "public"."clients" "c"
      CROSS JOIN LATERAL (
          SELECT max("a"."scheduled_date") FILTER (WHERE "a"."scheduled_date" < "p_today") AS "last_visit_date",
              min("a"."scheduled_date") FILTER (WHERE "a"."scheduled_date" >= "p_today") AS "next_visit_date"
            FROM "public"."appointments" "a"
           WHERE "a"."client_id" = "c"."id"
             AND "a"."status" <> 'cancelled'
             AND NOT COALESCE("a"."is_archived", false)
      ) "v"
      CROSS JOIN LATERAL (
          SELECT COALESCE(
              "v"."last_visit_date",
              "c"."start_date",
              ("c"."created_at" AT TIME ZONE 'America/Toronto')::date
          ) AS "baseline"
      ) "b";
$$;

ALTER FUNCTION "public"."client_last_visits_on"(date) OWNER TO "postgres";

COMMENT ON FUNCTION "public"."client_last_visits_on"(date) IS 'One row per client (inactive and archived included): last visit before p_today, next visit on or after it, and days quiet (NULL when a next visit exists; else p_today minus the last visit, start_date or Toronto date of created_at; NULL when that is missing or after p_today). A visit is an uncancelled, unarchived appointment. Reads through the caller''s RLS.';

-- A SECURITY INVOKER sql function, so the SIGSEGV on denied EXECUTE noted in 20261216120000 (a
-- plpgsql SECURITY DEFINER path) does not apply; invoice_receivables_totals revokes PUBLIC the same way.
REVOKE ALL ON FUNCTION "public"."client_last_visits_on"(date) FROM PUBLIC;
REVOKE ALL ON FUNCTION "public"."client_last_visits_on"(date) FROM "anon";
GRANT EXECUTE ON FUNCTION "public"."client_last_visits_on"(date) TO "authenticated";
GRANT EXECUTE ON FUNCTION "public"."client_last_visits_on"(date) TO "service_role";


-- 2. The view ----------------------------------------------------------------------------------

CREATE VIEW "public"."client_last_visits" WITH ("security_invoker"='true') AS
 SELECT "client_id",
    "name",
    "is_active",
    "is_archived",
    "last_visit_date",
    "next_visit_date",
    "days_quiet"
   FROM "public"."client_last_visits_on"("public"."business_date"());

ALTER VIEW "public"."client_last_visits" OWNER TO "postgres";

COMMENT ON VIEW "public"."client_last_visits" IS 'client_last_visits_on(business_date()): per client, last and next visit and days quiet as of today (Eastern). Runs with the caller''s rights, so only an admin gets rows.';

REVOKE ALL ON TABLE "public"."client_last_visits" FROM "anon";
REVOKE ALL ON TABLE "public"."client_last_visits" FROM "authenticated";
REVOKE ALL ON TABLE "public"."client_last_visits" FROM "service_role";
GRANT SELECT ON TABLE "public"."client_last_visits" TO "authenticated";
GRANT SELECT ON TABLE "public"."client_last_visits" TO "service_role";
