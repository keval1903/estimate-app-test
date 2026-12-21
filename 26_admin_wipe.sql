-- =============================================================================
-- 26. Admin-only "delete everything": permanent wipe of business data
--
-- Adds ONE function. Running this file deletes nothing; data is deleted only when
-- an admin presses the SDAD button on the Home screen (no confirmation).
--
-- public.admin_wipe_business_data(p_confirm TEXT)
--   * admins only (public.is_admin()); p_confirm must be exactly 'DELETE EVERYTHING'
--     (the app sends it; it only stops accidental calls from other code)
--   * ALL platforms (ccai, dc, laminea, phs)
--   * hard delete (rows are gone, not archived)
--   * never stops on one table: a blocked table is retried up to 3 passes, and
--     anything still not deleted is reported back instead of undoing the rest
--
-- DELETED: estimates / quotations / returns and their items, client purchases,
--          payments, clients, client sites (site details), saved site names,
--          client categories, ledger book sheets, stock history,
--          Code Finder enquiries, enquiry items, messages, proposals, read marks
--
-- KEPT:    products (Product Master, with today's stock), staff logins (user_roles,
--          auth users), Code Finder customer logins, alternative codes and groups,
--          alternative-code audit log (it cannot be deleted by design),
--          catalogue, selection sheets (and their images), push subscriptions
--
-- Bill numbers: they are YYMM + running number, worked out from existing bills,
-- so after the wipe the next bill of each platform starts at YYMM001 by itself.
-- =============================================================================

BEGIN;

CREATE OR REPLACE FUNCTION public.admin_wipe_business_data(p_confirm TEXT)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    -- children before parents
    v_tables TEXT[] := ARRAY[
        'code_finder_proposal_items',
        'code_finder_proposals',
        'code_finder_message_reads',
        'code_finder_messages',
        'code_finder_enquiry_reads',
        'code_finder_enquiry_items',
        'code_finder_enquiries',
        'stock_history',
        'client_purchases',
        'estimate_items',
        'estimates',
        'payments',
        'ledger_book_sheets',
        'client_sites',
        'client_categories',
        'sites',
        'clients'
    ];
    v_table TEXT;
    v_count BIGINT;
    v_result JSONB := '{}'::jsonb;
    v_errors JSONB := '{}'::jsonb;
    v_failed TEXT[] := ARRAY[]::TEXT[];
    v_pass INT;
BEGIN
    IF public.is_admin() IS DISTINCT FROM TRUE THEN
        RAISE EXCEPTION 'Only an admin can delete all data.';
    END IF;
    IF p_confirm IS DISTINCT FROM 'DELETE EVERYTHING' THEN
        RAISE EXCEPTION 'Confirmation text does not match.';
    END IF;

    -- Never stops on one table: each delete runs on its own; a table that is blocked
    -- (e.g. by a link from a table not yet emptied) is retried in the next pass.
    FOR v_pass IN 1..3 LOOP
        v_failed := ARRAY[]::TEXT[];
        v_errors := '{}'::jsonb; -- only the last pass's errors are reported
        FOREACH v_table IN ARRAY v_tables LOOP
            IF to_regclass('public.' || v_table) IS NULL THEN CONTINUE; END IF;
            BEGIN
                EXECUTE format('DELETE FROM public.%I WHERE true', v_table);
                GET DIAGNOSTICS v_count = ROW_COUNT;
                v_result := v_result || jsonb_build_object(v_table,
                    COALESCE((v_result ->> v_table)::BIGINT, 0) + v_count);
            EXCEPTION WHEN OTHERS THEN
                v_failed := v_failed || v_table;
                v_errors := v_errors || jsonb_build_object(v_table, SQLERRM);
            END;
        END LOOP;
        EXIT WHEN cardinality(v_failed) = 0;
        v_tables := v_failed;
    END LOOP;

    RETURN jsonb_build_object('deleted', v_result, 'not_deleted', v_errors);
END;
$$;

REVOKE ALL ON FUNCTION public.admin_wipe_business_data(TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_wipe_business_data(TEXT) TO authenticated;

COMMIT;
