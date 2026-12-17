-- Every client gets an optional start date: the day they became a client (GitHub #221).
--
-- CONTRACT
--   * public.clients gains start_date date, nullable and with NO default. The app sends a prefilled
--     date on create; a column default would stamp a date nobody chose on rows inserted outside the
--     app (seeds, fixtures, scripts). Adding a nullable column with no default is metadata-only, so
--     the table is not rewritten.
--   * private.backfill_clients_start_date() -> integer sets start_date to the America/Toronto
--     calendar day of created_at for every client whose start_date is NULL and whose created_at is
--     not NULL, and returns how many it filled. A client with no created_at keeps a NULL start date.
--     It runs once here and is kept so pgTAP can pin the rule. Re-running it touches only rows still
--     NULL, so it is idempotent.
--   * The backfill leaves updated_at alone: it disables the clients set_updated_at trigger around
--     its UPDATE and enables it again. ALTER TABLE ... DISABLE TRIGGER is transactional, so an error
--     rolls the trigger state back with the rest. The ACCESS EXCLUSIVE lock it takes lasts only for
--     this short transaction on a small table.
--   * Cleaners see nothing new. private.clients_employee_view() and public.clients_employee_view
--     keep their explicit (id, name) list (20261216120000) and are not touched; non-admins have no
--     policy on public.clients.
--
-- DOWN
--   DROP FUNCTION "private"."backfill_clients_start_date"();
--   ALTER TABLE "public"."clients" DROP COLUMN "start_date";


-- 1. Column --------------------------------------------------------------------------------------

ALTER TABLE "public"."clients"
  ADD COLUMN IF NOT EXISTS "start_date" date;

COMMENT ON COLUMN "public"."clients"."start_date" IS 'The calendar day the customer became a client. Optional and admin-only; set by the admin, prefilled with today (Toronto) on create. Backfilled from the Toronto date of created_at by 20261220120000.';


-- 2. Backfill ------------------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION "private"."backfill_clients_start_date"() RETURNS integer
    LANGUAGE "plpgsql"
    SET "search_path" TO ''
    AS $$
DECLARE
	filled_count integer;
BEGIN
	-- set_updated_at would stamp every backfilled client as edited now.
	ALTER TABLE public.clients DISABLE TRIGGER set_updated_at;

	UPDATE public.clients
	SET start_date = (created_at AT TIME ZONE 'America/Toronto')::date
	WHERE start_date IS NULL AND created_at IS NOT NULL;

	GET DIAGNOSTICS filled_count = ROW_COUNT;

	ALTER TABLE public.clients ENABLE TRIGGER set_updated_at;

	RETURN filled_count;
END;
$$;

ALTER FUNCTION "private"."backfill_clients_start_date"() OWNER TO "postgres";

REVOKE ALL ON FUNCTION "private"."backfill_clients_start_date"() FROM PUBLIC, "anon", "authenticated";

COMMENT ON FUNCTION "private"."backfill_clients_start_date"() IS 'One-off backfill from 20261220120000, kept so pgTAP can pin the rule: sets start_date to the America/Toronto date of created_at for every client whose start_date is NULL and created_at is not NULL, without touching updated_at, and returns the count filled. Idempotent.';

SELECT "private"."backfill_clients_start_date"();
