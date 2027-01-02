-- =============================================================================
-- 37. History of every quotation / estimate / return: what changed, who, when
--
-- Recorded by the DATABASE (triggers), so every screen is covered and nothing can be
-- skipped or faked: the user comes from the login (auth.uid()), the time from the server,
-- and the copy of the bill from what was actually saved.
--
-- estimate_history: one row per change, with a full copy (snapshot) of the bill after it:
--   CREATED, EDITED, DISPATCHED (quotation -> estimate), REVERTED (estimate -> quotation),
--   DELETED, RESTORED, MARKED_PAID, SIGNED, SIGNATURE_REMOVED,
--   BASELINE (a bill made before history started: how it was before its first change).
-- One save touches a bill several times (header, items, delivery name, site link): changes
-- by the same login within 60 seconds are combined into one entry.
-- Not recorded (no change to the bill itself): the automatic site link, ledger carry-forward
-- archiving, updated_at.
--
-- Everyone with a staff login can READ it. Nobody can change or delete it from the app
-- (no insert / update / delete rights; only these trigger functions write it).
-- The admin wipe (26) is replaced so it also empties estimate_history.
--
-- Additive: one new table, trigger functions and triggers. No bill is changed.
-- =============================================================================

BEGIN;

CREATE TABLE IF NOT EXISTS public.estimate_history (
    id              BIGSERIAL PRIMARY KEY,
    estimate_id     UUID NOT NULL,            -- no link: history stays after a bill is deleted
    platform        TEXT,
    bill_number     BIGINT,
    action          TEXT NOT NULL,
    note            TEXT,
    changed_by      UUID,                     -- auth user; NULL for BASELINE
    changed_by_name TEXT,
    changed_at      TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at      TIMESTAMPTZ NOT NULL DEFAULT now(),   -- last time a combined save added to it
    snapshot        JSONB NOT NULL
);
CREATE INDEX IF NOT EXISTS estimate_history_estimate_idx ON public.estimate_history (estimate_id, id);

ALTER TABLE public.estimate_history ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.estimate_history FROM anon, authenticated;
REVOKE ALL ON SEQUENCE public.estimate_history_id_seq FROM anon, authenticated;
GRANT SELECT ON public.estimate_history TO authenticated;
DROP POLICY IF EXISTS estimate_history_select ON public.estimate_history;
CREATE POLICY estimate_history_select ON public.estimate_history
    FOR SELECT TO authenticated USING (public.is_active_staff());

-- Bill header as stored, without the columns that are not part of the bill itself.
CREATE OR REPLACE FUNCTION public.estimate_history_header(p_row public.estimates)
RETURNS JSONB
LANGUAGE sql
IMMUTABLE
AS $$
    SELECT to_jsonb(p_row) - ARRAY['id', 'created_at', 'updated_at', 'is_archived', 'site_id',
                                   'idempotency_key', 'cf20_request_payload', 'client_id']
$$;

-- Header + items (+ signer) of one bill.
CREATE OR REPLACE FUNCTION public.estimate_history_snapshot(p_id UUID, p_header JSONB)
RETURNS JSONB
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
    SELECT p_header
        || jsonb_build_object('items', coalesce((
               SELECT jsonb_agg(to_jsonb(i) - ARRAY['id', 'estimate_id', 'created_at', 'product_id']
                                ORDER BY i.serial_number, i.id)
                 FROM public.estimate_items i WHERE i.estimate_id = p_id), '[]'::JSONB))
        || jsonb_build_object('signed_by', (SELECT s.signer_name FROM public.estimate_signatures s WHERE s.estimate_id = p_id))
$$;

CREATE OR REPLACE FUNCTION public.estimate_history_actor()
RETURNS TEXT
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
    SELECT coalesce(
        (SELECT coalesce(nullif(btrim(r.alias), ''), r.username) FROM public.user_roles r WHERE r.id = auth.uid()),
        (SELECT split_part(u.email, '@', 1) FROM auth.users u WHERE u.id = auth.uid()),
        'System')
$$;

-- Write one change. p_old_header: the header BEFORE this change (for the baseline of an
-- older bill); p_header: the header to store (NULL = read the bill now).
CREATE OR REPLACE FUNCTION public.estimate_history_record(
    p_estimate_id UUID, p_action TEXT, p_header JSONB DEFAULT NULL,
    p_old_header JSONB DEFAULT NULL, p_note TEXT DEFAULT NULL)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_header JSONB := p_header;
    v_snap   JSONB;
    v_last   public.estimate_history%ROWTYPE;
    v_uid    UUID := auth.uid();
BEGIN
    IF v_header IS NULL THEN
        SELECT public.estimate_history_header(e) INTO v_header FROM public.estimates e WHERE e.id = p_estimate_id;
        IF v_header IS NULL THEN RETURN; END IF;   -- bill already gone (cascade of a delete)
    END IF;

    SELECT * INTO v_last FROM public.estimate_history
     WHERE estimate_id = p_estimate_id ORDER BY id DESC LIMIT 1;

    -- A bill from before history started: keep how it was, before this first change.
    IF NOT FOUND AND p_action <> 'CREATED' THEN
        INSERT INTO public.estimate_history (estimate_id, platform, bill_number, action, changed_by, changed_by_name, snapshot)
        VALUES (p_estimate_id, v_header->>'platform', (v_header->>'bill_number')::BIGINT, 'BASELINE', NULL,
                'Before history started',
                public.estimate_history_snapshot(p_estimate_id, coalesce(p_old_header, v_header)));
        SELECT * INTO v_last FROM public.estimate_history
         WHERE estimate_id = p_estimate_id ORDER BY id DESC LIMIT 1;
    END IF;

    v_snap := public.estimate_history_snapshot(p_estimate_id, v_header);

    -- Same save (same login, within 60 s): add to the entry it started.
    IF p_action = 'EDITED' AND v_last.id IS NOT NULL
       AND v_last.changed_by IS NOT DISTINCT FROM v_uid AND v_uid IS NOT NULL
       AND v_last.action IN ('CREATED', 'EDITED', 'DISPATCHED', 'REVERTED', 'RESTORED')
       AND v_last.updated_at > now() - INTERVAL '60 seconds' THEN
        UPDATE public.estimate_history
           SET snapshot = v_snap, updated_at = now(),
               bill_number = (v_header->>'bill_number')::BIGINT
         WHERE id = v_last.id;
        -- A save that ended up changing nothing (items removed and added back the same):
        -- drop the entry so the history shows only real changes.
        IF v_last.action = 'EDITED' AND EXISTS (
            SELECT 1 FROM public.estimate_history p
             WHERE p.estimate_id = p_estimate_id AND p.id < v_last.id AND p.snapshot = v_snap
               AND p.id = (SELECT max(id) FROM public.estimate_history q WHERE q.estimate_id = p_estimate_id AND q.id < v_last.id)) THEN
            DELETE FROM public.estimate_history WHERE id = v_last.id;
        END IF;
        RETURN;
    END IF;

    -- Nothing on the bill actually changed.
    IF p_action = 'EDITED' AND v_last.id IS NOT NULL AND v_last.snapshot = v_snap THEN
        RETURN;
    END IF;

    INSERT INTO public.estimate_history (estimate_id, platform, bill_number, action, note, changed_by, changed_by_name, snapshot)
    VALUES (p_estimate_id, v_header->>'platform', (v_header->>'bill_number')::BIGINT, p_action, p_note,
            v_uid, public.estimate_history_actor(), v_snap);
END;
$$;

-- ---- Triggers ----

CREATE OR REPLACE FUNCTION public.trg_estimate_history_bill()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_old JSONB;
    v_new JSONB;
    v_action TEXT := 'EDITED';
BEGIN
    IF TG_OP = 'INSERT' THEN
        PERFORM public.estimate_history_record(NEW.id, 'CREATED');
        RETURN NEW;
    END IF;

    IF TG_OP = 'DELETE' THEN   -- BEFORE DELETE: the items are still there
        PERFORM public.estimate_history_record(OLD.id, 'DELETED', public.estimate_history_header(OLD));
        RETURN OLD;
    END IF;

    v_old := public.estimate_history_header(OLD);
    v_new := public.estimate_history_header(NEW);
    IF v_old = v_new THEN RETURN NEW; END IF;   -- only site link / archive / updated_at changed

    IF OLD.type IS DISTINCT FROM NEW.type THEN
        v_action := CASE
            WHEN OLD.type = 'QUOTATION' AND NEW.type = 'ESTIMATE' THEN 'DISPATCHED'
            WHEN OLD.type = 'ESTIMATE' AND NEW.type = 'QUOTATION' THEN 'REVERTED'
            WHEN NEW.type LIKE 'DELETED%' THEN 'DELETED'
            WHEN OLD.type LIKE 'DELETED%' THEN 'RESTORED'
            ELSE 'EDITED' END;
    ELSIF (v_old ? 'short_term_paid_at') AND (v_old->>'short_term_paid_at') IS NULL AND (v_new->>'short_term_paid_at') IS NOT NULL THEN
        v_action := 'MARKED_PAID';
    END IF;

    PERFORM public.estimate_history_record(NEW.id, v_action, v_new, v_old);
    RETURN NEW;
END;
$$;

CREATE OR REPLACE FUNCTION public.trg_estimate_history_items()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_id UUID;
BEGIN
    IF TG_OP = 'INSERT' THEN
        FOR v_id IN SELECT DISTINCT estimate_id FROM new_rows LOOP
            PERFORM public.estimate_history_record(v_id, 'EDITED');
        END LOOP;
    ELSIF TG_OP = 'DELETE' THEN
        FOR v_id IN SELECT DISTINCT estimate_id FROM old_rows LOOP
            PERFORM public.estimate_history_record(v_id, 'EDITED');
        END LOOP;
    ELSE
        FOR v_id IN SELECT estimate_id FROM new_rows UNION SELECT estimate_id FROM old_rows LOOP
            PERFORM public.estimate_history_record(v_id, 'EDITED');
        END LOOP;
    END IF;
    RETURN NULL;
END;
$$;

CREATE OR REPLACE FUNCTION public.trg_estimate_history_signature()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
    IF TG_OP = 'INSERT' THEN
        PERFORM public.estimate_history_record(NEW.estimate_id, 'SIGNED', NULL, NULL, NEW.signer_name);
        RETURN NEW;
    END IF;
    PERFORM public.estimate_history_record(OLD.estimate_id, 'SIGNATURE_REMOVED', NULL, NULL, OLD.signer_name);
    RETURN OLD;
END;
$$;

REVOKE ALL ON FUNCTION public.estimate_history_header(public.estimates) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.estimate_history_snapshot(UUID, JSONB) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.estimate_history_actor() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.estimate_history_record(UUID, TEXT, JSONB, JSONB, TEXT) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.trg_estimate_history_bill() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.trg_estimate_history_items() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.trg_estimate_history_signature() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS estimate_history_insert ON public.estimates;
CREATE TRIGGER estimate_history_insert AFTER INSERT ON public.estimates
    FOR EACH ROW EXECUTE FUNCTION public.trg_estimate_history_bill();
DROP TRIGGER IF EXISTS estimate_history_update ON public.estimates;
CREATE TRIGGER estimate_history_update AFTER UPDATE ON public.estimates
    FOR EACH ROW EXECUTE FUNCTION public.trg_estimate_history_bill();
DROP TRIGGER IF EXISTS estimate_history_delete ON public.estimates;
CREATE TRIGGER estimate_history_delete BEFORE DELETE ON public.estimates
    FOR EACH ROW EXECUTE FUNCTION public.trg_estimate_history_bill();

DROP TRIGGER IF EXISTS estimate_history_items_insert ON public.estimate_items;
CREATE TRIGGER estimate_history_items_insert AFTER INSERT ON public.estimate_items
    REFERENCING NEW TABLE AS new_rows FOR EACH STATEMENT EXECUTE FUNCTION public.trg_estimate_history_items();
DROP TRIGGER IF EXISTS estimate_history_items_update ON public.estimate_items;
CREATE TRIGGER estimate_history_items_update AFTER UPDATE ON public.estimate_items
    REFERENCING NEW TABLE AS new_rows OLD TABLE AS old_rows FOR EACH STATEMENT EXECUTE FUNCTION public.trg_estimate_history_items();
DROP TRIGGER IF EXISTS estimate_history_items_delete ON public.estimate_items;
CREATE TRIGGER estimate_history_items_delete AFTER DELETE ON public.estimate_items
    REFERENCING OLD TABLE AS old_rows FOR EACH STATEMENT EXECUTE FUNCTION public.trg_estimate_history_items();

DROP TRIGGER IF EXISTS estimate_history_signature_insert ON public.estimate_signatures;
CREATE TRIGGER estimate_history_signature_insert AFTER INSERT ON public.estimate_signatures
    FOR EACH ROW EXECUTE FUNCTION public.trg_estimate_history_signature();
DROP TRIGGER IF EXISTS estimate_history_signature_delete ON public.estimate_signatures;
CREATE TRIGGER estimate_history_signature_delete AFTER DELETE ON public.estimate_signatures
    FOR EACH ROW EXECUTE FUNCTION public.trg_estimate_history_signature();

-- ---- Admin wipe (26) again, now also emptying estimate_history ----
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
        'clients',
        'estimate_history'   -- last: deleting the bills above adds DELETED entries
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

NOTIFY pgrst, 'reload schema';

COMMIT;
