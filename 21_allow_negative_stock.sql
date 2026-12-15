-- =============================================================================
-- 21. Allow negative stock
-- Estimates / returns / edits / deletes no longer fail when stock would go
-- below zero. Stock is simply adjusted and may become negative.
-- Redefines process_estimate_atomic (from 20_*) with the two
-- "Insufficient stock" checks removed. Everything else is unchanged.
-- =============================================================================

BEGIN;

CREATE OR REPLACE FUNCTION public.process_estimate_atomic(
    p_action TEXT,
    p_estimate_id UUID,
    p_idempotency_key UUID,
    p_platform TEXT,
    p_doc_type TEXT,
    p_bill_number INTEGER DEFAULT NULL,
    p_bill_date TEXT DEFAULT NULL,
    p_client_id UUID DEFAULT NULL,
    p_client_name TEXT DEFAULT NULL,
    p_client_mobile TEXT DEFAULT NULL,
    p_prepared_by TEXT DEFAULT NULL,
    p_order_by TEXT DEFAULT NULL,
    p_site_name TEXT DEFAULT NULL,
    p_totals JSONB DEFAULT NULL,
    p_items JSONB DEFAULT NULL,
    p_previous_balance NUMERIC DEFAULT 0
) RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_est_id UUID;
    v_bill_num INTEGER;
    v_old_doc_type TEXT;

    v_item JSONB;
    v_item_id UUID;
    v_new_item JSONB;
    v_old_items JSONB := '[]'::JSONB;
    v_new_items JSONB := '[]'::JSONB;
    v_old_match JSONB;
    v_mapping_unchanged BOOLEAN;
    v_match_count INTEGER;
    v_idx INTEGER := 1;

    v_input_pid UUID;
    v_pid UUID;
    v_product_name TEXT;
    v_platform_enabled BOOLEAN;
    v_has_stock BOOLEAN;
    v_alt_code TEXT;
    v_base_alt_code TEXT;
    v_customer_prefix TEXT;
    v_mapping_id UUID;
    v_code_group_id UUID;
    v_lookup_norm_code TEXT;
    v_actual_code TEXT;
    v_calc_type TEXT;
    v_unit TEXT;
    v_remark TEXT;

    v_length NUMERIC;
    v_width NUMERIC;
    v_eff_l NUMERIC;
    v_eff_w NUMERIC;
    v_nos NUMERIC;
    v_quantity NUMERIC;
    v_rate NUMERIC;
    v_discount NUMERIC;
    v_amount NUMERIC;
    v_expected_quantity NUMERIC;
    v_expected_amount NUMERIC;
    v_qty NUMERIC;

    v_total_nos NUMERIC;
    v_total_quantity NUMERIC;
    v_sub_total NUMERIC;
    v_gst_percent NUMERIC;
    v_gst_amount NUMERIC;
    v_grand_total NUMERIC;

    v_calc_total_nos NUMERIC := 0;
    v_calc_total_qty NUMERIC := 0;
    v_calc_sub_total NUMERIC := 0;
    v_expected_gst_amount NUMERIC;
    v_expected_grand_total NUMERIC;

    v_old_effect NUMERIC;
    v_new_effect NUMERIC;
    v_delta NUMERIC;
    v_product_ids UUID[];
    v_history_type TEXT;
    v_rec RECORD;
    v_request JSONB;
    v_saved_request JSONB;
BEGIN
    IF public.is_active_staff() IS DISTINCT FROM TRUE THEN
        RAISE EXCEPTION 'Unauthorized: active staff session required.';
    END IF;
    PERFORM public.cf20_take_mutation_lock();

    p_action := UPPER(BTRIM(COALESCE(p_action, '')));
    p_platform := LOWER(BTRIM(COALESCE(p_platform, '')));
    p_doc_type := UPPER(BTRIM(COALESCE(p_doc_type, '')));

    IF p_action NOT IN ('SAVE', 'DELETE', 'REVERT') THEN
        RAISE EXCEPTION 'Invalid action: %', p_action;
    END IF;

    IF p_platform NOT IN ('ccai', 'dc', 'laminea', 'phs') THEN
        RAISE EXCEPTION 'Invalid platform: %', p_platform;
    END IF;

    IF p_action = 'SAVE' AND p_doc_type NOT IN ('ESTIMATE', 'QUOTATION', 'RETURN') THEN
        RAISE EXCEPTION 'Invalid document type for SAVE: %', p_doc_type;
    END IF;

    IF p_action = 'SAVE' AND p_estimate_id IS NULL THEN
        IF jsonb_typeof(p_items) IS DISTINCT FROM 'array' THEN
            RAISE EXCEPTION 'SAVE requires an items array';
        END IF;
        v_request := public.cf20_estimate_request(p_platform,p_doc_type,p_bill_date,p_client_id,
            p_client_name,p_client_mobile,p_prepared_by,p_order_by,p_site_name,p_totals,p_items,p_previous_balance);
        IF p_idempotency_key IS NULL THEN
            RAISE EXCEPTION 'Idempotency key is required when creating a document.';
        END IF;

        PERFORM pg_catalog.pg_advisory_xact_lock(
            pg_catalog.hashtextextended(p_idempotency_key::TEXT, 0)
        );

        SELECT e.id, e.bill_number, e.cf20_request_payload
        INTO v_est_id, v_bill_num, v_saved_request
        FROM public.estimates e
        WHERE e.idempotency_key = p_idempotency_key
          AND e.platform = p_platform
        LIMIT 1;

        IF FOUND THEN
            IF v_saved_request IS NULL THEN
                RAISE EXCEPTION 'Legacy document retry has no stored request; review the existing document instead of creating another';
            END IF;
            IF v_saved_request IS DISTINCT FROM v_request THEN
                RAISE EXCEPTION 'Idempotency key already belongs to a different document request';
            END IF;
            RETURN jsonb_build_object(
                'success', TRUE,
                'estimate_id', v_est_id,
                'bill_number', v_bill_num,
                'message', 'Already processed'
            );
        END IF;
    END IF;

    -- =========================================================================
    -- REVERT: ESTIMATE -> QUOTATION
    -- =========================================================================
    IF p_action = 'REVERT' THEN
        IF p_estimate_id IS NULL THEN
            RAISE EXCEPTION 'Estimate ID is required for REVERT.';
        END IF;

        SELECT e.type, e.bill_number, e.site_name
        INTO v_old_doc_type, v_bill_num, p_site_name
        FROM public.estimates e
        WHERE e.id = p_estimate_id
          AND e.platform = p_platform
        FOR UPDATE;

        IF NOT FOUND THEN
            RAISE EXCEPTION 'Estimate not found on this platform.';
        END IF;

        IF v_old_doc_type = 'QUOTATION' THEN
            RETURN jsonb_build_object('success', TRUE, 'message', 'Already a quotation');
        END IF;

        IF v_old_doc_type <> 'ESTIMATE' THEN
            RAISE EXCEPTION 'Only an ESTIMATE can be reverted to QUOTATION.';
        END IF;

        v_product_ids := ARRAY(
            SELECT DISTINCT ei.product_id
            FROM public.estimate_items ei
            WHERE ei.estimate_id = p_estimate_id
               AND ei.product_id IS NOT NULL
            ORDER BY ei.product_id
        );

        IF COALESCE(array_length(v_product_ids, 1), 0) > 0 THEN
            FOR v_rec IN
                SELECT p.id, COALESCE(p.stock, 0) AS stock
                FROM public.products p
                WHERE p.id = ANY(v_product_ids)
                  AND p.has_stock = TRUE
                ORDER BY p.id
                FOR NO KEY UPDATE
            LOOP
                SELECT COALESCE(SUM(
                    CASE
                        WHEN ei.calculation_type_snapshot IN ('SQFT', 'INCH', 'FEET')
                            THEN COALESCE(ei.nos, 0)
                        ELSE COALESCE(ei.quantity, 0)
                    END
                ), 0)
                INTO v_delta
                FROM public.estimate_items ei
                WHERE ei.estimate_id = p_estimate_id
                  AND ei.product_id = v_rec.id;

                IF v_delta > 0 THEN
                    UPDATE public.products
                    SET stock = COALESCE(stock, 0) + v_delta
                    WHERE id = v_rec.id;

                    INSERT INTO public.stock_history (
                        platform, product_id, change_type, quantity_changed,
                        estimate_id, bill_number, site_name, alternative_code
                    )
                    SELECT
                        p_platform,
                        v_rec.id,
                        'REVERT_TO_QUOTATION',
                        SUM(CASE
                            WHEN ei.calculation_type_snapshot IN ('SQFT', 'INCH', 'FEET')
                                THEN COALESCE(ei.nos, 0)
                            ELSE COALESCE(ei.quantity, 0)
                        END),
                        p_estimate_id,
                        v_bill_num::TEXT,
                        p_site_name,
                        NULLIF(public.normalize_laminea_code(ei.alternative_code_snapshot), '')
                    FROM public.estimate_items ei
                    WHERE ei.estimate_id = p_estimate_id
                      AND ei.product_id = v_rec.id
                    GROUP BY NULLIF(public.normalize_laminea_code(ei.alternative_code_snapshot), '')
                    HAVING SUM(CASE
                        WHEN ei.calculation_type_snapshot IN ('SQFT', 'INCH', 'FEET')
                            THEN COALESCE(ei.nos, 0)
                        ELSE COALESCE(ei.quantity, 0)
                    END) <> 0;
                END IF;
            END LOOP;
        END IF;

        DELETE FROM public.client_purchases
        WHERE platform = p_platform
          AND estimate_id = p_estimate_id;

        UPDATE public.estimates
        SET type = 'QUOTATION',
            is_archived = FALSE,
            updated_at = NOW()
        WHERE id = p_estimate_id;

        RETURN jsonb_build_object('success', TRUE, 'message', 'Reverted to quotation successfully');
    END IF;

    -- =========================================================================
    -- DELETE
    -- =========================================================================
    IF p_action = 'DELETE' THEN
        IF p_estimate_id IS NULL THEN
            RAISE EXCEPTION 'Estimate ID is required for DELETE.';
        END IF;

        SELECT e.type, e.bill_number, e.site_name
        INTO v_old_doc_type, v_bill_num, p_site_name
        FROM public.estimates e
        WHERE e.id = p_estimate_id
          AND e.platform = p_platform
        FOR UPDATE;

        IF NOT FOUND THEN
            RAISE EXCEPTION 'Estimate not found on this platform.';
        END IF;

        IF v_old_doc_type IN ('DELETED_ESTIMATE', 'DELETED_RETURN') THEN
            RETURN jsonb_build_object('success', TRUE, 'message', 'Already deleted');
        END IF;

        IF v_old_doc_type = 'QUOTATION' THEN
            DELETE FROM public.client_purchases
            WHERE platform = p_platform
              AND estimate_id = p_estimate_id;

            DELETE FROM public.estimates
            WHERE id = p_estimate_id;

            RETURN jsonb_build_object('success', TRUE, 'message', 'Quotation deleted successfully');
        END IF;

        IF v_old_doc_type NOT IN ('ESTIMATE', 'RETURN') THEN
            RAISE EXCEPTION 'Unsupported document state for DELETE: %', v_old_doc_type;
        END IF;

        v_product_ids := ARRAY(
            SELECT DISTINCT ei.product_id
            FROM public.estimate_items ei
            WHERE ei.estimate_id = p_estimate_id
              AND ei.product_id IS NOT NULL
            ORDER BY ei.product_id
        );

        IF COALESCE(array_length(v_product_ids, 1), 0) > 0 THEN
            FOR v_rec IN
                SELECT p.id, COALESCE(p.stock, 0) AS stock
                FROM public.products p
                WHERE p.id = ANY(v_product_ids)
                  AND p.has_stock = TRUE
                ORDER BY p.id
                FOR NO KEY UPDATE
            LOOP
                SELECT COALESCE(SUM(
                    CASE
                        WHEN ei.calculation_type_snapshot IN ('SQFT', 'INCH', 'FEET')
                            THEN COALESCE(ei.nos, 0)
                        ELSE COALESCE(ei.quantity, 0)
                    END
                ), 0)
                INTO v_qty
                FROM public.estimate_items ei
                WHERE ei.estimate_id = p_estimate_id
                  AND ei.product_id = v_rec.id;

                IF v_qty > 0 THEN
                    v_delta := CASE
                        WHEN v_old_doc_type = 'ESTIMATE' THEN v_qty
                        ELSE -v_qty
                    END;


                    UPDATE public.products
                    SET stock = COALESCE(stock, 0) + v_delta
                    WHERE id = v_rec.id;

                    v_history_type := CASE
                        WHEN v_old_doc_type = 'ESTIMATE' THEN 'ESTIMATE_DELETED_RESTORE'
                        ELSE 'RETURN_DELETED_DEDUCT'
                    END;

                    INSERT INTO public.stock_history (
                        platform, product_id, change_type, quantity_changed,
                        estimate_id, bill_number, site_name, alternative_code
                    )
                    SELECT
                        p_platform,
                        v_rec.id,
                        v_history_type,
                        SUM(CASE
                            WHEN ei.calculation_type_snapshot IN ('SQFT', 'INCH', 'FEET')
                                THEN COALESCE(ei.nos, 0)
                            ELSE COALESCE(ei.quantity, 0)
                        END) * CASE WHEN v_old_doc_type = 'ESTIMATE' THEN 1 ELSE -1 END,
                        p_estimate_id,
                        v_bill_num::TEXT,
                        p_site_name,
                        NULLIF(public.normalize_laminea_code(ei.alternative_code_snapshot), '')
                    FROM public.estimate_items ei
                    WHERE ei.estimate_id = p_estimate_id
                      AND ei.product_id = v_rec.id
                    GROUP BY NULLIF(public.normalize_laminea_code(ei.alternative_code_snapshot), '')
                    HAVING SUM(CASE
                        WHEN ei.calculation_type_snapshot IN ('SQFT', 'INCH', 'FEET')
                            THEN COALESCE(ei.nos, 0)
                        ELSE COALESCE(ei.quantity, 0)
                    END) <> 0;
                END IF;
            END LOOP;
        END IF;

        UPDATE public.estimates
        SET type = CASE
                WHEN v_old_doc_type = 'ESTIMATE' THEN 'DELETED_ESTIMATE'
                ELSE 'DELETED_RETURN'
            END,
            is_archived = TRUE,
            updated_at = NOW()
        WHERE id = p_estimate_id;

        UPDATE public.client_purchases
        SET is_archived = TRUE
        WHERE platform = p_platform
          AND estimate_id = p_estimate_id;

        RETURN jsonb_build_object('success', TRUE, 'message', 'Deleted successfully');
    END IF;

    -- =========================================================================
    -- SAVE: validate items, then CREATE or UPDATE
    -- =========================================================================
    IF jsonb_typeof(p_items) IS DISTINCT FROM 'array' THEN
        RAISE EXCEPTION 'SAVE requires items to be a JSON array.';
    END IF;

    IF jsonb_array_length(p_items) = 0 THEN
        RAISE EXCEPTION 'SAVE requires at least one item.';
    END IF;

    IF jsonb_typeof(p_totals) IS DISTINCT FROM 'object' THEN
        RAISE EXCEPTION 'SAVE requires a totals JSON object.';
    END IF;

    v_total_nos := COALESCE(NULLIF(BTRIM(p_totals->>'total_nos'), '')::NUMERIC, 0);
    v_total_quantity := COALESCE(NULLIF(BTRIM(p_totals->>'total_quantity'), '')::NUMERIC, 0);
    v_sub_total := COALESCE(NULLIF(BTRIM(p_totals->>'sub_total'), '')::NUMERIC, 0);
    v_gst_percent := COALESCE(NULLIF(BTRIM(p_totals->>'gst_percent'), '')::NUMERIC, 0);
    v_gst_amount := COALESCE(NULLIF(BTRIM(p_totals->>'gst_amount'), '')::NUMERIC, 0);
    v_grand_total := COALESCE(NULLIF(BTRIM(p_totals->>'grand_total'), '')::NUMERIC, 0);

    IF p_bill_date IS NULL OR BTRIM(p_bill_date) = '' THEN
        RAISE EXCEPTION 'Bill date is required for SAVE.';
    END IF;

    -- Explicitly reject NaN / Infinity in header totals and previous balance
    IF v_total_nos IN ('NaN'::NUMERIC, 'Infinity'::NUMERIC, '-Infinity'::NUMERIC)
       OR v_total_quantity IN ('NaN'::NUMERIC, 'Infinity'::NUMERIC, '-Infinity'::NUMERIC)
       OR v_sub_total IN ('NaN'::NUMERIC, 'Infinity'::NUMERIC, '-Infinity'::NUMERIC)
       OR v_gst_percent IN ('NaN'::NUMERIC, 'Infinity'::NUMERIC, '-Infinity'::NUMERIC)
       OR v_gst_amount IN ('NaN'::NUMERIC, 'Infinity'::NUMERIC, '-Infinity'::NUMERIC)
       OR v_grand_total IN ('NaN'::NUMERIC, 'Infinity'::NUMERIC, '-Infinity'::NUMERIC)
       OR (p_previous_balance IS NOT NULL AND p_previous_balance IN ('NaN'::NUMERIC, 'Infinity'::NUMERIC, '-Infinity'::NUMERIC)) THEN
        RAISE EXCEPTION 'Document totals and balances must be finite numbers.';
    END IF;

    IF v_total_nos < 0 OR v_total_quantity < 0 OR v_sub_total < 0
       OR v_gst_percent < 0 OR v_gst_amount < 0 OR v_grand_total < 0 THEN
        RAISE EXCEPTION 'Document totals cannot be negative.';
    END IF;

    IF v_gst_percent > 100 THEN
        RAISE EXCEPTION 'GST percentage cannot exceed 100.';
    END IF;

    IF p_client_id IS NOT NULL AND NOT EXISTS (
        SELECT 1
        FROM public.clients c
        WHERE c.id = p_client_id
          AND c.platform = p_platform
    ) THEN
        RAISE EXCEPTION 'Client does not belong to this platform.';
    END IF;

    IF p_estimate_id IS NOT NULL THEN
        v_est_id := p_estimate_id;

        SELECT e.type, e.bill_number
        INTO v_old_doc_type, v_bill_num
        FROM public.estimates e
        WHERE e.id = v_est_id
          AND e.platform = p_platform
        FOR UPDATE;

        IF NOT FOUND THEN
            RAISE EXCEPTION 'Estimate not found on this platform.';
        END IF;

        IF v_old_doc_type IN ('DELETED_ESTIMATE', 'DELETED_RETURN') THEN
            RAISE EXCEPTION 'Deleted documents cannot be edited.';
        END IF;

        IF v_old_doc_type NOT IN ('ESTIMATE', 'QUOTATION', 'RETURN') THEN
            RAISE EXCEPTION 'Unsupported existing document type: %', v_old_doc_type;
        END IF;

        SELECT COALESCE(
            jsonb_agg(to_jsonb(ei) ORDER BY ei.serial_number),
            '[]'::JSONB
        )
        INTO v_old_items
        FROM public.estimate_items ei
        WHERE ei.estimate_id = v_est_id;
    END IF;

    -- Reject duplicate saved item IDs in p_items
    IF EXISTS (
        SELECT 1
        FROM jsonb_array_elements(p_items) AS item_el(val)
        WHERE NULLIF(BTRIM(COALESCE(item_el.val->>'id', item_el.val->>'estimate_item_id')), '') IS NOT NULL
        GROUP BY NULLIF(BTRIM(COALESCE(item_el.val->>'id', item_el.val->>'estimate_item_id')), '')::UUID
        HAVING COUNT(*) > 1
    ) THEN
        RAISE EXCEPTION 'Duplicate estimate item IDs in save payload.';
    END IF;

    -- Consistent locking strategy before mapping validation and stock mutation:
    -- 1. Lock referenced laminea_product_codes rows in deterministic order (FOR SHARE)
    -- 2. Lock referenced products rows in deterministic order (FOR NO KEY UPDATE)
    IF p_platform = 'laminea' THEN
        PERFORM lpc.id
        FROM public.laminea_product_codes lpc
        WHERE lpc.id IN (
            SELECT DISTINCT NULLIF(BTRIM(item_el.val->>'mapping_id_snapshot'), '')::UUID
            FROM jsonb_array_elements(p_items) AS item_el(val)
            WHERE NULLIF(BTRIM(item_el.val->>'mapping_id_snapshot'), '') IS NOT NULL
        )
        OR public.normalize_alternative_code(lpc.alternative_code) IN (
            SELECT DISTINCT public.normalize_alternative_code(
                COALESCE(NULLIF(BTRIM(item_el.val->>'base_alternative_code_snapshot'), ''), NULLIF(BTRIM(item_el.val->>'alternative_code_snapshot'), ''))
            )
            FROM jsonb_array_elements(p_items) AS item_el(val)
            WHERE COALESCE(NULLIF(BTRIM(item_el.val->>'base_alternative_code_snapshot'), ''), NULLIF(BTRIM(item_el.val->>'alternative_code_snapshot'), '')) IS NOT NULL
        )
        ORDER BY lpc.id
        FOR SHARE OF lpc;
    END IF;

    PERFORM p.id
    FROM public.products p
    WHERE p.id IN (
        SELECT DISTINCT ids.pid
        FROM (
            SELECT NULLIF(BTRIM(item_el.val->>'product_id'), '')::UUID AS pid
            FROM jsonb_array_elements(p_items) AS item_el(val)
            UNION
            SELECT NULLIF(BTRIM(old_el.val->>'product_id'), '')::UUID AS pid
            FROM jsonb_array_elements(v_old_items) AS old_el(val)
            UNION
            SELECT lpc.product_id AS pid
            FROM public.laminea_product_codes lpc
            WHERE p_platform = 'laminea'
              AND (
                  lpc.id IN (
                      SELECT DISTINCT NULLIF(BTRIM(item_el.val->>'mapping_id_snapshot'), '')::UUID
                      FROM jsonb_array_elements(p_items) AS item_el(val)
                      WHERE NULLIF(BTRIM(item_el.val->>'mapping_id_snapshot'), '') IS NOT NULL
                  )
                  OR public.normalize_alternative_code(lpc.alternative_code) IN (
                      SELECT DISTINCT public.normalize_alternative_code(
                          COALESCE(NULLIF(BTRIM(item_el.val->>'base_alternative_code_snapshot'), ''), NULLIF(BTRIM(item_el.val->>'alternative_code_snapshot'), ''))
                      )
                      FROM jsonb_array_elements(p_items) AS item_el(val)
                      WHERE COALESCE(NULLIF(BTRIM(item_el.val->>'base_alternative_code_snapshot'), ''), NULLIF(BTRIM(item_el.val->>'alternative_code_snapshot'), '')) IS NOT NULL
                  )
              )
        ) AS ids
        WHERE ids.pid IS NOT NULL
    )
    ORDER BY p.id
    FOR NO KEY UPDATE OF p;

    FOR v_item IN
        SELECT value FROM jsonb_array_elements(p_items)
    LOOP
        IF jsonb_typeof(v_item) IS DISTINCT FROM 'object' THEN
            RAISE EXCEPTION 'Every estimate item must be a JSON object.';
        END IF;

        v_item_id := NULLIF(BTRIM(COALESCE(v_item->>'id', v_item->>'estimate_item_id')), '')::UUID;
        v_input_pid := NULLIF(BTRIM(v_item->>'product_id'), '')::UUID;
        v_pid := v_input_pid;
        v_has_stock := NULL;
        v_alt_code := NULLIF(BTRIM(v_item->>'alternative_code_snapshot'), '');
        v_base_alt_code := NULLIF(BTRIM(v_item->>'base_alternative_code_snapshot'), '');
        v_customer_prefix := NULLIF(public.normalize_customer_prefix(v_item->>'customer_prefix_snapshot'), '');
        v_mapping_id := NULLIF(BTRIM(v_item->>'mapping_id_snapshot'), '')::UUID;
        v_code_group_id := NULLIF(BTRIM(v_item->>'code_group_id_snapshot'), '')::UUID;
        v_actual_code := NULLIF(BTRIM(v_item->>'actual_code_snapshot'), '');
        v_product_name := NULLIF(BTRIM(v_item->>'product_name_snapshot'), '');
        v_calc_type := UPPER(BTRIM(COALESCE(v_item->>'calculation_type_snapshot', '')));
        v_unit := NULLIF(BTRIM(v_item->>'unit_snapshot'), '');
        v_remark := NULLIF(BTRIM(v_item->>'remark'), '');

        v_length := NULLIF(BTRIM(v_item->>'length_snapshot'), '')::NUMERIC;
        v_width := NULLIF(BTRIM(v_item->>'width_snapshot'), '')::NUMERIC;
        v_nos := COALESCE(NULLIF(BTRIM(v_item->>'nos'), '')::NUMERIC, 0);
        v_quantity := COALESCE(NULLIF(BTRIM(v_item->>'quantity'), '')::NUMERIC, 0);
        v_rate := COALESCE(NULLIF(BTRIM(v_item->>'rate'), '')::NUMERIC, 0);
        v_discount := COALESCE(NULLIF(BTRIM(v_item->>'discount_percent'), '')::NUMERIC, 0);
        v_amount := COALESCE(NULLIF(BTRIM(v_item->>'amount'), '')::NUMERIC, 0);

        IF v_calc_type NOT IN ('QUANTITY', 'SQFT', 'INCH', 'FEET') THEN
            RAISE EXCEPTION 'Invalid calculation type for item %: %', v_idx, v_calc_type;
        END IF;

        -- Explicitly reject NaN / Infinity in item numbers
        IF (v_length IS NOT NULL AND v_length IN ('NaN'::NUMERIC, 'Infinity'::NUMERIC, '-Infinity'::NUMERIC))
           OR (v_width IS NOT NULL AND v_width IN ('NaN'::NUMERIC, 'Infinity'::NUMERIC, '-Infinity'::NUMERIC))
           OR v_nos IN ('NaN'::NUMERIC, 'Infinity'::NUMERIC, '-Infinity'::NUMERIC)
           OR v_quantity IN ('NaN'::NUMERIC, 'Infinity'::NUMERIC, '-Infinity'::NUMERIC)
           OR v_rate IN ('NaN'::NUMERIC, 'Infinity'::NUMERIC, '-Infinity'::NUMERIC)
           OR v_discount IN ('NaN'::NUMERIC, 'Infinity'::NUMERIC, '-Infinity'::NUMERIC)
           OR v_amount IN ('NaN'::NUMERIC, 'Infinity'::NUMERIC, '-Infinity'::NUMERIC) THEN
            RAISE EXCEPTION 'Item % contains non-finite numeric values.', v_idx;
        END IF;

        IF v_length < 0 OR v_width < 0 OR v_nos < 0 OR v_quantity < 0
           OR v_rate < 0 OR v_amount < 0 OR v_discount < 0 OR v_discount > 100 THEN
            RAISE EXCEPTION 'Invalid negative value or discount for item %.', v_idx;
        END IF;

        -- Verify item quantity and amount against repository calculation & rounding rules
        -- rate is already NET of discount in CreateEstimate.jsx.
        IF v_calc_type = 'SQFT' THEN
            v_expected_quantity := ROUND(COALESCE(v_length, 0) * COALESCE(v_width, 0) * v_nos, 2);
            v_expected_amount := CEIL((COALESCE(v_length, 0) * COALESCE(v_width, 0) * v_nos) * v_rate);
            IF ABS(v_quantity - v_expected_quantity) > 0.01 THEN
                RAISE EXCEPTION 'Item % SQFT quantity (%) does not match length * width * nos (%).', v_idx, v_quantity, v_expected_quantity;
            END IF;
            IF v_amount <> v_expected_amount THEN
                RAISE EXCEPTION 'Item % SQFT amount (%) does not match calculated amount (%).', v_idx, v_amount, v_expected_amount;
            END IF;
        ELSIF v_calc_type IN ('INCH', 'FEET') THEN
            v_eff_l := CASE WHEN v_length IS NULL OR v_length <= 0 THEN 1 ELSE v_length END;
            v_eff_w := CASE WHEN v_width IS NULL OR v_width <= 0 THEN 1 ELSE v_width END;
            v_expected_amount := CEIL(v_eff_l * v_eff_w * v_nos * v_rate);
            IF v_amount <> v_expected_amount THEN
                RAISE EXCEPTION 'Item % % amount (%) does not match calculated amount (%).', v_idx, v_calc_type, v_amount, v_expected_amount;
            END IF;
        ELSE
            v_expected_amount := CEIL(v_quantity * v_rate);
            IF v_amount <> v_expected_amount THEN
                RAISE EXCEPTION 'Item % QUANTITY amount (%) does not match calculated amount (%).', v_idx, v_amount, v_expected_amount;
            END IF;
        END IF;

        v_calc_total_nos := v_calc_total_nos + CASE WHEN v_calc_type IN ('SQFT','INCH','FEET') THEN v_nos ELSE v_quantity END;
        v_calc_total_qty := v_calc_total_qty + v_quantity;
        v_calc_sub_total := v_calc_sub_total + v_amount;

        v_qty := CASE
            WHEN v_calc_type IN ('SQFT', 'INCH', 'FEET') THEN v_nos
            ELSE v_quantity
        END;

        -- Match existing saved item explicitly by its stable item ID when editing an estimate
        v_old_match := NULL;
        IF p_estimate_id IS NOT NULL AND v_item_id IS NOT NULL THEN
            SELECT x.val
            INTO v_old_match
            FROM jsonb_array_elements(v_old_items) AS x(val)
            WHERE NULLIF(x.val->>'id', '')::UUID = v_item_id;

            IF v_old_match IS NULL THEN
                RAISE EXCEPTION 'Saved estimate item % does not belong to this estimate.', v_item_id;
            END IF;
        END IF;

        IF p_platform = 'laminea' THEN
            IF v_alt_code IS NOT NULL OR v_base_alt_code IS NOT NULL OR v_mapping_id IS NOT NULL THEN
                v_mapping_unchanged := FALSE;

                -- If this item is an existing saved item on the estimate and staff did NOT deliberately
                -- change its mapping, product, or alternative code, preserve its exact historical context
                -- without reloading current mappings or allowing incoming group/prefix values to overwrite it.
                IF v_old_match IS NOT NULL
                   AND (
                       NULLIF(v_old_match->>'alternative_code_snapshot', '') IS NOT NULL
                       OR NULLIF(v_old_match->>'base_alternative_code_snapshot', '') IS NOT NULL
                       OR NULLIF(v_old_match->>'mapping_id_snapshot', '') IS NOT NULL
                   )
                   AND (v_input_pid IS NULL OR v_input_pid = NULLIF(v_old_match->>'product_id', '')::UUID)
                   AND (
                       v_mapping_id IS NULL
                       OR NULLIF(v_old_match->>'mapping_id_snapshot', '') IS NULL
                       OR v_mapping_id = NULLIF(v_old_match->>'mapping_id_snapshot', '')::UUID
                   )
                   AND (
                       v_code_group_id IS NULL
                       OR NULLIF(v_old_match->>'code_group_id_snapshot', '') IS NULL
                       OR v_code_group_id = NULLIF(v_old_match->>'code_group_id_snapshot', '')::UUID
                   )
                   AND (
                       v_alt_code IS NULL
                       OR public.normalize_alternative_code(v_alt_code)
                          = public.normalize_alternative_code(v_old_match->>'alternative_code_snapshot')
                       OR public.normalize_alternative_code(v_alt_code)
                          = public.normalize_alternative_code(COALESCE(NULLIF(v_old_match->>'base_alternative_code_snapshot', ''), v_old_match->>'alternative_code_snapshot'))
                   )
                   AND (
                       v_base_alt_code IS NULL
                       OR public.normalize_alternative_code(v_base_alt_code)
                          = public.normalize_alternative_code(COALESCE(NULLIF(v_old_match->>'base_alternative_code_snapshot', ''), v_old_match->>'alternative_code_snapshot'))
                   ) THEN
                    v_mapping_unchanged := TRUE;
                END IF;

                IF v_mapping_unchanged THEN
                    v_pid := NULLIF(v_old_match->>'product_id', '')::UUID;
                    v_mapping_id := NULLIF(v_old_match->>'mapping_id_snapshot', '')::UUID;
                    v_code_group_id := NULLIF(v_old_match->>'code_group_id_snapshot', '')::UUID;
                    v_base_alt_code := COALESCE(
                        NULLIF(v_old_match->>'base_alternative_code_snapshot', ''),
                        NULLIF(v_old_match->>'alternative_code_snapshot', '')
                    );
                    v_customer_prefix := NULLIF(public.normalize_customer_prefix(v_old_match->>'customer_prefix_snapshot'), '');
                    v_alt_code := NULLIF(v_old_match->>'alternative_code_snapshot', '');
                    v_actual_code := NULLIF(v_old_match->>'actual_code_snapshot', '');
                    v_product_name := COALESCE(NULLIF(v_old_match->>'product_name_snapshot', ''), v_product_name);

                    IF v_pid IS NOT NULL THEN
                        SELECT p.has_stock
                        INTO v_has_stock
                        FROM public.products p
                        WHERE p.id = v_pid;

                        IF NOT FOUND THEN
                            RAISE EXCEPTION 'Product for historical Laminea item % not found.', v_idx;
                        END IF;
                    END IF;
                ELSE
                    -- New item or staff deliberately changed the mapping/code
                    v_lookup_norm_code := public.normalize_alternative_code(COALESCE(v_base_alt_code, v_alt_code));
                    IF v_base_alt_code IS NULL
                       AND v_customer_prefix IS NOT NULL
                       AND v_lookup_norm_code LIKE (v_customer_prefix || '%')
                       AND LENGTH(v_lookup_norm_code) > LENGTH(v_customer_prefix) THEN
                        v_lookup_norm_code := SUBSTRING(v_lookup_norm_code FROM LENGTH(v_customer_prefix) + 1);
                    END IF;

                    IF v_mapping_id IS NOT NULL THEN
                        SELECT
                            lpc.id,
                            lpc.group_id,
                            lpc.product_id,
                            lpc.alternative_code,
                            p.product_code,
                            p.product_name,
                            p.has_stock
                        INTO
                            v_mapping_id,
                            v_code_group_id,
                            v_pid,
                            v_base_alt_code,
                            v_actual_code,
                            v_product_name,
                            v_has_stock
                        FROM public.laminea_product_codes lpc
                        JOIN public.products p ON p.id = lpc.product_id
                        JOIN public.laminea_code_groups lcg ON lcg.id = lpc.group_id
                        WHERE lpc.id = v_mapping_id
                          AND (v_code_group_id IS NULL OR lpc.group_id = v_code_group_id)
                          AND lpc.is_active = TRUE
                          AND lcg.is_active = TRUE
                          AND p.in_laminea = TRUE
                          AND p.has_stock = TRUE
                          AND p.product_code IS NOT NULL
                          AND BTRIM(p.product_code) <> ''
                        FOR SHARE OF lpc;

                        IF NOT FOUND THEN
                            RAISE EXCEPTION 'Selected Laminea mapping is unavailable or inactive for item %.', v_idx;
                        END IF;

                        IF v_lookup_norm_code IS NOT NULL
                           AND v_lookup_norm_code <> ''
                           AND public.normalize_alternative_code(v_base_alt_code) <> v_lookup_norm_code THEN
                            RAISE EXCEPTION 'Alternative code does not match the selected mapping for item %.', v_idx;
                        END IF;
                    ELSIF v_code_group_id IS NOT NULL THEN
                        SELECT
                            lpc.id,
                            lpc.group_id,
                            lpc.product_id,
                            lpc.alternative_code,
                            p.product_code,
                            p.product_name,
                            p.has_stock
                        INTO
                            v_mapping_id,
                            v_code_group_id,
                            v_pid,
                            v_base_alt_code,
                            v_actual_code,
                            v_product_name,
                            v_has_stock
                        FROM public.laminea_product_codes lpc
                        JOIN public.products p ON p.id = lpc.product_id
                        JOIN public.laminea_code_groups lcg ON lcg.id = lpc.group_id
                        WHERE lpc.group_id = v_code_group_id
                          AND public.normalize_alternative_code(lpc.alternative_code) = v_lookup_norm_code
                          AND lpc.is_active = TRUE
                          AND lcg.is_active = TRUE
                          AND p.in_laminea = TRUE
                          AND p.has_stock = TRUE
                          AND p.product_code IS NOT NULL
                          AND BTRIM(p.product_code) <> ''
                        FOR SHARE OF lpc;

                        IF NOT FOUND THEN
                            RAISE EXCEPTION 'No active Laminea mapping found in the selected group for alternative code % (item %).',
                                COALESCE(v_base_alt_code, v_alt_code), v_idx;
                        END IF;
                    ELSE
                        -- Neither mapping_id nor code_group_id was supplied:
                        -- Reject ambiguous codes that exist in multiple active groups; never silently pick one.
                        SELECT COUNT(*)
                        INTO v_match_count
                        FROM public.laminea_product_codes lpc
                        JOIN public.products p ON p.id = lpc.product_id
                        JOIN public.laminea_code_groups lcg ON lcg.id = lpc.group_id
                        WHERE public.normalize_alternative_code(lpc.alternative_code) = v_lookup_norm_code
                          AND lpc.is_active = TRUE
                          AND lcg.is_active = TRUE
                          AND p.in_laminea = TRUE
                          AND p.has_stock = TRUE
                          AND p.product_code IS NOT NULL
                          AND BTRIM(p.product_code) <> '';

                        IF v_match_count = 0 THEN
                            RAISE EXCEPTION 'No active Laminea mapping found for alternative code %.', COALESCE(v_base_alt_code, v_alt_code);
                        ELSIF v_match_count > 1 THEN
                            RAISE EXCEPTION 'Alternative code % exists in multiple groups; select a specific group or mapping for item %.',
                                COALESCE(v_base_alt_code, v_alt_code), v_idx;
                        END IF;

                        SELECT
                            lpc.id,
                            lpc.group_id,
                            lpc.product_id,
                            lpc.alternative_code,
                            p.product_code,
                            p.product_name,
                            p.has_stock
                        INTO
                            v_mapping_id,
                            v_code_group_id,
                            v_pid,
                            v_base_alt_code,
                            v_actual_code,
                            v_product_name,
                            v_has_stock
                        FROM public.laminea_product_codes lpc
                        JOIN public.products p ON p.id = lpc.product_id
                        JOIN public.laminea_code_groups lcg ON lcg.id = lpc.group_id
                        WHERE public.normalize_alternative_code(lpc.alternative_code) = v_lookup_norm_code
                          AND lpc.is_active = TRUE
                          AND lcg.is_active = TRUE
                          AND p.in_laminea = TRUE
                          AND p.has_stock = TRUE
                          AND p.product_code IS NOT NULL
                          AND BTRIM(p.product_code) <> ''
                        FOR SHARE OF lpc;
                    END IF;

                    IF v_input_pid IS NOT NULL AND v_input_pid <> v_pid THEN
                        RAISE EXCEPTION 'Alternative code does not match the submitted product for item %.', v_idx;
                    END IF;

                    IF v_customer_prefix IS NOT NULL THEN
                        v_alt_code := v_customer_prefix || public.normalize_alternative_code(v_base_alt_code);
                    ELSE
                        v_alt_code := v_base_alt_code;
                    END IF;
                END IF;
            ELSIF v_input_pid IS NOT NULL THEN
                SELECT
                    p.product_name,
                    p.in_laminea,
                    p.has_stock,
                    NULLIF(BTRIM(p.product_code), '')
                INTO
                    v_product_name,
                    v_platform_enabled,
                    v_has_stock,
                    v_actual_code
                FROM public.products p
                WHERE p.id = v_input_pid;

                IF NOT FOUND THEN
                    RAISE EXCEPTION 'Product not found for item %.', v_idx;
                END IF;

                IF v_platform_enabled IS DISTINCT FROM TRUE THEN
                    RAISE EXCEPTION 'Product is not enabled for platform laminea.';
                END IF;

                v_pid := v_input_pid;
                v_alt_code := NULL;
                v_base_alt_code := NULL;
                v_customer_prefix := NULL;
                v_mapping_id := NULL;
                v_code_group_id := NULL;
            ELSIF v_actual_code IS NOT NULL THEN
                RAISE EXCEPTION 'Actual code cannot be supplied for an unmapped manual Laminea item.';
            END IF;
        ELSE
            v_alt_code := NULL;
            v_base_alt_code := NULL;
            v_customer_prefix := NULL;
            v_mapping_id := NULL;
            v_code_group_id := NULL;
            v_actual_code := NULL;

            IF v_pid IS NOT NULL THEN
                SELECT
                    p.product_name,
                    p.has_stock,
                    CASE p_platform
                        WHEN 'ccai' THEN p.in_ccai
                        WHEN 'dc' THEN p.in_dc
                        WHEN 'phs' THEN p.in_phs
                        ELSE FALSE
                    END
                INTO v_product_name, v_has_stock, v_platform_enabled
                FROM public.products p
                WHERE p.id = v_pid;

                IF NOT FOUND THEN
                    RAISE EXCEPTION 'Product not found for item %.', v_idx;
                END IF;

                IF v_platform_enabled IS DISTINCT FROM TRUE THEN
                    RAISE EXCEPTION 'Product is not enabled for platform %.', p_platform;
                END IF;
            END IF;
        END IF;

        IF v_product_name IS NULL THEN
            RAISE EXCEPTION 'Product name is required for item %.', v_idx;
        END IF;

        v_new_effect := CASE
            WHEN v_pid IS NULL OR v_has_stock IS DISTINCT FROM TRUE THEN 0
            WHEN p_doc_type = 'ESTIMATE' THEN -v_qty
            WHEN p_doc_type = 'RETURN' THEN v_qty
            ELSE 0
        END;

        v_new_item := jsonb_build_object(
            'id', CASE WHEN p_estimate_id IS NULL THEN gen_random_uuid() ELSE COALESCE(v_item_id, gen_random_uuid()) END,
            'serial_number', v_idx,
            'product_id', v_pid,
            'product_name_snapshot', v_product_name,
            'length_snapshot', v_length,
            'width_snapshot', v_width,
            'nos', v_nos,
            'quantity', v_quantity,
            'unit_snapshot', v_unit,
            'rate', v_rate,
            'discount_percent', v_discount,
            'calculation_type_snapshot', v_calc_type,
            'amount', v_amount,
            'remark', v_remark,
            'actual_code_snapshot', v_actual_code,
            'alternative_code_snapshot', v_alt_code,
            'base_alternative_code_snapshot', v_base_alt_code,
            'customer_prefix_snapshot', v_customer_prefix,
            'code_group_id_snapshot', v_code_group_id,
            'mapping_id_snapshot', v_mapping_id,
            'new_effect', v_new_effect
        );

        v_new_items := v_new_items || jsonb_build_array(v_new_item);
        v_idx := v_idx + 1;
    END LOOP;

    -- Verify header totals against calculated item sums and GST rounding rules
    v_gst_percent := ROUND(v_gst_percent);
    v_expected_gst_amount := ROUND(v_calc_sub_total * (v_gst_percent / 100.0));
    v_expected_grand_total := v_calc_sub_total + v_expected_gst_amount;

    IF ABS(v_total_nos - v_calc_total_nos) > 0.01 THEN
        RAISE EXCEPTION 'Document total_nos (%) does not match sum of item nos (%).', v_total_nos, v_calc_total_nos;
    END IF;

    IF ABS(v_total_quantity - v_calc_total_qty) > 0.01 THEN
        RAISE EXCEPTION 'Document total_quantity (%) does not match sum of item quantities (%).', v_total_quantity, v_calc_total_qty;
    END IF;

    IF v_sub_total <> v_calc_sub_total THEN
        RAISE EXCEPTION 'Document sub_total (%) does not match sum of item amounts (%).', v_sub_total, v_calc_sub_total;
    END IF;

    IF v_gst_amount <> v_expected_gst_amount THEN
        RAISE EXCEPTION 'Document gst_amount (%) does not match calculated GST (%).', v_gst_amount, v_expected_gst_amount;
    END IF;

    IF v_grand_total <> v_expected_grand_total THEN
        RAISE EXCEPTION 'Document grand_total (%) does not match sub_total + gst_amount (%).', v_grand_total, v_expected_grand_total;
    END IF;

    IF p_estimate_id IS NOT NULL THEN
        DELETE FROM public.estimate_items
        WHERE estimate_id = v_est_id;

        UPDATE public.estimates
        SET bill_date = p_bill_date,
            transport = UPPER(BTRIM(p_client_name)),
            client_name = UPPER(BTRIM(p_client_name)),
            client_mobile = BTRIM(p_client_mobile),
            order_by = UPPER(BTRIM(p_order_by)),
            client_id = p_client_id,
            prepared_by = UPPER(BTRIM(p_prepared_by)),
            site_name = NULLIF(UPPER(BTRIM(p_site_name)), ''),
            type = p_doc_type,
            total_nos = v_calc_total_nos,
            total_quantity = ROUND(v_calc_total_qty, 2),
            sub_total = v_calc_sub_total,
            gst_percent = v_gst_percent,
            gst_amount = v_expected_gst_amount,
            grand_total = v_expected_grand_total,
            previous_balance = COALESCE(p_previous_balance, 0),
            is_archived = FALSE,
            updated_at = NOW()
        WHERE id = v_est_id;
    ELSE
        v_bill_num := public.get_next_bill_number(p_platform)::INTEGER;

        INSERT INTO public.estimates (
            bill_number, platform, platform_estimate_number, bill_date,
            transport, client_name, client_mobile, order_by, client_id,
            prepared_by, site_name, type, idempotency_key,
            total_nos, total_quantity, sub_total, gst_percent, gst_amount,
            grand_total, previous_balance, is_archived, cf20_request_payload
        ) VALUES (
            v_bill_num,
            p_platform,
            v_bill_num,
            p_bill_date,
            UPPER(BTRIM(p_client_name)),
            UPPER(BTRIM(p_client_name)),
            BTRIM(p_client_mobile),
            UPPER(BTRIM(p_order_by)),
            p_client_id,
            UPPER(BTRIM(p_prepared_by)),
            NULLIF(UPPER(BTRIM(p_site_name)), ''),
            p_doc_type,
            p_idempotency_key,
            v_calc_total_nos,
            ROUND(v_calc_total_qty, 2),
            v_calc_sub_total,
            v_gst_percent,
            v_expected_gst_amount,
            v_expected_grand_total,
            COALESCE(p_previous_balance, 0),
            FALSE,
            v_request
        )
        RETURNING id INTO v_est_id;
    END IF;

    INSERT INTO public.estimate_items (
        id, estimate_id, serial_number, product_id, product_name_snapshot,
        length_snapshot, width_snapshot, nos, quantity, unit_snapshot,
        rate, discount_percent, calculation_type_snapshot, amount, remark,
        actual_code_snapshot, alternative_code_snapshot,
        base_alternative_code_snapshot, customer_prefix_snapshot,
        code_group_id_snapshot, mapping_id_snapshot
    )
    SELECT
        COALESCE(NULLIF(x.value->>'id', '')::UUID, gen_random_uuid()),
        v_est_id,
        (x.value->>'serial_number')::INTEGER,
        NULLIF(x.value->>'product_id', '')::UUID,
        x.value->>'product_name_snapshot',
        NULLIF(x.value->>'length_snapshot', '')::NUMERIC,
        NULLIF(x.value->>'width_snapshot', '')::NUMERIC,
        COALESCE(NULLIF(x.value->>'nos', '')::NUMERIC, 0),
        COALESCE(NULLIF(x.value->>'quantity', '')::NUMERIC, 0),
        x.value->>'unit_snapshot',
        COALESCE(NULLIF(x.value->>'rate', '')::NUMERIC, 0),
        COALESCE(NULLIF(x.value->>'discount_percent', '')::NUMERIC, 0),
        x.value->>'calculation_type_snapshot',
        COALESCE(NULLIF(x.value->>'amount', '')::NUMERIC, 0),
        x.value->>'remark',
        x.value->>'actual_code_snapshot',
        x.value->>'alternative_code_snapshot',
        NULLIF(x.value->>'base_alternative_code_snapshot', ''),
        NULLIF(x.value->>'customer_prefix_snapshot', ''),
        NULLIF(x.value->>'code_group_id_snapshot', '')::UUID,
        NULLIF(x.value->>'mapping_id_snapshot', '')::UUID
    FROM jsonb_array_elements(v_new_items) AS x(value)
    ORDER BY (x.value->>'serial_number')::INTEGER;

    v_product_ids := ARRAY(
        SELECT DISTINCT ids.id
        FROM (
            SELECT NULLIF(x.value->>'product_id', '')::UUID AS id
            FROM jsonb_array_elements(v_new_items) AS x(value)
            UNION
            SELECT NULLIF(x.value->>'product_id', '')::UUID AS id
            FROM jsonb_array_elements(v_old_items) AS x(value)
        ) ids
        WHERE ids.id IS NOT NULL
        ORDER BY ids.id
    );

    IF COALESCE(array_length(v_product_ids, 1), 0) > 0 THEN
        FOR v_rec IN
            SELECT p.id, COALESCE(p.stock, 0) AS stock
            FROM public.products p
            WHERE p.id = ANY(v_product_ids)
              AND p.has_stock = TRUE
            ORDER BY p.id
            FOR NO KEY UPDATE
        LOOP
            SELECT COALESCE(SUM(
                CASE
                    WHEN v_old_doc_type = 'ESTIMATE' THEN
                        -CASE
                            WHEN x.value->>'calculation_type_snapshot' IN ('SQFT', 'INCH', 'FEET')
                                THEN COALESCE(NULLIF(x.value->>'nos', '')::NUMERIC, 0)
                            ELSE COALESCE(NULLIF(x.value->>'quantity', '')::NUMERIC, 0)
                        END
                    WHEN v_old_doc_type = 'RETURN' THEN
                        CASE
                            WHEN x.value->>'calculation_type_snapshot' IN ('SQFT', 'INCH', 'FEET')
                                THEN COALESCE(NULLIF(x.value->>'nos', '')::NUMERIC, 0)
                            ELSE COALESCE(NULLIF(x.value->>'quantity', '')::NUMERIC, 0)
                        END
                    ELSE 0
                END
            ), 0)
            INTO v_old_effect
            FROM jsonb_array_elements(v_old_items) AS x(value)
            WHERE NULLIF(x.value->>'product_id', '')::UUID = v_rec.id;

            SELECT COALESCE(SUM(
                COALESCE(NULLIF(x.value->>'new_effect', '')::NUMERIC, 0)
            ), 0)
            INTO v_new_effect
            FROM jsonb_array_elements(v_new_items) AS x(value)
            WHERE NULLIF(x.value->>'product_id', '')::UUID = v_rec.id;

            v_delta := v_new_effect - v_old_effect;

            IF v_delta <> 0 THEN

                UPDATE public.products
                SET stock = COALESCE(stock, 0) + v_delta
                WHERE id = v_rec.id;
            END IF;

            -- Record per-code stock history even when v_delta = 0 (e.g. when an item's
            -- alternative code changed while keeping the same product and quantity).
            v_history_type := CASE
                WHEN p_estimate_id IS NULL AND p_doc_type = 'ESTIMATE' THEN 'ESTIMATE_DEDUCT'
                WHEN p_estimate_id IS NULL AND p_doc_type = 'RETURN' THEN 'RETURN_ADD'
                WHEN v_old_doc_type = 'QUOTATION' AND p_doc_type = 'ESTIMATE' THEN 'QUOTATION_CONVERT'
                WHEN v_old_doc_type = 'ESTIMATE' AND p_doc_type = 'QUOTATION' THEN 'REVERT_TO_QUOTATION'
                WHEN v_old_doc_type = p_doc_type AND p_doc_type = 'ESTIMATE' THEN 'ESTIMATE_UPDATE'
                WHEN v_old_doc_type = p_doc_type AND p_doc_type = 'RETURN' THEN 'RETURN_UPDATE'
                ELSE COALESCE(v_old_doc_type, 'NEW') || '_TO_' || p_doc_type
            END;

            WITH old_code_effects AS (
                SELECT
                    COALESCE(
                        NULLIF(public.normalize_laminea_code(x.value->>'alternative_code_snapshot'), ''),
                        ''
                    ) AS code_key,
                    SUM(CASE
                        WHEN v_old_doc_type = 'ESTIMATE' THEN
                            -CASE
                                WHEN x.value->>'calculation_type_snapshot' IN ('SQFT', 'INCH', 'FEET')
                                    THEN COALESCE(NULLIF(x.value->>'nos', '')::NUMERIC, 0)
                                ELSE COALESCE(NULLIF(x.value->>'quantity', '')::NUMERIC, 0)
                            END
                        WHEN v_old_doc_type = 'RETURN' THEN
                            CASE
                                WHEN x.value->>'calculation_type_snapshot' IN ('SQFT', 'INCH', 'FEET')
                                    THEN COALESCE(NULLIF(x.value->>'nos', '')::NUMERIC, 0)
                                ELSE COALESCE(NULLIF(x.value->>'quantity', '')::NUMERIC, 0)
                            END
                        ELSE 0
                    END) AS effect
                FROM jsonb_array_elements(v_old_items) AS x(value)
                WHERE NULLIF(x.value->>'product_id', '')::UUID = v_rec.id
                GROUP BY 1
            ),
            new_code_effects AS (
                SELECT
                    COALESCE(
                        NULLIF(public.normalize_laminea_code(x.value->>'alternative_code_snapshot'), ''),
                        ''
                    ) AS code_key,
                    SUM(COALESCE(NULLIF(x.value->>'new_effect', '')::NUMERIC, 0)) AS effect
                FROM jsonb_array_elements(v_new_items) AS x(value)
                WHERE NULLIF(x.value->>'product_id', '')::UUID = v_rec.id
                GROUP BY 1
            ),
            code_keys AS (
                SELECT code_key FROM old_code_effects
                UNION
                SELECT code_key FROM new_code_effects
            )
            INSERT INTO public.stock_history (
                platform, product_id, change_type, quantity_changed,
                estimate_id, bill_number, site_name, alternative_code
            )
            SELECT
                p_platform,
                v_rec.id,
                v_history_type,
                COALESCE(n.effect, 0) - COALESCE(o.effect, 0),
                v_est_id,
                v_bill_num::TEXT,
                p_site_name,
                NULLIF(k.code_key, '')
            FROM code_keys k
            LEFT JOIN old_code_effects o USING (code_key)
            LEFT JOIN new_code_effects n USING (code_key)
            WHERE COALESCE(n.effect, 0) - COALESCE(o.effect, 0) <> 0;
        END LOOP;
    END IF;

    DELETE FROM public.client_purchases
    WHERE platform = p_platform
      AND estimate_id = v_est_id;

    IF p_doc_type IN ('ESTIMATE', 'RETURN') AND p_client_id IS NOT NULL THEN
        INSERT INTO public.client_purchases (
            estimate_id, client_id, product_id, product_name, quantity, unit, rate, amount,
            bill_number, bill_date, platform, is_archived
        )
        SELECT
            v_est_id,
            p_client_id,
            NULLIF(x.value->>'product_id', '')::UUID,
            COALESCE(NULLIF(x.value->>'product_name_snapshot', ''), 'Manual Item'),
            CASE WHEN p_doc_type = 'RETURN' THEN -1 ELSE 1 END *
                CASE
                    WHEN x.value->>'calculation_type_snapshot' IN ('SQFT', 'INCH', 'FEET')
                        THEN COALESCE(NULLIF(x.value->>'nos', '')::NUMERIC, 0)
                    ELSE COALESCE(NULLIF(x.value->>'quantity', '')::NUMERIC, 0)
                END,
            CASE
                WHEN x.value->>'calculation_type_snapshot' IN ('SQFT', 'INCH', 'FEET') THEN 'Nos.'
                ELSE COALESCE(x.value->>'unit_snapshot', '')
            END,
            COALESCE(NULLIF(x.value->>'rate', '')::NUMERIC, 0),
            CASE WHEN p_doc_type = 'RETURN' THEN -1 ELSE 1 END *
                COALESCE(NULLIF(x.value->>'amount', '')::NUMERIC, 0),
            v_bill_num::TEXT,
            p_bill_date,
            p_platform,
            FALSE
        FROM jsonb_array_elements(v_new_items) AS x(value)
        WHERE
            CASE
                WHEN x.value->>'calculation_type_snapshot' IN ('SQFT', 'INCH', 'FEET')
                    THEN COALESCE(NULLIF(x.value->>'nos', '')::NUMERIC, 0)
                ELSE COALESCE(NULLIF(x.value->>'quantity', '')::NUMERIC, 0)
            END > 0
            OR COALESCE(NULLIF(x.value->>'amount', '')::NUMERIC, 0) > 0;
    END IF;

    IF p_site_name IS NOT NULL AND BTRIM(p_site_name) <> '' THEN
        INSERT INTO public.sites (site_name, platform)
        VALUES (UPPER(BTRIM(p_site_name)), p_platform)
        ON CONFLICT (platform, site_name) DO NOTHING;
    END IF;

    RETURN jsonb_build_object(
        'success', TRUE,
        'estimate_id', v_est_id,
        'bill_number', v_bill_num
    );
END;
$$;

REVOKE ALL ON FUNCTION public.process_estimate_atomic(TEXT,UUID,UUID,TEXT,TEXT,INTEGER,TEXT,UUID,TEXT,TEXT,TEXT,TEXT,TEXT,JSONB,JSONB,NUMERIC)
FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.process_estimate_atomic(TEXT,UUID,UUID,TEXT,TEXT,INTEGER,TEXT,UUID,TEXT,TEXT,TEXT,TEXT,TEXT,JSONB,JSONB,NUMERIC)
TO authenticated;

COMMIT;
