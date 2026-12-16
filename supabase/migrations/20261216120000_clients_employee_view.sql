-- A Cleaner reads only the name of the clients on her own live visits (GitHub #70, data part).
--
-- The policy "Employee select clients" on public.clients (USING (NOT is_archived), schema snapshot
-- 20260427000000) let any signed-in Cleaner call the API and read every unarchived client's email,
-- phone, notes and deprecated address, whether or not she works for that client. RLS cannot mask
-- columns, and column grants would hide email and phone from admins too (they share the
-- "authenticated" role), so the clients table follows the employee-view pattern of
-- 20261004120000_security_invoker_employee_views.sql instead:
--
--   1. private.clients_employee_view(): SECURITY DEFINER, explicit column list (id, name), and the
--      row filter. An admin gets every client. Anyone else gets the clients that are not archived
--      and are the client of a visit in get_employee_appointment_ids(), her live assignments
--      (20261010130000), past and upcoming alike. Inactive clients are not filtered, as before.
--   2. public.clients_employee_view: a security_invoker, SELECT-only view over that function.
--   3. public.clients(public.appointments_employee_view), the computed relationship behind the
--      pages' "clients!inner ( name )" embeds, keeps its name and now returns the view's rows, so
--      the app works the same before and after this migration.
--   4. The employee policy on public.clients goes. "Admin full access on clients" stays, so a
--      non-admin gets no rows from the table itself.
--
-- An archived client drops out of the view, so the "!inner" embed keeps hiding that client's visits
-- from the Cleaner's schedule and Time sheet, as it did under the old policy.
--
-- Everything runs in this one transaction and no data changes.
--
-- DOWN (verified: executed once inside a rolled-back transaction against a migrated database on
-- 2026-12-16; the policy, the function body and the dropped objects were checked, then it was
-- rolled back). The computed relationship goes first because it depends on the view's row type.
--
--   DROP FUNCTION "public"."clients"("public"."appointments_employee_view");
--   DROP VIEW "public"."clients_employee_view";
--   DROP FUNCTION "private"."clients_employee_view"();
--
--   CREATE FUNCTION "public"."clients"("public"."appointments_employee_view")
--       RETURNS SETOF "public"."clients"
--       LANGUAGE "sql" STABLE ROWS 1
--       AS $$
--       SELECT * FROM "public"."clients" "c" WHERE "c"."id" = $1."client_id";
--   $$;
--   ALTER FUNCTION "public"."clients"("public"."appointments_employee_view") OWNER TO "postgres";
--   COMMENT ON FUNCTION "public"."clients"("public"."appointments_employee_view") IS 'PostgREST computed relationship: the client of an appointment row. Subject to the caller''s clients policies.';
--
--   CREATE POLICY "Employee select clients" ON "public"."clients" FOR SELECT TO "authenticated" USING ((NOT "is_archived"));
--
-- Then remove the clients_employee_view entry from src/types/database.ts.


-- 1. The private function ----------------------------------------------------------------------

-- The column list is explicit and must stay explicit: a "SELECT *" here would hand email, phone,
-- notes and address to every Cleaner. The WHERE clause is the whole row-level authorization story.
--
-- EXECUTE is not revoked from PUBLIC: on the Supabase Postgres 17.6 image the denied-EXECUTE path
-- crashes the backend with SIGSEGV (20260917120000_secure_appointment_employees_view.sql:122-130).
-- Withholding USAGE on the schema "private" from anon is what keeps unauthenticated callers out.
CREATE FUNCTION "private"."clients_employee_view"()
    RETURNS TABLE (
        "id" "uuid",
        "name" "text"
    )
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
    SELECT "c"."id",
        "c"."name"
       FROM "public"."clients" "c"
      WHERE (( SELECT "public"."get_user_role"() AS "get_user_role") = 'admin'::"text")
         OR (NOT COALESCE("c"."is_archived", false)
             AND "c"."id" IN (
                 SELECT "a"."client_id"
                   FROM "public"."appointments" "a"
                  WHERE "a"."id" IN ( SELECT "public"."get_employee_appointment_ids"() AS "get_employee_appointment_ids")));
$$;

ALTER FUNCTION "private"."clients_employee_view"() OWNER TO "postgres";

COMMENT ON FUNCTION "private"."clients_employee_view"() IS 'Rows of clients_employee_view: id and name of every client for an admin; for anyone else, the non-archived clients on the caller''s live assigned appointments. Runs with definer rights because employees have no policy on clients.';

GRANT EXECUTE ON FUNCTION "private"."clients_employee_view"() TO "authenticated";

GRANT EXECUTE ON FUNCTION "private"."clients_employee_view"() TO "service_role";


-- 2. The public view ----------------------------------------------------------------------------

CREATE VIEW "public"."clients_employee_view" WITH ("security_invoker"='true') AS
 SELECT "id",
    "name"
   FROM "private"."clients_employee_view"() "clients_employee_view"("id", "name");

ALTER VIEW "public"."clients_employee_view" OWNER TO "postgres";

COMMENT ON VIEW "public"."clients_employee_view" IS 'Employee-safe view of clients: id and name only, no email, phone, notes or address. Runs with the caller''s rights over private.clients_employee_view(), which limits a Cleaner to the non-archived clients on her live assigned appointments.';

REVOKE ALL ON TABLE "public"."clients_employee_view" FROM "anon";

REVOKE ALL ON TABLE "public"."clients_employee_view" FROM "authenticated";

REVOKE ALL ON TABLE "public"."clients_employee_view" FROM "service_role";

GRANT SELECT ON TABLE "public"."clients_employee_view" TO "authenticated";

GRANT SELECT ON TABLE "public"."clients_employee_view" TO "service_role";


-- 3. The computed relationship behind the pages' client embeds ----------------------------------

-- Dropped and recreated because the return type changes. Same name, so "clients!inner ( name )"
-- keeps working. SECURITY INVOKER and no SET clause, on purpose: a SET clause stops Postgres
-- inlining it, and PostgREST calls it once per appointment row (see part 4 of 20261004120000).
-- Keep every name qualified.
DROP FUNCTION "public"."clients"("public"."appointments_employee_view");

CREATE FUNCTION "public"."clients"("public"."appointments_employee_view")
    RETURNS SETOF "public"."clients_employee_view"
    LANGUAGE "sql" STABLE ROWS 1
    AS $$
    SELECT * FROM "public"."clients_employee_view" "c" WHERE "c"."id" = $1."client_id";
$$;

ALTER FUNCTION "public"."clients"("public"."appointments_employee_view") OWNER TO "postgres";

COMMENT ON FUNCTION "public"."clients"("public"."appointments_employee_view") IS 'PostgREST computed relationship: the client (id and name only) of an appointment row, through clients_employee_view, so an archived client is not returned to a Cleaner.';


-- 4. The leaking policy -------------------------------------------------------------------------

DROP POLICY "Employee select clients" ON "public"."clients";
