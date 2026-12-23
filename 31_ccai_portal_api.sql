-- =============================================================================
-- 31. CCAI client portal: the ONLY way a portal client reads data (step 4)
--
-- Portal clients cannot read any table directly (row-level security, staff only).
-- They call these functions, which:
--   * find the caller by auth.uid() in ccai_portal_users,
--   * require the login to be active (and, except for "me", the password changed),
--   * always filter by that login's client_id AND platform 'ccai',
--   * return only material fields: product, unit, quantity, bill no., date.
--     Never rates, amounts, payments, balances, staff names or other clients.
--
--   ccai_portal_me()                      who am I (username, client name, party code,
--                                          must_change_password); records last login
--   ccai_portal_mark_password_changed()   after the client set their own password
--   ccai_portal_sites()                   my sites + "General" (bills without a site)
--   ccai_portal_site_lines(site_id)       material lines of one site (NULL = General),
--                                          estimates and returns, each with bill + date
--   ccai_portal_site_selection(site_id)   selection sheet rows of one site
--
-- Needs 29 and 30. Additive only. Run in the Supabase SQL editor.
-- =============================================================================

BEGIN;

-- dd-mm-yyyy / dd/mm/yyyy / yyyy-mm-dd text -> date (NULL if unreadable). Never fails.
CREATE OR REPLACE FUNCTION public.ccai_portal_date(p TEXT)
RETURNS DATE
LANGUAGE plpgsql
IMMUTABLE
AS $$
BEGIN
    IF p ~ '^\d{4}-\d{2}-\d{2}' THEN RETURN substring(p FROM 1 FOR 10)::DATE; END IF;
    IF p ~ '^\d{1,2}[-/]\d{1,2}[-/]\d{4}' THEN RETURN to_date(replace(substring(p FROM 1 FOR 10), '/', '-'), 'DD-MM-YYYY'); END IF;
    RETURN NULL;
EXCEPTION WHEN OTHERS THEN
    RETURN NULL;
END;
$$;

-- Text -> number, 0 if empty or not a number. Never fails.
CREATE OR REPLACE FUNCTION public.ccai_portal_num(p TEXT)
RETURNS NUMERIC
LANGUAGE sql
IMMUTABLE
AS $$
    SELECT CASE WHEN btrim(coalesce(p, '')) ~ '^-?\d+(\.\d+)?$' THEN btrim(p)::NUMERIC ELSE 0 END
$$;

-- The caller's client, or NULL. Internal: not callable from the app.
CREATE OR REPLACE FUNCTION public.ccai_portal_client(p_require_password_changed BOOLEAN DEFAULT true)
RETURNS UUID
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
    SELECT client_id
      FROM public.ccai_portal_users
     WHERE id = auth.uid()
       AND is_active
       AND client_id IS NOT NULL
       AND (NOT p_require_password_changed OR NOT must_change_password)
$$;

CREATE OR REPLACE FUNCTION public.ccai_portal_me()
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v JSONB;
BEGIN
    SELECT jsonb_build_object(
               'username', u.username,
               'client_name', c.name,
               'party_code', c.party_code,
               'must_change_password', u.must_change_password)
      INTO v
      FROM public.ccai_portal_users u
      JOIN public.clients c ON c.id = u.client_id
     WHERE u.id = auth.uid() AND u.is_active;
    IF v IS NULL THEN RETURN NULL; END IF;
    UPDATE public.ccai_portal_users SET last_login_at = now() WHERE id = auth.uid();
    RETURN v;
END;
$$;

CREATE OR REPLACE FUNCTION public.ccai_portal_mark_password_changed()
RETURNS VOID
LANGUAGE sql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
    UPDATE public.ccai_portal_users SET must_change_password = false
     WHERE id = auth.uid() AND is_active;
$$;

CREATE OR REPLACE FUNCTION public.ccai_portal_sites()
RETURNS JSONB
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_client UUID := public.ccai_portal_client();
BEGIN
    IF v_client IS NULL THEN RETURN '[]'::JSONB; END IF;
    RETURN coalesce((
        SELECT jsonb_agg(x ORDER BY x->>'last_date' DESC NULLS LAST, x->>'site_name')
          FROM (
            SELECT jsonb_build_object(
                       'site_id', e.site_id,
                       'site_name', coalesce(s.site_name, 'General'),
                       'site_code', s.site_code,
                       'last_date', max(public.ccai_portal_date(e.bill_date)) FILTER (WHERE e.type = 'ESTIMATE'),
                       'bills', count(*) FILTER (WHERE e.type = 'ESTIMATE'),
                       'returns', count(*) FILTER (WHERE e.type = 'RETURN')) AS x
              FROM public.estimates e
              LEFT JOIN public.client_sites s ON s.id = e.site_id AND s.client_id = v_client
             WHERE e.client_id = v_client
               AND e.platform = 'ccai'
               AND e.type IN ('ESTIMATE', 'RETURN')
             GROUP BY e.site_id, s.site_name, s.site_code
          ) t), '[]'::JSONB);
END;
$$;

CREATE OR REPLACE FUNCTION public.ccai_portal_site_lines(p_site_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_client UUID := public.ccai_portal_client();
BEGIN
    IF v_client IS NULL THEN RETURN '[]'::JSONB; END IF;
    -- A site id that is not this client's returns nothing.
    IF p_site_id IS NOT NULL AND NOT EXISTS (
        SELECT 1 FROM public.client_sites WHERE id = p_site_id AND client_id = v_client) THEN
        RETURN '[]'::JSONB;
    END IF;
    RETURN coalesce((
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
         WHERE e.client_id = v_client
           AND e.platform = 'ccai'
           AND e.type IN ('ESTIMATE', 'RETURN')
           AND e.site_id IS NOT DISTINCT FROM p_site_id), '[]'::JSONB);
END;
$$;

CREATE OR REPLACE FUNCTION public.ccai_portal_site_selection(p_site_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_client UUID := public.ccai_portal_client();
    v_rows JSONB;
BEGIN
    IF v_client IS NULL OR p_site_id IS NULL THEN RETURN '[]'::JSONB; END IF;
    SELECT details -> 'selectionSheetTable' INTO v_rows
      FROM public.client_sites WHERE id = p_site_id AND client_id = v_client;
    IF v_rows IS NULL OR jsonb_typeof(v_rows) <> 'array' THEN RETURN '[]'::JSONB; END IF;
    -- Only these four fields; empty rows dropped.
    RETURN coalesce((
        SELECT jsonb_agg(jsonb_build_object(
                   'room', coalesce(r->>'roomType', ''),
                   'code', coalesce(r->>'sheetCode', ''),
                   'remark', coalesce(r->>'remark', ''),
                   'qty', coalesce(r->>'qty', '')))
          FROM jsonb_array_elements(v_rows) AS r
         WHERE coalesce(r->>'roomType', '') <> '' OR coalesce(r->>'sheetCode', '') <> ''
            OR coalesce(r->>'remark', '') <> '' OR coalesce(r->>'qty', '') <> ''), '[]'::JSONB);
END;
$$;

REVOKE ALL ON FUNCTION public.ccai_portal_client(BOOLEAN) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.ccai_portal_me() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.ccai_portal_mark_password_changed() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.ccai_portal_sites() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.ccai_portal_site_lines(UUID) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.ccai_portal_site_selection(UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.ccai_portal_me() TO authenticated;
GRANT EXECUTE ON FUNCTION public.ccai_portal_mark_password_changed() TO authenticated;
GRANT EXECUTE ON FUNCTION public.ccai_portal_sites() TO authenticated;
GRANT EXECUTE ON FUNCTION public.ccai_portal_site_lines(UUID) TO authenticated;
GRANT EXECUTE ON FUNCTION public.ccai_portal_site_selection(UUID) TO authenticated;

COMMIT;
