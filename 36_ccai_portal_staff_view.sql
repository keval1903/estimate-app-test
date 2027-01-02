-- =============================================================================
-- 36. CCAI client portal: staff can see the Client Portal page too (read only)
--
-- The client list and "what the client sees" functions from 32 now answer any active
-- staff member (admins included), not only admins. Staff can already read these bills
-- and sites in the main app, so nothing new is exposed.
-- Creating, resetting, disabling and deleting logins stays ADMIN ONLY: that goes through
-- the ccai-portal-account edge function, which checks for an admin, and the
-- ccai_portal_users table stays readable by admins only.
-- Portal clients have no staff row, so they still get nothing from these functions.
--
-- Needs 32. Replaces two functions (same names and arguments).
-- =============================================================================

BEGIN;

CREATE OR REPLACE FUNCTION public.ccai_portal_admin_client(p_client_id UUID)
RETURNS UUID
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
    SELECT c.id FROM public.clients c
     WHERE c.id = p_client_id AND c.platform = 'ccai' AND public.is_active_staff()
$$;

CREATE OR REPLACE FUNCTION public.ccai_portal_admin_overview()
RETURNS JSONB
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
    SELECT CASE WHEN NOT public.is_active_staff() THEN '[]'::JSONB ELSE coalesce((
        SELECT jsonb_agg(jsonb_build_object(
                   'user_id', u.id,
                   'username', u.username,
                   'is_active', u.is_active,
                   'must_change_password', u.must_change_password,
                   'last_login_at', u.last_login_at,
                   'created_at', u.created_at,
                   'client_id', c.id,
                   'client_name', c.name,
                   'party_code', c.party_code,
                   'sites', (SELECT count(*) FROM public.client_sites s WHERE s.client_id = c.id AND s.platform = 'ccai'))
               ORDER BY lower(coalesce(c.name, u.username)))
          FROM public.ccai_portal_users u
          LEFT JOIN public.clients c ON c.id = u.client_id), '[]'::JSONB) END
$$;

REVOKE ALL ON FUNCTION public.ccai_portal_admin_client(UUID) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.ccai_portal_admin_overview() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.ccai_portal_admin_overview() TO authenticated;

COMMIT;
