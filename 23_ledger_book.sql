-- =============================================================================
-- 23. Ledger book: fixed, numbered sheets like the paper book
-- Additive only: one new table, one new default-off column, no existing data changed.
--   ledger_book_sheets           saved (locked) sheets per client + platform.
--                                sheet_no 0 = start marker (no lines).
--                                A locked sheet is never changed from the app.
--   clients.ledger_book_enabled  show the Statement as book sheets (default OFF)
-- Staff may read and lock sheets (locking happens while viewing a statement).
-- Only admins may write the start marker, delete sheets (restart the book)
-- or turn book mode on/off.
-- Run this in the Supabase SQL editor BEFORE deploying the code that uses it.
-- =============================================================================

BEGIN;

CREATE TABLE IF NOT EXISTS public.ledger_book_sheets (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    platform TEXT NOT NULL,
    client_id UUID NOT NULL REFERENCES public.clients(id) ON DELETE CASCADE,
    sheet_no INTEGER NOT NULL CHECK (sheet_no >= 0),
    opening_balance NUMERIC(14,2) NOT NULL,
    closing_balance NUMERIC(14,2) NOT NULL,
    lines JSONB NOT NULL DEFAULT '[]'::jsonb,
    end_cursor JSONB NOT NULL,
    locked_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    locked_by UUID DEFAULT auth.uid(),
    UNIQUE (platform, client_id, sheet_no)
);

ALTER TABLE public.clients
    ADD COLUMN IF NOT EXISTS ledger_book_enabled BOOLEAN NOT NULL DEFAULT false;

-- ---- Access ----
ALTER TABLE public.ledger_book_sheets ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON public.ledger_book_sheets FROM PUBLIC, anon;
REVOKE UPDATE ON public.ledger_book_sheets FROM authenticated;
GRANT SELECT, INSERT, DELETE ON public.ledger_book_sheets TO authenticated;
GRANT ALL ON public.ledger_book_sheets TO service_role;

DROP POLICY IF EXISTS "Staff can read book sheets" ON public.ledger_book_sheets;
DROP POLICY IF EXISTS "Staff can lock book sheets" ON public.ledger_book_sheets;
DROP POLICY IF EXISTS "Admins can start the book" ON public.ledger_book_sheets;
DROP POLICY IF EXISTS "Admins can delete book sheets" ON public.ledger_book_sheets;

CREATE POLICY "Staff can read book sheets"
    ON public.ledger_book_sheets
    FOR SELECT
    TO authenticated
    USING (public.is_active_staff());

-- Real sheets (1, 2, 3 ...) may be locked by any active staff member.
CREATE POLICY "Staff can lock book sheets"
    ON public.ledger_book_sheets
    FOR INSERT
    TO authenticated
    WITH CHECK (public.is_active_staff() AND sheet_no >= 1);

-- The start marker (sheet_no 0) is written by admins only.
CREATE POLICY "Admins can start the book"
    ON public.ledger_book_sheets
    FOR INSERT
    TO authenticated
    WITH CHECK (public.is_admin() AND sheet_no = 0);

-- Restarting the book deletes sheets: admins only. No UPDATE policy at all,
-- so a locked sheet can never be edited from the app.
CREATE POLICY "Admins can delete book sheets"
    ON public.ledger_book_sheets
    FOR DELETE
    TO authenticated
    USING (public.is_admin());

-- ---- Guard on clients: book mode is admin-only too (extends 22_ledger_sheet.sql) ----
CREATE OR REPLACE FUNCTION public.trg_clients_ledger_sheet_guard()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
    IF auth.uid() IS NULL THEN
        RETURN NEW;
    END IF;

    IF NEW.party_code IS DISTINCT FROM OLD.party_code THEN
        IF NOT public.is_admin() THEN
            RAISE EXCEPTION 'Only admins can set the party code.';
        END IF;
        IF OLD.party_code IS NOT NULL THEN
            RAISE EXCEPTION 'Party code % is locked and cannot be changed.', OLD.party_code;
        END IF;
    END IF;

    IF NEW.ledger_sheet_enabled IS DISTINCT FROM OLD.ledger_sheet_enabled
       AND NOT public.is_admin() THEN
        RAISE EXCEPTION 'Only admins can turn the statement on or off.';
    END IF;

    IF NEW.ledger_book_enabled IS DISTINCT FROM OLD.ledger_book_enabled
       AND NOT public.is_admin() THEN
        RAISE EXCEPTION 'Only admins can turn book mode on or off.';
    END IF;

    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS clients_ledger_sheet_guard ON public.clients;
CREATE TRIGGER clients_ledger_sheet_guard
    BEFORE UPDATE OF party_code, ledger_sheet_enabled, ledger_book_enabled ON public.clients
    FOR EACH ROW
    EXECUTE FUNCTION public.trg_clients_ledger_sheet_guard();

COMMIT;
