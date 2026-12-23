-- =============================================================================
-- 30. Link bills to sites (CCAI client portal, step 3)
--
-- Only for clients that HAVE a portal login (ccai_portal_users). For every other
-- client nothing happens: no sites are created and no bill is touched.
--
--   estimates.site_id          the site (client_sites.id) a bill belongs to.
--                              estimates.site_name stays the printed text.
--   client_sites.site_code     automatic code, e.g. VI-BA-01, set once, never typed.
--   norm_site_name(text)       UPPERCASE, trimmed, single spaces: "Bunglow  andheri " ->
--                              "BUNGLOW ANDHERI". Sites match on this.
--   link_estimate_site(id)     staff: link one bill to its client's site (creates the site
--                              if the client has none with that name). Called by the app
--                              after a bill is saved. Two staff saving at once cannot
--                              create twin sites (per client + name lock).
--   backfill_client_sites(id)  admins: link all existing bills of one client.
--
-- Additive: new nullable columns, new functions. Run in the Supabase SQL editor.
-- =============================================================================

BEGIN;

ALTER TABLE public.estimates
    ADD COLUMN IF NOT EXISTS site_id UUID REFERENCES public.client_sites(id) ON DELETE SET NULL;
CREATE INDEX IF NOT EXISTS estimates_site_id_idx ON public.estimates (site_id);

ALTER TABLE public.client_sites
    ADD COLUMN IF NOT EXISTS site_code TEXT;
CREATE UNIQUE INDEX IF NOT EXISTS client_sites_site_code_idx
    ON public.client_sites (platform, site_code) WHERE site_code IS NOT NULL;

CREATE OR REPLACE FUNCTION public.norm_site_name(p TEXT)
RETURNS TEXT
LANGUAGE sql
IMMUTABLE
AS $$
    SELECT upper(regexp_replace(btrim(coalesce(p, '')), '\s+', ' ', 'g'))
$$;

CREATE INDEX IF NOT EXISTS client_sites_client_norm_idx
    ON public.client_sites (platform, client_id, public.norm_site_name(site_name));

-- Code = client part (party code, else initials) - site initials - 2-digit number.
CREATE OR REPLACE FUNCTION public.make_site_code(p_platform TEXT, p_client_id UUID, p_site_name TEXT)
RETURNS TEXT
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_client TEXT;
    v_site TEXT;
    v_words TEXT[];
    v_code TEXT;
    v_n INT := 1;
BEGIN
    SELECT upper(regexp_replace(coalesce(nullif(btrim(c.party_code), ''),
               (SELECT string_agg(left(w, 1), '') FROM unnest(regexp_split_to_array(btrim(c.name), '\s+')) AS w)), '[^A-Za-z0-9]', '', 'g'))
      INTO v_client
      FROM public.clients c WHERE c.id = p_client_id;
    v_client := left(coalesce(nullif(v_client, ''), 'CL'), 6);

    v_words := regexp_split_to_array(regexp_replace(public.norm_site_name(p_site_name), '[^A-Z0-9 ]', '', 'g'), '\s+');
    IF coalesce(array_length(v_words, 1), 0) <= 1 THEN
        v_site := left(coalesce(v_words[1], ''), 4);
    ELSE
        SELECT left(string_agg(left(w, 1), ''), 4) INTO v_site FROM unnest(v_words) AS w WHERE w <> '';
    END IF;
    v_site := coalesce(nullif(v_site, ''), 'S');

    LOOP
        v_code := v_client || '-' || v_site || '-' || lpad(v_n::TEXT, 2, '0');
        EXIT WHEN NOT EXISTS (SELECT 1 FROM public.client_sites WHERE platform = p_platform AND site_code = v_code);
        v_n := v_n + 1;
    END LOOP;
    RETURN v_code;
END;
$$;

CREATE OR REPLACE FUNCTION public.link_estimate_site(p_estimate_id UUID)
RETURNS UUID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_client UUID;
    v_platform TEXT;
    v_name TEXT;
    v_site UUID;
    v_code TEXT;
BEGIN
    IF public.is_active_staff() IS DISTINCT FROM TRUE THEN
        RAISE EXCEPTION 'Active staff access required';
    END IF;

    SELECT client_id, platform, public.norm_site_name(site_name)
      INTO v_client, v_platform, v_name
      FROM public.estimates WHERE id = p_estimate_id;
    IF NOT FOUND THEN RETURN NULL; END IF;

    -- Only clients with a portal login get linked; everyone else is left alone.
    IF v_client IS NULL OR NOT EXISTS (SELECT 1 FROM public.ccai_portal_users WHERE client_id = v_client) THEN
        RETURN NULL;
    END IF;

    IF v_name = '' THEN
        UPDATE public.estimates SET site_id = NULL WHERE id = p_estimate_id AND site_id IS NOT NULL;
        RETURN NULL;
    END IF;

    -- One site per client + name, even if two staff save at the same moment.
    PERFORM pg_advisory_xact_lock(hashtext('site:' || v_platform || ':' || v_client::TEXT || ':' || v_name));

    SELECT id, site_code INTO v_site, v_code
      FROM public.client_sites
     WHERE platform = v_platform AND client_id = v_client AND public.norm_site_name(site_name) = v_name
     ORDER BY created_at, id
     LIMIT 1;

    -- A site saved earlier for this client by NAME only (client_id empty): adopt it.
    IF v_site IS NULL THEN
        SELECT s.id, s.site_code INTO v_site, v_code
          FROM public.client_sites s
         WHERE s.platform = v_platform AND s.client_id IS NULL
           AND public.norm_site_name(s.site_name) = v_name
           AND public.norm_site_name(s.client_name) = (SELECT public.norm_site_name(name) FROM public.clients WHERE id = v_client)
         ORDER BY s.created_at, s.id
         LIMIT 1;
        IF v_site IS NOT NULL THEN
            UPDATE public.client_sites SET client_id = v_client WHERE id = v_site;
        END IF;
    END IF;

    IF v_site IS NULL THEN
        INSERT INTO public.client_sites (client_id, client_name, platform, site_name, status)
        VALUES (v_client, (SELECT name FROM public.clients WHERE id = v_client), v_platform, v_name, 'ONGOING')
        RETURNING id INTO v_site;
    END IF;

    IF v_code IS NULL THEN
        UPDATE public.client_sites SET site_code = public.make_site_code(v_platform, v_client, v_name) WHERE id = v_site;
    END IF;

    UPDATE public.estimates SET site_id = v_site WHERE id = p_estimate_id AND site_id IS DISTINCT FROM v_site;
    RETURN v_site;
END;
$$;

CREATE OR REPLACE FUNCTION public.backfill_client_sites(p_client_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_id UUID;
    v_linked INT := 0;
    v_no_site INT := 0;
BEGIN
    IF public.is_admin() IS DISTINCT FROM TRUE THEN
        RAISE EXCEPTION 'Only an admin can link old bills.';
    END IF;
    FOR v_id IN SELECT id FROM public.estimates WHERE client_id = p_client_id LOOP
        IF public.link_estimate_site(v_id) IS NULL THEN v_no_site := v_no_site + 1; ELSE v_linked := v_linked + 1; END IF;
    END LOOP;
    RETURN jsonb_build_object(
        'linked', v_linked,
        'no_site', v_no_site,
        'sites', (SELECT count(*) FROM public.client_sites WHERE client_id = p_client_id)
    );
END;
$$;

-- Staff: does this client have a portal login? (Create Estimate then suggests only the
-- client's own sites.) Staff cannot read ccai_portal_users itself, only this yes/no.
CREATE OR REPLACE FUNCTION public.client_has_portal(p_client_id UUID)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
    SELECT public.is_active_staff() IS TRUE
       AND EXISTS (SELECT 1 FROM public.ccai_portal_users WHERE client_id = p_client_id)
$$;

REVOKE ALL ON FUNCTION public.client_has_portal(UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.client_has_portal(UUID) TO authenticated;

REVOKE ALL ON FUNCTION public.make_site_code(TEXT, UUID, TEXT) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.link_estimate_site(UUID) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.backfill_client_sites(UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.link_estimate_site(UUID) TO authenticated;
GRANT EXECUTE ON FUNCTION public.backfill_client_sites(UUID) TO authenticated;

COMMIT;
