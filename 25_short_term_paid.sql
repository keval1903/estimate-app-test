-- =============================================================================
-- 25. Outstanding list: "Mark paid" for Short term bills
-- Additive only: one new nullable column on estimates. Nothing else changes.
--
--   estimates.short_term_paid_at   when a Short term estimate was marked paid
--                                  (NULL = still outstanding)
--
-- Needs 24_client_category.sql first.
-- Run this in the Supabase SQL editor.
-- =============================================================================

BEGIN;

ALTER TABLE public.estimates
    ADD COLUMN IF NOT EXISTS short_term_paid_at TIMESTAMPTZ;

COMMIT;
