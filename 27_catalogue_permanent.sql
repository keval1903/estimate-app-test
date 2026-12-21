-- =============================================================================
-- 27. Catalogue: "Permanent" entries (items given for good, never returned)
-- Additive only: one new column with a default. Existing entries stay "Lent".
-- Run this in the Supabase SQL editor.
-- =============================================================================

BEGIN;

ALTER TABLE public.catalogue
    ADD COLUMN IF NOT EXISTS entry_type TEXT NOT NULL DEFAULT 'LENT';

ALTER TABLE public.catalogue
    DROP CONSTRAINT IF EXISTS catalogue_entry_type_check;
ALTER TABLE public.catalogue
    ADD CONSTRAINT catalogue_entry_type_check CHECK (entry_type IN ('LENT', 'PERMANENT'));

COMMIT;
