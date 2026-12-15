-- =============================================================================
-- 22. Ledger sheet (statement) support
-- Additive only: new nullable / default-off columns, no existing data changed.
--   clients.party_code            short fixed code per party (e.g. NP), unique per platform,
--                                 set once then locked
--   clients.ledger_sheet_enabled  show the Statement for this client (default OFF)
--   estimates.received_by         name of the person who took the delivery (optional)
-- Only admins may change party_code / ledger_sheet_enabled from the app.
-- Run this in the Supabase SQL editor BEFORE deploying the code that uses it.
-- =============================================================================

BEGIN;

ALTER TABLE public.clients
    ADD COLUMN IF NOT EXISTS party_code TEXT,
    ADD COLUMN IF NOT EXISTS ledger_sheet_enabled BOOLEAN NOT NULL DEFAULT false;

ALTER TABLE public.estimates
    ADD COLUMN IF NOT EXISTS received_by TEXT;

-- Party code: unique per platform (case-insensitive), only letters/digits, max 10 chars.
CREATE UNIQUE INDEX IF NOT EXISTS clients_platform_party_code_key
    ON public.clients (platform, UPPER(party_code))
    WHERE party_code IS NOT NULL;

DO $$
BEGIN
    IF NOT EXISTS (
        SELECT 1 FROM pg_constraint WHERE conname = 'clients_party_code_format'
    ) THEN
        ALTER TABLE public.clients
            ADD CONSTRAINT clients_party_code_format
            CHECK (party_code IS NULL OR party_code ~ '^[A-Z0-9]{1,10}$');
    END IF;
END;
$$;

-- Guard: only admins change the statement settings, and a party code is locked once set.
-- Changes made outside the app (SQL editor / service role, auth.uid() IS NULL) are allowed,
-- so an admin can still correct a code by hand if really needed.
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

    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS clients_ledger_sheet_guard ON public.clients;
CREATE TRIGGER clients_ledger_sheet_guard
    BEFORE UPDATE OF party_code, ledger_sheet_enabled ON public.clients
    FOR EACH ROW
    EXECUTE FUNCTION public.trg_clients_ledger_sheet_guard();

COMMIT;
