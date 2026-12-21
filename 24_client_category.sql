-- =============================================================================
-- 24. Client category: Ledger / Immediate / Short term
-- Additive only: one new nullable column on estimates, one new small table.
-- Nothing existing is renamed or removed; the app keeps working before and after.
--
--   estimates.client_category   category chosen when the bill was made
--                                (LEDGER / IMMEDIATE / SHORT_TERM)
--   client_categories            current category of a non-ledger client name
--                                (IMMEDIATE / SHORT_TERM). Ledger clients are the
--                                clients with maintain_ledger = true and are not
--                                stored here.
--
-- Existing bills are filled in once: bills of ledger clients = LEDGER,
-- every other bill = IMMEDIATE.
-- Run this in the Supabase SQL editor.
-- =============================================================================

BEGIN;

ALTER TABLE public.estimates
    ADD COLUMN IF NOT EXISTS client_category TEXT;

ALTER TABLE public.estimates
    DROP CONSTRAINT IF EXISTS estimates_client_category_check;
ALTER TABLE public.estimates
    ADD CONSTRAINT estimates_client_category_check
    CHECK (client_category IS NULL OR client_category IN ('LEDGER', 'IMMEDIATE', 'SHORT_TERM'));

-- Fill in existing bills (only those not set yet).
UPDATE public.estimates e
SET client_category = CASE
        WHEN EXISTS (
            SELECT 1 FROM public.clients c
            WHERE c.id = e.client_id AND c.maintain_ledger = true
        ) THEN 'LEDGER'
        ELSE 'IMMEDIATE'
    END
WHERE e.client_category IS NULL;

CREATE TABLE IF NOT EXISTS public.client_categories (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    platform TEXT NOT NULL,
    name TEXT NOT NULL,
    category TEXT NOT NULL CHECK (category IN ('IMMEDIATE', 'SHORT_TERM')),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    UNIQUE (platform, name)
);

ALTER TABLE public.client_categories ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON public.client_categories FROM PUBLIC, anon;
GRANT SELECT, INSERT, UPDATE ON public.client_categories TO authenticated;
GRANT ALL ON public.client_categories TO service_role;

DROP POLICY IF EXISTS "Staff can read client categories" ON public.client_categories;
DROP POLICY IF EXISTS "Staff can add client categories" ON public.client_categories;
DROP POLICY IF EXISTS "Staff can change client categories" ON public.client_categories;

CREATE POLICY "Staff can read client categories"
    ON public.client_categories
    FOR SELECT
    TO authenticated
    USING (public.is_active_staff());

CREATE POLICY "Staff can add client categories"
    ON public.client_categories
    FOR INSERT
    TO authenticated
    WITH CHECK (public.is_active_staff());

CREATE POLICY "Staff can change client categories"
    ON public.client_categories
    FOR UPDATE
    TO authenticated
    USING (public.is_active_staff())
    WITH CHECK (public.is_active_staff());

COMMIT;
