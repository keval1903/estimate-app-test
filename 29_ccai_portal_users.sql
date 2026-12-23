-- =============================================================================
-- 29. CCAI client portal: login accounts (step 2 of the portal plan)
--
-- 1. handle_new_user(): CCAI portal logins (@ccaiportal.local, or app_metadata
--    account_type = 'ccai_portal') are NOT given a staff row. Without this, every portal
--    client would become STAFF in user_roles. Laminea (@codefinder.local) stays excluded.
-- 2. New table ccai_portal_users: one portal login per CCAI client.
--    Admins can read it from the app; all changes go through the edge function
--    `ccai-portal-account` (service role), which only admins may call.
--
-- Additive: no existing table or data changes. The admin wipe keeps these logins
-- (deleting a client sets client_id to NULL).
-- Run this in the Supabase SQL editor BEFORE deploying the edge function.
-- =============================================================================

BEGIN;

-- ---- 1. Never make portal logins staff ----
CREATE OR REPLACE FUNCTION public.handle_new_user()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path = public, pg_temp
AS $function$
BEGIN
  IF COALESCE(NEW.raw_app_meta_data ->> 'account_type', '') NOT IN ('code_finder', 'ccai_portal')
     AND LOWER(COALESCE(NEW.email, '')) NOT LIKE '%@codefinder.local'
     AND LOWER(COALESCE(NEW.email, '')) NOT LIKE '%@ccaiportal.local'
  THEN
      INSERT INTO public.user_roles (id, username, role, is_active)
      VALUES (
        NEW.id,
        SPLIT_PART(NEW.email, '@', 1),
        'STAFF',
        true
      );
  END IF;

  RETURN NEW;
END;
$function$;

REVOKE ALL ON FUNCTION public.handle_new_user() FROM PUBLIC, anon, authenticated;

-- ---- 2. Portal accounts ----
CREATE TABLE IF NOT EXISTS public.ccai_portal_users (
    id UUID PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,
    client_id UUID REFERENCES public.clients(id) ON DELETE SET NULL,
    username TEXT NOT NULL UNIQUE,
    is_active BOOLEAN NOT NULL DEFAULT true,
    must_change_password BOOLEAN NOT NULL DEFAULT true,
    created_by UUID REFERENCES public.user_roles(id) ON DELETE SET NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    last_login_at TIMESTAMPTZ
);

-- One portal login per client.
CREATE UNIQUE INDEX IF NOT EXISTS ccai_portal_users_client_idx
    ON public.ccai_portal_users (client_id) WHERE client_id IS NOT NULL;

ALTER TABLE public.ccai_portal_users ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON public.ccai_portal_users FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.ccai_portal_users TO authenticated;
GRANT ALL ON public.ccai_portal_users TO service_role;

DROP POLICY IF EXISTS "Admins can read portal users" ON public.ccai_portal_users;
CREATE POLICY "Admins can read portal users"
    ON public.ccai_portal_users
    FOR SELECT
    TO authenticated
    USING (public.is_admin());

-- Safety net: if a portal login ever got a staff row (e.g. created before this file ran),
-- remove it so it cannot act as staff.
DELETE FROM public.user_roles r
USING auth.users u
WHERE r.id = u.id
  AND (LOWER(COALESCE(u.email, '')) LIKE '%@ccaiportal.local'
       OR COALESCE(u.raw_app_meta_data ->> 'account_type', '') = 'ccai_portal')
  AND u.id IN (SELECT id FROM public.ccai_portal_users);

COMMIT;
