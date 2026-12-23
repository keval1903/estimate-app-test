-- =============================================================================
-- 28. Security fixes from the access check (scripts/check-portal-rls.mjs)
--
-- 1. catalogue / catalogue_items: were open to ANY logged-in user (read, change, delete),
--    including Laminea Code Finder customers. Now: active staff only (same rule as bills).
-- 2. Storage bucket selection_images: anyone (even logged out) could list all files, and
--    any logged-in user could upload or delete. Now: only active staff can list, upload
--    and delete. The bucket stays public, so existing image links (selection sheets,
--    PDFs) keep working for everyone who has the link.
--
-- Nothing else changes. Billing tables and Code Finder are not touched.
-- Run this in the Supabase SQL editor.
-- =============================================================================

BEGIN;

-- ---- 1. Catalogue ----
ALTER TABLE public.catalogue ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.catalogue_items ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Enable all for authenticated users on catalogue" ON public.catalogue;
DROP POLICY IF EXISTS "Staff full access to catalogue" ON public.catalogue;
CREATE POLICY "Staff full access to catalogue"
    ON public.catalogue
    FOR ALL
    TO authenticated
    USING (public.is_active_staff())
    WITH CHECK (public.is_active_staff());

DROP POLICY IF EXISTS "Enable all for authenticated users on catalogue_items" ON public.catalogue_items;
DROP POLICY IF EXISTS "Staff full access to catalogue_items" ON public.catalogue_items;
CREATE POLICY "Staff full access to catalogue_items"
    ON public.catalogue_items
    FOR ALL
    TO authenticated
    USING (public.is_active_staff())
    WITH CHECK (public.is_active_staff());

-- ---- 2. Selection images storage ----
DROP POLICY IF EXISTS "Public Access" ON storage.objects;
DROP POLICY IF EXISTS "Allow Uploads" ON storage.objects;
DROP POLICY IF EXISTS "Allow Deletions" ON storage.objects;
DROP POLICY IF EXISTS "Staff can list selection images" ON storage.objects;
DROP POLICY IF EXISTS "Staff can upload selection images" ON storage.objects;
DROP POLICY IF EXISTS "Staff can delete selection images" ON storage.objects;

-- Listing (and deleting, which needs it) is staff only. Public image links do not use
-- this policy: the bucket is public, so /object/public/... URLs keep working.
CREATE POLICY "Staff can list selection images"
    ON storage.objects
    FOR SELECT
    TO authenticated
    USING (bucket_id = 'selection_images' AND public.is_active_staff());

CREATE POLICY "Staff can upload selection images"
    ON storage.objects
    FOR INSERT
    TO authenticated
    WITH CHECK (bucket_id = 'selection_images' AND public.is_active_staff());

CREATE POLICY "Staff can delete selection images"
    ON storage.objects
    FOR DELETE
    TO authenticated
    USING (bucket_id = 'selection_images' AND public.is_active_staff());

COMMIT;
