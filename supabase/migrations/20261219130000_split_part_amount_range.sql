-- Split payout: a part whose amount is past the bigint range is refused (#208 item 1).
--
-- Replaces private.check_split_parts (20261123100000, section 3); its contract still holds except
-- as written here.
--
-- CONTRACT
--
--   * A part whose amount_cents is above 9223372036854775807 raises the existing payroll_error
--     split_part_not_positive, in the same place in the rule order as a $0 or fractional part.
--     Before, the ::numeric::bigint cast raised 22003 and a direct RPC caller got a generic 500.
--   * The range is checked on the numeric value, before any bigint cast. A part of exactly
--     9223372036854775807 passes this check (and is then refused by split_sum_mismatch).
--   * The app already refuses amounts that aren't safe integers before calling, so app behavior
--     doesn't change. Signature, search_path, owner and grants are unchanged.
--
-- Live data: replaces the function only; no row is read or written.
--
-- DOWN. Re-run the check_split_parts CREATE (as CREATE OR REPLACE), ALTER OWNER, REVOKE and
-- COMMENT blocks of 20261123100000 (section 3).


CREATE OR REPLACE FUNCTION "private"."check_split_parts"("p_parts" "jsonb") RETURNS "jsonb"
    LANGUAGE "plpgsql"
    SET "search_path" TO ''
    AS $$
DECLARE
	normalized jsonb;
BEGIN
	-- The CASE hands jsonb_array_length NULL for a non-array, which it rejects otherwise.
	IF coalesce(jsonb_array_length(CASE WHEN jsonb_typeof(p_parts) = 'array' THEN p_parts END), 0) < 2 THEN
		PERFORM public.payroll_error('split_too_few_parts');
	END IF;

	IF EXISTS (
		SELECT 1 FROM jsonb_array_elements(p_parts) AS part
		WHERE jsonb_typeof(part -> 'method') IS DISTINCT FROM 'string' OR btrim(part ->> 'method') = ''
	) THEN
		PERFORM public.payroll_error('method_required');
	END IF;

	-- The CASE keeps the cast away from anything that isn't a JSON number. The upper bound is the
	-- largest bigint, checked on the numeric so the cast below can't overflow (22003).
	IF EXISTS (
		SELECT 1
		FROM (
			SELECT CASE WHEN jsonb_typeof(part -> 'amount_cents') = 'number' THEN (part ->> 'amount_cents')::numeric END AS amount
			FROM jsonb_array_elements(p_parts) AS part
		) AS amounts
		WHERE amount IS NULL OR amount <= 0 OR amount <> trunc(amount) OR amount > 9223372036854775807
	) THEN
		PERFORM public.payroll_error('split_part_not_positive');
	END IF;

	IF (
		SELECT count(DISTINCT lower(btrim(part ->> 'method'))) FROM jsonb_array_elements(p_parts) AS part
	) < jsonb_array_length(p_parts) THEN
		PERFORM public.payroll_error('split_duplicate_method');
	END IF;

	SELECT jsonb_agg(
		jsonb_build_object('method', btrim(part ->> 'method'), 'amount_cents', (part ->> 'amount_cents')::numeric::bigint)
		ORDER BY ordinal
	) INTO normalized
	FROM jsonb_array_elements(p_parts) WITH ORDINALITY AS element(part, ordinal);

	RETURN normalized;
END;
$$;

ALTER FUNCTION "private"."check_split_parts"("jsonb") OWNER TO "postgres";

REVOKE ALL ON FUNCTION "private"."check_split_parts"("jsonb") FROM PUBLIC;

COMMENT ON FUNCTION "private"."check_split_parts"("jsonb") IS 'Refuses parts that are fewer than two, have a blank method, an amount that isn''t whole cents above 0 and within the bigint range, or a repeated method (trimmed, case-insensitive). Returns the parts normalized.';
