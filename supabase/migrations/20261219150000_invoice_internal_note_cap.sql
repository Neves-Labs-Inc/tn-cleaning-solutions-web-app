-- Invoices: the Internal note is capped at 2000 characters in SQL, CRLF counted once (#155 item 4).
--
-- CONTRACT
--
--   * invoices_internal_note_length_check refuses an internal_note over 2000 characters, counting
--     each CRLF as one (browsers submit textarea line breaks as CRLF). Before, the cap lived only in
--     the server action, so a direct RPC caller could store any length.
--   * It covers every write path: invoice_set_internal_note, invoice_create_draft and
--     invoice_mark_paid. Their bodies are unchanged; they trim before storing, so the cap applies to
--     the trimmed note. An over-limit call fails with 23514 and the whole call rolls back.
--   * The stored text is never rewritten: line breaks are only normalized inside the check.
--
-- Live data: no row is truncated or edited. If any existing note is over the cap, step 1 raises
-- and the migration (and the CI deploy) fails; shorten those notes by hand, then redeploy. Step 1
-- names the problem plainly; the NOT VALID add then VALIDATE would also fail (23514) on such a row.
--
-- DOWN.
--   ALTER TABLE "public"."invoices" DROP CONSTRAINT "invoices_internal_note_length_check";
--   and restore the column comment of 20261014220000.


-- 1. Pre-check: refuse to run over an over-limit note --------------------------------------------

DO $$
DECLARE
	over_limit_count bigint;
BEGIN
	SELECT count(*) INTO over_limit_count
	FROM public.invoices
	WHERE internal_note IS NOT NULL AND char_length(replace(internal_note, E'\r\n', E'\n')) > 2000;

	IF over_limit_count > 0 THEN
		RAISE EXCEPTION '% invoice(s) have an Internal note over 2000 characters: shorten these Internal notes by hand, then redeploy', over_limit_count;
	END IF;
END;
$$;


-- 2. The constraint ------------------------------------------------------------------------------

ALTER TABLE "public"."invoices" ADD CONSTRAINT "invoices_internal_note_length_check"
	CHECK (internal_note IS NULL OR char_length(replace(internal_note, E'\r\n', E'\n')) <= 2000) NOT VALID;

ALTER TABLE "public"."invoices" VALIDATE CONSTRAINT "invoices_internal_note_length_check";


-- 3. invoices.internal_note ----------------------------------------------------------------------

COMMENT ON COLUMN "public"."invoices"."internal_note" IS 'Admin-only note, never shown or printed for the client (not notes, which the client sees). NULL when empty. At most 2000 characters, each CRLF counted once (invoices_internal_note_length_check). Written only by invoice_set_internal_note and, on a new invoice, invoice_create_draft and invoice_mark_paid.';
