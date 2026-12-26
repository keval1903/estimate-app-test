-- =============================================================================
-- 33. Signature of the person taking delivery (signed on the staff phone at the shop)
-- Additive only: one new table. No existing table, bill, payment or balance is changed.
-- One signature per estimate. Staff can add and see it; only an admin can delete it.
-- Nobody can edit one: to replace it, an admin deletes it and it is taken again.
-- Run this in the Supabase SQL editor BEFORE deploying the code that uses it. Safe to run twice.
-- =============================================================================

BEGIN;

CREATE TABLE IF NOT EXISTS public.estimate_signatures (
    estimate_id    UUID PRIMARY KEY REFERENCES public.estimates(id) ON DELETE CASCADE,
    signer_name    TEXT NOT NULL CHECK (btrim(signer_name) <> '' AND length(signer_name) <= 100),
    image          TEXT NOT NULL CHECK (image LIKE 'data:image/png;base64,%' AND length(image) <= 100000),
    items_snapshot JSONB NOT NULL,              -- what was on the bill when it was signed
    signed_at      TIMESTAMPTZ NOT NULL DEFAULT now(),
    taken_by       UUID DEFAULT auth.uid()      -- staff login that took it
);

-- Time and staff login are set here, never by the browser. Only estimates can be signed.
CREATE OR REPLACE FUNCTION public.trg_estimate_signature_guard()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM public.estimates WHERE id = NEW.estimate_id AND type = 'ESTIMATE') THEN
        RAISE EXCEPTION 'Only an estimate can be signed.';
    END IF;
    NEW.signed_at := now();
    NEW.taken_by := auth.uid();
    RETURN NEW;
END;
$$;

REVOKE ALL ON FUNCTION public.trg_estimate_signature_guard() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS estimate_signature_guard ON public.estimate_signatures;
CREATE TRIGGER estimate_signature_guard
    BEFORE INSERT ON public.estimate_signatures
    FOR EACH ROW EXECUTE FUNCTION public.trg_estimate_signature_guard();

ALTER TABLE public.estimate_signatures ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.estimate_signatures FROM anon, authenticated;
GRANT SELECT, INSERT, DELETE ON public.estimate_signatures TO authenticated;

DROP POLICY IF EXISTS estimate_signatures_select ON public.estimate_signatures;
CREATE POLICY estimate_signatures_select ON public.estimate_signatures
    FOR SELECT TO authenticated USING (public.is_active_staff());

DROP POLICY IF EXISTS estimate_signatures_insert ON public.estimate_signatures;
CREATE POLICY estimate_signatures_insert ON public.estimate_signatures
    FOR INSERT TO authenticated WITH CHECK (public.is_active_staff());

DROP POLICY IF EXISTS estimate_signatures_delete ON public.estimate_signatures;
CREATE POLICY estimate_signatures_delete ON public.estimate_signatures
    FOR DELETE TO authenticated USING (public.is_admin());

NOTIFY pgrst, 'reload schema';

COMMIT;
