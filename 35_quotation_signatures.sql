-- =============================================================================
-- 35. Signatures on quotations too (33_delivery_signatures.sql allowed estimates only)
-- Replaces one check function. No table, bill, payment or existing signature is changed.
-- A signature stays with the bill when a quotation is dispatched and becomes an estimate.
-- Run after 33, in the Supabase SQL editor, BEFORE deploying the code. Safe to run twice.
-- =============================================================================

CREATE OR REPLACE FUNCTION public.trg_estimate_signature_guard()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
    IF NOT EXISTS (
        SELECT 1 FROM public.estimates
        WHERE id = NEW.estimate_id AND type IN ('ESTIMATE', 'QUOTATION')
    ) THEN
        RAISE EXCEPTION 'Only a quotation or an estimate can be signed.';
    END IF;
    NEW.signed_at := now();
    NEW.taken_by := auth.uid();
    RETURN NEW;
END;
$$;

REVOKE ALL ON FUNCTION public.trg_estimate_signature_guard() FROM PUBLIC, anon, authenticated;
