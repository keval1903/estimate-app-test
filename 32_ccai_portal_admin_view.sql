-- =============================================================================
-- 32. CCAI client portal: admin view of a client's sites (same data the client sees)
--
-- The portal functions from 31 now call three internal functions that take a client id.
-- The client-facing functions still get that id ONLY from the login (auth.uid()), so a
-- client can never pass in someone else's id. The new admin functions take a client id,
-- but answer only an active admin, and only for a CCAI client.
--
--   ccai_portal_admin_sites(client_id)                  sites of any CCAI client (admin)
--   ccai_portal_admin_site_lines(client_id, site_id)    material lines of one site (admin)
--   ccai_portal_admin_site_selection(client_id, site_id) selection sheet of one site (admin)
--   ccai_portal_admin_overview()                        all portal logins with client + site count
--
-- Same output as ccai_portal_sites / _site_lines / _site_selection.
-- Needs 29, 30 and 31. Additive only (same names and arguments for the 31 functions).
-- =============================================================================

BEGIN;

-- ---- Internal: everything is filtered by p_client, platform 'ccai' ----
CREATE OR REPLACE FUNCTION public.ccai_portal_sites_for(p_client UUID)
RETURNS JSONB
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
    SELECT coalesce((
        SELECT jsonb_agg(x ORDER BY x->>'last_date' DESC NULLS LAST, x->>'site_name')
          FROM (
            SELECT jsonb_build_object(
                       'site_id', s.id,
                       'site_name', coalesce(s.site_name, 'General'),
                       'site_code', s.site_code,
                       'last_date', max(public.ccai_portal_date(e.bill_date)) FILTER (WHERE e.type = 'ESTIMATE'),
                       'bills', count(*) FILTER (WHERE e.type = 'ESTIMATE'),
                       'returns', count(*) FILTER (WHERE e.type = 'RETURN')) AS x
              FROM public.estimates e
              -- A site of another client is never shown: its bills fall under "General".
              LEFT JOIN public.client_sites s ON s.id = e.site_id AND s.client_id = p_client
             WHERE p_client IS NOT NULL
               AND e.client_id = p_client
               AND e.platform = 'ccai'
               AND e.type IN ('ESTIMATE', 'RETURN')
             GROUP BY s.id, s.site_name, s.site_code
          ) t), '[]'::JSONB)
$$;

CREATE OR REPLACE FUNCTION public.ccai_portal_site_lines_for(p_client UUID, p_site_id UUID)
RETURNS JSONB
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
    SELECT coalesce((
        SELECT jsonb_agg(jsonb_build_object(
                   'kind', e.type,
                   'bill_number', e.bill_number,
                   'bill_date', public.ccai_portal_date(e.bill_date),
                   'product', i.product_name_snapshot,
                   'unit', CASE WHEN i.calculation_type_snapshot IN ('SQFT', 'INCH', 'FEET') THEN 'Nos.' ELSE coalesce(i.unit_snapshot, '') END,
                   'qty', public.ccai_portal_num(CASE WHEN i.calculation_type_snapshot IN ('SQFT', 'INCH', 'FEET')
                                                      THEN i.nos::TEXT ELSE i.quantity::TEXT END))
               ORDER BY public.ccai_portal_date(e.bill_date), e.bill_number, i.serial_number)
          FROM public.estimates e
          JOIN public.estimate_items i ON i.estimate_id = e.id
          LEFT JOIN public.client_sites s ON s.id = e.site_id AND s.client_id = p_client
         WHERE p_client IS NOT NULL
           AND e.client_id = p_client
           AND e.platform = 'ccai'
           AND e.type IN ('ESTIMATE', 'RETURN')
           -- p_site_id NULL = "General": no site, or a site that is not this client's.
           AND s.id IS NOT DISTINCT FROM p_site_id
           AND (p_site_id IS NULL OR EXISTS (
                 SELECT 1 FROM public.client_sites c WHERE c.id = p_site_id AND c.client_id = p_client))), '[]'::JSONB)
$$;

CREATE OR REPLACE FUNCTION public.ccai_portal_site_selection_for(p_client UUID, p_site_id UUID)
RETURNS JSONB
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
    SELECT coalesce((
        SELECT jsonb_agg(jsonb_build_object(
                   'room', coalesce(r->>'roomType', ''),
                   'code', coalesce(r->>'sheetCode', ''),
                   'remark', coalesce(r->>'remark', ''),
                   'qty', coalesce(r->>'qty', '')))
          FROM public.client_sites c
          CROSS JOIN LATERAL jsonb_array_elements(
                 CASE WHEN jsonb_typeof(c.details -> 'selectionSheetTable') = 'array'
                      THEN c.details -> 'selectionSheetTable' ELSE '[]'::JSONB END) AS r
         WHERE p_client IS NOT NULL AND p_site_id IS NOT NULL
           AND c.id = p_site_id AND c.client_id = p_client
           AND (coalesce(r->>'roomType', '') <> '' OR coalesce(r->>'sheetCode', '') <> ''
                OR coalesce(r->>'remark', '') <> '' OR coalesce(r->>'qty', '') <> '')), '[]'::JSONB)
$$;

-- ---- Client-facing (same names as 31): client comes ONLY from the login ----
CREATE OR REPLACE FUNCTION public.ccai_portal_sites()
RETURNS JSONB LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp
AS $$ SELECT public.ccai_portal_sites_for(public.ccai_portal_client()) $$;

CREATE OR REPLACE FUNCTION public.ccai_portal_site_lines(p_site_id UUID)
RETURNS JSONB LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp
AS $$ SELECT public.ccai_portal_site_lines_for(public.ccai_portal_client(), p_site_id) $$;

CREATE OR REPLACE FUNCTION public.ccai_portal_site_selection(p_site_id UUID)
RETURNS JSONB LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp
AS $$ SELECT public.ccai_portal_site_selection_for(public.ccai_portal_client(), p_site_id) $$;

-- ---- Admin: any CCAI client, admins only (anyone else gets NULL = nothing) ----
CREATE OR REPLACE FUNCTION public.ccai_portal_admin_client(p_client_id UUID)
RETURNS UUID
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
    SELECT c.id FROM public.clients c
     WHERE c.id = p_client_id AND c.platform = 'ccai' AND public.is_admin()
$$;

CREATE OR REPLACE FUNCTION public.ccai_portal_admin_sites(p_client_id UUID)
RETURNS JSONB LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp
AS $$ SELECT public.ccai_portal_sites_for(public.ccai_portal_admin_client(p_client_id)) $$;

CREATE OR REPLACE FUNCTION public.ccai_portal_admin_site_lines(p_client_id UUID, p_site_id UUID)
RETURNS JSONB LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp
AS $$ SELECT public.ccai_portal_site_lines_for(public.ccai_portal_admin_client(p_client_id), p_site_id) $$;

CREATE OR REPLACE FUNCTION public.ccai_portal_admin_site_selection(p_client_id UUID, p_site_id UUID)
RETURNS JSONB LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp
AS $$ SELECT public.ccai_portal_site_selection_for(public.ccai_portal_admin_client(p_client_id), p_site_id) $$;

-- All portal logins for the admin page (no passwords; those live only in Supabase Auth).
CREATE OR REPLACE FUNCTION public.ccai_portal_admin_overview()
RETURNS JSONB
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
    SELECT CASE WHEN NOT public.is_admin() THEN '[]'::JSONB ELSE coalesce((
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

-- Internal functions: nobody calls them directly.
REVOKE ALL ON FUNCTION public.ccai_portal_sites_for(UUID) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.ccai_portal_site_lines_for(UUID, UUID) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.ccai_portal_site_selection_for(UUID, UUID) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.ccai_portal_admin_client(UUID) FROM PUBLIC, anon, authenticated;

REVOKE ALL ON FUNCTION public.ccai_portal_sites() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.ccai_portal_site_lines(UUID) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.ccai_portal_site_selection(UUID) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.ccai_portal_admin_sites(UUID) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.ccai_portal_admin_site_lines(UUID, UUID) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.ccai_portal_admin_site_selection(UUID, UUID) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.ccai_portal_admin_overview() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.ccai_portal_sites() TO authenticated;
GRANT EXECUTE ON FUNCTION public.ccai_portal_site_lines(UUID) TO authenticated;
GRANT EXECUTE ON FUNCTION public.ccai_portal_site_selection(UUID) TO authenticated;
GRANT EXECUTE ON FUNCTION public.ccai_portal_admin_sites(UUID) TO authenticated;
GRANT EXECUTE ON FUNCTION public.ccai_portal_admin_site_lines(UUID, UUID) TO authenticated;
GRANT EXECUTE ON FUNCTION public.ccai_portal_admin_site_selection(UUID, UUID) TO authenticated;
GRANT EXECUTE ON FUNCTION public.ccai_portal_admin_overview() TO authenticated;

COMMIT;
