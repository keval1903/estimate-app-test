

-- ==========================================
-- FILE: 00_full_database_schema.sql
-- ==========================================

-- =============================================================================
-- File: supabase_setup.sql
-- =============================================================================
-- ============================================================
-- ESTIMATE APP - SUPABASE DATABASE SETUP
-- Run this entire script in Supabase SQL Editor
-- ============================================================

-- 1. PRODUCTS TABLE
CREATE TABLE IF NOT EXISTS products (
  id UUID DEFAULT gen_random_uuid() PRIMARY KEY,
  product_name TEXT NOT NULL,
  length NUMERIC(10,2),
  width NUMERIC(10,2),
  unit TEXT NOT NULL DEFAULT 'Nos.',
  rate NUMERIC(12,2) NOT NULL DEFAULT 0,
  calculation_type TEXT NOT NULL DEFAULT 'QUANTITY',
  has_stock BOOLEAN DEFAULT FALSE,
  stock NUMERIC(12,2) DEFAULT 0,
  min_stock NUMERIC(12,2) DEFAULT 5,
  created_at TIMESTAMPTZ DEFAULT NOW(),
  updated_at TIMESTAMPTZ DEFAULT NOW()
);

-- Migration for existing database:
ALTER TABLE products ADD COLUMN IF NOT EXISTS min_stock NUMERIC(12,2) DEFAULT 5;
ALTER TABLE products ADD COLUMN IF NOT EXISTS has_remark BOOLEAN DEFAULT FALSE;
ALTER TABLE products ADD COLUMN IF NOT EXISTS has_discount BOOLEAN DEFAULT FALSE;
ALTER TABLE products ADD COLUMN IF NOT EXISTS keyword VARCHAR(255);

-- Update check constraint to allow FEET
ALTER TABLE products DROP CONSTRAINT IF EXISTS products_calculation_type_check;
ALTER TABLE products ADD CONSTRAINT products_calculation_type_check CHECK (calculation_type IN ('QUANTITY', 'SQFT', 'INCH', 'FEET'));
-- 2. SITES TABLE (for site name autocomplete)
CREATE TABLE IF NOT EXISTS sites (
    id UUID DEFAULT gen_random_uuid() PRIMARY KEY,
    site_name TEXT NOT NULL UNIQUE,
    platform TEXT NOT NULL DEFAULT 'ccai' CHECK (platform IN ('ccai', 'dc', 'laminea', 'phs')),
    created_at TIMESTAMPTZ DEFAULT NOW()
  );

-- 3. BILL NUMBER SEQUENCE (safe atomic increment)
CREATE SEQUENCE IF NOT EXISTS bill_number_seq START WITH 1;

-- 4. ESTIMATES TABLE
CREATE TABLE IF NOT EXISTS estimates (
  id UUID DEFAULT gen_random_uuid() PRIMARY KEY,
  bill_number INTEGER NOT NULL UNIQUE,
  bill_date TEXT NOT NULL,
  transport TEXT,
  client_name TEXT,
  client_mobile TEXT,
  prepared_by TEXT,
  site_name TEXT,
  type TEXT NOT NULL DEFAULT 'ESTIMATE',
  total_nos NUMERIC(12,2) DEFAULT 0,
  total_quantity NUMERIC(12,2) DEFAULT 0,
  grand_total NUMERIC(12,2) DEFAULT 0,
  created_at TIMESTAMPTZ DEFAULT NOW(),
  updated_at TIMESTAMPTZ DEFAULT NOW()
);

-- Migration for existing database:
ALTER TABLE estimates ADD COLUMN IF NOT EXISTS type TEXT NOT NULL DEFAULT 'ESTIMATE';
ALTER TABLE estimates ADD COLUMN IF NOT EXISTS client_name TEXT;
ALTER TABLE estimates ADD COLUMN IF NOT EXISTS client_mobile TEXT;
ALTER TABLE estimates ADD COLUMN IF NOT EXISTS prepared_by TEXT;

-- Update CHECK constraints to allow 'INCH' calculation type
ALTER TABLE products DROP CONSTRAINT IF EXISTS products_calculation_type_check;
ALTER TABLE products ADD CONSTRAINT products_calculation_type_check CHECK (calculation_type IN ('SQFT', 'INCH', 'QUANTITY'));

ALTER TABLE estimate_items DROP CONSTRAINT IF EXISTS estimate_items_calculation_type_snapshot_check;
ALTER TABLE estimate_items ADD CONSTRAINT estimate_items_calculation_type_snapshot_check CHECK (calculation_type_snapshot IN ('SQFT', 'INCH', 'QUANTITY'));

-- 5. ESTIMATE ITEMS TABLE (snapshots of product at time of estimate)
CREATE TABLE IF NOT EXISTS estimate_items (
  id UUID DEFAULT gen_random_uuid() PRIMARY KEY,
  estimate_id UUID NOT NULL REFERENCES estimates(id) ON DELETE CASCADE,
  serial_number INTEGER NOT NULL,
  product_id UUID REFERENCES products(id) ON DELETE SET NULL,
  product_name_snapshot TEXT NOT NULL,
  length_snapshot NUMERIC(10,2),
  width_snapshot NUMERIC(10,2),
  nos NUMERIC(12,2),
  quantity NUMERIC(12,2),
  unit_snapshot TEXT,
  rate NUMERIC(12,2) NOT NULL,
  calculation_type_snapshot TEXT NOT NULL DEFAULT 'QUANTITY',
  amount NUMERIC(12,2) NOT NULL DEFAULT 0,
  remark TEXT,
  created_at TIMESTAMPTZ DEFAULT NOW()
);

-- Migration for existing database:
ALTER TABLE estimate_items ADD COLUMN IF NOT EXISTS remark TEXT;
ALTER TABLE estimate_items ADD COLUMN IF NOT EXISTS discount_percent NUMERIC(5,2) DEFAULT 0;

-- Update check constraint to allow FEET
ALTER TABLE estimate_items DROP CONSTRAINT IF EXISTS estimate_items_calculation_type_snapshot_check;
ALTER TABLE estimate_items ADD CONSTRAINT estimate_items_calculation_type_snapshot_check CHECK (calculation_type_snapshot IN ('QUANTITY', 'SQFT', 'INCH', 'FEET'));

-- 6. SAFE BILL NUMBER FUNCTION (atomic, no duplicates)
CREATE OR REPLACE FUNCTION get_next_bill_number()
RETURNS INTEGER
LANGUAGE plpgsql
AS $$
DECLARE
  next_num INTEGER;
BEGIN
  SELECT NEXTVAL('bill_number_seq') INTO next_num;
  RETURN next_num;
END;
$$;

-- 7. SEED BILL SEQUENCE to start after any existing estimates
-- (If this is fresh, starts at 1. Change 290 below to start from a specific number)
SELECT SETVAL('bill_number_seq', 290);

-- 8. AUTO-UPDATE updated_at TRIGGER
CREATE OR REPLACE FUNCTION update_updated_at()
RETURNS TRIGGER LANGUAGE plpgsql AS $$
BEGIN
  NEW.updated_at = NOW();
  RETURN NEW;
END;
$$;

CREATE OR REPLACE TRIGGER products_updated_at
  BEFORE UPDATE ON products
  FOR EACH ROW EXECUTE FUNCTION update_updated_at();

CREATE OR REPLACE TRIGGER estimates_updated_at
  BEFORE UPDATE ON estimates
  FOR EACH ROW EXECUTE FUNCTION update_updated_at();

-- 9. DISABLE ROW LEVEL SECURITY (simple app, no auth needed)
ALTER TABLE products DISABLE ROW LEVEL SECURITY;
ALTER TABLE sites DISABLE ROW LEVEL SECURITY;
ALTER TABLE estimates DISABLE ROW LEVEL SECURITY;
ALTER TABLE estimate_items DISABLE ROW LEVEL SECURITY;

-- 10. SEED SAMPLE PRODUCTS (from your estimate image)
INSERT INTO products (product_name, length, width, unit, rate, calculation_type) VALUES
  ('C PLY 4 18 MM 7 x 4', 7, 4, 'Sq.Ft', 57.50, 'SQFT'),
  ('C PLY 4 12 MM 7 x 4', 7, 4, 'Sq.Ft', 48.00, 'SQFT'),
  ('25 MM BLOCK BOARD A GRADE CAL 7 x 4', 7, 4, 'Sq.Ft', 100.00, 'SQFT'),
  ('LAMINATE FABRIC 5027', NULL, NULL, 'Nos.', 460.00, 'QUANTITY'),
  ('FALCOFIX ULTRA MARINE', NULL, NULL, 'Nos.', 190.00, 'QUANTITY'),
  ('NAILS 14 X 1 3/4', NULL, NULL, 'Kg.', 130.00, 'QUANTITY'),
  ('NAILS 14 X 1 1/2', NULL, NULL, 'Kg.', 130.00, 'QUANTITY'),
  ('ABRO TAPE 40M ASIAN', NULL, NULL, 'Bundle', 190.00, 'QUANTITY')
ON CONFLICT DO NOTHING;

-- ============================================================
-- DONE! All tables, sequences, functions created successfully.
-- ============================================================


-- =============================================================================
-- File: rbac_migration.sql
-- =============================================================================
-- RBAC Migration Script
-- Run this in Supabase SQL Editor

-- 1. Create user_roles table
CREATE TABLE IF NOT EXISTS user_roles (
  id UUID PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,
  username TEXT NOT NULL,
  role TEXT NOT NULL DEFAULT 'STAFF' CHECK (role IN ('ADMIN', 'STAFF')),
  is_active BOOLEAN NOT NULL DEFAULT true,
  created_at TIMESTAMPTZ DEFAULT NOW()
);

-- 2. Create trigger to automatically add new auth users to user_roles
CREATE OR REPLACE FUNCTION public.handle_new_user()
RETURNS TRIGGER AS $$
BEGIN
  INSERT INTO public.user_roles (id, username, role, is_active)
  VALUES (
    NEW.id,
    SPLIT_PART(NEW.email, '@', 1), -- Extract username from username@estimateapp.local
    'STAFF',
    true
  );
  RETURN NEW;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;

-- Drop trigger if exists so we can recreate it
DROP TRIGGER IF EXISTS on_auth_user_created ON auth.users;

CREATE TRIGGER on_auth_user_created
  AFTER INSERT ON auth.users
  FOR EACH ROW EXECUTE FUNCTION public.handle_new_user();

-- 3. Disable RLS for user_roles so the client can query and update it easily
-- Note: In a production app with public signups, RLS should be enabled.
-- Since this is an internal business app, we disable RLS for simplicity.
ALTER TABLE user_roles DISABLE ROW LEVEL SECURITY;

-- 4. Set existing users to ADMIN (since the owner is the only one who has logged in so far)
-- We manually insert the existing auth.users into user_roles if they don't exist
INSERT INTO user_roles (id, username, role, is_active)
SELECT id, SPLIT_PART(email, '@', 1), 'ADMIN', true
FROM auth.users
ON CONFLICT (id) DO UPDATE SET role = 'ADMIN';

-- 5. RPC function to allow ADMINs to reset user passwords
CREATE EXTENSION IF NOT EXISTS pgcrypto;

CREATE OR REPLACE FUNCTION public.admin_reset_password(target_user_id UUID, new_password TEXT)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
BEGIN
  -- Verify caller is an ADMIN
  IF NOT EXISTS (
    SELECT 1 FROM public.user_roles 
    WHERE id = auth.uid() AND role = 'ADMIN'
  ) THEN
    RAISE EXCEPTION 'Unauthorized: Only admins can reset passwords';
  END IF;

  -- Update the password in auth.users
  UPDATE auth.users 
  SET encrypted_password = crypt(new_password, gen_salt('bf'))
  WHERE id = target_user_id;
END;
$$;


-- =============================================================================
-- File: single_session_migration.sql
-- =============================================================================
-- Add current_session_token and session_expires_at to user_roles
ALTER TABLE user_roles ADD COLUMN IF NOT EXISTS current_session_token TEXT;
ALTER TABLE user_roles ADD COLUMN IF NOT EXISTS session_expires_at TIMESTAMPTZ;


-- =============================================================================
-- File: gst_migration.sql
-- =============================================================================
-- GST Migration for Estimates Table
-- Run this script in your Supabase SQL Editor

ALTER TABLE estimates ADD COLUMN IF NOT EXISTS sub_total NUMERIC(12,2) DEFAULT 0;
ALTER TABLE estimates ADD COLUMN IF NOT EXISTS gst_percent NUMERIC(5,2) DEFAULT 0;
ALTER TABLE estimates ADD COLUMN IF NOT EXISTS gst_amount NUMERIC(12,2) DEFAULT 0;


-- =============================================================================
-- File: ledger_migration.sql
-- =============================================================================
-- ============================================================
-- ESTIMATE APP - CLIENT LEDGER SYSTEM UPDATE
-- Run this entire script in Supabase SQL Editor
-- ============================================================

-- Ensure the update function exists
CREATE OR REPLACE FUNCTION update_updated_at()
RETURNS TRIGGER LANGUAGE plpgsql AS $$
BEGIN
  NEW.updated_at = NOW();
  RETURN NEW;
END;
$$;

-- 1. CLIENTS TABLE
CREATE TABLE IF NOT EXISTS clients (
  id UUID DEFAULT gen_random_uuid() PRIMARY KEY,
  name TEXT NOT NULL UNIQUE,
  mobile TEXT,
  opening_balance NUMERIC(12,2) DEFAULT 0,
  created_at TIMESTAMPTZ DEFAULT NOW(),
  updated_at TIMESTAMPTZ DEFAULT NOW()
);

-- Auto-update updated_at for clients
CREATE OR REPLACE TRIGGER clients_updated_at
  BEFORE UPDATE ON clients
  FOR EACH ROW EXECUTE FUNCTION update_updated_at();

ALTER TABLE clients DISABLE ROW LEVEL SECURITY;

-- 2. PAYMENTS TABLE
CREATE TABLE IF NOT EXISTS payments (
  id UUID DEFAULT gen_random_uuid() PRIMARY KEY,
  client_id UUID NOT NULL REFERENCES clients(id) ON DELETE CASCADE,
  payment_date TEXT NOT NULL,
  amount NUMERIC(12,2) NOT NULL,
  payment_mode TEXT,
  reference_number TEXT,
  description TEXT,
  created_at TIMESTAMPTZ DEFAULT NOW()
);

ALTER TABLE payments DISABLE ROW LEVEL SECURITY;

-- 3. LINK ESTIMATES TO CLIENTS
ALTER TABLE estimates ADD COLUMN IF NOT EXISTS client_id UUID REFERENCES clients(id) ON DELETE SET NULL;

-- 4. MIGRATE EXISTING ESTIMATES (Auto-create clients based on existing names)
-- Insert unique client names from existing estimates (ignoring null/empty)
INSERT INTO clients (name, mobile)
SELECT DISTINCT TRIM(client_name), MAX(client_mobile)
FROM estimates
WHERE client_name IS NOT NULL AND TRIM(client_name) != ''
GROUP BY TRIM(client_name)
ON CONFLICT (name) DO NOTHING;

-- Update the client_id on all existing estimates
UPDATE estimates e
SET client_id = c.id
FROM clients c
WHERE TRIM(e.client_name) = c.name;

-- ============================================================
-- DONE! Ledger tables created and existing estimates linked.
-- ============================================================


-- =============================================================================
-- File: client_purchases_migration.sql
-- =============================================================================
-- ============================================================
-- ESTIMATE APP - PARTYWISE STOCK MIGRATION
-- Run this script in Supabase SQL Editor
-- ============================================================

CREATE TABLE IF NOT EXISTS client_purchases (
  id UUID DEFAULT gen_random_uuid() PRIMARY KEY,
  client_id UUID NOT NULL REFERENCES clients(id) ON DELETE CASCADE,
  product_id UUID REFERENCES products(id) ON DELETE SET NULL,
  product_name TEXT NOT NULL,
  quantity NUMERIC NOT NULL,
  unit TEXT,
  rate NUMERIC,
  amount NUMERIC,
  bill_number TEXT,
  bill_date TEXT,
  created_at TIMESTAMPTZ DEFAULT NOW()
);

-- Disable Row Level Security so the app can insert/read freely
ALTER TABLE client_purchases DISABLE ROW LEVEL SECURITY;

-- Optional: Create an index to speed up lookups by client_id
CREATE INDEX IF NOT EXISTS idx_client_purchases_client_id ON client_purchases(client_id);


-- =============================================================================
-- File: product_group_migration.sql
-- =============================================================================
-- ============================================================
-- ESTIMATE APP - PRODUCT GROUP MIGRATION
-- Run this script in Supabase SQL Editor
-- ============================================================

ALTER TABLE products ADD COLUMN IF NOT EXISTS product_group TEXT DEFAULT 'Uncategorized';


-- =============================================================================
-- File: delete_user_migration.sql
-- =============================================================================
-- Add RPC function to allow ADMINs to delete users
CREATE OR REPLACE FUNCTION public.admin_delete_user(target_user_id UUID)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
BEGIN
  -- Verify caller is an ADMIN
  IF NOT EXISTS (
    SELECT 1 FROM public.user_roles 
    WHERE id = auth.uid() AND role = 'ADMIN'
  ) THEN
    RAISE EXCEPTION 'Unauthorized: Only admins can delete users';
  END IF;

  -- Cannot delete yourself
  IF auth.uid() = target_user_id THEN
    RAISE EXCEPTION 'Cannot delete your own account';
  END IF;

  -- Delete the user from auth.users (this will cascade to user_roles)
  DELETE FROM auth.users WHERE id = target_user_id;
END;
$$;


-- =============================================================================
-- File: stock_history_migration.sql
-- =============================================================================
-- Add columns for decoupling from estimates table
ALTER TABLE stock_history
ADD COLUMN bill_number VARCHAR(255),
ADD COLUMN site_name VARCHAR(255);

-- Update the foreign key to SET NULL instead of CASCADE (if it exists)
-- This ensures that when an estimate is deleted, the stock history remains
ALTER TABLE stock_history
DROP CONSTRAINT IF EXISTS stock_history_estimate_id_fkey;

ALTER TABLE stock_history
ADD CONSTRAINT stock_history_estimate_id_fkey
FOREIGN KEY (estimate_id) REFERENCES estimates(id) ON DELETE SET NULL;


-- =============================================================================
-- File: selection_sheets_migration.sql
-- =============================================================================
-- ============================================================
-- ESTIMATE APP - SELECTION SHEETS MIGRATION
-- Run this script in Supabase SQL Editor
-- ============================================================

CREATE TABLE IF NOT EXISTS selection_sheets (
  id UUID DEFAULT gen_random_uuid() PRIMARY KEY,
  client_name TEXT NOT NULL,
  content TEXT NOT NULL,
  created_at TIMESTAMPTZ DEFAULT NOW(),
  updated_at TIMESTAMPTZ DEFAULT NOW()
);

-- Disable Row Level Security so the app can insert/read freely
ALTER TABLE selection_sheets DISABLE ROW LEVEL SECURITY;

-- Optional: Create an index to speed up lookups by client_name
CREATE INDEX IF NOT EXISTS idx_selection_sheets_client_name ON selection_sheets(client_name);

-- ============================================================
-- BUCKET SETUP (If Supabase allows doing this via SQL)
-- If this fails, you will need to manually create a public bucket
-- named 'selection_images' in the Supabase Dashboard -> Storage
-- ============================================================

INSERT INTO storage.buckets (id, name, public) 
VALUES ('selection_images', 'selection_images', true)
ON CONFLICT (id) DO NOTHING;

-- Allow public access to read images
CREATE POLICY "Public Access" 
ON storage.objects FOR SELECT 
USING (bucket_id = 'selection_images');

-- Allow ONLY authenticated users to insert images
CREATE POLICY "Allow Uploads" 
ON storage.objects FOR INSERT 
TO authenticated
WITH CHECK (bucket_id = 'selection_images');

-- Allow ONLY authenticated users to delete images
CREATE POLICY "Allow Deletions" 
ON storage.objects FOR DELETE 
TO authenticated 
USING (bucket_id = 'selection_images');


-- =============================================================================
-- File: client_sites_migration.sql
-- =============================================================================
-- Migration: Create client_sites table
CREATE TABLE IF NOT EXISTS client_sites (
  id UUID DEFAULT gen_random_uuid() PRIMARY KEY,
  client_id UUID REFERENCES clients(id) ON DELETE CASCADE,
  site_name TEXT NOT NULL,
  party_name TEXT,
  location TEXT,
  carpenter TEXT,
  carpenter_phone TEXT,
  start_date DATE,
  end_date DATE,
  status TEXT DEFAULT 'ACTIVE',
  details JSONB DEFAULT '{}'::jsonb,
  created_at TIMESTAMPTZ DEFAULT NOW(),
  updated_at TIMESTAMPTZ DEFAULT NOW()
);

-- Trigger to update updated_at automatically
CREATE OR REPLACE TRIGGER client_sites_updated_at
  BEFORE UPDATE ON client_sites
  FOR EACH ROW EXECUTE FUNCTION update_updated_at();

-- Disable RLS for simplicity as this app relies on client-side logic + basic Auth checks
ALTER TABLE client_sites DISABLE ROW LEVEL SECURITY;


-- =============================================================================
-- File: rls_migration.sql
-- =============================================================================
-- =============================================================================
-- CCAI ESTIMATE APP - RLS MIGRATION
-- Safely enable Row Level Security (RLS) across all tables
-- =============================================================================

-- 1. Create SECURITY DEFINER role-check functions
-- These run as the database owner (bypassing RLS) to prevent infinite recursion
-- when policies need to check a user's role in the user_roles table.

CREATE OR REPLACE FUNCTION public.is_active_staff()
RETURNS boolean
LANGUAGE sql
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT EXISTS (
    SELECT 1 FROM user_roles 
    WHERE id = auth.uid() 
      AND is_active = true
      AND session_expires_at > now()
  );
$$;

CREATE OR REPLACE FUNCTION public.is_admin()
RETURNS boolean
LANGUAGE sql
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT EXISTS (
    SELECT 1 FROM user_roles 
    WHERE id = auth.uid() 
      AND role = 'ADMIN' 
      AND is_active = true
      AND session_expires_at > now()
  );
$$;

CREATE OR REPLACE FUNCTION public.update_my_session_token(new_token text, expires_at timestamptz DEFAULT NULL)
RETURNS void
LANGUAGE sql
SECURITY DEFINER
SET search_path = public
AS $$
  UPDATE user_roles 
  SET current_session_token = new_token,
      session_expires_at = CASE 
        WHEN new_token IS NULL THEN NULL 
        ELSE COALESCE(expires_at, now() + interval '1 day') 
      END
  WHERE id = auth.uid();
$$;

-- 2. Enable RLS on all tables
ALTER TABLE user_roles ENABLE ROW LEVEL SECURITY;
ALTER TABLE products ENABLE ROW LEVEL SECURITY;
ALTER TABLE sites ENABLE ROW LEVEL SECURITY;
ALTER TABLE estimates ENABLE ROW LEVEL SECURITY;
ALTER TABLE estimate_items ENABLE ROW LEVEL SECURITY;
ALTER TABLE clients ENABLE ROW LEVEL SECURITY;
ALTER TABLE payments ENABLE ROW LEVEL SECURITY;
ALTER TABLE client_purchases ENABLE ROW LEVEL SECURITY;
ALTER TABLE stock_history ENABLE ROW LEVEL SECURITY;
ALTER TABLE selection_sheets ENABLE ROW LEVEL SECURITY;
ALTER TABLE client_sites ENABLE ROW LEVEL SECURITY;

-- 3. Drop existing policies to prevent conflicts (idempotent)
DO $$ 
DECLARE 
  t text;
BEGIN 
  FOR t IN SELECT tablename FROM pg_tables WHERE schemaname = 'public' LOOP
    EXECUTE format('DROP POLICY IF EXISTS "Allow active staff full access" ON %I', t);
    EXECUTE format('DROP POLICY IF EXISTS "Users can read own role" ON %I', t);
    EXECUTE format('DROP POLICY IF EXISTS "Admins can read all roles" ON %I', t);
    EXECUTE format('DROP POLICY IF EXISTS "Admins can update roles" ON %I', t);
    EXECUTE format('DROP POLICY IF EXISTS "Admins can delete roles" ON %I', t);
  END LOOP;
END $$;

-- 4. Apply Universal Business Policy to all business tables
-- This allows STAFF and ADMIN full CRUD access to all operational data
DO $$ 
DECLARE
  tables text[] := ARRAY[
    'products', 'sites', 'estimates', 'estimate_items', 'clients', 
    'payments', 'client_purchases', 'stock_history', 'selection_sheets', 
    'client_sites'
  ];
  t text;
BEGIN
  FOREACH t IN ARRAY tables
  LOOP
    EXECUTE format(
      'CREATE POLICY "Allow active staff full access" ON %I ' ||
      'FOR ALL TO authenticated ' ||
      'USING (public.is_active_staff()) ' ||
      'WITH CHECK (public.is_active_staff());',
      t
    );
  END LOOP;
END $$;

-- 5. Apply Specific Policies for user_roles table
-- STAFF can read their own role (so login works)
CREATE POLICY "Users can read own role" 
  ON user_roles 
  FOR SELECT 
  TO authenticated 
  USING (auth.uid() = id);

-- ADMIN can read all roles
CREATE POLICY "Admins can read all roles" 
  ON user_roles 
  FOR SELECT 
  TO authenticated 
  USING (public.is_admin());

-- ADMIN can update roles (activate/deactivate, change role)
CREATE POLICY "Admins can update roles" 
  ON user_roles 
  FOR UPDATE 
  TO authenticated 
  USING (public.is_admin());

-- ADMIN can delete roles
CREATE POLICY "Admins can delete roles" 
  ON user_roles 
  FOR DELETE 
  TO authenticated 
  USING (public.is_admin());

-- (Insert is handled by the handle_new_user trigger which runs as SECURITY DEFINER)

-- =============================================================================
-- Migration Complete
-- =============================================================================


-- ============================================================
-- ESTIMATE APP - CATALOGUE SETUP
-- Run this script in Supabase SQL Editor
-- ============================================================

-- 1. CATALOGUE ITEMS TABLE (for inventory dropdown)
CREATE TABLE IF NOT EXISTS catalogue_items (
  id UUID DEFAULT gen_random_uuid() PRIMARY KEY,
  item_name TEXT NOT NULL UNIQUE,
  created_at TIMESTAMPTZ DEFAULT NOW()
);

ALTER TABLE catalogue_items ENABLE ROW LEVEL SECURITY;
CREATE POLICY "Enable all for authenticated users on catalogue_items" 
  ON catalogue_items FOR ALL TO authenticated 
  USING (true) WITH CHECK (true);

-- 2. CATALOGUE TABLE (for lent items)
CREATE TABLE IF NOT EXISTS catalogue (
  id UUID DEFAULT gen_random_uuid() PRIMARY KEY,
  lent_date DATE NOT NULL,
  client_name TEXT NOT NULL,
  location TEXT,
  inventory_item TEXT NOT NULL,
  quantity NUMERIC(12,2) DEFAULT 1,
  mobile TEXT,
  advance_amount NUMERIC(12,2) DEFAULT 0,
  is_returned BOOLEAN DEFAULT false,
  return_date DATE,
  created_at TIMESTAMPTZ DEFAULT NOW(),
  updated_at TIMESTAMPTZ DEFAULT NOW()
);

ALTER TABLE catalogue ENABLE ROW LEVEL SECURITY;
CREATE POLICY "Enable all for authenticated users on catalogue" 
  ON catalogue FOR ALL TO authenticated 
  USING (true) WITH CHECK (true);

-- 3. AUTO-UPDATE updated_at TRIGGER FOR CATALOGUE
CREATE OR REPLACE TRIGGER catalogue_updated_at
  BEFORE UPDATE ON catalogue
  FOR EACH ROW EXECUTE FUNCTION update_updated_at();

-- ============================================================
-- DONE! Catalogue tables and policies created.
-- ============================================================
-- ============================================================
-- ESTIMATE APP - CLIENT LEDGER UPGRADES
-- Run this script in Supabase SQL Editor
-- ============================================================

-- Add new columns to clients table
ALTER TABLE clients
ADD COLUMN IF NOT EXISTS company_name TEXT,
ADD COLUMN IF NOT EXISTS owner_name TEXT,
ADD COLUMN IF NOT EXISTS office_location TEXT,
ADD COLUMN IF NOT EXISTS secondary_mobile TEXT,
ADD COLUMN IF NOT EXISTS client_type TEXT DEFAULT 'GREEN';

-- ============================================================
-- DONE! Client tables updated successfully.
-- ============================================================
-- ============================================================
-- ESTIMATE APP - PREVIOUS BALANCE MIGRATION
-- Run this script in Supabase SQL Editor
-- ============================================================

-- 1. Add previous_balance column to estimates table
ALTER TABLE estimates
ADD COLUMN IF NOT EXISTS previous_balance NUMERIC(12,2) DEFAULT 0;

-- 2. Backfill existing estimates with their historically accurate previous balance
-- This ensures old bills freeze their ledger totals exactly as they were on their creation day.
WITH historical_balances AS (
  SELECT 
    e.id AS estimate_id,
    COALESCE(c.opening_balance, 0) 
    + COALESCE((
        SELECT SUM(grand_total) 
        FROM estimates past_e
        WHERE past_e.client_id = e.client_id 
          AND past_e.type IN ('ESTIMATE', 'DELETED_ESTIMATE')
          AND past_e.id != e.id
          AND (
            past_e.bill_date < e.bill_date 
            OR (past_e.bill_date = e.bill_date AND past_e.created_at < e.created_at)
          )
    ), 0)
    - COALESCE((
        SELECT SUM(grand_total) 
        FROM estimates past_r
        WHERE past_r.client_id = e.client_id 
          AND past_r.type IN ('RETURN', 'DELETED_RETURN')
          AND past_r.id != e.id
          AND (
            past_r.bill_date < e.bill_date 
            OR (past_r.bill_date = e.bill_date AND past_r.created_at < e.created_at)
          )
    ), 0)
    - COALESCE((
        SELECT SUM(amount) 
        FROM payments p
        WHERE p.client_id = e.client_id 
          AND (
            p.payment_date < e.bill_date 
            OR (p.payment_date = e.bill_date AND p.created_at < e.created_at)
          )
    ), 0) AS calculated_prev_balance
  FROM estimates e
  LEFT JOIN clients c ON c.id = e.client_id
  WHERE e.client_id IS NOT NULL
)
UPDATE estimates
SET previous_balance = hb.calculated_prev_balance
FROM historical_balances hb
WHERE estimates.id = hb.estimate_id;

-- ============================================================
-- DONE! Estimates table updated successfully.
-- ============================================================
-- ============================================================
-- ESTIMATE APP - BALANCE FIX MIGRATION (DATE PARSING)
-- Run this script in Supabase SQL Editor to correctly sort DD/MM/YYYY strings!
-- ============================================================

-- 1. Create a robust date parsing function to handle mixed date formats
CREATE OR REPLACE FUNCTION parse_custom_date(d text) RETURNS date AS $$
BEGIN
  IF d IS NULL OR d = '' THEN RETURN '1970-01-01'::date; END IF;
  
  -- If it starts with YYYY-MM-DD (e.g., 2026-08-14)
  IF d ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}' THEN
    RETURN substring(d FROM 1 FOR 10)::date;
  END IF;

  -- Otherwise assume DD/MM/YYYY or DD-MM-YYYY
  -- REPLACE safely standardizes slashes to dashes, though TO_DATE handles both
  RETURN TO_DATE(substring(d FROM 1 FOR 10), 'DD/MM/YYYY');
EXCEPTION WHEN OTHERS THEN
  -- Fallback to epoch if unparseable
  RETURN '1970-01-01'::date;
END;
$$ LANGUAGE plpgsql;

-- 2. Recalculate historical balances properly using actual date comparisons
WITH historical_balances AS (
  SELECT 
    e.id AS estimate_id,
    COALESCE(c.opening_balance, 0) 
    + COALESCE((
        SELECT SUM(grand_total) 
        FROM estimates past_e
        WHERE past_e.client_id = e.client_id 
          AND past_e.type IN ('ESTIMATE', 'DELETED_ESTIMATE')
          AND past_e.id != e.id
          AND (
            parse_custom_date(past_e.bill_date) < parse_custom_date(e.bill_date)
            OR (parse_custom_date(past_e.bill_date) = parse_custom_date(e.bill_date) AND past_e.created_at < e.created_at)
          )
    ), 0)
    - COALESCE((
        SELECT SUM(grand_total) 
        FROM estimates past_r
        WHERE past_r.client_id = e.client_id 
          AND past_r.type IN ('RETURN', 'DELETED_RETURN')
          AND past_r.id != e.id
          AND (
            parse_custom_date(past_r.bill_date) < parse_custom_date(e.bill_date)
            OR (parse_custom_date(past_r.bill_date) = parse_custom_date(e.bill_date) AND past_r.created_at < e.created_at)
          )
    ), 0)
    - COALESCE((
        SELECT SUM(amount) 
        FROM payments p
        WHERE p.client_id = e.client_id 
          AND (
            parse_custom_date(p.payment_date) < parse_custom_date(e.bill_date)
            OR (parse_custom_date(p.payment_date) = parse_custom_date(e.bill_date) AND p.created_at < e.created_at)
          )
    ), 0) AS calculated_prev_balance
  FROM estimates e
  LEFT JOIN clients c ON c.id = e.client_id
  WHERE e.client_id IS NOT NULL
)
UPDATE estimates
SET previous_balance = hb.calculated_prev_balance
FROM historical_balances hb
WHERE estimates.id = hb.estimate_id;

-- ============================================================
-- DONE! All previous_balances have been successfully restored!
-- ============================================================
ALTER TABLE catalogue_items DISABLE ROW LEVEL SECURITY;

-- ============================================================
-- Added User Alias (Prepared By Default)
-- ============================================================
ALTER TABLE user_roles ADD COLUMN IF NOT EXISTS alias TEXT;

-- ============================================================
-- RPC for space and case insensitive matching of alternative codes
-- ============================================================
CREATE OR REPLACE FUNCTION search_laminea_availability_codes(search_codes TEXT[])
RETURNS TABLE(alternative_code TEXT, product_id UUID, is_active BOOLEAN)
LANGUAGE sql
SECURITY DEFINER
AS $$
  SELECT alternative_code, product_id, is_active
  FROM laminea_product_codes
  WHERE is_active = true
    AND REPLACE(UPPER(alternative_code), ' ', '') = ANY (
      SELECT REPLACE(UPPER(c), ' ', '') FROM UNNEST(search_codes) c
    );
$$;


-- ==========================================
-- FILE: 01_platform_migration.sql
-- ==========================================

-- ============================================================
-- ESTIMATE APP - MULTI-PLATFORM MIGRATION
-- Platforms: CCAI, DC, Laminea, PHS
--
-- Confirmed rules:
-- 1. Estimates and estimate numbers are platform-specific.
-- 2. Clients and ledgers are platform-specific.
-- 3. Catalogue records are platform-specific.
-- 4. Product master is shared.
-- 5. Product availability and prices are platform-specific.
-- 6. Product stock and minimum stock are shared.
--
-- Run this entire script in the Supabase SQL Editor.
-- ============================================================

BEGIN;


-- ============================================================
-- 1. PRODUCTS TABLE
-- ============================================================

-- Platform availability
ALTER TABLE products
ADD COLUMN IF NOT EXISTS in_ccai BOOLEAN NOT NULL DEFAULT TRUE,
ADD COLUMN IF NOT EXISTS in_dc BOOLEAN NOT NULL DEFAULT FALSE,
ADD COLUMN IF NOT EXISTS in_laminea BOOLEAN NOT NULL DEFAULT FALSE,
ADD COLUMN IF NOT EXISTS in_phs BOOLEAN NOT NULL DEFAULT FALSE;

-- Platform-specific rates
ALTER TABLE products
ADD COLUMN IF NOT EXISTS rate_ccai NUMERIC(12,2),
ADD COLUMN IF NOT EXISTS rate_dc NUMERIC(12,2),
ADD COLUMN IF NOT EXISTS rate_laminea NUMERIC(12,2),
ADD COLUMN IF NOT EXISTS rate_phs NUMERIC(12,2);

-- Existing products belong to CCAI.
UPDATE products
SET
    in_ccai = COALESCE(in_ccai, TRUE),
    in_dc = COALESCE(in_dc, FALSE),
    in_laminea = COALESCE(in_laminea, FALSE),
    in_phs = COALESCE(in_phs, FALSE);

-- Copy the existing product rate to the CCAI rate.
UPDATE products
SET rate_ccai = rate
WHERE rate_ccai IS NULL;

-- Remove zero defaults if an earlier migration added them.
ALTER TABLE products
ALTER COLUMN rate_dc DROP DEFAULT,
ALTER COLUMN rate_laminea DROP DEFAULT,
ALTER COLUMN rate_phs DROP DEFAULT;

-- Every product must be enabled for at least one platform.
ALTER TABLE products
DROP CONSTRAINT IF EXISTS products_platform_required;

ALTER TABLE products
ADD CONSTRAINT products_platform_required
CHECK (
    in_ccai
    OR in_dc
    OR in_laminea
    OR in_phs
);

-- An enabled platform must have a corresponding rate.
ALTER TABLE products
DROP CONSTRAINT IF EXISTS products_platform_rates_check;

ALTER TABLE products
ADD CONSTRAINT products_platform_rates_check
CHECK (
    (NOT in_ccai OR rate_ccai IS NOT NULL)
    AND (NOT in_dc OR rate_dc IS NOT NULL)
    AND (NOT in_laminea OR rate_laminea IS NOT NULL)
    AND (NOT in_phs OR rate_phs IS NOT NULL)
);

-- Rates cannot be negative.
ALTER TABLE products
DROP CONSTRAINT IF EXISTS products_platform_rates_non_negative;

ALTER TABLE products
ADD CONSTRAINT products_platform_rates_non_negative
CHECK (
    (rate_ccai IS NULL OR rate_ccai >= 0)
    AND (rate_dc IS NULL OR rate_dc >= 0)
    AND (rate_laminea IS NULL OR rate_laminea >= 0)
    AND (rate_phs IS NULL OR rate_phs >= 0)
);


-- ============================================================
-- 2. CLIENTS TABLE
-- ============================================================

ALTER TABLE clients
ADD COLUMN IF NOT EXISTS platform TEXT DEFAULT 'ccai';

UPDATE clients
SET platform = 'ccai'
WHERE platform IS NULL;

UPDATE clients
SET platform = LOWER(platform);

ALTER TABLE clients
ALTER COLUMN platform SET DEFAULT 'ccai',
ALTER COLUMN platform SET NOT NULL;

ALTER TABLE clients
DROP CONSTRAINT IF EXISTS clients_platform_check;

ALTER TABLE clients
ADD CONSTRAINT clients_platform_check
CHECK (platform IN ('ccai', 'dc', 'laminea', 'phs'));

-- Remove the old global name-uniqueness constraint.
ALTER TABLE clients
DROP CONSTRAINT IF EXISTS clients_name_key;

-- Also remove this constraint if an earlier version added it.
-- Different clients within one platform may have the same name.
ALTER TABLE clients
DROP CONSTRAINT IF EXISTS clients_name_platform_key;


-- ============================================================
-- 3. ESTIMATES TABLE
-- ============================================================

ALTER TABLE estimates
ADD COLUMN IF NOT EXISTS platform TEXT DEFAULT 'ccai',
ADD COLUMN IF NOT EXISTS platform_estimate_number BIGINT;

UPDATE estimates
SET platform = 'ccai'
WHERE platform IS NULL;

UPDATE estimates
SET platform = LOWER(platform);

-- bill_number is INT4, so it can safely be copied to BIGINT.
UPDATE estimates
SET platform_estimate_number = bill_number
WHERE platform_estimate_number IS NULL
  AND bill_number IS NOT NULL;

ALTER TABLE estimates
ALTER COLUMN platform SET DEFAULT 'ccai',
ALTER COLUMN platform SET NOT NULL;

ALTER TABLE estimates
DROP CONSTRAINT IF EXISTS estimates_platform_check;

ALTER TABLE estimates
ADD CONSTRAINT estimates_platform_check
CHECK (platform IN ('ccai', 'dc', 'laminea', 'phs'));

-- Stop the migration if duplicate CCAI bill numbers already exist.
DO $$
BEGIN
    IF EXISTS (
        SELECT 1
        FROM estimates
        WHERE platform_estimate_number IS NOT NULL
        GROUP BY platform, platform_estimate_number
        HAVING COUNT(*) > 1
    ) THEN
        RAISE EXCEPTION
            'Duplicate platform estimate numbers found. Resolve them before running this migration.';
    END IF;
END;
$$;

DROP INDEX IF EXISTS estimates_platform_number_unique;

CREATE UNIQUE INDEX estimates_platform_number_unique
ON estimates (platform, platform_estimate_number)
WHERE platform_estimate_number IS NOT NULL;


-- ============================================================
-- 4. PAYMENTS TABLE
-- ============================================================

ALTER TABLE payments
ADD COLUMN IF NOT EXISTS platform TEXT DEFAULT 'ccai';

UPDATE payments
SET platform = 'ccai'
WHERE platform IS NULL;

UPDATE payments
SET platform = LOWER(platform);

ALTER TABLE payments
ALTER COLUMN platform SET DEFAULT 'ccai',
ALTER COLUMN platform SET NOT NULL;

ALTER TABLE payments
DROP CONSTRAINT IF EXISTS payments_platform_check;

ALTER TABLE payments
ADD CONSTRAINT payments_platform_check
CHECK (platform IN ('ccai', 'dc', 'laminea', 'phs'));


-- ============================================================
-- 5. CLIENT PURCHASES TABLE
-- ============================================================

ALTER TABLE client_purchases
ADD COLUMN IF NOT EXISTS platform TEXT DEFAULT 'ccai';

UPDATE client_purchases
SET platform = 'ccai'
WHERE platform IS NULL;

UPDATE client_purchases
SET platform = LOWER(platform);

ALTER TABLE client_purchases
ALTER COLUMN platform SET DEFAULT 'ccai',
ALTER COLUMN platform SET NOT NULL;

ALTER TABLE client_purchases
DROP CONSTRAINT IF EXISTS client_purchases_platform_check;

ALTER TABLE client_purchases
ADD CONSTRAINT client_purchases_platform_check
CHECK (platform IN ('ccai', 'dc', 'laminea', 'phs'));


-- ============================================================
-- 6. CLIENT SITES TABLE
-- ============================================================

ALTER TABLE client_sites
ADD COLUMN IF NOT EXISTS platform TEXT DEFAULT 'ccai';

UPDATE client_sites
SET platform = 'ccai'
WHERE platform IS NULL;

UPDATE client_sites
SET platform = LOWER(platform);

ALTER TABLE client_sites
ALTER COLUMN platform SET DEFAULT 'ccai',
ALTER COLUMN platform SET NOT NULL;

ALTER TABLE client_sites
DROP CONSTRAINT IF EXISTS client_sites_platform_check;

ALTER TABLE client_sites
ADD CONSTRAINT client_sites_platform_check
CHECK (platform IN ('ccai', 'dc', 'laminea', 'phs'));


-- ============================================================
-- 7. STOCK HISTORY TABLE
-- ============================================================
-- Product stock remains shared.
-- The platform identifies where each stock movement originated.

ALTER TABLE stock_history
ADD COLUMN IF NOT EXISTS platform TEXT DEFAULT 'ccai';

UPDATE stock_history
SET platform = 'ccai'
WHERE platform IS NULL;

UPDATE stock_history
SET platform = LOWER(platform);

ALTER TABLE stock_history
ALTER COLUMN platform SET DEFAULT 'ccai',
ALTER COLUMN platform SET NOT NULL;

ALTER TABLE stock_history
DROP CONSTRAINT IF EXISTS stock_history_platform_check;

ALTER TABLE stock_history
ADD CONSTRAINT stock_history_platform_check
CHECK (platform IN ('ccai', 'dc', 'laminea', 'phs'));


-- ============================================================
-- 8. SELECTION SHEETS TABLE
-- ============================================================

ALTER TABLE selection_sheets
ADD COLUMN IF NOT EXISTS platform TEXT DEFAULT 'ccai';

UPDATE selection_sheets
SET platform = 'ccai'
WHERE platform IS NULL;

UPDATE selection_sheets
SET platform = LOWER(platform);

ALTER TABLE selection_sheets
ALTER COLUMN platform SET DEFAULT 'ccai',
ALTER COLUMN platform SET NOT NULL;

ALTER TABLE selection_sheets
DROP CONSTRAINT IF EXISTS selection_sheets_platform_check;

ALTER TABLE selection_sheets
ADD CONSTRAINT selection_sheets_platform_check
CHECK (platform IN ('ccai', 'dc', 'laminea', 'phs'));


-- ============================================================
-- 9. CATALOGUE TABLE
-- ============================================================
-- Catalogues are separate for every platform.

ALTER TABLE catalogue
ADD COLUMN IF NOT EXISTS platform TEXT DEFAULT 'ccai';

UPDATE catalogue
SET platform = 'ccai'
WHERE platform IS NULL;

UPDATE catalogue
SET platform = LOWER(platform);

ALTER TABLE catalogue
ALTER COLUMN platform SET DEFAULT 'ccai',
ALTER COLUMN platform SET NOT NULL;

ALTER TABLE catalogue
DROP CONSTRAINT IF EXISTS catalogue_platform_check;

ALTER TABLE catalogue
ADD CONSTRAINT catalogue_platform_check
CHECK (platform IN ('ccai', 'dc', 'laminea', 'phs'));


-- ============================================================
-- 10. INDEPENDENT ESTIMATE-NUMBER SEQUENCES
-- ============================================================

CREATE SEQUENCE IF NOT EXISTS bill_number_seq_ccai
START WITH 1
INCREMENT BY 1;

CREATE SEQUENCE IF NOT EXISTS bill_number_seq_dc
START WITH 1
INCREMENT BY 1;

CREATE SEQUENCE IF NOT EXISTS bill_number_seq_laminea
START WITH 1
INCREMENT BY 1;

CREATE SEQUENCE IF NOT EXISTS bill_number_seq_phs
START WITH 1
INCREMENT BY 1;

-- Set the next CCAI number to one greater than the current
-- highest existing CCAI estimate number.
SELECT setval(
    'bill_number_seq_ccai',
    COALESCE(
        (
            SELECT MAX(platform_estimate_number)
            FROM estimates
            WHERE platform = 'ccai'
        ),
        0
    ) + 1,
    FALSE
);


-- ============================================================
-- 11. ATOMIC FUNCTION FOR NEXT ESTIMATE NUMBER
-- ============================================================

CREATE OR REPLACE FUNCTION get_next_bill_number(p_platform TEXT)
RETURNS BIGINT
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
    CASE LOWER(TRIM(p_platform))
        WHEN 'ccai' THEN
            RETURN nextval('public.bill_number_seq_ccai'::regclass);

        WHEN 'dc' THEN
            RETURN nextval('public.bill_number_seq_dc'::regclass);

        WHEN 'laminea' THEN
            RETURN nextval('public.bill_number_seq_laminea'::regclass);

        WHEN 'phs' THEN
            RETURN nextval('public.bill_number_seq_phs'::regclass);

        ELSE
            RAISE EXCEPTION 'Invalid platform: %', p_platform;
    END CASE;
END;
$$;

-- Restrict function access.
REVOKE ALL
ON FUNCTION get_next_bill_number(TEXT)
FROM PUBLIC;

GRANT EXECUTE
ON FUNCTION get_next_bill_number(TEXT)
TO authenticated;


-- ============================================================
-- 12. FILTERING INDEXES
-- ============================================================

CREATE INDEX IF NOT EXISTS estimates_platform_index
ON estimates (platform);

CREATE INDEX IF NOT EXISTS clients_platform_index
ON clients (platform);

CREATE INDEX IF NOT EXISTS payments_platform_index
ON payments (platform);

CREATE INDEX IF NOT EXISTS client_purchases_platform_index
ON client_purchases (platform);

CREATE INDEX IF NOT EXISTS client_sites_platform_index
ON client_sites (platform);

CREATE INDEX IF NOT EXISTS stock_history_platform_index
ON stock_history (platform);

CREATE INDEX IF NOT EXISTS selection_sheets_platform_index
ON selection_sheets (platform);

CREATE INDEX IF NOT EXISTS catalogue_platform_index
ON catalogue (platform);

CREATE INDEX IF NOT EXISTS products_in_ccai_index
ON products (in_ccai)
WHERE in_ccai = TRUE;

CREATE INDEX IF NOT EXISTS products_in_dc_index
ON products (in_dc)
WHERE in_dc = TRUE;

CREATE INDEX IF NOT EXISTS products_in_laminea_index
ON products (in_laminea)
WHERE in_laminea = TRUE;

CREATE INDEX IF NOT EXISTS products_in_phs_index
ON products (in_phs)
WHERE in_phs = TRUE;


COMMIT;


-- ============================================================
-- MIGRATION COMPLETE
-- ============================================================

-- Verification query 1:
-- Confirm product migration and CCAI-rate backfill.

SELECT
    COUNT(*) AS total_products,
    COUNT(*) FILTER (WHERE in_ccai) AS ccai_products,
    COUNT(*) FILTER (WHERE in_dc) AS dc_products,
    COUNT(*) FILTER (WHERE in_laminea) AS laminea_products,
    COUNT(*) FILTER (WHERE in_phs) AS phs_products,
    COUNT(*) FILTER (WHERE in_ccai AND rate_ccai IS NULL)
        AS ccai_products_missing_rate
FROM products;


-- Verification query 2:
-- Confirm estimates were assigned to CCAI.

SELECT
    platform,
    COUNT(*) AS estimate_count,
    MIN(platform_estimate_number) AS lowest_number,
    MAX(platform_estimate_number) AS highest_number
FROM estimates
GROUP BY platform
ORDER BY platform;


-- Verification query 3:
-- Preview independent sequence values.
-- WARNING: Calling nextval consumes a number.
-- Run this only if consuming one test number is acceptable.

/*
SELECT
    get_next_bill_number('ccai') AS next_ccai,
    get_next_bill_number('dc') AS next_dc,
    get_next_bill_number('laminea') AS next_laminea,
    get_next_bill_number('phs') AS next_phs;
*/


-- Verification query 4:
-- Check that no estimate-number duplicates exist.

SELECT
    platform,
    platform_estimate_number,
    COUNT(*) AS duplicate_count
FROM estimates
WHERE platform_estimate_number IS NOT NULL
GROUP BY platform, platform_estimate_number
HAVING COUNT(*) > 1;


-- ============================================================
-- 7. SITES TABLE
-- ============================================================

ALTER TABLE sites
ADD COLUMN IF NOT EXISTS platform TEXT DEFAULT 'ccai';

UPDATE sites
SET platform = 'ccai'
WHERE platform IS NULL;

UPDATE sites
SET platform = LOWER(platform);

ALTER TABLE sites
ALTER COLUMN platform SET DEFAULT 'ccai',
ALTER COLUMN platform SET NOT NULL;

ALTER TABLE sites
DROP CONSTRAINT IF EXISTS sites_platform_check;

ALTER TABLE sites
ADD CONSTRAINT sites_platform_check
CHECK (platform IN ('ccai', 'dc', 'laminea', 'phs'));

CREATE INDEX IF NOT EXISTS sites_platform_index
ON sites (platform);



-- ==========================================
-- FILE: 02_rename_materia_to_laminea.sql
-- ==========================================

  -- ============================================================
  -- 02_rename_materia_to_laminea.sql
  -- Run this in your Supabase SQL Editor to rename the Materia platform to Laminea
  -- ============================================================

  -- 1. Drop existing check constraints that restrict to ('ccai', 'dc', 'materia', 'phs')
  ALTER TABLE sites DROP CONSTRAINT IF EXISTS sites_platform_check;
  ALTER TABLE client_sites DROP CONSTRAINT IF EXISTS client_sites_platform_check;
  ALTER TABLE estimates DROP CONSTRAINT IF EXISTS estimates_platform_check;
  ALTER TABLE client_purchases DROP CONSTRAINT IF EXISTS client_purchases_platform_check;
  ALTER TABLE payments DROP CONSTRAINT IF EXISTS payments_platform_check;
  ALTER TABLE stock_history DROP CONSTRAINT IF EXISTS stock_history_platform_check;
ALTER TABLE clients DROP CONSTRAINT IF EXISTS clients_platform_check;
ALTER TABLE catalogue DROP CONSTRAINT IF EXISTS catalogue_platform_check;
ALTER TABLE selection_sheets DROP CONSTRAINT IF EXISTS selection_sheets_platform_check;

  -- 2. Rename columns and sequences in 'products'
  ALTER TABLE products RENAME COLUMN in_materia TO in_laminea;
  ALTER TABLE products RENAME COLUMN rate_materia TO rate_laminea;

  -- Recreate index on the new column name
  DROP INDEX IF EXISTS products_in_materia_index;
  CREATE INDEX IF NOT EXISTS products_in_laminea_index ON products (in_laminea);

  -- Rename sequence if it exists
  DO $$
  BEGIN
    IF EXISTS (SELECT 1 FROM pg_class WHERE relname = 'bill_number_seq_materia') THEN
      ALTER SEQUENCE bill_number_seq_materia RENAME TO bill_number_seq_laminea;
    END IF;
  END $$;

  -- 3. Update the data
  UPDATE sites SET platform = 'laminea' WHERE platform = 'materia';
  UPDATE client_sites SET platform = 'laminea' WHERE platform = 'materia';
  UPDATE estimates SET platform = 'laminea' WHERE platform = 'materia';
  UPDATE client_purchases SET platform = 'laminea' WHERE platform = 'materia';
  UPDATE payments SET platform = 'laminea' WHERE platform = 'materia';
  UPDATE stock_history SET platform = 'laminea' WHERE platform = 'materia';
UPDATE clients SET platform = 'laminea' WHERE platform = 'materia';
UPDATE catalogue SET platform = 'laminea' WHERE platform = 'materia';
UPDATE selection_sheets SET platform = 'laminea' WHERE platform = 'materia';

  -- 4. Re-add the constraints with 'laminea' instead of 'materia'
  ALTER TABLE sites ADD CONSTRAINT sites_platform_check CHECK (platform IN ('ccai', 'dc', 'laminea', 'phs'));
  ALTER TABLE client_sites ADD CONSTRAINT client_sites_platform_check CHECK (platform IN ('ccai', 'dc', 'laminea', 'phs'));
  ALTER TABLE estimates ADD CONSTRAINT estimates_platform_check CHECK (platform IN ('ccai', 'dc', 'laminea', 'phs'));
  ALTER TABLE client_purchases ADD CONSTRAINT client_purchases_platform_check CHECK (platform IN ('ccai', 'dc', 'laminea', 'phs'));
  ALTER TABLE payments ADD CONSTRAINT payments_platform_check CHECK (platform IN ('ccai', 'dc', 'laminea', 'phs'));
  ALTER TABLE stock_history ADD CONSTRAINT stock_history_platform_check CHECK (platform IN ('ccai', 'dc', 'laminea', 'phs'));
ALTER TABLE clients ADD CONSTRAINT clients_platform_check CHECK (platform IN ('ccai', 'dc', 'laminea', 'phs'));
ALTER TABLE catalogue ADD CONSTRAINT catalogue_platform_check CHECK (platform IN ('ccai', 'dc', 'laminea', 'phs'));
ALTER TABLE selection_sheets ADD CONSTRAINT selection_sheets_platform_check CHECK (platform IN ('ccai', 'dc', 'laminea', 'phs'));

  -- 5. Update the RPC function to use 'laminea' instead of 'materia'
  DROP FUNCTION IF EXISTS get_next_bill_number(text);

  CREATE OR REPLACE FUNCTION get_next_bill_number(p_platform TEXT)
  RETURNS BIGINT
  LANGUAGE plpgsql
  SECURITY DEFINER
  SET search_path = public
  AS $$
  DECLARE
      v_prefix INTEGER;
      v_max_val INTEGER;
      v_next_val INTEGER;
  BEGIN
      -- prefix format: YYMM (e.g. 2610 for Oct 2026)
      v_prefix := TO_CHAR(CURRENT_DATE, 'YYMM')::INTEGER;
      
      -- Find max for the given platform that starts with this prefix
      SELECT MAX(bill_number) INTO v_max_val
      FROM estimates
      WHERE platform = p_platform
        AND bill_number >= (v_prefix * 1000)
        AND bill_number < ((v_prefix + 1) * 1000);
        
      IF v_max_val IS NULL THEN
          -- First bill of the month: 2610001
          v_next_val := (v_prefix * 1000) + 1;
      ELSE
          v_next_val := v_max_val + 1;
      END IF;
      
      RETURN v_next_val;
  END;
  $$;
  
  REVOKE ALL ON FUNCTION get_next_bill_number(TEXT) FROM PUBLIC;
  GRANT EXECUTE ON FUNCTION get_next_bill_number(TEXT) TO authenticated;

  -- 6. Update the admin statistics RPC function
  CREATE OR REPLACE FUNCTION get_admin_dashboard_stats()
  RETURNS json
  LANGUAGE plpgsql
  SECURITY DEFINER
  AS $$
  DECLARE
    result json;
  BEGIN
    SELECT json_build_object(
      'users_count', (SELECT COUNT(*) FROM user_roles),
      'active_users', (SELECT COUNT(*) FROM user_roles WHERE is_active = TRUE),
      'products_count', (SELECT COUNT(*) FROM products),
      'ccai_products', (SELECT COUNT(*) FROM products WHERE in_ccai = TRUE),
      'dc_products', (SELECT COUNT(*) FROM products WHERE in_dc = TRUE),
      'laminea_products', (SELECT COUNT(*) FROM products WHERE in_laminea = TRUE),
      'phs_products', (SELECT COUNT(*) FROM products WHERE in_phs = TRUE),
      'estimates_count', (SELECT COUNT(*) FROM estimates),
      'clients_count', (SELECT COUNT(*) FROM clients)
    ) INTO result;
    
    RETURN result;
  END;
  $$;


-- ==========================================
-- FILE: 03_laminea_alternative_codes.sql
-- ==========================================

BEGIN;

-- =============================================================================
-- File: 03_laminea_alternative_codes.sql
-- Description: Migration for Laminea Alternative-Code System
-- =============================================================================

-- ============================================================
-- PRE-MIGRATION: Fix existing estimate constraints & cleanup
-- ============================================================

-- Drop obsolete drafts if they exist
DROP FUNCTION IF EXISTS check_and_update_rate_limit(TEXT, INTEGER, INTEGER);
DROP FUNCTION IF EXISTS process_estimate_atomic(UUID, TEXT, INTEGER, TEXT, UUID, TEXT, TEXT, TEXT, TEXT, TEXT, JSONB, BOOLEAN);

-- The original schema defined bill_number INTEGER NOT NULL UNIQUE.
-- Platform numbering introduced platform_estimate_number and estimates_platform_number_unique.
-- We must drop the global bill_number UNIQUE constraint to allow duplicate numbers across platforms.
DO $$
DECLARE
    con_name TEXT;
BEGIN
    SELECT conname INTO con_name
    FROM pg_constraint
    WHERE conrelid = 'public.estimates'::regclass
      AND contype = 'u'
      AND pg_get_constraintdef(oid) LIKE '%(bill_number)%';
      
    IF con_name IS NOT NULL THEN
        EXECUTE 'ALTER TABLE estimates DROP CONSTRAINT ' || quote_ident(con_name);
    END IF;

    SELECT conname INTO con_name
    FROM pg_constraint
    WHERE conrelid = 'public.sites'::regclass
      AND contype = 'u'
      AND pg_get_constraintdef(oid) LIKE '%(site_name)%';

    IF con_name IS NOT NULL THEN
        EXECUTE 'ALTER TABLE sites DROP CONSTRAINT ' || quote_ident(con_name);
    END IF;
END $$;

-- Ensure platform_estimate_number is populated and NOT NULL
UPDATE estimates SET platform_estimate_number = bill_number WHERE platform_estimate_number IS NULL;
ALTER TABLE estimates ALTER COLUMN platform_estimate_number SET NOT NULL;

-- Reassert platform-number constraint
DROP INDEX IF EXISTS estimates_platform_number_unique;
CREATE UNIQUE INDEX estimates_platform_number_unique ON estimates(platform, platform_estimate_number);

-- Reassert site name constraint
DROP INDEX IF EXISTS sites_platform_site_name_unique;
CREATE UNIQUE INDEX sites_platform_site_name_unique ON sites(platform, site_name);

-- Missing schema columns
ALTER TABLE estimates ADD COLUMN IF NOT EXISTS order_by TEXT;
ALTER TABLE estimates ADD COLUMN IF NOT EXISTS is_archived BOOLEAN DEFAULT FALSE;
ALTER TABLE estimates ADD COLUMN IF NOT EXISTS idempotency_key UUID UNIQUE;

ALTER TABLE client_purchases ADD COLUMN IF NOT EXISTS is_archived BOOLEAN DEFAULT FALSE;


-- ============================================================
-- 1. ADD STABLE PRODUCT CODE
-- ============================================================
ALTER TABLE products ADD COLUMN IF NOT EXISTS product_code TEXT;

-- Create normalization function
CREATE OR REPLACE FUNCTION normalize_laminea_code(p_code TEXT)
RETURNS TEXT
LANGUAGE SQL
IMMUTABLE
PARALLEL SAFE
AS $$
    SELECT UPPER(
        REGEXP_REPLACE(TRIM(p_code), '\s+', ' ', 'g')
    );
$$;

-- Unique case-insensitive normalized index on product_code
CREATE UNIQUE INDEX IF NOT EXISTS products_product_code_unique
ON products (normalize_laminea_code(product_code))
WHERE product_code IS NOT NULL AND TRIM(product_code) <> '';


-- ============================================================
-- 2. CREATE MAPPING TABLE
-- ============================================================
CREATE TABLE IF NOT EXISTS laminea_product_codes (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    product_id UUID NOT NULL
        REFERENCES products(id)
        ON DELETE CASCADE,
    alternative_code TEXT NOT NULL,
    is_active BOOLEAN NOT NULL DEFAULT TRUE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    disabled_at TIMESTAMPTZ,
    disabled_by UUID REFERENCES user_roles(id) ON DELETE SET NULL
);

-- Unique index for active alternative codes (normalized)
CREATE UNIQUE INDEX IF NOT EXISTS laminea_active_alternative_code_unique
ON laminea_product_codes (normalize_laminea_code(alternative_code))
WHERE is_active = TRUE;

-- Index for product lookups
CREATE INDEX IF NOT EXISTS laminea_product_codes_product_id_idx ON laminea_product_codes(product_id);


-- ============================================================
-- 3. CREATE AUDIT TABLE
-- ============================================================
CREATE TABLE IF NOT EXISTS laminea_code_audit (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    action TEXT NOT NULL, -- 'CREATE', 'DISABLE', 'REACTIVATE', 'REASSIGN', 'IMPORT_ADD', 'IMPORT_REPLACE'
    alternative_code TEXT NOT NULL,
    previous_product_id UUID REFERENCES products(id) ON DELETE SET NULL,
    new_product_id UUID REFERENCES products(id) ON DELETE SET NULL,
    reason TEXT,
    import_batch_id TEXT,
    actor UUID REFERENCES user_roles(id) ON DELETE SET NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- Prevent direct mutations on audit table
CREATE OR REPLACE FUNCTION check_laminea_code_audit_immutable()
RETURNS TRIGGER AS $$
BEGIN
    IF TG_OP = 'UPDATE' THEN
        -- Allow updates if they are only setting foreign keys to NULL (due to ON DELETE SET NULL)
        IF NEW.id = OLD.id 
           AND NEW.action = OLD.action 
           AND NEW.alternative_code = OLD.alternative_code
           AND NEW.reason IS NOT DISTINCT FROM OLD.reason
           AND NEW.import_batch_id IS NOT DISTINCT FROM OLD.import_batch_id
           AND NEW.created_at = OLD.created_at
           AND (NEW.previous_product_id IS NOT DISTINCT FROM OLD.previous_product_id OR NEW.previous_product_id IS NULL)
           AND (NEW.new_product_id IS NOT DISTINCT FROM OLD.new_product_id OR NEW.new_product_id IS NULL)
           AND (NEW.actor IS NOT DISTINCT FROM OLD.actor OR NEW.actor IS NULL)
        THEN
            RETURN NEW;
        END IF;
    END IF;

    RAISE EXCEPTION 'Audit records are immutable and cannot be updated or deleted.';
END;
$$ LANGUAGE plpgsql;

DROP TRIGGER IF EXISTS trg_laminea_code_audit_immutable ON laminea_code_audit;
CREATE TRIGGER trg_laminea_code_audit_immutable
BEFORE UPDATE OR DELETE ON laminea_code_audit
FOR EACH ROW EXECUTE FUNCTION check_laminea_code_audit_immutable();


-- ============================================================
-- 4. CREATE RATE LIMITS TABLE & CLEANUP
-- ============================================================
CREATE TABLE IF NOT EXISTS laminea_rate_limits (
    ip_hash TEXT PRIMARY KEY,
    request_count INTEGER DEFAULT 1,
    first_request_at TIMESTAMPTZ DEFAULT NOW(),
    last_request_at TIMESTAMPTZ DEFAULT NOW(),
    is_blocked BOOLEAN DEFAULT FALSE,
    blocked_until TIMESTAMPTZ
);

CREATE INDEX IF NOT EXISTS laminea_rate_limits_last_request_idx
ON laminea_rate_limits(last_request_at);

CREATE OR REPLACE FUNCTION cleanup_laminea_rate_limits()
RETURNS void AS $$
BEGIN
    DELETE FROM laminea_rate_limits
    WHERE last_request_at < NOW() - INTERVAL '1 hour'
      AND (is_blocked = FALSE OR blocked_until < NOW());
END;
$$ LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp;


-- ============================================================
-- 5. SNAPSHOT FIELDS FOR DOCUMENTS
-- ============================================================
ALTER TABLE estimate_items 
ADD COLUMN IF NOT EXISTS alternative_code_snapshot TEXT,
ADD COLUMN IF NOT EXISTS actual_code_snapshot TEXT;

ALTER TABLE stock_history 
ADD COLUMN IF NOT EXISTS alternative_code TEXT;


-- ============================================================
-- 6. TRIGGERS & CONSTRAINTS
-- ============================================================

-- Auto-update updated_at for laminea_product_codes
CREATE OR REPLACE FUNCTION update_updated_at()
RETURNS TRIGGER AS $$
BEGIN
    NEW.updated_at = NOW();
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

DROP TRIGGER IF EXISTS laminea_product_codes_updated_at ON laminea_product_codes;
CREATE TRIGGER laminea_product_codes_updated_at
  BEFORE UPDATE ON laminea_product_codes
  FOR EACH ROW EXECUTE FUNCTION update_updated_at();

-- Enforce Max 10 active codes & Validation
CREATE OR REPLACE FUNCTION check_laminea_mapping_validity()
RETURNS TRIGGER AS $$
DECLARE
    active_count INTEGER;
    prod_in_laminea BOOLEAN;
    prod_has_stock BOOLEAN;
    prod_unit TEXT;
    prod_code TEXT;
BEGIN
    -- Normalize Alternative Code unconditionally
    NEW.alternative_code := normalize_laminea_code(NEW.alternative_code);

    IF TRIM(NEW.alternative_code) = '' THEN
        RAISE EXCEPTION 'Alternative code cannot be blank.';
    END IF;

    IF LENGTH(NEW.alternative_code) > 30 THEN
        RAISE EXCEPTION 'Alternative code length exceeds 30 characters.';
    END IF;

    -- Safely lock the product and check eligibility
    SELECT in_laminea, has_stock, unit, product_code 
    INTO prod_in_laminea, prod_has_stock, prod_unit, prod_code
    FROM products WHERE id = NEW.product_id
    FOR NO KEY UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Product not found.';
    END IF;

    IF prod_code IS NULL OR TRIM(prod_code) = '' THEN
        RAISE EXCEPTION 'Product does not have an actual product code. Update the product code first.';
    END IF;

    IF NEW.alternative_code = normalize_laminea_code(prod_code) THEN
        RAISE EXCEPTION 'Alternative code cannot be identical to its actual product code.';
    END IF;

    IF NEW.is_active = TRUE THEN
        IF prod_in_laminea IS DISTINCT FROM TRUE THEN
            RAISE EXCEPTION 'Product is not enabled in Laminea.';
        END IF;

        IF prod_has_stock IS DISTINCT FROM TRUE THEN
            RAISE EXCEPTION 'Product does not have stock management enabled.';
        END IF;

        IF UPPER(TRIM(prod_unit)) NOT IN ('NOS.', 'SHEET', 'SHEETS', 'PCS', 'PCS.') THEN
            RAISE EXCEPTION 'Product must use a supported unit (Nos., Sheet, Pcs).';
        END IF;

        IF EXISTS (SELECT 1 FROM products WHERE normalize_laminea_code(product_code) = NEW.alternative_code) THEN
            RAISE EXCEPTION 'Alternative code conflicts with an actual product code.';
        END IF;

        -- Enforce Max 10 Codes per product (lock is already held)
        SELECT COUNT(*) INTO active_count FROM laminea_product_codes 
        WHERE product_id = NEW.product_id AND is_active = TRUE AND id IS DISTINCT FROM NEW.id;

        IF active_count >= 10 THEN
            RAISE EXCEPTION 'Product cannot have more than 10 active alternative codes.';
        END IF;
    END IF;
    
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

DROP TRIGGER IF EXISTS trg_check_laminea_mapping_validity ON laminea_product_codes;
CREATE TRIGGER trg_check_laminea_mapping_validity
BEFORE INSERT OR UPDATE ON laminea_product_codes
FOR EACH ROW EXECUTE FUNCTION check_laminea_mapping_validity();


-- Prevent actual code changes that conflict with active alternative codes
CREATE OR REPLACE FUNCTION check_product_code_conflict()
RETURNS TRIGGER AS $$
BEGIN
    IF NEW.product_code IS NOT NULL AND TRIM(NEW.product_code) != '' THEN
        IF EXISTS (SELECT 1 FROM laminea_product_codes WHERE normalize_laminea_code(alternative_code) = normalize_laminea_code(NEW.product_code) AND is_active = TRUE) THEN
            RAISE EXCEPTION 'Actual product code conflicts with an existing active alternative code.';
        END IF;
    END IF;
    
    -- If product is rendered ineligible, automatically disable its mappings
    IF NEW.in_laminea IS DISTINCT FROM TRUE OR NEW.has_stock IS DISTINCT FROM TRUE OR UPPER(TRIM(NEW.unit)) NOT IN ('NOS.', 'SHEET', 'SHEETS', 'PCS', 'PCS.') THEN
        UPDATE laminea_product_codes 
        SET is_active = FALSE 
        WHERE product_id = NEW.id AND is_active = TRUE;
    END IF;
    
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

DROP TRIGGER IF EXISTS trg_check_product_code_conflict ON products;
CREATE TRIGGER trg_check_product_code_conflict
AFTER UPDATE OF product_code, in_laminea, has_stock, unit ON products
FOR EACH ROW EXECUTE FUNCTION check_product_code_conflict();


-- Audit trigger to automatically capture actions and disabled_by state
CREATE OR REPLACE FUNCTION audit_laminea_mapping()
RETURNS TRIGGER AS $$
DECLARE
    v_action TEXT;
    v_actor UUID := auth.uid();
BEGIN
    IF TG_OP = 'INSERT' THEN
        v_action := 'CREATE';
        
        IF NEW.is_active = FALSE THEN
            NEW.disabled_at := NOW();
            NEW.disabled_by := v_actor;
        END IF;
        
        INSERT INTO laminea_code_audit (action, alternative_code, new_product_id, actor)
        VALUES (v_action, NEW.alternative_code, NEW.product_id, v_actor);
        
    ELSIF TG_OP = 'UPDATE' THEN
        IF NEW.is_active = FALSE AND OLD.is_active = TRUE THEN
            v_action := 'DISABLE';
            NEW.disabled_at := NOW();
            NEW.disabled_by := v_actor;
            
            INSERT INTO laminea_code_audit (action, alternative_code, previous_product_id, actor)
            VALUES (v_action, NEW.alternative_code, OLD.product_id, v_actor);
            
        ELSIF NEW.is_active = TRUE AND OLD.is_active = FALSE THEN
            v_action := 'REACTIVATE';
            NEW.disabled_at := NULL;
            NEW.disabled_by := NULL;
            
            INSERT INTO laminea_code_audit (action, alternative_code, new_product_id, actor)
            VALUES (v_action, NEW.alternative_code, NEW.product_id, v_actor);
            
        ELSIF NEW.product_id != OLD.product_id THEN
            v_action := 'REASSIGN';
            
            INSERT INTO laminea_code_audit (action, alternative_code, previous_product_id, new_product_id, actor)
            VALUES (v_action, NEW.alternative_code, OLD.product_id, NEW.product_id, v_actor);
        END IF;
    END IF;
    
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

DROP TRIGGER IF EXISTS trg_audit_laminea_mapping ON laminea_product_codes;
CREATE TRIGGER trg_audit_laminea_mapping
BEFORE INSERT OR UPDATE ON laminea_product_codes
FOR EACH ROW EXECUTE FUNCTION audit_laminea_mapping();


-- ============================================================
-- 7. EDGE FUNCTION RATE LIMIT RPC
-- ============================================================
CREATE OR REPLACE FUNCTION check_and_update_rate_limit(
    p_ip_hash TEXT
) RETURNS JSONB AS $$
DECLARE
    v_record RECORD;
    -- Fixed server-side limits
    v_limit INTEGER := 25;
    v_window_minutes INTEGER := 15;
    v_block_minutes INTEGER := 60;
BEGIN
    -- Reset expired block
    UPDATE laminea_rate_limits
    SET is_blocked = FALSE, blocked_until = NULL
    WHERE ip_hash = p_ip_hash AND is_blocked = TRUE AND blocked_until < NOW();

    -- Atomic upsert for rate limiting
    INSERT INTO laminea_rate_limits (ip_hash, request_count, first_request_at, last_request_at)
    VALUES (p_ip_hash, 1, NOW(), NOW())
    ON CONFLICT (ip_hash) DO UPDATE 
    SET 
        request_count = CASE 
            WHEN (NOW() - laminea_rate_limits.first_request_at) > (v_window_minutes * interval '1 minute') THEN 1
            ELSE laminea_rate_limits.request_count + 1
        END,
        first_request_at = CASE 
            WHEN (NOW() - laminea_rate_limits.first_request_at) > (v_window_minutes * interval '1 minute') THEN NOW()
            ELSE laminea_rate_limits.first_request_at
        END,
        last_request_at = NOW()
    RETURNING * INTO v_record;

    IF v_record.is_blocked AND v_record.blocked_until > NOW() THEN
        RETURN jsonb_build_object('allowed', false, 'reason', 'Blocked due to enumeration attempts.');
    END IF;

    IF v_record.request_count > v_limit THEN
        -- Block them
        UPDATE laminea_rate_limits
        SET is_blocked = TRUE,
            blocked_until = NOW() + (v_block_minutes * interval '1 minute')
        WHERE ip_hash = p_ip_hash;
        
        RETURN jsonb_build_object('allowed', false, 'reason', 'Rate limit exceeded. Blocked temporarily.');
    END IF;

    RETURN jsonb_build_object('allowed', true);
END;
$$ LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp;

REVOKE ALL ON FUNCTION check_and_update_rate_limit(TEXT) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION check_and_update_rate_limit(TEXT) TO service_role;


-- ============================================================
-- 9. RLS POLICIES
-- ============================================================
ALTER TABLE laminea_product_codes ENABLE ROW LEVEL SECURITY;
ALTER TABLE laminea_code_audit ENABLE ROW LEVEL SECURITY;
ALTER TABLE laminea_rate_limits ENABLE ROW LEVEL SECURITY;

-- Clean existing policies
DROP POLICY IF EXISTS "Admins full access to mappings" ON laminea_product_codes;
DROP POLICY IF EXISTS "Staff can read active mappings" ON laminea_product_codes;
DROP POLICY IF EXISTS "Admins can read audit" ON laminea_code_audit;
DROP POLICY IF EXISTS "Admins full access to audit" ON laminea_code_audit;

-- Admins can do everything on mappings
CREATE POLICY "Admins full access to mappings" 
ON laminea_product_codes FOR ALL TO authenticated 
USING (public.is_admin())
WITH CHECK (public.is_admin());

-- Staff can only read active mappings
CREATE POLICY "Staff can read active mappings" 
ON laminea_product_codes FOR SELECT TO authenticated 
USING (public.is_active_staff() AND is_active = TRUE);

-- Admins read-only on audit (Mutations handled by triggers/RPCs internally)
CREATE POLICY "Admins can read audit" 
ON laminea_code_audit FOR SELECT TO authenticated 
USING (public.is_admin());

-- Rate limits accessed only via RPC / service role
-- No policies needed as it will be accessed via SECURITY DEFINER RPCs

COMMIT;


-- ==========================================
-- FILE: 04_process_estimate_atomic_rpc.sql
-- ==========================================

BEGIN;

-- =============================================================================
-- File: 04_process_estimate_atomic_rpc_fixed.sql
-- Description: Atomic Estimate lifecycle RPC used after
--              03_laminea_alternative_codes.sql and its security patch.
--
-- Important deployment note:
--   Deploy this RPC before changing the frontend. Keep the existing direct-write
--   RLS policies until the frontend has been fully migrated and verified. Direct
--   estimate/stock writes should be locked down in a later cutover migration.
-- =============================================================================

-- Remove obsolete overloads from earlier drafts so PostgREST exposes only the
-- final signature below.
DROP FUNCTION IF EXISTS public.process_estimate_atomic(
    UUID, TEXT, INTEGER, TEXT, UUID, TEXT, TEXT, TEXT, TEXT, TEXT, JSONB, BOOLEAN
);

DROP FUNCTION IF EXISTS public.process_estimate_atomic(
    TEXT, UUID, TEXT, TEXT, INTEGER, TEXT, UUID, TEXT, TEXT, TEXT, TEXT, TEXT,
    JSONB, JSONB, NUMERIC
);

DROP FUNCTION IF EXISTS public.process_estimate_atomic(
    TEXT, UUID, UUID, TEXT, TEXT, INTEGER, TEXT, UUID, TEXT, TEXT, TEXT, TEXT,
    TEXT, JSONB, JSONB, NUMERIC
);

CREATE FUNCTION public.process_estimate_atomic(
    p_action TEXT,
    p_estimate_id UUID,
    p_idempotency_key UUID,
    p_platform TEXT,
    p_doc_type TEXT,
    -- Retained in the signature for frontend compatibility. New document
    -- numbers are always generated inside this RPC; this value is ignored.
    p_bill_number INTEGER DEFAULT NULL,
    p_bill_date TEXT DEFAULT NULL,
    p_client_id UUID DEFAULT NULL,
    p_client_name TEXT DEFAULT NULL,
    p_client_mobile TEXT DEFAULT NULL,
    p_prepared_by TEXT DEFAULT NULL,
    p_order_by TEXT DEFAULT NULL,
    p_site_name TEXT DEFAULT NULL,
    p_totals JSONB DEFAULT NULL,
    p_items JSONB DEFAULT NULL,
    p_previous_balance NUMERIC DEFAULT 0
) RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_est_id UUID;
    v_bill_num INTEGER;
    v_old_doc_type TEXT;

    v_item JSONB;
    v_new_item JSONB;
    v_old_items JSONB := '[]'::JSONB;
    v_new_items JSONB := '[]'::JSONB;
    v_idx INTEGER := 1;

    v_input_pid UUID;
    v_pid UUID;
    v_product_name TEXT;
    v_platform_enabled BOOLEAN;
    v_has_stock BOOLEAN;
    v_alt_code TEXT;
    v_actual_code TEXT;
    v_calc_type TEXT;
    v_unit TEXT;
    v_remark TEXT;

    v_length NUMERIC;
    v_width NUMERIC;
    v_nos NUMERIC;
    v_quantity NUMERIC;
    v_rate NUMERIC;
    v_discount NUMERIC;
    v_amount NUMERIC;
    v_qty NUMERIC;

    v_total_nos NUMERIC;
    v_total_quantity NUMERIC;
    v_sub_total NUMERIC;
    v_gst_percent NUMERIC;
    v_gst_amount NUMERIC;
    v_grand_total NUMERIC;

    v_old_effect NUMERIC;
    v_new_effect NUMERIC;
    v_delta NUMERIC;
    v_product_ids UUID[];
    v_history_type TEXT;
    v_rec RECORD;
BEGIN
    -- -------------------------------------------------------------------------
    -- Authentication and request normalization
    -- -------------------------------------------------------------------------
    IF public.is_active_staff() IS DISTINCT FROM TRUE THEN
        RAISE EXCEPTION 'Unauthorized: active staff session required.';
    END IF;

    p_action := UPPER(BTRIM(COALESCE(p_action, '')));
    p_platform := LOWER(BTRIM(COALESCE(p_platform, '')));
    p_doc_type := UPPER(BTRIM(COALESCE(p_doc_type, '')));

    IF p_action NOT IN ('SAVE', 'DELETE', 'REVERT') THEN
        RAISE EXCEPTION 'Invalid action: %', p_action;
    END IF;

    IF p_platform NOT IN ('ccai', 'dc', 'laminea', 'phs') THEN
        RAISE EXCEPTION 'Invalid platform: %', p_platform;
    END IF;

    IF p_action = 'SAVE' AND p_doc_type NOT IN ('ESTIMATE', 'QUOTATION', 'RETURN') THEN
        RAISE EXCEPTION 'Invalid document type for SAVE: %', p_doc_type;
    END IF;

    -- -------------------------------------------------------------------------
    -- Idempotency for document creation
    --
    -- The advisory transaction lock closes the SELECT/INSERT race. The unique
    -- constraint on estimates.idempotency_key remains the final safeguard.
    -- -------------------------------------------------------------------------
    IF p_action = 'SAVE' AND p_estimate_id IS NULL THEN
        IF p_idempotency_key IS NULL THEN
            RAISE EXCEPTION 'Idempotency key is required when creating a document.';
        END IF;

        PERFORM pg_catalog.pg_advisory_xact_lock(
            pg_catalog.hashtextextended(p_idempotency_key::TEXT, 0)
        );

        SELECT e.id, e.bill_number
        INTO v_est_id, v_bill_num
        FROM public.estimates e
        WHERE e.idempotency_key = p_idempotency_key
        LIMIT 1;

        IF FOUND THEN
            RETURN jsonb_build_object(
                'success', TRUE,
                'estimate_id', v_est_id,
                'bill_number', v_bill_num,
                'message', 'Already processed'
            );
        END IF;
    END IF;

    -- =========================================================================
    -- REVERT: ESTIMATE -> QUOTATION
    -- =========================================================================
    IF p_action = 'REVERT' THEN
        IF p_estimate_id IS NULL THEN
            RAISE EXCEPTION 'Estimate ID is required for REVERT.';
        END IF;

        SELECT e.type, e.bill_number, e.site_name
        INTO v_old_doc_type, v_bill_num, p_site_name
        FROM public.estimates e
        WHERE e.id = p_estimate_id
          AND e.platform = p_platform
        FOR UPDATE;

        IF NOT FOUND THEN
            RAISE EXCEPTION 'Estimate not found on this platform.';
        END IF;

        IF v_old_doc_type = 'QUOTATION' THEN
            RETURN jsonb_build_object('success', TRUE, 'message', 'Already a quotation');
        END IF;

        IF v_old_doc_type <> 'ESTIMATE' THEN
            RAISE EXCEPTION 'Only an ESTIMATE can be reverted to QUOTATION.';
        END IF;

        v_product_ids := ARRAY(
            SELECT DISTINCT ei.product_id
            FROM public.estimate_items ei
            WHERE ei.estimate_id = p_estimate_id
              AND ei.product_id IS NOT NULL
            ORDER BY ei.product_id
        );

        IF COALESCE(array_length(v_product_ids, 1), 0) > 0 THEN
            FOR v_rec IN
                SELECT p.id, COALESCE(p.stock, 0) AS stock
                FROM public.products p
                WHERE p.id = ANY(v_product_ids)
                  AND p.has_stock = TRUE
                ORDER BY p.id
                FOR NO KEY UPDATE
            LOOP
                SELECT COALESCE(SUM(
                    CASE
                        WHEN ei.calculation_type_snapshot IN ('SQFT', 'INCH', 'FEET')
                            THEN COALESCE(ei.nos, 0)
                        ELSE COALESCE(ei.quantity, 0)
                    END
                ), 0)
                INTO v_delta
                FROM public.estimate_items ei
                WHERE ei.estimate_id = p_estimate_id
                  AND ei.product_id = v_rec.id;

                IF v_delta > 0 THEN
                    UPDATE public.products
                    SET stock = COALESCE(stock, 0) + v_delta
                    WHERE id = v_rec.id;

                    -- Preserve each contributing alternative code separately.
                    INSERT INTO public.stock_history (
                        platform, product_id, change_type, quantity_changed,
                        estimate_id, bill_number, site_name, alternative_code
                    )
                    SELECT
                        p_platform,
                        v_rec.id,
                        'REVERT_TO_QUOTATION',
                        SUM(CASE
                            WHEN ei.calculation_type_snapshot IN ('SQFT', 'INCH', 'FEET')
                                THEN COALESCE(ei.nos, 0)
                            ELSE COALESCE(ei.quantity, 0)
                        END),
                        p_estimate_id,
                        v_bill_num::TEXT,
                        p_site_name,
                        NULLIF(public.normalize_laminea_code(ei.alternative_code_snapshot), '')
                    FROM public.estimate_items ei
                    WHERE ei.estimate_id = p_estimate_id
                      AND ei.product_id = v_rec.id
                    GROUP BY NULLIF(public.normalize_laminea_code(ei.alternative_code_snapshot), '')
                    HAVING SUM(CASE
                        WHEN ei.calculation_type_snapshot IN ('SQFT', 'INCH', 'FEET')
                            THEN COALESCE(ei.nos, 0)
                        ELSE COALESCE(ei.quantity, 0)
                    END) <> 0;
                END IF;
            END LOOP;
        END IF;

        DELETE FROM public.client_purchases
        WHERE bill_number = v_bill_num::TEXT
          AND platform = p_platform;

        UPDATE public.estimates
        SET type = 'QUOTATION',
            is_archived = FALSE,
            updated_at = NOW()
        WHERE id = p_estimate_id;

        RETURN jsonb_build_object('success', TRUE, 'message', 'Reverted to quotation successfully');
    END IF;

    -- =========================================================================
    -- DELETE
    -- =========================================================================
    IF p_action = 'DELETE' THEN
        IF p_estimate_id IS NULL THEN
            RAISE EXCEPTION 'Estimate ID is required for DELETE.';
        END IF;

        SELECT e.type, e.bill_number, e.site_name
        INTO v_old_doc_type, v_bill_num, p_site_name
        FROM public.estimates e
        WHERE e.id = p_estimate_id
          AND e.platform = p_platform
        FOR UPDATE;

        IF NOT FOUND THEN
            RAISE EXCEPTION 'Estimate not found on this platform.';
        END IF;

        IF v_old_doc_type IN ('DELETED_ESTIMATE', 'DELETED_RETURN') THEN
            RETURN jsonb_build_object('success', TRUE, 'message', 'Already deleted');
        END IF;

        IF v_old_doc_type = 'QUOTATION' THEN
            DELETE FROM public.client_purchases
            WHERE bill_number = v_bill_num::TEXT
              AND platform = p_platform;

            DELETE FROM public.estimates
            WHERE id = p_estimate_id;

            RETURN jsonb_build_object('success', TRUE, 'message', 'Quotation deleted successfully');
        END IF;

        IF v_old_doc_type NOT IN ('ESTIMATE', 'RETURN') THEN
            RAISE EXCEPTION 'Unsupported document state for DELETE: %', v_old_doc_type;
        END IF;

        v_product_ids := ARRAY(
            SELECT DISTINCT ei.product_id
            FROM public.estimate_items ei
            WHERE ei.estimate_id = p_estimate_id
              AND ei.product_id IS NOT NULL
            ORDER BY ei.product_id
        );

        IF COALESCE(array_length(v_product_ids, 1), 0) > 0 THEN
            FOR v_rec IN
                SELECT p.id, COALESCE(p.stock, 0) AS stock
                FROM public.products p
                WHERE p.id = ANY(v_product_ids)
                  AND p.has_stock = TRUE
                ORDER BY p.id
                FOR NO KEY UPDATE
            LOOP
                SELECT COALESCE(SUM(
                    CASE
                        WHEN ei.calculation_type_snapshot IN ('SQFT', 'INCH', 'FEET')
                            THEN COALESCE(ei.nos, 0)
                        ELSE COALESCE(ei.quantity, 0)
                    END
                ), 0)
                INTO v_qty
                FROM public.estimate_items ei
                WHERE ei.estimate_id = p_estimate_id
                  AND ei.product_id = v_rec.id;

                IF v_qty > 0 THEN
                    v_delta := CASE
                        WHEN v_old_doc_type = 'ESTIMATE' THEN v_qty
                        ELSE -v_qty
                    END;


                    UPDATE public.products
                    SET stock = COALESCE(stock, 0) + v_delta
                    WHERE id = v_rec.id;

                    v_history_type := CASE
                        WHEN v_old_doc_type = 'ESTIMATE' THEN 'ESTIMATE_DELETED_RESTORE'
                        ELSE 'RETURN_DELETED_DEDUCT'
                    END;

                    INSERT INTO public.stock_history (
                        platform, product_id, change_type, quantity_changed,
                        estimate_id, bill_number, site_name, alternative_code
                    )
                    SELECT
                        p_platform,
                        v_rec.id,
                        v_history_type,
                        SUM(CASE
                            WHEN ei.calculation_type_snapshot IN ('SQFT', 'INCH', 'FEET')
                                THEN COALESCE(ei.nos, 0)
                            ELSE COALESCE(ei.quantity, 0)
                        END) * CASE WHEN v_old_doc_type = 'ESTIMATE' THEN 1 ELSE -1 END,
                        p_estimate_id,
                        v_bill_num::TEXT,
                        p_site_name,
                        NULLIF(public.normalize_laminea_code(ei.alternative_code_snapshot), '')
                    FROM public.estimate_items ei
                    WHERE ei.estimate_id = p_estimate_id
                      AND ei.product_id = v_rec.id
                    GROUP BY NULLIF(public.normalize_laminea_code(ei.alternative_code_snapshot), '')
                    HAVING SUM(CASE
                        WHEN ei.calculation_type_snapshot IN ('SQFT', 'INCH', 'FEET')
                            THEN COALESCE(ei.nos, 0)
                        ELSE COALESCE(ei.quantity, 0)
                    END) <> 0;
                END IF;
            END LOOP;
        END IF;

        UPDATE public.estimates
        SET type = CASE
                WHEN v_old_doc_type = 'ESTIMATE' THEN 'DELETED_ESTIMATE'
                ELSE 'DELETED_RETURN'
            END,
            is_archived = TRUE,
            updated_at = NOW()
        WHERE id = p_estimate_id;

        UPDATE public.client_purchases
        SET is_archived = TRUE
        WHERE bill_number = v_bill_num::TEXT
          AND platform = p_platform;

        RETURN jsonb_build_object('success', TRUE, 'message', 'Deleted successfully');
    END IF;

    -- =========================================================================
    -- SAVE: validate items, then CREATE or UPDATE
    -- =========================================================================
    IF jsonb_typeof(p_items) IS DISTINCT FROM 'array' THEN
        RAISE EXCEPTION 'SAVE requires items to be a JSON array.';
    END IF;

    IF jsonb_array_length(p_items) = 0 THEN
        RAISE EXCEPTION 'SAVE requires at least one item.';
    END IF;

    IF jsonb_typeof(p_totals) IS DISTINCT FROM 'object' THEN
        RAISE EXCEPTION 'SAVE requires a totals JSON object.';
    END IF;

    v_total_nos := COALESCE(NULLIF(BTRIM(p_totals->>'total_nos'), '')::NUMERIC, 0);
    v_total_quantity := COALESCE(NULLIF(BTRIM(p_totals->>'total_quantity'), '')::NUMERIC, 0);
    v_sub_total := COALESCE(NULLIF(BTRIM(p_totals->>'sub_total'), '')::NUMERIC, 0);
    v_gst_percent := COALESCE(NULLIF(BTRIM(p_totals->>'gst_percent'), '')::NUMERIC, 0);
    v_gst_amount := COALESCE(NULLIF(BTRIM(p_totals->>'gst_amount'), '')::NUMERIC, 0);
    v_grand_total := COALESCE(NULLIF(BTRIM(p_totals->>'grand_total'), '')::NUMERIC, 0);

    IF p_bill_date IS NULL OR BTRIM(p_bill_date) = '' THEN
        RAISE EXCEPTION 'Bill date is required for SAVE.';
    END IF;

    IF v_total_nos < 0 OR v_total_quantity < 0 OR v_sub_total < 0
       OR v_gst_percent < 0 OR v_gst_amount < 0 OR v_grand_total < 0 THEN
        RAISE EXCEPTION 'Document totals cannot be negative.';
    END IF;

    IF v_gst_percent > 100 THEN
        RAISE EXCEPTION 'GST percentage cannot exceed 100.';
    END IF;

    IF p_client_id IS NOT NULL AND NOT EXISTS (
        SELECT 1
        FROM public.clients c
        WHERE c.id = p_client_id
          AND c.platform = p_platform
    ) THEN
        RAISE EXCEPTION 'Client does not belong to this platform.';
    END IF;

    FOR v_item IN
        SELECT value FROM jsonb_array_elements(p_items)
    LOOP
        IF jsonb_typeof(v_item) IS DISTINCT FROM 'object' THEN
            RAISE EXCEPTION 'Every estimate item must be a JSON object.';
        END IF;

        v_input_pid := NULLIF(BTRIM(v_item->>'product_id'), '')::UUID;
        v_pid := v_input_pid;
        v_has_stock := NULL;
        v_alt_code := NULLIF(BTRIM(v_item->>'alternative_code_snapshot'), '');
        v_actual_code := NULLIF(BTRIM(v_item->>'actual_code_snapshot'), '');
        v_product_name := NULLIF(BTRIM(v_item->>'product_name_snapshot'), '');
        v_calc_type := UPPER(BTRIM(COALESCE(v_item->>'calculation_type_snapshot', '')));
        v_unit := NULLIF(BTRIM(v_item->>'unit_snapshot'), '');
        v_remark := NULLIF(BTRIM(v_item->>'remark'), '');

        v_length := NULLIF(BTRIM(v_item->>'length_snapshot'), '')::NUMERIC;
        v_width := NULLIF(BTRIM(v_item->>'width_snapshot'), '')::NUMERIC;
        v_nos := COALESCE(NULLIF(BTRIM(v_item->>'nos'), '')::NUMERIC, 0);
        v_quantity := COALESCE(NULLIF(BTRIM(v_item->>'quantity'), '')::NUMERIC, 0);
        v_rate := COALESCE(NULLIF(BTRIM(v_item->>'rate'), '')::NUMERIC, 0);
        v_discount := COALESCE(NULLIF(BTRIM(v_item->>'discount_percent'), '')::NUMERIC, 0);
        v_amount := COALESCE(NULLIF(BTRIM(v_item->>'amount'), '')::NUMERIC, 0);

        IF v_calc_type NOT IN ('QUANTITY', 'SQFT', 'INCH', 'FEET') THEN
            RAISE EXCEPTION 'Invalid calculation type for item %: %', v_idx, v_calc_type;
        END IF;

        IF v_length < 0 OR v_width < 0 OR v_nos < 0 OR v_quantity < 0
           OR v_rate < 0 OR v_amount < 0 OR v_discount < 0 OR v_discount > 100 THEN
            RAISE EXCEPTION 'Invalid negative value or discount for item %.', v_idx;
        END IF;

        v_qty := CASE
            WHEN v_calc_type IN ('SQFT', 'INCH', 'FEET') THEN v_nos
            ELSE v_quantity
        END;

        IF p_platform = 'laminea' THEN
            IF v_alt_code IS NOT NULL THEN
                SELECT
                    lpc.product_id,
                    lpc.alternative_code,
                    p.product_code,
                    p.product_name,
                    p.has_stock
                INTO
                    v_pid,
                    v_alt_code,
                    v_actual_code,
                    v_product_name,
                    v_has_stock
                FROM public.laminea_product_codes lpc
                JOIN public.products p ON p.id = lpc.product_id
                WHERE public.normalize_laminea_code(lpc.alternative_code)
                        = public.normalize_laminea_code(v_alt_code)
                  AND lpc.is_active = TRUE
                  AND p.in_laminea = TRUE
                  AND p.has_stock = TRUE
                  AND p.product_code IS NOT NULL
                  AND BTRIM(p.product_code) <> '';

                IF NOT FOUND THEN
                    RAISE EXCEPTION 'No active Laminea mapping found for alternative code %.', v_alt_code;
                END IF;

                IF v_input_pid IS NOT NULL AND v_input_pid <> v_pid THEN
                    RAISE EXCEPTION 'Alternative code does not match the submitted product for item %.', v_idx;
                END IF;
            ELSIF v_input_pid IS NOT NULL THEN
                -- Every Product Master item enabled for Laminea is selectable.
                -- Alternative-code mappings are optional. A directly selected
                -- stock-managed product still participates in stock movement.
                SELECT
                    p.product_name,
                    p.in_laminea,
                    p.has_stock,
                    NULLIF(BTRIM(p.product_code), '')
                INTO
                    v_product_name,
                    v_platform_enabled,
                    v_has_stock,
                    v_actual_code
                FROM public.products p
                WHERE p.id = v_input_pid;

                IF NOT FOUND THEN
                    RAISE EXCEPTION 'Product not found for item %.', v_idx;
                END IF;

                IF v_platform_enabled IS DISTINCT FROM TRUE THEN
                    RAISE EXCEPTION 'Product is not enabled for platform laminea.';
                END IF;

                -- No alternative code was selected. Keep it NULL so public
                -- outputs can omit this item/code; actual code is retained as
                -- an internal snapshot when Product Master provides one.
                v_pid := v_input_pid;
                v_alt_code := NULL;
            ELSIF v_actual_code IS NOT NULL THEN
                RAISE EXCEPTION 'Actual code cannot be supplied for an unmapped manual Laminea item.';
            END IF;
        ELSE
            -- Alternative/actual snapshots are exclusive to Laminea.
            v_alt_code := NULL;
            v_actual_code := NULL;

            IF v_pid IS NOT NULL THEN
                SELECT
                    p.product_name,
                    p.has_stock,
                    CASE p_platform
                        WHEN 'ccai' THEN p.in_ccai
                        WHEN 'dc' THEN p.in_dc
                        WHEN 'phs' THEN p.in_phs
                        ELSE FALSE
                    END
                INTO v_product_name, v_has_stock, v_platform_enabled
                FROM public.products p
                WHERE p.id = v_pid;

                IF NOT FOUND THEN
                    RAISE EXCEPTION 'Product not found for item %.', v_idx;
                END IF;

                IF v_platform_enabled IS DISTINCT FROM TRUE THEN
                    RAISE EXCEPTION 'Product is not enabled for platform %.', p_platform;
                END IF;
            END IF;
        END IF;

        -- Product Master items get their name from the database. Manual items
        -- must provide one explicitly.
        IF v_product_name IS NULL THEN
            RAISE EXCEPTION 'Product name is required for item %.', v_idx;
        END IF;

        v_new_effect := CASE
            WHEN v_pid IS NULL OR v_has_stock IS DISTINCT FROM TRUE THEN 0
            WHEN p_doc_type = 'ESTIMATE' THEN -v_qty
            WHEN p_doc_type = 'RETURN' THEN v_qty
            ELSE 0
        END;

        v_new_item := jsonb_build_object(
            'serial_number', v_idx,
            'product_id', v_pid,
            'product_name_snapshot', v_product_name,
            'length_snapshot', v_length,
            'width_snapshot', v_width,
            'nos', v_nos,
            'quantity', v_quantity,
            'unit_snapshot', v_unit,
            'rate', v_rate,
            'discount_percent', v_discount,
            'calculation_type_snapshot', v_calc_type,
            'amount', v_amount,
            'remark', v_remark,
            'actual_code_snapshot', v_actual_code,
            'alternative_code_snapshot', v_alt_code,
            'new_effect', v_new_effect
        );

        v_new_items := v_new_items || jsonb_build_array(v_new_item);
        v_idx := v_idx + 1;
    END LOOP;

    -- Lock and capture the current version only after the complete replacement
    -- payload has passed validation.
    IF p_estimate_id IS NOT NULL THEN
        v_est_id := p_estimate_id;

        SELECT e.type, e.bill_number
        INTO v_old_doc_type, v_bill_num
        FROM public.estimates e
        WHERE e.id = v_est_id
          AND e.platform = p_platform
        FOR UPDATE;

        IF NOT FOUND THEN
            RAISE EXCEPTION 'Estimate not found on this platform.';
        END IF;

        IF v_old_doc_type IN ('DELETED_ESTIMATE', 'DELETED_RETURN') THEN
            RAISE EXCEPTION 'Deleted documents cannot be edited.';
        END IF;

        IF v_old_doc_type NOT IN ('ESTIMATE', 'QUOTATION', 'RETURN') THEN
            RAISE EXCEPTION 'Unsupported existing document type: %', v_old_doc_type;
        END IF;

        SELECT COALESCE(
            jsonb_agg(to_jsonb(ei) ORDER BY ei.serial_number),
            '[]'::JSONB
        )
        INTO v_old_items
        FROM public.estimate_items ei
        WHERE ei.estimate_id = v_est_id;

        DELETE FROM public.estimate_items
        WHERE estimate_id = v_est_id;

        UPDATE public.estimates
        SET bill_date = p_bill_date,
            transport = UPPER(BTRIM(p_client_name)),
            client_name = UPPER(BTRIM(p_client_name)),
            client_mobile = BTRIM(p_client_mobile),
            order_by = UPPER(BTRIM(p_order_by)),
            client_id = p_client_id,
            prepared_by = UPPER(BTRIM(p_prepared_by)),
            site_name = NULLIF(UPPER(BTRIM(p_site_name)), ''),
            type = p_doc_type,
            total_nos = v_total_nos,
            total_quantity = v_total_quantity,
            sub_total = v_sub_total,
            gst_percent = v_gst_percent,
            gst_amount = v_gst_amount,
            grand_total = v_grand_total,
            previous_balance = COALESCE(p_previous_balance, 0),
            is_archived = FALSE,
            updated_at = NOW()
        WHERE id = v_est_id;
    ELSE
        -- p_bill_number is deliberately ignored. The database owns numbering.
        v_bill_num := public.get_next_bill_number(p_platform)::INTEGER;

        INSERT INTO public.estimates (
            bill_number, platform, platform_estimate_number, bill_date,
            transport, client_name, client_mobile, order_by, client_id,
            prepared_by, site_name, type, idempotency_key,
            total_nos, total_quantity, sub_total, gst_percent, gst_amount,
            grand_total, previous_balance, is_archived
        ) VALUES (
            v_bill_num,
            p_platform,
            v_bill_num,
            p_bill_date,
            UPPER(BTRIM(p_client_name)),
            UPPER(BTRIM(p_client_name)),
            BTRIM(p_client_mobile),
            UPPER(BTRIM(p_order_by)),
            p_client_id,
            UPPER(BTRIM(p_prepared_by)),
            NULLIF(UPPER(BTRIM(p_site_name)), ''),
            p_doc_type,
            p_idempotency_key,
            v_total_nos,
            v_total_quantity,
            v_sub_total,
            v_gst_percent,
            v_gst_amount,
            v_grand_total,
            COALESCE(p_previous_balance, 0),
            FALSE
        )
        RETURNING id INTO v_est_id;
    END IF;

    INSERT INTO public.estimate_items (
        estimate_id, serial_number, product_id, product_name_snapshot,
        length_snapshot, width_snapshot, nos, quantity, unit_snapshot,
        rate, discount_percent, calculation_type_snapshot, amount, remark,
        actual_code_snapshot, alternative_code_snapshot
    )
    SELECT
        v_est_id,
        (x.value->>'serial_number')::INTEGER,
        NULLIF(x.value->>'product_id', '')::UUID,
        x.value->>'product_name_snapshot',
        NULLIF(x.value->>'length_snapshot', '')::NUMERIC,
        NULLIF(x.value->>'width_snapshot', '')::NUMERIC,
        COALESCE(NULLIF(x.value->>'nos', '')::NUMERIC, 0),
        COALESCE(NULLIF(x.value->>'quantity', '')::NUMERIC, 0),
        x.value->>'unit_snapshot',
        COALESCE(NULLIF(x.value->>'rate', '')::NUMERIC, 0),
        COALESCE(NULLIF(x.value->>'discount_percent', '')::NUMERIC, 0),
        x.value->>'calculation_type_snapshot',
        COALESCE(NULLIF(x.value->>'amount', '')::NUMERIC, 0),
        x.value->>'remark',
        x.value->>'actual_code_snapshot',
        x.value->>'alternative_code_snapshot'
    FROM jsonb_array_elements(v_new_items) AS x(value)
    ORDER BY (x.value->>'serial_number')::INTEGER;

    v_product_ids := ARRAY(
        SELECT DISTINCT ids.id
        FROM (
            SELECT NULLIF(x.value->>'product_id', '')::UUID AS id
            FROM jsonb_array_elements(v_new_items) AS x(value)
            UNION
            SELECT NULLIF(x.value->>'product_id', '')::UUID AS id
            FROM jsonb_array_elements(v_old_items) AS x(value)
        ) ids
        WHERE ids.id IS NOT NULL
        ORDER BY ids.id
    );

    IF COALESCE(array_length(v_product_ids, 1), 0) > 0 THEN
        FOR v_rec IN
            SELECT p.id, COALESCE(p.stock, 0) AS stock
            FROM public.products p
            WHERE p.id = ANY(v_product_ids)
              AND p.has_stock = TRUE
            ORDER BY p.id
            FOR NO KEY UPDATE
        LOOP
            SELECT COALESCE(SUM(
                CASE
                    WHEN v_old_doc_type = 'ESTIMATE' THEN
                        -CASE
                            WHEN x.value->>'calculation_type_snapshot' IN ('SQFT', 'INCH', 'FEET')
                                THEN COALESCE(NULLIF(x.value->>'nos', '')::NUMERIC, 0)
                            ELSE COALESCE(NULLIF(x.value->>'quantity', '')::NUMERIC, 0)
                        END
                    WHEN v_old_doc_type = 'RETURN' THEN
                        CASE
                            WHEN x.value->>'calculation_type_snapshot' IN ('SQFT', 'INCH', 'FEET')
                                THEN COALESCE(NULLIF(x.value->>'nos', '')::NUMERIC, 0)
                            ELSE COALESCE(NULLIF(x.value->>'quantity', '')::NUMERIC, 0)
                        END
                    ELSE 0
                END
            ), 0)
            INTO v_old_effect
            FROM jsonb_array_elements(v_old_items) AS x(value)
            WHERE NULLIF(x.value->>'product_id', '')::UUID = v_rec.id;

            SELECT COALESCE(SUM(
                COALESCE(NULLIF(x.value->>'new_effect', '')::NUMERIC, 0)
            ), 0)
            INTO v_new_effect
            FROM jsonb_array_elements(v_new_items) AS x(value)
            WHERE NULLIF(x.value->>'product_id', '')::UUID = v_rec.id;

            v_delta := v_new_effect - v_old_effect;

            IF v_delta <> 0 THEN

                UPDATE public.products
                SET stock = COALESCE(stock, 0) + v_delta
                WHERE id = v_rec.id;

                v_history_type := CASE
                    WHEN p_estimate_id IS NULL AND p_doc_type = 'ESTIMATE' THEN 'ESTIMATE_DEDUCT'
                    WHEN p_estimate_id IS NULL AND p_doc_type = 'RETURN' THEN 'RETURN_ADD'
                    WHEN v_old_doc_type = 'QUOTATION' AND p_doc_type = 'ESTIMATE' THEN 'QUOTATION_CONVERT'
                    WHEN v_old_doc_type = 'ESTIMATE' AND p_doc_type = 'QUOTATION' THEN 'REVERT_TO_QUOTATION'
                    WHEN v_old_doc_type = p_doc_type AND p_doc_type = 'ESTIMATE' THEN 'ESTIMATE_UPDATE'
                    WHEN v_old_doc_type = p_doc_type AND p_doc_type = 'RETURN' THEN 'RETURN_UPDATE'
                    ELSE COALESCE(v_old_doc_type, 'NEW') || '_TO_' || p_doc_type
                END;

                -- Insert one history row per alternative code. The sum of these
                -- rows is exactly the aggregate product stock change above.
                WITH old_code_effects AS (
                    SELECT
                        COALESCE(
                            NULLIF(public.normalize_laminea_code(x.value->>'alternative_code_snapshot'), ''),
                            ''
                        ) AS code_key,
                        SUM(CASE
                            WHEN v_old_doc_type = 'ESTIMATE' THEN
                                -CASE
                                    WHEN x.value->>'calculation_type_snapshot' IN ('SQFT', 'INCH', 'FEET')
                                        THEN COALESCE(NULLIF(x.value->>'nos', '')::NUMERIC, 0)
                                    ELSE COALESCE(NULLIF(x.value->>'quantity', '')::NUMERIC, 0)
                                END
                            WHEN v_old_doc_type = 'RETURN' THEN
                                CASE
                                    WHEN x.value->>'calculation_type_snapshot' IN ('SQFT', 'INCH', 'FEET')
                                        THEN COALESCE(NULLIF(x.value->>'nos', '')::NUMERIC, 0)
                                    ELSE COALESCE(NULLIF(x.value->>'quantity', '')::NUMERIC, 0)
                                END
                            ELSE 0
                        END) AS effect
                    FROM jsonb_array_elements(v_old_items) AS x(value)
                    WHERE NULLIF(x.value->>'product_id', '')::UUID = v_rec.id
                    GROUP BY 1
                ),
                new_code_effects AS (
                    SELECT
                        COALESCE(
                            NULLIF(public.normalize_laminea_code(x.value->>'alternative_code_snapshot'), ''),
                            ''
                        ) AS code_key,
                        SUM(COALESCE(NULLIF(x.value->>'new_effect', '')::NUMERIC, 0)) AS effect
                    FROM jsonb_array_elements(v_new_items) AS x(value)
                    WHERE NULLIF(x.value->>'product_id', '')::UUID = v_rec.id
                    GROUP BY 1
                ),
                code_keys AS (
                    SELECT code_key FROM old_code_effects
                    UNION
                    SELECT code_key FROM new_code_effects
                )
                INSERT INTO public.stock_history (
                    platform, product_id, change_type, quantity_changed,
                    estimate_id, bill_number, site_name, alternative_code
                )
                SELECT
                    p_platform,
                    v_rec.id,
                    v_history_type,
                    COALESCE(n.effect, 0) - COALESCE(o.effect, 0),
                    v_est_id,
                    v_bill_num::TEXT,
                    p_site_name,
                    NULLIF(k.code_key, '')
                FROM code_keys k
                LEFT JOIN old_code_effects o USING (code_key)
                LEFT JOIN new_code_effects n USING (code_key)
                WHERE COALESCE(n.effect, 0) - COALESCE(o.effect, 0) <> 0;
            END IF;
        END LOOP;
    END IF;

    -- Always clear the old ledger rows for this platform/bill before rebuilding.
    DELETE FROM public.client_purchases
    WHERE bill_number = v_bill_num::TEXT
      AND platform = p_platform;

    IF p_doc_type IN ('ESTIMATE', 'RETURN') AND p_client_id IS NOT NULL THEN
        INSERT INTO public.client_purchases (
            client_id, product_id, product_name, quantity, unit, rate, amount,
            bill_number, bill_date, platform, is_archived
        )
        SELECT
            p_client_id,
            NULLIF(x.value->>'product_id', '')::UUID,
            COALESCE(NULLIF(x.value->>'product_name_snapshot', ''), 'Manual Item'),
            CASE WHEN p_doc_type = 'RETURN' THEN -1 ELSE 1 END *
                CASE
                    WHEN x.value->>'calculation_type_snapshot' IN ('SQFT', 'INCH', 'FEET')
                        THEN COALESCE(NULLIF(x.value->>'nos', '')::NUMERIC, 0)
                    ELSE COALESCE(NULLIF(x.value->>'quantity', '')::NUMERIC, 0)
                END,
            CASE
                WHEN x.value->>'calculation_type_snapshot' IN ('SQFT', 'INCH', 'FEET') THEN 'Nos.'
                ELSE COALESCE(x.value->>'unit_snapshot', '')
            END,
            COALESCE(NULLIF(x.value->>'rate', '')::NUMERIC, 0),
            CASE WHEN p_doc_type = 'RETURN' THEN -1 ELSE 1 END *
                COALESCE(NULLIF(x.value->>'amount', '')::NUMERIC, 0),
            v_bill_num::TEXT,
            p_bill_date,
            p_platform,
            FALSE
        FROM jsonb_array_elements(v_new_items) AS x(value)
        WHERE
            CASE
                WHEN x.value->>'calculation_type_snapshot' IN ('SQFT', 'INCH', 'FEET')
                    THEN COALESCE(NULLIF(x.value->>'nos', '')::NUMERIC, 0)
                ELSE COALESCE(NULLIF(x.value->>'quantity', '')::NUMERIC, 0)
            END > 0
            OR COALESCE(NULLIF(x.value->>'amount', '')::NUMERIC, 0) > 0;
    END IF;

    IF p_site_name IS NOT NULL AND BTRIM(p_site_name) <> '' THEN
        INSERT INTO public.sites (site_name, platform)
        VALUES (UPPER(BTRIM(p_site_name)), p_platform)
        ON CONFLICT (platform, site_name) DO NOTHING;
    END IF;

    RETURN jsonb_build_object(
        'success', TRUE,
        'estimate_id', v_est_id,
        'bill_number', v_bill_num
    );
END;
$$;

REVOKE ALL ON FUNCTION public.process_estimate_atomic(
    TEXT, UUID, UUID, TEXT, TEXT, INTEGER, TEXT, UUID, TEXT, TEXT, TEXT, TEXT,
    TEXT, JSONB, JSONB, NUMERIC
) FROM PUBLIC, anon;

GRANT EXECUTE ON FUNCTION public.process_estimate_atomic(
    TEXT, UUID, UUID, TEXT, TEXT, INTEGER, TEXT, UUID, TEXT, TEXT, TEXT, TEXT,
    TEXT, JSONB, JSONB, NUMERIC
) TO authenticated;

COMMIT;


-- ==========================================
-- FILE: 05_process_estimate_patch.sql
-- ==========================================

BEGIN;

-- =============================================================================
-- File: 05_process_estimate_patch.sql
-- Description: Patches the process_estimate_atomic RPC to allow inactive Laminea 
--              codes when editing historical documents that already contain them.
-- =============================================================================

CREATE OR REPLACE FUNCTION public.process_estimate_atomic(
    p_action TEXT,
    p_estimate_id UUID,
    p_idempotency_key UUID,
    p_platform TEXT,
    p_doc_type TEXT,
    p_bill_number INTEGER DEFAULT NULL,
    p_bill_date TEXT DEFAULT NULL,
    p_client_id UUID DEFAULT NULL,
    p_client_name TEXT DEFAULT NULL,
    p_client_mobile TEXT DEFAULT NULL,
    p_prepared_by TEXT DEFAULT NULL,
    p_order_by TEXT DEFAULT NULL,
    p_site_name TEXT DEFAULT NULL,
    p_totals JSONB DEFAULT NULL,
    p_items JSONB DEFAULT NULL,
    p_previous_balance NUMERIC DEFAULT 0
) RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_est_id UUID;
    v_bill_num INTEGER;
    v_old_doc_type TEXT;

    v_item JSONB;
    v_new_item JSONB;
    v_old_items JSONB := '[]'::JSONB;
    v_new_items JSONB := '[]'::JSONB;
    v_idx INTEGER := 1;

    v_input_pid UUID;
    v_pid UUID;
    v_product_name TEXT;
    v_platform_enabled BOOLEAN;
    v_has_stock BOOLEAN;
    v_alt_code TEXT;
    v_actual_code TEXT;
    v_calc_type TEXT;
    v_unit TEXT;
    v_remark TEXT;

    v_length NUMERIC;
    v_width NUMERIC;
    v_nos NUMERIC;
    v_quantity NUMERIC;
    v_rate NUMERIC;
    v_discount NUMERIC;
    v_amount NUMERIC;
    v_qty NUMERIC;

    v_total_nos NUMERIC;
    v_total_quantity NUMERIC;
    v_sub_total NUMERIC;
    v_gst_percent NUMERIC;
    v_gst_amount NUMERIC;
    v_grand_total NUMERIC;

    v_old_effect NUMERIC;
    v_new_effect NUMERIC;
    v_delta NUMERIC;
    v_product_ids UUID[];
    v_history_type TEXT;
    v_rec RECORD;
BEGIN
    -- -------------------------------------------------------------------------
    -- Authentication and request normalization
    -- -------------------------------------------------------------------------
    IF public.is_active_staff() IS DISTINCT FROM TRUE THEN
        RAISE EXCEPTION 'Unauthorized: active staff session required.';
    END IF;

    p_action := UPPER(BTRIM(COALESCE(p_action, '')));
    p_platform := LOWER(BTRIM(COALESCE(p_platform, '')));
    p_doc_type := UPPER(BTRIM(COALESCE(p_doc_type, '')));

    IF p_action NOT IN ('SAVE', 'DELETE', 'REVERT') THEN
        RAISE EXCEPTION 'Invalid action: %', p_action;
    END IF;

    IF p_platform NOT IN ('ccai', 'dc', 'laminea', 'phs') THEN
        RAISE EXCEPTION 'Invalid platform: %', p_platform;
    END IF;

    IF p_action = 'SAVE' AND p_doc_type NOT IN ('ESTIMATE', 'QUOTATION', 'RETURN') THEN
        RAISE EXCEPTION 'Invalid document type for SAVE: %', p_doc_type;
    END IF;

    -- -------------------------------------------------------------------------
    -- Idempotency for document creation
    -- -------------------------------------------------------------------------
    IF p_action = 'SAVE' AND p_estimate_id IS NULL THEN
        IF p_idempotency_key IS NULL THEN
            RAISE EXCEPTION 'Idempotency key is required when creating a document.';
        END IF;

        PERFORM pg_catalog.pg_advisory_xact_lock(
            pg_catalog.hashtextextended(p_idempotency_key::TEXT, 0)
        );

        SELECT e.id, e.bill_number
        INTO v_est_id, v_bill_num
        FROM public.estimates e
        WHERE e.idempotency_key = p_idempotency_key
          AND e.platform = p_platform
        LIMIT 1;

        IF FOUND THEN
            RETURN jsonb_build_object(
                'success', TRUE,
                'estimate_id', v_est_id,
                'bill_number', v_bill_num,
                'message', 'Already processed'
            );
        END IF;
    END IF;

    -- =========================================================================
    -- REVERT: ESTIMATE -> QUOTATION
    -- =========================================================================
    IF p_action = 'REVERT' THEN
        IF p_estimate_id IS NULL THEN
            RAISE EXCEPTION 'Estimate ID is required for REVERT.';
        END IF;

        SELECT e.type, e.bill_number, e.site_name
        INTO v_old_doc_type, v_bill_num, p_site_name
        FROM public.estimates e
        WHERE e.id = p_estimate_id
          AND e.platform = p_platform
        FOR UPDATE;

        IF NOT FOUND THEN
            RAISE EXCEPTION 'Estimate not found on this platform.';
        END IF;

        IF v_old_doc_type = 'QUOTATION' THEN
            RETURN jsonb_build_object('success', TRUE, 'message', 'Already a quotation');
        END IF;

        IF v_old_doc_type <> 'ESTIMATE' THEN
            RAISE EXCEPTION 'Only an ESTIMATE can be reverted to QUOTATION.';
        END IF;

        v_product_ids := ARRAY(
            SELECT DISTINCT ei.product_id
            FROM public.estimate_items ei
            WHERE ei.estimate_id = p_estimate_id
              AND ei.product_id IS NOT NULL
            ORDER BY ei.product_id
        );

        IF COALESCE(array_length(v_product_ids, 1), 0) > 0 THEN
            FOR v_rec IN
                SELECT p.id, COALESCE(p.stock, 0) AS stock
                FROM public.products p
                WHERE p.id = ANY(v_product_ids)
                  AND p.has_stock = TRUE
                ORDER BY p.id
                FOR NO KEY UPDATE
            LOOP
                SELECT COALESCE(SUM(
                    CASE
                        WHEN ei.calculation_type_snapshot IN ('SQFT', 'INCH', 'FEET')
                            THEN COALESCE(ei.nos, 0)
                        ELSE COALESCE(ei.quantity, 0)
                    END
                ), 0)
                INTO v_delta
                FROM public.estimate_items ei
                WHERE ei.estimate_id = p_estimate_id
                  AND ei.product_id = v_rec.id;

                IF v_delta > 0 THEN
                    UPDATE public.products
                    SET stock = COALESCE(stock, 0) + v_delta
                    WHERE id = v_rec.id;

                    INSERT INTO public.stock_history (
                        platform, product_id, change_type, quantity_changed,
                        estimate_id, bill_number, site_name, alternative_code
                    )
                    SELECT
                        p_platform,
                        v_rec.id,
                        'REVERT_TO_QUOTATION',
                        SUM(CASE
                            WHEN ei.calculation_type_snapshot IN ('SQFT', 'INCH', 'FEET')
                                THEN COALESCE(ei.nos, 0)
                            ELSE COALESCE(ei.quantity, 0)
                        END),
                        p_estimate_id,
                        v_bill_num::TEXT,
                        p_site_name,
                        NULLIF(public.normalize_laminea_code(ei.alternative_code_snapshot), '')
                    FROM public.estimate_items ei
                    WHERE ei.estimate_id = p_estimate_id
                      AND ei.product_id = v_rec.id
                    GROUP BY NULLIF(public.normalize_laminea_code(ei.alternative_code_snapshot), '')
                    HAVING SUM(CASE
                        WHEN ei.calculation_type_snapshot IN ('SQFT', 'INCH', 'FEET')
                            THEN COALESCE(ei.nos, 0)
                        ELSE COALESCE(ei.quantity, 0)
                    END) <> 0;
                END IF;
            END LOOP;
        END IF;

        DELETE FROM public.client_purchases
        WHERE bill_number = v_bill_num::TEXT
          AND platform = p_platform;

        UPDATE public.estimates
        SET type = 'QUOTATION',
            is_archived = FALSE,
            updated_at = NOW()
        WHERE id = p_estimate_id;

        RETURN jsonb_build_object('success', TRUE, 'message', 'Reverted to quotation successfully');
    END IF;

    -- =========================================================================
    -- DELETE
    -- =========================================================================
    IF p_action = 'DELETE' THEN
        IF p_estimate_id IS NULL THEN
            RAISE EXCEPTION 'Estimate ID is required for DELETE.';
        END IF;

        SELECT e.type, e.bill_number, e.site_name
        INTO v_old_doc_type, v_bill_num, p_site_name
        FROM public.estimates e
        WHERE e.id = p_estimate_id
          AND e.platform = p_platform
        FOR UPDATE;

        IF NOT FOUND THEN
            RAISE EXCEPTION 'Estimate not found on this platform.';
        END IF;

        IF v_old_doc_type IN ('DELETED_ESTIMATE', 'DELETED_RETURN') THEN
            RETURN jsonb_build_object('success', TRUE, 'message', 'Already deleted');
        END IF;

        IF v_old_doc_type = 'QUOTATION' THEN
            DELETE FROM public.client_purchases
            WHERE bill_number = v_bill_num::TEXT
              AND platform = p_platform;

            DELETE FROM public.estimates
            WHERE id = p_estimate_id;

            RETURN jsonb_build_object('success', TRUE, 'message', 'Quotation deleted successfully');
        END IF;

        IF v_old_doc_type NOT IN ('ESTIMATE', 'RETURN') THEN
            RAISE EXCEPTION 'Unsupported document state for DELETE: %', v_old_doc_type;
        END IF;

        v_product_ids := ARRAY(
            SELECT DISTINCT ei.product_id
            FROM public.estimate_items ei
            WHERE ei.estimate_id = p_estimate_id
              AND ei.product_id IS NOT NULL
            ORDER BY ei.product_id
        );

        IF COALESCE(array_length(v_product_ids, 1), 0) > 0 THEN
            FOR v_rec IN
                SELECT p.id, COALESCE(p.stock, 0) AS stock
                FROM public.products p
                WHERE p.id = ANY(v_product_ids)
                  AND p.has_stock = TRUE
                ORDER BY p.id
                FOR NO KEY UPDATE
            LOOP
                SELECT COALESCE(SUM(
                    CASE
                        WHEN ei.calculation_type_snapshot IN ('SQFT', 'INCH', 'FEET')
                            THEN COALESCE(ei.nos, 0)
                        ELSE COALESCE(ei.quantity, 0)
                    END
                ), 0)
                INTO v_qty
                FROM public.estimate_items ei
                WHERE ei.estimate_id = p_estimate_id
                  AND ei.product_id = v_rec.id;

                IF v_qty > 0 THEN
                    v_delta := CASE
                        WHEN v_old_doc_type = 'ESTIMATE' THEN v_qty
                        ELSE -v_qty
                    END;


                    UPDATE public.products
                    SET stock = COALESCE(stock, 0) + v_delta
                    WHERE id = v_rec.id;

                    v_history_type := CASE
                        WHEN v_old_doc_type = 'ESTIMATE' THEN 'ESTIMATE_DELETED_RESTORE'
                        ELSE 'RETURN_DELETED_DEDUCT'
                    END;

                    INSERT INTO public.stock_history (
                        platform, product_id, change_type, quantity_changed,
                        estimate_id, bill_number, site_name, alternative_code
                    )
                    SELECT
                        p_platform,
                        v_rec.id,
                        v_history_type,
                        SUM(CASE
                            WHEN ei.calculation_type_snapshot IN ('SQFT', 'INCH', 'FEET')
                                THEN COALESCE(ei.nos, 0)
                            ELSE COALESCE(ei.quantity, 0)
                        END) * CASE WHEN v_old_doc_type = 'ESTIMATE' THEN 1 ELSE -1 END,
                        p_estimate_id,
                        v_bill_num::TEXT,
                        p_site_name,
                        NULLIF(public.normalize_laminea_code(ei.alternative_code_snapshot), '')
                    FROM public.estimate_items ei
                    WHERE ei.estimate_id = p_estimate_id
                      AND ei.product_id = v_rec.id
                    GROUP BY NULLIF(public.normalize_laminea_code(ei.alternative_code_snapshot), '')
                    HAVING SUM(CASE
                        WHEN ei.calculation_type_snapshot IN ('SQFT', 'INCH', 'FEET')
                            THEN COALESCE(ei.nos, 0)
                        ELSE COALESCE(ei.quantity, 0)
                    END) <> 0;
                END IF;
            END LOOP;
        END IF;

        UPDATE public.estimates
        SET type = CASE
                WHEN v_old_doc_type = 'ESTIMATE' THEN 'DELETED_ESTIMATE'
                ELSE 'DELETED_RETURN'
            END,
            is_archived = TRUE,
            updated_at = NOW()
        WHERE id = p_estimate_id;

        UPDATE public.client_purchases
        SET is_archived = TRUE
        WHERE bill_number = v_bill_num::TEXT
          AND platform = p_platform;

        RETURN jsonb_build_object('success', TRUE, 'message', 'Deleted successfully');
    END IF;

    -- =========================================================================
    -- SAVE: validate items, then CREATE or UPDATE
    -- =========================================================================
    IF jsonb_typeof(p_items) IS DISTINCT FROM 'array' THEN
        RAISE EXCEPTION 'SAVE requires items to be a JSON array.';
    END IF;

    IF jsonb_array_length(p_items) = 0 THEN
        RAISE EXCEPTION 'SAVE requires at least one item.';
    END IF;

    IF jsonb_typeof(p_totals) IS DISTINCT FROM 'object' THEN
        RAISE EXCEPTION 'SAVE requires a totals JSON object.';
    END IF;

    v_total_nos := COALESCE(NULLIF(BTRIM(p_totals->>'total_nos'), '')::NUMERIC, 0);
    v_total_quantity := COALESCE(NULLIF(BTRIM(p_totals->>'total_quantity'), '')::NUMERIC, 0);
    v_sub_total := COALESCE(NULLIF(BTRIM(p_totals->>'sub_total'), '')::NUMERIC, 0);
    v_gst_percent := COALESCE(NULLIF(BTRIM(p_totals->>'gst_percent'), '')::NUMERIC, 0);
    v_gst_amount := COALESCE(NULLIF(BTRIM(p_totals->>'gst_amount'), '')::NUMERIC, 0);
    v_grand_total := COALESCE(NULLIF(BTRIM(p_totals->>'grand_total'), '')::NUMERIC, 0);

    IF p_bill_date IS NULL OR BTRIM(p_bill_date) = '' THEN
        RAISE EXCEPTION 'Bill date is required for SAVE.';
    END IF;

    IF v_total_nos < 0 OR v_total_quantity < 0 OR v_sub_total < 0
       OR v_gst_percent < 0 OR v_gst_amount < 0 OR v_grand_total < 0 THEN
        RAISE EXCEPTION 'Document totals cannot be negative.';
    END IF;

    IF v_gst_percent > 100 THEN
        RAISE EXCEPTION 'GST percentage cannot exceed 100.';
    END IF;

    IF p_client_id IS NOT NULL AND NOT EXISTS (
        SELECT 1
        FROM public.clients c
        WHERE c.id = p_client_id
          AND c.platform = p_platform
    ) THEN
        RAISE EXCEPTION 'Client does not belong to this platform.';
    END IF;

    -- Lock and capture the current version BEFORE validating items
    -- so that we can verify inactive Laminea mappings against v_old_items.
    IF p_estimate_id IS NOT NULL THEN
        v_est_id := p_estimate_id;

        SELECT e.type, e.bill_number
        INTO v_old_doc_type, v_bill_num
        FROM public.estimates e
        WHERE e.id = v_est_id
          AND e.platform = p_platform
        FOR UPDATE;

        IF NOT FOUND THEN
            RAISE EXCEPTION 'Estimate not found on this platform.';
        END IF;

        IF v_old_doc_type IN ('DELETED_ESTIMATE', 'DELETED_RETURN') THEN
            RAISE EXCEPTION 'Deleted documents cannot be edited.';
        END IF;

        IF v_old_doc_type NOT IN ('ESTIMATE', 'QUOTATION', 'RETURN') THEN
            RAISE EXCEPTION 'Unsupported existing document type: %', v_old_doc_type;
        END IF;

        SELECT COALESCE(
            jsonb_agg(to_jsonb(ei) ORDER BY ei.serial_number),
            '[]'::JSONB
        )
        INTO v_old_items
        FROM public.estimate_items ei
        WHERE ei.estimate_id = v_est_id;
    END IF;

    FOR v_item IN
        SELECT value FROM jsonb_array_elements(p_items)
    LOOP
        IF jsonb_typeof(v_item) IS DISTINCT FROM 'object' THEN
            RAISE EXCEPTION 'Every estimate item must be a JSON object.';
        END IF;

        v_input_pid := NULLIF(BTRIM(v_item->>'product_id'), '')::UUID;
        v_pid := v_input_pid;
        v_has_stock := NULL;
        v_alt_code := NULLIF(BTRIM(v_item->>'alternative_code_snapshot'), '');
        v_actual_code := NULLIF(BTRIM(v_item->>'actual_code_snapshot'), '');
        v_product_name := NULLIF(BTRIM(v_item->>'product_name_snapshot'), '');
        v_calc_type := UPPER(BTRIM(COALESCE(v_item->>'calculation_type_snapshot', '')));
        v_unit := NULLIF(BTRIM(v_item->>'unit_snapshot'), '');
        v_remark := NULLIF(BTRIM(v_item->>'remark'), '');

        v_length := NULLIF(BTRIM(v_item->>'length_snapshot'), '')::NUMERIC;
        v_width := NULLIF(BTRIM(v_item->>'width_snapshot'), '')::NUMERIC;
        v_nos := COALESCE(NULLIF(BTRIM(v_item->>'nos'), '')::NUMERIC, 0);
        v_quantity := COALESCE(NULLIF(BTRIM(v_item->>'quantity'), '')::NUMERIC, 0);
        v_rate := COALESCE(NULLIF(BTRIM(v_item->>'rate'), '')::NUMERIC, 0);
        v_discount := COALESCE(NULLIF(BTRIM(v_item->>'discount_percent'), '')::NUMERIC, 0);
        v_amount := COALESCE(NULLIF(BTRIM(v_item->>'amount'), '')::NUMERIC, 0);

        IF v_calc_type NOT IN ('QUANTITY', 'SQFT', 'INCH', 'FEET') THEN
            RAISE EXCEPTION 'Invalid calculation type for item %: %', v_idx, v_calc_type;
        END IF;

        IF v_length < 0 OR v_width < 0 OR v_nos < 0 OR v_quantity < 0
           OR v_rate < 0 OR v_amount < 0 OR v_discount < 0 OR v_discount > 100 THEN
            RAISE EXCEPTION 'Invalid negative value or discount for item %.', v_idx;
        END IF;

        v_qty := CASE
            WHEN v_calc_type IN ('SQFT', 'INCH', 'FEET') THEN v_nos
            ELSE v_quantity
        END;

        IF p_platform = 'laminea' THEN
            IF v_alt_code IS NOT NULL THEN
                SELECT
                    lpc.product_id,
                    lpc.alternative_code,
                    p.product_code,
                    p.product_name,
                    p.has_stock
                INTO
                    v_pid,
                    v_alt_code,
                    v_actual_code,
                    v_product_name,
                    v_has_stock
                FROM public.laminea_product_codes lpc
                JOIN public.products p ON p.id = lpc.product_id
                WHERE public.normalize_laminea_code(lpc.alternative_code)
                        = public.normalize_laminea_code(v_alt_code)
                  AND (
                      lpc.is_active = TRUE
                      OR (
                          p_estimate_id IS NOT NULL 
                          AND EXISTS (
                              SELECT 1
                              FROM jsonb_array_elements(v_old_items) AS x(val)
                              WHERE public.normalize_laminea_code(x.val->>'alternative_code_snapshot') = public.normalize_laminea_code(v_alt_code)
                                AND NULLIF(x.val->>'product_id', '')::UUID = lpc.product_id
                          )
                      )
                  )
                  AND p.in_laminea = TRUE
                  AND p.has_stock = TRUE
                  AND p.product_code IS NOT NULL
                  AND BTRIM(p.product_code) <> '';

                IF NOT FOUND THEN
                    RAISE EXCEPTION 'No active Laminea mapping found for alternative code %.', v_alt_code;
                END IF;

                IF v_input_pid IS NOT NULL AND v_input_pid <> v_pid THEN
                    RAISE EXCEPTION 'Alternative code does not match the submitted product for item %.', v_idx;
                END IF;
            ELSIF v_input_pid IS NOT NULL THEN
                SELECT
                    p.product_name,
                    p.in_laminea,
                    p.has_stock,
                    NULLIF(BTRIM(p.product_code), '')
                INTO
                    v_product_name,
                    v_platform_enabled,
                    v_has_stock,
                    v_actual_code
                FROM public.products p
                WHERE p.id = v_input_pid;

                IF NOT FOUND THEN
                    RAISE EXCEPTION 'Product not found for item %.', v_idx;
                END IF;

                IF v_platform_enabled IS DISTINCT FROM TRUE THEN
                    RAISE EXCEPTION 'Product is not enabled for platform laminea.';
                END IF;

                v_pid := v_input_pid;
                v_alt_code := NULL;
            ELSIF v_actual_code IS NOT NULL THEN
                RAISE EXCEPTION 'Actual code cannot be supplied for an unmapped manual Laminea item.';
            END IF;
        ELSE
            v_alt_code := NULL;
            v_actual_code := NULL;

            IF v_pid IS NOT NULL THEN
                SELECT
                    p.product_name,
                    p.has_stock,
                    CASE p_platform
                        WHEN 'ccai' THEN p.in_ccai
                        WHEN 'dc' THEN p.in_dc
                        WHEN 'phs' THEN p.in_phs
                        ELSE FALSE
                    END
                INTO v_product_name, v_has_stock, v_platform_enabled
                FROM public.products p
                WHERE p.id = v_pid;

                IF NOT FOUND THEN
                    RAISE EXCEPTION 'Product not found for item %.', v_idx;
                END IF;

                IF v_platform_enabled IS DISTINCT FROM TRUE THEN
                    RAISE EXCEPTION 'Product is not enabled for platform %.', p_platform;
                END IF;
            END IF;
        END IF;

        IF v_product_name IS NULL THEN
            RAISE EXCEPTION 'Product name is required for item %.', v_idx;
        END IF;

        v_new_effect := CASE
            WHEN v_pid IS NULL OR v_has_stock IS DISTINCT FROM TRUE THEN 0
            WHEN p_doc_type = 'ESTIMATE' THEN -v_qty
            WHEN p_doc_type = 'RETURN' THEN v_qty
            ELSE 0
        END;

        v_new_item := jsonb_build_object(
            'serial_number', v_idx,
            'product_id', v_pid,
            'product_name_snapshot', v_product_name,
            'length_snapshot', v_length,
            'width_snapshot', v_width,
            'nos', v_nos,
            'quantity', v_quantity,
            'unit_snapshot', v_unit,
            'rate', v_rate,
            'discount_percent', v_discount,
            'calculation_type_snapshot', v_calc_type,
            'amount', v_amount,
            'remark', v_remark,
            'actual_code_snapshot', v_actual_code,
            'alternative_code_snapshot', v_alt_code,
            'new_effect', v_new_effect
        );

        v_new_items := v_new_items || jsonb_build_array(v_new_item);
        v_idx := v_idx + 1;
    END LOOP;

    -- The locking/extraction block that was originally here has been moved up!
    IF p_estimate_id IS NOT NULL THEN
        DELETE FROM public.estimate_items
        WHERE estimate_id = v_est_id;

        UPDATE public.estimates
        SET bill_date = p_bill_date,
            transport = UPPER(BTRIM(p_client_name)),
            client_name = UPPER(BTRIM(p_client_name)),
            client_mobile = BTRIM(p_client_mobile),
            order_by = UPPER(BTRIM(p_order_by)),
            client_id = p_client_id,
            prepared_by = UPPER(BTRIM(p_prepared_by)),
            site_name = NULLIF(UPPER(BTRIM(p_site_name)), ''),
            type = p_doc_type,
            total_nos = v_total_nos,
            total_quantity = v_total_quantity,
            sub_total = v_sub_total,
            gst_percent = v_gst_percent,
            gst_amount = v_gst_amount,
            grand_total = v_grand_total,
            previous_balance = COALESCE(p_previous_balance, 0),
            is_archived = FALSE,
            updated_at = NOW()
        WHERE id = v_est_id;
    ELSE
        -- p_bill_number is deliberately ignored. The database owns numbering.
        v_bill_num := public.get_next_bill_number(p_platform)::INTEGER;

        INSERT INTO public.estimates (
            bill_number, platform, platform_estimate_number, bill_date,
            transport, client_name, client_mobile, order_by, client_id,
            prepared_by, site_name, type, idempotency_key,
            total_nos, total_quantity, sub_total, gst_percent, gst_amount,
            grand_total, previous_balance, is_archived
        ) VALUES (
            v_bill_num,
            p_platform,
            v_bill_num,
            p_bill_date,
            UPPER(BTRIM(p_client_name)),
            UPPER(BTRIM(p_client_name)),
            BTRIM(p_client_mobile),
            UPPER(BTRIM(p_order_by)),
            p_client_id,
            UPPER(BTRIM(p_prepared_by)),
            NULLIF(UPPER(BTRIM(p_site_name)), ''),
            p_doc_type,
            p_idempotency_key,
            v_total_nos,
            v_total_quantity,
            v_sub_total,
            v_gst_percent,
            v_gst_amount,
            v_grand_total,
            COALESCE(p_previous_balance, 0),
            FALSE
        )
        RETURNING id INTO v_est_id;
    END IF;

    INSERT INTO public.estimate_items (
        estimate_id, serial_number, product_id, product_name_snapshot,
        length_snapshot, width_snapshot, nos, quantity, unit_snapshot,
        rate, discount_percent, calculation_type_snapshot, amount, remark,
        actual_code_snapshot, alternative_code_snapshot
    )
    SELECT
        v_est_id,
        (x.value->>'serial_number')::INTEGER,
        NULLIF(x.value->>'product_id', '')::UUID,
        x.value->>'product_name_snapshot',
        NULLIF(x.value->>'length_snapshot', '')::NUMERIC,
        NULLIF(x.value->>'width_snapshot', '')::NUMERIC,
        COALESCE(NULLIF(x.value->>'nos', '')::NUMERIC, 0),
        COALESCE(NULLIF(x.value->>'quantity', '')::NUMERIC, 0),
        x.value->>'unit_snapshot',
        COALESCE(NULLIF(x.value->>'rate', '')::NUMERIC, 0),
        COALESCE(NULLIF(x.value->>'discount_percent', '')::NUMERIC, 0),
        x.value->>'calculation_type_snapshot',
        COALESCE(NULLIF(x.value->>'amount', '')::NUMERIC, 0),
        x.value->>'remark',
        x.value->>'actual_code_snapshot',
        x.value->>'alternative_code_snapshot'
    FROM jsonb_array_elements(v_new_items) AS x(value)
    ORDER BY (x.value->>'serial_number')::INTEGER;

    v_product_ids := ARRAY(
        SELECT DISTINCT ids.id
        FROM (
            SELECT NULLIF(x.value->>'product_id', '')::UUID AS id
            FROM jsonb_array_elements(v_new_items) AS x(value)
            UNION
            SELECT NULLIF(x.value->>'product_id', '')::UUID AS id
            FROM jsonb_array_elements(v_old_items) AS x(value)
        ) ids
        WHERE ids.id IS NOT NULL
        ORDER BY ids.id
    );

    IF COALESCE(array_length(v_product_ids, 1), 0) > 0 THEN
        FOR v_rec IN
            SELECT p.id, COALESCE(p.stock, 0) AS stock
            FROM public.products p
            WHERE p.id = ANY(v_product_ids)
              AND p.has_stock = TRUE
            ORDER BY p.id
            FOR NO KEY UPDATE
        LOOP
            SELECT COALESCE(SUM(
                CASE
                    WHEN v_old_doc_type = 'ESTIMATE' THEN
                        -CASE
                            WHEN x.value->>'calculation_type_snapshot' IN ('SQFT', 'INCH', 'FEET')
                                THEN COALESCE(NULLIF(x.value->>'nos', '')::NUMERIC, 0)
                            ELSE COALESCE(NULLIF(x.value->>'quantity', '')::NUMERIC, 0)
                        END
                    WHEN v_old_doc_type = 'RETURN' THEN
                        CASE
                            WHEN x.value->>'calculation_type_snapshot' IN ('SQFT', 'INCH', 'FEET')
                                THEN COALESCE(NULLIF(x.value->>'nos', '')::NUMERIC, 0)
                            ELSE COALESCE(NULLIF(x.value->>'quantity', '')::NUMERIC, 0)
                        END
                    ELSE 0
                END
            ), 0)
            INTO v_old_effect
            FROM jsonb_array_elements(v_old_items) AS x(value)
            WHERE NULLIF(x.value->>'product_id', '')::UUID = v_rec.id;

            SELECT COALESCE(SUM(
                COALESCE(NULLIF(x.value->>'new_effect', '')::NUMERIC, 0)
            ), 0)
            INTO v_new_effect
            FROM jsonb_array_elements(v_new_items) AS x(value)
            WHERE NULLIF(x.value->>'product_id', '')::UUID = v_rec.id;

            v_delta := v_new_effect - v_old_effect;

            IF v_delta <> 0 THEN

                UPDATE public.products
                SET stock = COALESCE(stock, 0) + v_delta
                WHERE id = v_rec.id;

                v_history_type := CASE
                    WHEN p_estimate_id IS NULL AND p_doc_type = 'ESTIMATE' THEN 'ESTIMATE_DEDUCT'
                    WHEN p_estimate_id IS NULL AND p_doc_type = 'RETURN' THEN 'RETURN_ADD'
                    WHEN v_old_doc_type = 'QUOTATION' AND p_doc_type = 'ESTIMATE' THEN 'QUOTATION_CONVERT'
                    WHEN v_old_doc_type = 'ESTIMATE' AND p_doc_type = 'QUOTATION' THEN 'REVERT_TO_QUOTATION'
                    WHEN v_old_doc_type = p_doc_type AND p_doc_type = 'ESTIMATE' THEN 'ESTIMATE_UPDATE'
                    WHEN v_old_doc_type = p_doc_type AND p_doc_type = 'RETURN' THEN 'RETURN_UPDATE'
                    ELSE COALESCE(v_old_doc_type, 'NEW') || '_TO_' || p_doc_type
                END;

                WITH old_code_effects AS (
                    SELECT
                        COALESCE(
                            NULLIF(public.normalize_laminea_code(x.value->>'alternative_code_snapshot'), ''),
                            ''
                        ) AS code_key,
                        SUM(CASE
                            WHEN v_old_doc_type = 'ESTIMATE' THEN
                                -CASE
                                    WHEN x.value->>'calculation_type_snapshot' IN ('SQFT', 'INCH', 'FEET')
                                        THEN COALESCE(NULLIF(x.value->>'nos', '')::NUMERIC, 0)
                                    ELSE COALESCE(NULLIF(x.value->>'quantity', '')::NUMERIC, 0)
                                END
                            WHEN v_old_doc_type = 'RETURN' THEN
                                CASE
                                    WHEN x.value->>'calculation_type_snapshot' IN ('SQFT', 'INCH', 'FEET')
                                        THEN COALESCE(NULLIF(x.value->>'nos', '')::NUMERIC, 0)
                                    ELSE COALESCE(NULLIF(x.value->>'quantity', '')::NUMERIC, 0)
                                END
                            ELSE 0
                        END) AS effect
                    FROM jsonb_array_elements(v_old_items) AS x(value)
                    WHERE NULLIF(x.value->>'product_id', '')::UUID = v_rec.id
                    GROUP BY 1
                ),
                new_code_effects AS (
                    SELECT
                        COALESCE(
                            NULLIF(public.normalize_laminea_code(x.value->>'alternative_code_snapshot'), ''),
                            ''
                        ) AS code_key,
                        SUM(COALESCE(NULLIF(x.value->>'new_effect', '')::NUMERIC, 0)) AS effect
                    FROM jsonb_array_elements(v_new_items) AS x(value)
                    WHERE NULLIF(x.value->>'product_id', '')::UUID = v_rec.id
                    GROUP BY 1
                ),
                code_keys AS (
                    SELECT code_key FROM old_code_effects
                    UNION
                    SELECT code_key FROM new_code_effects
                )
                INSERT INTO public.stock_history (
                    platform, product_id, change_type, quantity_changed,
                    estimate_id, bill_number, site_name, alternative_code
                )
                SELECT
                    p_platform,
                    v_rec.id,
                    v_history_type,
                    COALESCE(n.effect, 0) - COALESCE(o.effect, 0),
                    v_est_id,
                    v_bill_num::TEXT,
                    p_site_name,
                    NULLIF(k.code_key, '')
                FROM code_keys k
                LEFT JOIN old_code_effects o USING (code_key)
                LEFT JOIN new_code_effects n USING (code_key)
                WHERE COALESCE(n.effect, 0) - COALESCE(o.effect, 0) <> 0;
            END IF;
        END LOOP;
    END IF;

    DELETE FROM public.client_purchases
    WHERE bill_number = v_bill_num::TEXT
      AND platform = p_platform;

    IF p_doc_type IN ('ESTIMATE', 'RETURN') AND p_client_id IS NOT NULL THEN
        INSERT INTO public.client_purchases (
            client_id, product_id, product_name, quantity, unit, rate, amount,
            bill_number, bill_date, platform, is_archived
        )
        SELECT
            p_client_id,
            NULLIF(x.value->>'product_id', '')::UUID,
            COALESCE(NULLIF(x.value->>'product_name_snapshot', ''), 'Manual Item'),
            CASE WHEN p_doc_type = 'RETURN' THEN -1 ELSE 1 END *
                CASE
                    WHEN x.value->>'calculation_type_snapshot' IN ('SQFT', 'INCH', 'FEET')
                        THEN COALESCE(NULLIF(x.value->>'nos', '')::NUMERIC, 0)
                    ELSE COALESCE(NULLIF(x.value->>'quantity', '')::NUMERIC, 0)
                END,
            CASE
                WHEN x.value->>'calculation_type_snapshot' IN ('SQFT', 'INCH', 'FEET') THEN 'Nos.'
                ELSE COALESCE(x.value->>'unit_snapshot', '')
            END,
            COALESCE(NULLIF(x.value->>'rate', '')::NUMERIC, 0),
            CASE WHEN p_doc_type = 'RETURN' THEN -1 ELSE 1 END *
                COALESCE(NULLIF(x.value->>'amount', '')::NUMERIC, 0),
            v_bill_num::TEXT,
            p_bill_date,
            p_platform,
            FALSE
        FROM jsonb_array_elements(v_new_items) AS x(value)
        WHERE
            CASE
                WHEN x.value->>'calculation_type_snapshot' IN ('SQFT', 'INCH', 'FEET')
                    THEN COALESCE(NULLIF(x.value->>'nos', '')::NUMERIC, 0)
                ELSE COALESCE(NULLIF(x.value->>'quantity', '')::NUMERIC, 0)
            END > 0
            OR COALESCE(NULLIF(x.value->>'amount', '')::NUMERIC, 0) > 0;
    END IF;

    IF p_site_name IS NOT NULL AND BTRIM(p_site_name) <> '' THEN
        INSERT INTO public.sites (site_name, platform)
        VALUES (UPPER(BTRIM(p_site_name)), p_platform)
        ON CONFLICT (platform, site_name) DO NOTHING;
    END IF;

    RETURN jsonb_build_object(
        'success', TRUE,
        'estimate_id', v_est_id,
        'bill_number', v_bill_num
    );
END;
$$;

COMMIT;


-- ==========================================
-- FILE: 06_user_alias.sql
-- ==========================================

-- Add alias column to user_roles for the "Prepared By" default
ALTER TABLE user_roles ADD COLUMN IF NOT EXISTS alias TEXT;


-- ==========================================
-- FILE: 07_space_insensitive_search.sql
-- ==========================================

-- Create a function to search alternative codes ignoring spaces and case
CREATE OR REPLACE FUNCTION search_laminea_availability_codes(search_codes TEXT[])
RETURNS TABLE(alternative_code TEXT, product_id UUID, is_active BOOLEAN)
LANGUAGE sql
SECURITY DEFINER SET search_path = public, pg_temp
AS $$
  SELECT alternative_code, product_id, is_active
  FROM laminea_product_codes
  WHERE is_active = true
    AND REPLACE(UPPER(alternative_code), ' ', '') = ANY (
      SELECT REPLACE(UPPER(c), ' ', '') FROM UNNEST(search_codes) c
    );
$$;

REVOKE ALL ON FUNCTION public.search_laminea_availability_codes(TEXT[]) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.search_laminea_availability_codes(TEXT[]) TO service_role;


-- ==========================================
-- FILE: 08_laminea_atomic_import.sql
-- ==========================================

BEGIN;

-- 1. Create temporary backup
CREATE TABLE laminea_product_codes_backup_before_08
AS TABLE laminea_product_codes;

-- 2. Create the strict normalization function
CREATE OR REPLACE FUNCTION normalize_alternative_code(p_code TEXT)
RETURNS TEXT
LANGUAGE SQL
IMMUTABLE
PARALLEL SAFE
AS $$
    SELECT UPPER(
        REGEXP_REPLACE(TRIM(p_code), '\s+', '', 'g')
    );
$$;

-- 3. Duplicate Cleanup Logic
DO $$
DECLARE
    r RECORD;
    target_product UUID;
    keep_id UUID;
    conflict_found BOOLEAN := FALSE;
BEGIN
    -- Check if equivalent codes point to different products
    FOR r IN 
        SELECT 
            normalize_alternative_code(alternative_code) as norm_code,
            COUNT(DISTINCT product_id) as product_count
        FROM laminea_product_codes
        GROUP BY normalize_alternative_code(alternative_code)
        HAVING COUNT(DISTINCT product_id) > 1
    LOOP
        RAISE NOTICE 'Conflict found for code % mapped to multiple products', r.norm_code;
        conflict_found := TRUE;
    END LOOP;

    IF conflict_found THEN
        RAISE EXCEPTION 'Migration aborted due to conflicting duplicate mappings. Resolve manually.';
    END IF;

    -- Consolidate safe duplicates (same normalized code, same product)
    FOR r IN 
        SELECT 
            normalize_alternative_code(alternative_code) as norm_code
        FROM laminea_product_codes
        GROUP BY normalize_alternative_code(alternative_code)
        HAVING COUNT(*) > 1
    LOOP
        -- Determine which row to keep
        -- Rules: Keep active row if exists. If multiple active, keep newest updated_at.
        -- If only inactive, keep newest updated_at.
        SELECT id, product_id INTO keep_id, target_product
        FROM laminea_product_codes
        WHERE normalize_alternative_code(alternative_code) = r.norm_code
        ORDER BY is_active DESC, updated_at DESC
        LIMIT 1;

        -- Create audit records for rows about to be deleted
        INSERT INTO laminea_code_audit (action, alternative_code, previous_product_id, reason, actor)
        SELECT 
            'DEDUPLICATE',
            alternative_code,
            product_id,
            'Normalization migration 08',
            NULL::UUID
        FROM laminea_product_codes
        WHERE normalize_alternative_code(alternative_code) = r.norm_code
          AND id != keep_id;

        -- Delete the duplicates
        DELETE FROM laminea_product_codes
        WHERE normalize_alternative_code(alternative_code) = r.norm_code
          AND id != keep_id;
    END LOOP;
END;
$$;

-- 4. Replace unique index
DROP INDEX IF EXISTS laminea_active_alternative_code_unique;
DROP INDEX IF EXISTS laminea_alternative_code_unique;
CREATE UNIQUE INDEX laminea_alternative_code_unique 
ON laminea_product_codes(normalize_alternative_code(alternative_code));

-- 5. Update the validation trigger
CREATE OR REPLACE FUNCTION check_laminea_mapping_validity()
RETURNS TRIGGER AS $$
DECLARE
    prod_in_laminea BOOLEAN;
    prod_has_stock BOOLEAN;
    prod_unit TEXT;
    prod_code TEXT;
    norm_new_alt TEXT;
BEGIN
    -- Do not assign the space-free normalized value to NEW.alternative_code to preserve display formatting.
    -- Continue formatting the stored value with uppercase and collapsed spaces.
    NEW.alternative_code := UPPER(REGEXP_REPLACE(TRIM(NEW.alternative_code), '\s+', ' ', 'g'));
    
    norm_new_alt := normalize_alternative_code(NEW.alternative_code);

    IF TRIM(NEW.alternative_code) = '' THEN
        RAISE EXCEPTION 'Alternative code cannot be blank.';
    END IF;

    IF LENGTH(NEW.alternative_code) > 30 THEN
        RAISE EXCEPTION 'Alternative code length exceeds 30 characters.';
    END IF;

    -- Safely lock the product and check eligibility
    SELECT in_laminea, has_stock, unit, product_code 
    INTO prod_in_laminea, prod_has_stock, prod_unit, prod_code
    FROM products WHERE id = NEW.product_id
    FOR NO KEY UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Product not found.';
    END IF;

    IF NEW.is_active = TRUE THEN
        IF prod_code IS NULL OR TRIM(prod_code) = '' THEN
            RAISE EXCEPTION 'Product does not have an actual product code. Update the product code first.';
        END IF;

        IF norm_new_alt = normalize_alternative_code(prod_code) THEN
            RAISE EXCEPTION 'Alternative code cannot be identical to its actual product code.';
        END IF;

        IF prod_in_laminea IS DISTINCT FROM TRUE THEN
            RAISE EXCEPTION 'Product is not enabled in Laminea.';
        END IF;

        IF prod_has_stock IS DISTINCT FROM TRUE THEN
            RAISE EXCEPTION 'Product does not have stock management enabled.';
        END IF;

        IF UPPER(TRIM(prod_unit)) NOT IN ('NOS.', 'SHEET', 'SHEETS', 'PCS', 'PCS.') THEN
            RAISE EXCEPTION 'Product must use a supported unit (Nos., Sheet, Pcs).';
        END IF;

        IF EXISTS (SELECT 1 FROM products WHERE normalize_alternative_code(product_code) = norm_new_alt) THEN
            RAISE EXCEPTION 'Alternative code conflicts with an actual product code.';
        END IF;
    END IF;
    
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

CREATE OR REPLACE FUNCTION check_product_code_conflict()
RETURNS TRIGGER 
SECURITY DEFINER
SET search_path = public, pg_temp
LANGUAGE plpgsql
AS $$
BEGIN
    IF NEW.product_code IS NOT NULL AND TRIM(NEW.product_code) != '' THEN
        IF EXISTS (
            SELECT 1 
            FROM laminea_product_codes 
            WHERE normalize_alternative_code(alternative_code) = normalize_alternative_code(NEW.product_code)
        ) THEN
            RAISE EXCEPTION 'Actual product code conflicts with an existing alternative code.';
        END IF;
    END IF;
    
    -- If product is rendered ineligible, automatically disable its mappings
    IF NEW.in_laminea IS DISTINCT FROM TRUE OR NEW.has_stock IS DISTINCT FROM TRUE OR UPPER(TRIM(NEW.unit)) NOT IN ('NOS.', 'SHEET', 'SHEETS', 'PCS', 'PCS.') THEN
        UPDATE laminea_product_codes 
        SET is_active = FALSE 
        WHERE product_id = NEW.id AND is_active = TRUE;
    END IF;
    
    RETURN NEW;
END;
$$;

REVOKE ALL ON FUNCTION public.check_product_code_conflict() FROM PUBLIC, anon, authenticated;

-- 6. Create RPC import_laminea_alternative_codes
CREATE OR REPLACE FUNCTION import_laminea_alternative_codes(
    p_rows JSONB,
    p_mode TEXT
)
RETURNS JSONB
SECURITY DEFINER SET search_path = public, pg_temp
LANGUAGE plpgsql
AS $$
DECLARE
    r JSONB;
    v_norm_code TEXT;
    v_new_code TEXT;
    v_prod_id UUID;
    v_existing_id UUID;
    v_existing_prod_id UUID;
    v_existing_active BOOLEAN;
    v_created INT := 0;
    v_reactivated INT := 0;
    v_unchanged INT := 0;
    v_disabled INT := 0;
    v_all_incoming_norm_codes TEXT[] := '{}';
BEGIN
    IF public.is_admin() IS DISTINCT FROM TRUE THEN
        RAISE EXCEPTION 'Admin access required';
    END IF;

    IF p_mode NOT IN ('MERGE', 'REPLACE') THEN
        RAISE EXCEPTION 'Invalid mode. Must be MERGE or REPLACE.';
    END IF;

    IF p_rows IS NULL OR jsonb_typeof(p_rows) <> 'array' THEN
        RAISE EXCEPTION 'Input must be a JSON array';
    END IF;

    IF p_mode = 'REPLACE' AND jsonb_array_length(p_rows) = 0 THEN
        RAISE EXCEPTION 'REPLACE mode cannot be used with an empty array (would disable all mappings).';
    END IF;

    -- Validate format and extract all normalized codes for REPLACE mode
    FOR r IN SELECT * FROM jsonb_array_elements(p_rows) LOOP
        v_new_code := r->>'alternativeCode';
        v_norm_code := normalize_alternative_code(v_new_code);
        
        IF v_norm_code IS NULL OR v_norm_code = '' THEN
            RAISE EXCEPTION 'Blank alternative code encountered in import.';
        END IF;
        
        IF v_norm_code = ANY(v_all_incoming_norm_codes) THEN
            RAISE EXCEPTION 'Duplicate alternative code in import file: %', v_new_code;
        END IF;

        IF NOT (r->>'targetProductId' ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$') THEN
            RAISE EXCEPTION 'Invalid target product ID format for code %', v_new_code;
        END IF;
        
        v_prod_id := (r->>'targetProductId')::UUID;
        
        IF v_prod_id IS NULL THEN
            RAISE EXCEPTION 'Missing product ID for code %', v_new_code;
        END IF;

        v_all_incoming_norm_codes := array_append(v_all_incoming_norm_codes, v_norm_code);
    END LOOP;

    -- Lock the mappings table to prevent concurrent modifications
    LOCK TABLE laminea_product_codes IN EXCLUSIVE MODE;

    -- REPLACE mode logic (Disable first)
    IF p_mode = 'REPLACE' THEN
        WITH to_disable AS (
            UPDATE laminea_product_codes
            SET is_active = FALSE
            WHERE is_active = TRUE
              AND NOT (normalize_alternative_code(alternative_code) = ANY(v_all_incoming_norm_codes))
            RETURNING id
        )
        SELECT COUNT(*) INTO v_disabled FROM to_disable;
    END IF;

    -- Process each row
    FOR r IN SELECT * FROM jsonb_array_elements(p_rows) LOOP
        v_new_code := r->>'alternativeCode';
        v_norm_code := normalize_alternative_code(v_new_code);
        v_prod_id := (r->>'targetProductId')::UUID;

        -- Find existing mapping
        SELECT id, product_id, is_active INTO v_existing_id, v_existing_prod_id, v_existing_active
        FROM laminea_product_codes
        WHERE normalize_alternative_code(alternative_code) = v_norm_code;

        IF FOUND THEN
            IF v_existing_prod_id != v_prod_id THEN
                -- Conflicts must not be automatically reassigned
                RAISE EXCEPTION 'Conflict: Code % is already assigned to another product.', v_new_code;
            END IF;

            IF v_existing_active THEN
                -- Unchanged
                v_unchanged := v_unchanged + 1;
            ELSE
                -- Reactivate
                UPDATE laminea_product_codes
                SET is_active = TRUE
                WHERE id = v_existing_id;
                v_reactivated := v_reactivated + 1;
            END IF;
        ELSE
            -- New mapping
            INSERT INTO laminea_product_codes (alternative_code, product_id, is_active)
            VALUES (v_new_code, v_prod_id, TRUE);
            v_created := v_created + 1;
        END IF;
    END LOOP;

    RETURN jsonb_build_object(
        'created', v_created,
        'reactivated', v_reactivated,
        'unchanged', v_unchanged,
        'disabled', v_disabled
    );
END;
$$;

REVOKE ALL ON FUNCTION public.import_laminea_alternative_codes(JSONB, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.import_laminea_alternative_codes(JSONB, TEXT) TO authenticated;

COMMIT;


-- ==========================================
-- FILE: 09_code_finder_client_portal.sql
-- ==========================================

BEGIN;

-- 1. Modify the handle_new_user trigger to exclude Code Finder users
CREATE OR REPLACE FUNCTION public.handle_new_user()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path = public, pg_temp
AS $function$
BEGIN
  IF COALESCE(
      NEW.raw_app_meta_data ->> 'account_type',
      ''
  ) <> 'code_finder' 
  AND LOWER(COALESCE(NEW.email, '')) NOT LIKE '%@codefinder.local'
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

-- 2. Create the Code Finder User table
CREATE TABLE public.code_finder_users (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),

    auth_user_id UUID NOT NULL UNIQUE
        REFERENCES auth.users(id)
        ON DELETE RESTRICT,

    username TEXT NOT NULL
        CHECK (LENGTH(TRIM(username)) BETWEEN 1 AND 50),
    client_name TEXT NOT NULL
        CHECK (LENGTH(TRIM(client_name)) BETWEEN 1 AND 150),
    contact_person TEXT
        CHECK (
            contact_person IS NULL
            OR LENGTH(TRIM(contact_person)) BETWEEN 1 AND 150
        ),
    mobile TEXT,

    laminea_client_id UUID
        REFERENCES public.clients(id)
        ON DELETE SET NULL,

    is_active BOOLEAN NOT NULL DEFAULT TRUE,
    must_change_password BOOLEAN NOT NULL DEFAULT TRUE,

    last_login_at TIMESTAMPTZ,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE UNIQUE INDEX code_finder_users_username_unique
ON public.code_finder_users (
    UPPER(REGEXP_REPLACE(TRIM(username), '\s+', '', 'g'))
);

CREATE TRIGGER code_finder_users_updated_at
BEFORE UPDATE ON public.code_finder_users
FOR EACH ROW
EXECUTE FUNCTION public.update_updated_at();

-- 3. Create Enquiries table
CREATE TABLE public.code_finder_enquiries (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    enquiry_number BIGINT GENERATED BY DEFAULT AS IDENTITY UNIQUE,

    code_finder_user_id UUID NOT NULL
        REFERENCES public.code_finder_users(id)
        ON DELETE CASCADE,

    status TEXT NOT NULL DEFAULT 'NEW'
        CHECK (status IN (
            'NEW',
            'UNDER_REVIEW',
            'AWAITING_CLIENT',
            'CONFIRMED',
            'CONVERTED_TO_ESTIMATE',
            'REJECTED',
            'CANCELLED'
        )),

    client_note TEXT
        CHECK (
            client_note IS NULL
            OR LENGTH(client_note) <= 2000
        ),
    internal_note TEXT
        CHECK (
            internal_note IS NULL
            OR LENGTH(internal_note) <= 5000
        ),
    ordered_by TEXT
        CONSTRAINT code_finder_enquiries_ordered_by_check CHECK (
            ordered_by IS NULL
            OR LENGTH(TRIM(ordered_by)) BETWEEN 1 AND 100
        ),

    converted_estimate_id UUID
        REFERENCES public.estimates(id)
        ON DELETE SET NULL,

    checked_at TIMESTAMPTZ NOT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CONSTRAINT code_finder_enquiries_id_user_unique UNIQUE (id, code_finder_user_id)
);

CREATE TRIGGER code_finder_enquiries_updated_at
BEFORE UPDATE ON public.code_finder_enquiries
FOR EACH ROW
EXECUTE FUNCTION public.update_updated_at();

CREATE INDEX code_finder_enquiries_user_created_idx
ON public.code_finder_enquiries
(code_finder_user_id, created_at DESC);

CREATE INDEX code_finder_enquiries_status_idx
ON public.code_finder_enquiries(status);

CREATE UNIQUE INDEX code_finder_enquiries_estimate_unique
ON public.code_finder_enquiries(converted_estimate_id)
WHERE converted_estimate_id IS NOT NULL;


-- 4. Create Enquiry Items table
CREATE TABLE public.code_finder_enquiry_items (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),

    enquiry_id UUID NOT NULL
        REFERENCES public.code_finder_enquiries(id)
        ON DELETE CASCADE,

    alternative_code_snapshot TEXT NOT NULL
        CHECK (
            LENGTH(TRIM(alternative_code_snapshot)) BETWEEN 1 AND 100
        ),
    requested_quantity NUMERIC(12,2) NOT NULL
        CHECK (requested_quantity > 0),

    availability_status TEXT NOT NULL
        CHECK (availability_status IN (
            'AVAILABLE',
            'PLEASE_CONFIRM',
            'CODE_NOT_FOUND'
        )),

    checked_at TIMESTAMPTZ NOT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX code_finder_enquiry_items_enquiry_idx
ON public.code_finder_enquiry_items(enquiry_id);

-- 5. Create Messages table
CREATE TABLE public.code_finder_messages (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),

    code_finder_user_id UUID NOT NULL
        REFERENCES public.code_finder_users(id)
        ON DELETE CASCADE,

    enquiry_id UUID,

    sender_type TEXT NOT NULL
        CHECK (sender_type IN ('CLIENT', 'STAFF', 'SYSTEM')),

    sender_auth_user_id UUID
        REFERENCES auth.users(id)
        ON DELETE SET NULL,

    message TEXT NOT NULL
        CHECK (
            LENGTH(TRIM(message)) BETWEEN 1 AND 2000
        ),

    read_at TIMESTAMPTZ,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    FOREIGN KEY (enquiry_id, code_finder_user_id)
        REFERENCES public.code_finder_enquiries(id, code_finder_user_id)
        ON DELETE CASCADE
);

CREATE INDEX code_finder_messages_user_created_idx
ON public.code_finder_messages
(code_finder_user_id, created_at);

CREATE INDEX code_finder_messages_enquiry_idx
ON public.code_finder_messages(enquiry_id)
WHERE enquiry_id IS NOT NULL;


-- 6. Enable RLS and Restrict Access
ALTER TABLE public.code_finder_users ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.code_finder_enquiries ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.code_finder_enquiry_items ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.code_finder_messages ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON public.code_finder_users FROM anon, authenticated;
REVOKE ALL ON public.code_finder_enquiries FROM anon, authenticated;
REVOKE ALL ON public.code_finder_enquiry_items FROM anon, authenticated;
REVOKE ALL ON public.code_finder_messages FROM anon, authenticated;

COMMIT;


-- ==========================================
-- FILE: 10_code_finder_hardening.sql
-- ==========================================

-- =============================================================================
-- File: 10_code_finder_hardening.sql
--
-- Phase 3: Atomic enquiry creation with idempotency
-- Phase 4: Normalized username
-- Phase 5: Persistent namespaced rate limiting
-- =============================================================================

BEGIN;

-- =============================================================================
-- 1. NORMALIZED USERNAME
-- =============================================================================

ALTER TABLE public.code_finder_users
ADD COLUMN IF NOT EXISTS normalized_username TEXT
GENERATED ALWAYS AS (
    UPPER(
        REGEXP_REPLACE(
            TRIM(username),
            '\s+',
            '',
            'g'
        )
    )
) STORED;

CREATE UNIQUE INDEX IF NOT EXISTS
code_finder_users_normalized_username_idx
ON public.code_finder_users(normalized_username);

-- The new generated-column index replaces the old expression index.
DROP INDEX IF EXISTS public.code_finder_users_username_unique;


-- =============================================================================
-- 2. ENQUIRY IDEMPOTENCY
-- =============================================================================

ALTER TABLE public.code_finder_enquiries
ADD COLUMN IF NOT EXISTS idempotency_key TEXT;

CREATE UNIQUE INDEX IF NOT EXISTS
code_finder_enquiries_idempotency_idx
ON public.code_finder_enquiries(
    code_finder_user_id,
    idempotency_key
)
WHERE idempotency_key IS NOT NULL;


-- =============================================================================
-- 3. ATOMIC ENQUIRY CREATION
--
-- p_user_id must be public.code_finder_users.id,
-- not auth.users.id.
-- =============================================================================

DROP FUNCTION IF EXISTS public.create_code_finder_enquiry(
    UUID, JSONB, TEXT, TIMESTAMPTZ, TEXT
);

CREATE OR REPLACE FUNCTION public.create_code_finder_enquiry(
    p_user_id UUID,
    p_items JSONB,
    p_client_note TEXT DEFAULT NULL,
    p_checked_at TIMESTAMPTZ DEFAULT NOW(),
    p_idempotency_key TEXT DEFAULT NULL,
    p_ordered_by TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_enquiry_id UUID;
    v_enquiry_number BIGINT;
    v_existing RECORD;
    v_item JSONB;

    v_code TEXT;
    v_status TEXT;
    v_quantity NUMERIC(12,2);

    v_checked_at TIMESTAMPTZ;
    v_idempotency_key TEXT;
BEGIN
    ---------------------------------------------------------------------------
    -- Validate Code Finder user
    ---------------------------------------------------------------------------

    IF p_user_id IS NULL THEN
        RAISE EXCEPTION 'Code Finder user ID is required.';
    END IF;

    PERFORM 1
    FROM public.code_finder_users
    WHERE id = p_user_id
      AND is_active = TRUE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Code Finder user is inactive or does not exist.';
    END IF;


    ---------------------------------------------------------------------------
    -- Validate idempotency key
    ---------------------------------------------------------------------------

    v_idempotency_key := NULLIF(TRIM(p_idempotency_key), '');

    IF v_idempotency_key IS NULL THEN
        RAISE EXCEPTION 'Idempotency key is required.';
    END IF;

    IF LENGTH(v_idempotency_key) NOT BETWEEN 8 AND 100 THEN
        RAISE EXCEPTION 'Idempotency key must contain between 8 and 100 characters.';
    END IF;


    ---------------------------------------------------------------------------
    -- Validate enquiry
    ---------------------------------------------------------------------------

    IF p_client_note IS NOT NULL
       AND LENGTH(p_client_note) > 2000 THEN
        RAISE EXCEPTION 'Client note cannot exceed 2000 characters.';
    END IF;

    IF p_ordered_by IS NOT NULL
       AND LENGTH(TRIM(p_ordered_by)) > 100 THEN
        RAISE EXCEPTION 'Ordered by cannot exceed 100 characters.';
    END IF;

    IF p_items IS NULL
       OR jsonb_typeof(p_items) IS DISTINCT FROM 'array' THEN
        RAISE EXCEPTION 'Items must be provided as a JSON array.';
    END IF;

    IF jsonb_array_length(p_items) = 0 THEN
        RAISE EXCEPTION 'At least one enquiry item is required.';
    END IF;

    IF jsonb_array_length(p_items) > 25 THEN
        RAISE EXCEPTION 'Maximum 25 items are allowed per enquiry.';
    END IF;

    v_checked_at := COALESCE(p_checked_at, NOW());


    ---------------------------------------------------------------------------
    -- Validate every item before creating the enquiry
    ---------------------------------------------------------------------------

    FOR v_item IN
        SELECT value
        FROM jsonb_array_elements(p_items)
    LOOP
        IF jsonb_typeof(v_item) IS DISTINCT FROM 'object' THEN
            RAISE EXCEPTION 'Every enquiry item must be a JSON object.';
        END IF;

        v_code := NULLIF(
            TRIM(v_item ->> 'alternative_code_snapshot'),
            ''
        );

        IF v_code IS NULL THEN
            RAISE EXCEPTION 'Alternative code is required for every item.';
        END IF;

        IF LENGTH(v_code) > 100 THEN
            RAISE EXCEPTION 'Alternative code cannot exceed 100 characters.';
        END IF;

        BEGIN
            v_quantity :=
                (v_item ->> 'requested_quantity')::NUMERIC(12,2);
        EXCEPTION
            WHEN invalid_text_representation
              OR numeric_value_out_of_range THEN
                RAISE EXCEPTION
                    'Invalid requested quantity for alternative code %.',
                    v_code;
        END;

        IF v_quantity IS NULL OR v_quantity <= 0 THEN
            RAISE EXCEPTION
                'Requested quantity must be greater than zero for alternative code %.',
                v_code;
        END IF;

        v_status := v_item ->> 'availability_status';

        IF v_status IS NULL
           OR v_status NOT IN (
               'AVAILABLE',
               'PLEASE_CONFIRM',
               'CODE_NOT_FOUND'
           ) THEN
            RAISE EXCEPTION
                'Invalid availability status for alternative code %.',
                v_code;
        END IF;
    END LOOP;


    ---------------------------------------------------------------------------
    -- Prevent duplicate normalized codes inside the same enquiry payload
    ---------------------------------------------------------------------------

    IF EXISTS (
        SELECT 1
        FROM jsonb_array_elements(p_items) AS item(value)
        GROUP BY UPPER(
            REGEXP_REPLACE(
                TRIM(item.value ->> 'alternative_code_snapshot'),
                '\s+',
                '',
                'g'
            )
        )
        HAVING COUNT(*) > 1
    ) THEN
        RAISE EXCEPTION
            'Duplicate alternative codes were found in the enquiry.';
    END IF;


    ---------------------------------------------------------------------------
    -- Insert enquiry atomically.
    --
    -- ON CONFLICT makes concurrent retries safe. Only one enquiry is created.
    ---------------------------------------------------------------------------

    INSERT INTO public.code_finder_enquiries (
        code_finder_user_id,
        status,
        client_note,
        checked_at,
        idempotency_key,
        ordered_by
    )
    VALUES (
        p_user_id,
        'NEW',
        NULLIF(TRIM(p_client_note), ''),
        v_checked_at,
        v_idempotency_key,
        NULLIF(TRIM(p_ordered_by), '')
    )
    ON CONFLICT (
        code_finder_user_id,
        idempotency_key
    )
    WHERE idempotency_key IS NOT NULL
    DO NOTHING
    RETURNING id, enquiry_number
    INTO v_enquiry_id, v_enquiry_number;


    ---------------------------------------------------------------------------
    -- Existing request with the same idempotency key
    ---------------------------------------------------------------------------

    IF v_enquiry_id IS NULL THEN
        SELECT id, enquiry_number
        INTO v_existing
        FROM public.code_finder_enquiries
        WHERE code_finder_user_id = p_user_id
          AND idempotency_key = v_idempotency_key;

        IF NOT FOUND THEN
            RAISE EXCEPTION
                'Unable to resolve the existing idempotent enquiry.';
        END IF;

        RETURN jsonb_build_object(
            'success', TRUE,
            'enquiry_id', v_existing.id,
            'enquiry_number', v_existing.enquiry_number,
            'duplicate', TRUE
        );
    END IF;


    ---------------------------------------------------------------------------
    -- Insert all enquiry items
    ---------------------------------------------------------------------------

    INSERT INTO public.code_finder_enquiry_items (
        enquiry_id,
        alternative_code_snapshot,
        requested_quantity,
        availability_status,
        checked_at
    )
    SELECT
        v_enquiry_id,
        TRIM(item.value ->> 'alternative_code_snapshot'),
        (item.value ->> 'requested_quantity')::NUMERIC(12,2),
        item.value ->> 'availability_status',
        v_checked_at
    FROM jsonb_array_elements(p_items) AS item(value);


    RETURN jsonb_build_object(
        'success', TRUE,
        'enquiry_id', v_enquiry_id,
        'enquiry_number', v_enquiry_number,
        'duplicate', FALSE
    );
END;
$$;


-- The RPC can only be called using the service-role key.

REVOKE ALL ON FUNCTION public.create_code_finder_enquiry(
    UUID,
    JSONB,
    TEXT,
    TIMESTAMPTZ,
    TEXT,
    TEXT
) FROM PUBLIC, anon, authenticated;

GRANT EXECUTE ON FUNCTION public.create_code_finder_enquiry(
    UUID,
    JSONB,
    TEXT,
    TIMESTAMPTZ,
    TEXT,
    TEXT
) TO service_role;


-- =============================================================================
-- 4. PERSISTENT NAMESPACED RATE LIMITING
-- =============================================================================

CREATE TABLE IF NOT EXISTS public.code_finder_rate_limits (
    namespace TEXT NOT NULL,
    key_hash TEXT NOT NULL,
    request_count INTEGER NOT NULL DEFAULT 1,
    window_start TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    window_seconds INTEGER NOT NULL DEFAULT 60,

    CONSTRAINT code_finder_rate_limits_pkey
        PRIMARY KEY (namespace, key_hash)
);

-- Supports rerunning after an earlier version of this migration.

ALTER TABLE public.code_finder_rate_limits
ADD COLUMN IF NOT EXISTS window_seconds INTEGER NOT NULL DEFAULT 60;

ALTER TABLE public.code_finder_rate_limits
ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON TABLE public.code_finder_rate_limits
FROM PUBLIC, anon, authenticated;


-- =============================================================================
-- 5. ATOMIC RATE-LIMIT RPC
-- =============================================================================

CREATE OR REPLACE FUNCTION public.check_rate_limit_v2(
    p_namespace TEXT,
    p_key_hash TEXT,
    p_max_requests INTEGER DEFAULT 10,
    p_window_seconds INTEGER DEFAULT 60
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_namespace TEXT;
    v_key_hash TEXT;

    v_now TIMESTAMPTZ := NOW();
    v_window INTERVAL;

    v_request_count INTEGER;
    v_window_start TIMESTAMPTZ;
    v_allowed BOOLEAN;
    v_remaining INTEGER;
    v_retry_after INTEGER;
BEGIN
    v_namespace := LOWER(NULLIF(TRIM(p_namespace), ''));
    v_key_hash := LOWER(NULLIF(TRIM(p_key_hash), ''));

    IF v_namespace IS NULL
       OR LENGTH(v_namespace) NOT BETWEEN 1 AND 50 THEN
        RAISE EXCEPTION 'Invalid rate-limit namespace.';
    END IF;

    IF v_key_hash IS NULL
       OR LENGTH(v_key_hash) NOT BETWEEN 32 AND 128 THEN
        RAISE EXCEPTION 'Invalid rate-limit key hash.';
    END IF;

    IF p_max_requests IS NULL
       OR p_max_requests NOT BETWEEN 1 AND 10000 THEN
        RAISE EXCEPTION 'Invalid maximum request limit.';
    END IF;

    IF p_window_seconds IS NULL
       OR p_window_seconds NOT BETWEEN 1 AND 86400 THEN
        RAISE EXCEPTION 'Invalid rate-limit window.';
    END IF;

    v_window := make_interval(secs => p_window_seconds);


    ---------------------------------------------------------------------------
    -- One atomic UPSERT prevents concurrent requests from losing increments.
    ---------------------------------------------------------------------------

    INSERT INTO public.code_finder_rate_limits AS existing_limit (
        namespace,
        key_hash,
        request_count,
        window_start,
        window_seconds
    )
    VALUES (
        v_namespace,
        v_key_hash,
        1,
        v_now,
        p_window_seconds
    )
    ON CONFLICT (namespace, key_hash)
    DO UPDATE
    SET
        request_count =
            CASE
                WHEN existing_limit.window_start <= v_now - v_window
                    THEN 1
                ELSE existing_limit.request_count + 1
            END,

        window_start =
            CASE
                WHEN existing_limit.window_start <= v_now - v_window
                    THEN v_now
                ELSE existing_limit.window_start
            END,

        window_seconds = p_window_seconds
    RETURNING request_count, window_start
    INTO v_request_count, v_window_start;


    v_allowed := v_request_count <= p_max_requests;

    v_remaining := GREATEST(
        p_max_requests - v_request_count,
        0
    );

    IF v_allowed THEN
        v_retry_after := 0;
    ELSE
        v_retry_after := GREATEST(
            CEIL(
                EXTRACT(
                    EPOCH FROM (
                        (v_window_start + v_window) - v_now
                    )
                )
            )::INTEGER,
            0
        );
    END IF;


    RETURN jsonb_build_object(
        'allowed', v_allowed,
        'remaining', v_remaining,
        'retry_after_seconds', v_retry_after,
        'reset_at', v_window_start + v_window
    );
END;
$$;


REVOKE ALL ON FUNCTION public.check_rate_limit_v2(
    TEXT,
    TEXT,
    INTEGER,
    INTEGER
) FROM PUBLIC, anon, authenticated;

GRANT EXECUTE ON FUNCTION public.check_rate_limit_v2(
    TEXT,
    TEXT,
    INTEGER,
    INTEGER
) TO service_role;


-- =============================================================================
-- 6. RATE-LIMIT CLEANUP FUNCTION
-- =============================================================================

CREATE OR REPLACE FUNCTION public.cleanup_rate_limits(
    p_grace_minutes INTEGER DEFAULT 10
)
RETURNS INTEGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_deleted INTEGER;
BEGIN
    IF p_grace_minutes IS NULL
       OR p_grace_minutes NOT BETWEEN 1 AND 10080 THEN
        RAISE EXCEPTION 'Invalid cleanup grace period.';
    END IF;

    DELETE FROM public.code_finder_rate_limits
    WHERE
        window_start
        + make_interval(secs => window_seconds)
        < NOW() - make_interval(mins => p_grace_minutes);

    GET DIAGNOSTICS v_deleted = ROW_COUNT;

    RETURN v_deleted;
END;
$$;


REVOKE ALL ON FUNCTION public.cleanup_rate_limits(INTEGER)
FROM PUBLIC, anon, authenticated;

GRANT EXECUTE ON FUNCTION public.cleanup_rate_limits(INTEGER)
TO service_role;


COMMIT;


-- ==========================================
-- FILE: 11_customer_enquiries_staff.sql
-- ==========================================

-- Phase 8 v4 corrected migration. Run ONCE, in staging first.
-- Replaces the unrun draft; aborts if its proposal tables already exist.
-- Does not replace process_estimate_atomic or change stock directly.
-- Frontend/Edge changes listed at end are required before enabling Phase 8.
BEGIN;
DO $$
BEGIN
 IF to_regclass('public.code_finder_proposals') IS NOT NULL THEN
  RAISE EXCEPTION 'Phase 8 tables already exist. Do not rerun; use a schema-specific upgrade.';
 END IF;
 IF to_regprocedure('public.process_estimate_atomic(text,uuid,uuid,text,text,integer,text,uuid,text,text,text,text,text,jsonb,jsonb,numeric)') IS NULL THEN
  RAISE EXCEPTION 'Expected estimate RPC signature missing; transaction aborted.';
 END IF;
 IF to_regprocedure('public.normalize_alternative_code(text)') IS NULL THEN
  RAISE EXCEPTION 'Alternative-code normalization function missing.';
 END IF;
END $$;
CREATE OR REPLACE FUNCTION public.cf8_require_staff() RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
 IF current_setting('request.jwt.claims', true)::jsonb ->> 'role' = 'service_role' THEN
  RETURN;
 END IF;
 IF NOT EXISTS (SELECT 1 FROM public.user_roles
 WHERE id=auth.uid() AND is_active IS TRUE AND role IN ('ADMIN','STAFF'))
 OR public.is_active_staff() IS DISTINCT FROM TRUE THEN
 RAISE EXCEPTION 'Active internal staff access required'; END IF;
END $$;
REVOKE ALL ON FUNCTION public.cf8_require_staff() FROM PUBLIC, anon, authenticated;
ALTER TABLE public.code_finder_enquiries ADD COLUMN IF NOT EXISTS confirmed_at timestamptz;
-- Historical confirmation times are unknown; deliberately do not invent them.


-- 1. Safely update any existing 'CONVERTED_TO_ESTIMATE' statuses to 'CONFIRMED'
UPDATE public.code_finder_enquiries
SET status = 'CONFIRMED'
WHERE status = 'CONVERTED_TO_ESTIMATE';

-- 2. Strictly decouple internal document lifecycle from customer status
ALTER TABLE public.code_finder_enquiries
DROP CONSTRAINT IF EXISTS code_finder_enquiries_status_check;

ALTER TABLE public.code_finder_enquiries
ADD CONSTRAINT code_finder_enquiries_status_check
CHECK (status IN ('NEW', 'UNDER_REVIEW', 'AWAITING_CLIENT', 'CONFIRMED', 'REJECTED', 'CANCELLED'));

-- 3. Mapping Snapshot at Enquiry Submission
ALTER TABLE public.code_finder_enquiry_items
ADD COLUMN IF NOT EXISTS product_id_snapshot UUID REFERENCES public.products(id) ON DELETE SET NULL,
ADD COLUMN IF NOT EXISTS product_code_snapshot TEXT,
ADD COLUMN IF NOT EXISTS mapping_revision_at TIMESTAMPTZ;

-- 4. Versioned Proposal History
CREATE TABLE public.code_finder_proposals (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    enquiry_id UUID NOT NULL REFERENCES public.code_finder_enquiries(id) ON DELETE CASCADE,
    revision INTEGER NOT NULL,
    proposal_type TEXT NOT NULL CHECK (proposal_type IN ('QUANTITY_PROPOSAL', 'CLARIFICATION')),
    staff_note TEXT CHECK (staff_note IS NULL OR LENGTH(staff_note) <= 1000),
    submitted_by UUID NOT NULL REFERENCES auth.users(id),
    submitted_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    superseded_at TIMESTAMPTZ,
    responded_by UUID REFERENCES public.code_finder_users(id),
    response TEXT CHECK (response IS NULL OR response IN ('ACCEPTED', 'REPLIED', 'CANCELLED')),
    responded_at TIMESTAMPTZ,
    UNIQUE (enquiry_id, revision)
);

CREATE TABLE public.code_finder_proposal_items (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    proposal_id UUID NOT NULL REFERENCES public.code_finder_proposals(id) ON DELETE CASCADE,
    enquiry_item_id UUID NOT NULL REFERENCES public.code_finder_enquiry_items(id) ON DELETE CASCADE,
    proposed_quantity NUMERIC(12,2) NOT NULL CHECK (proposed_quantity > 0 AND proposed_quantity <> 'NaN'::numeric),
    UNIQUE (proposal_id, enquiry_item_id),
    item_note TEXT CHECK (item_note IS NULL OR LENGTH(item_note) <= 500)
);

CREATE INDEX code_finder_proposals_enquiry_idx ON public.code_finder_proposals(enquiry_id, revision DESC);

-- 5. Staff Read Tracking
CREATE TABLE public.code_finder_enquiry_reads (
    enquiry_id UUID NOT NULL REFERENCES public.code_finder_enquiries(id) ON DELETE CASCADE,
    staff_user_id UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
    read_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    PRIMARY KEY (enquiry_id, staff_user_id)
);

CREATE TABLE public.code_finder_message_reads (
    code_finder_user_id UUID NOT NULL REFERENCES public.code_finder_users(id) ON DELETE CASCADE,
    staff_user_id UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
    last_read_message_created_at TIMESTAMPTZ,
    last_read_message_id UUID REFERENCES public.code_finder_messages(id) ON DELETE SET NULL,
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    PRIMARY KEY (code_finder_user_id, staff_user_id)
);

-- 6. Notification Outbox with Atomic Claiming
CREATE TABLE public.notification_outbox (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    event_type TEXT NOT NULL CHECK (event_type IN ('NEW_ENQUIRY', 'NEW_MESSAGE', 'PROPOSAL_RESPONSE')),
    event_payload JSONB NOT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    processed_at TIMESTAMPTZ,
    retry_count INTEGER NOT NULL DEFAULT 0,
    max_retries INTEGER NOT NULL DEFAULT 3,
    next_retry_at TIMESTAMPTZ,
    processing_lease_until TIMESTAMPTZ,
    notification_tag TEXT
);

CREATE INDEX notification_outbox_pending_idx
ON public.notification_outbox(next_retry_at)
WHERE processed_at IS NULL;

CREATE TABLE public.push_subscriptions (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
    endpoint TEXT NOT NULL,
    keys_p256dh TEXT NOT NULL,
    keys_auth TEXT NOT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    last_success_at TIMESTAMPTZ,
    failure_count INTEGER NOT NULL DEFAULT 0,
    UNIQUE (user_id, endpoint)
);

CREATE TABLE public.push_delivery_log (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    outbox_id UUID NOT NULL REFERENCES public.notification_outbox(id) ON DELETE CASCADE,
    subscription_id UUID NOT NULL REFERENCES public.push_subscriptions(id) ON DELETE CASCADE,
    attempted_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    status TEXT NOT NULL CHECK (status IN ('SUCCESS', 'FAILED', 'EXPIRED')),
    UNIQUE (outbox_id, subscription_id)
);

-- 7. RLS and Grants
ALTER TABLE public.code_finder_proposals ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.code_finder_proposal_items ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.code_finder_enquiry_reads ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.code_finder_message_reads ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.push_subscriptions ENABLE ROW LEVEL SECURITY;

-- Read-only business data
GRANT SELECT ON public.code_finder_enquiries TO authenticated;
GRANT SELECT ON public.code_finder_enquiry_items TO authenticated;
GRANT SELECT ON public.code_finder_messages TO authenticated;
GRANT SELECT ON public.code_finder_users TO authenticated;
GRANT SELECT ON public.code_finder_proposals TO authenticated;
GRANT SELECT ON public.code_finder_proposal_items TO authenticated;

-- Message Insert
GRANT INSERT ON public.code_finder_messages TO authenticated;

-- Tracking mutations
GRANT SELECT, INSERT, UPDATE ON public.code_finder_enquiry_reads TO authenticated;
GRANT SELECT, INSERT, UPDATE ON public.code_finder_message_reads TO authenticated;
GRANT SELECT, INSERT, DELETE ON public.push_subscriptions TO authenticated;

-- Policies
CREATE POLICY "staff_read_enquiries" ON public.code_finder_enquiries FOR SELECT TO authenticated
    USING (EXISTS (SELECT 1 FROM public.user_roles WHERE id = auth.uid() AND is_active AND role IN ('ADMIN','STAFF')));

CREATE POLICY "staff_read_items" ON public.code_finder_enquiry_items FOR SELECT TO authenticated
    USING (EXISTS (SELECT 1 FROM public.user_roles WHERE id = auth.uid() AND is_active AND role IN ('ADMIN','STAFF')));

CREATE POLICY "staff_read_users" ON public.code_finder_users FOR SELECT TO authenticated
    USING (EXISTS (SELECT 1 FROM public.user_roles WHERE id = auth.uid() AND is_active AND role IN ('ADMIN','STAFF')));

CREATE POLICY "staff_read_proposals" ON public.code_finder_proposals FOR SELECT TO authenticated
    USING (EXISTS (SELECT 1 FROM public.user_roles WHERE id = auth.uid() AND is_active AND role IN ('ADMIN','STAFF')));

CREATE POLICY "staff_read_proposal_items" ON public.code_finder_proposal_items FOR SELECT TO authenticated
    USING (EXISTS (SELECT 1 FROM public.user_roles WHERE id = auth.uid() AND is_active AND role IN ('ADMIN','STAFF')));

CREATE POLICY "staff_read_messages" ON public.code_finder_messages FOR SELECT TO authenticated
    USING (EXISTS (SELECT 1 FROM public.user_roles WHERE id = auth.uid() AND is_active AND role IN ('ADMIN','STAFF')));

CREATE POLICY "staff_send_messages" ON public.code_finder_messages FOR INSERT TO authenticated
    WITH CHECK (
        sender_type = 'STAFF' 
        AND sender_auth_user_id = auth.uid()
        AND EXISTS (SELECT 1 FROM public.user_roles WHERE id = auth.uid() AND is_active AND role IN ('ADMIN','STAFF'))
    );

CREATE POLICY "own_enquiry_reads" ON public.code_finder_enquiry_reads FOR ALL TO authenticated
    USING (staff_user_id = auth.uid() AND EXISTS (SELECT 1 FROM public.user_roles WHERE id=auth.uid() AND is_active AND role IN ('ADMIN','STAFF')))
WITH CHECK (staff_user_id = auth.uid() AND EXISTS (SELECT 1 FROM public.user_roles WHERE id=auth.uid() AND is_active AND role IN ('ADMIN','STAFF')));

CREATE POLICY "own_message_reads" ON public.code_finder_message_reads FOR ALL TO authenticated
    USING (staff_user_id = auth.uid() AND EXISTS (SELECT 1 FROM public.user_roles WHERE id=auth.uid() AND is_active AND role IN ('ADMIN','STAFF')))
WITH CHECK (staff_user_id = auth.uid() AND EXISTS (SELECT 1 FROM public.user_roles WHERE id=auth.uid() AND is_active AND role IN ('ADMIN','STAFF')));

CREATE POLICY "own_push_subs" ON public.push_subscriptions FOR ALL TO authenticated
    USING (user_id = auth.uid() AND EXISTS (SELECT 1 FROM public.user_roles WHERE id=auth.uid() AND is_active AND role IN ('ADMIN','STAFF')))
WITH CHECK (user_id = auth.uid() AND EXISTS (SELECT 1 FROM public.user_roles WHERE id=auth.uid() AND is_active AND role IN ('ADMIN','STAFF')));


-- 8. Core RPCs

-- update_enquiry_status
CREATE OR REPLACE FUNCTION public.update_enquiry_status(p_enquiry_id UUID, p_new_status TEXT, p_internal_note TEXT DEFAULT NULL)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_current_status TEXT;
    v_has_unresolved BOOLEAN;
BEGIN
    PERFORM public.cf8_require_staff();

    SELECT status INTO v_current_status
    FROM public.code_finder_enquiries
    WHERE id = p_enquiry_id FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Enquiry not found';
    END IF;

    IF p_new_status IS NULL THEN RAISE EXCEPTION 'Status required'; END IF;
    IF p_new_status = 'AWAITING_CLIENT' THEN
      RAISE EXCEPTION 'Use submit_proposal to send a clarification or proposal';
    END IF;
    IF p_new_status = 'CONFIRMED' THEN
        -- Block if there are unresolved quantity proposals
        SELECT EXISTS (
            SELECT 1 FROM public.code_finder_proposals
            WHERE enquiry_id = p_enquiry_id
              AND proposal_type = 'QUANTITY_PROPOSAL'
              AND superseded_at IS NULL AND response IS DISTINCT FROM 'ACCEPTED'
        ) INTO v_has_unresolved;

        IF v_has_unresolved THEN
            RAISE EXCEPTION 'Cannot confirm enquiry with an unresolved quantity proposal.';
        END IF;
    END IF;

    IF v_current_status = 'NEW' AND p_new_status NOT IN ('UNDER_REVIEW', 'REJECTED', 'CANCELLED') THEN
        RAISE EXCEPTION 'Invalid transition from NEW to %', p_new_status;
    END IF;

    IF v_current_status = 'UNDER_REVIEW' AND p_new_status NOT IN ('AWAITING_CLIENT', 'CONFIRMED', 'REJECTED', 'CANCELLED') THEN
        RAISE EXCEPTION 'Invalid transition from UNDER_REVIEW to %', p_new_status;
    END IF;

    IF v_current_status = 'AWAITING_CLIENT' AND p_new_status NOT IN ('UNDER_REVIEW', 'REJECTED', 'CANCELLED') THEN
        RAISE EXCEPTION 'Invalid transition from AWAITING_CLIENT to %', p_new_status;
    END IF;

    IF v_current_status = 'CONFIRMED' AND p_new_status NOT IN ('CANCELLED') THEN
        RAISE EXCEPTION 'Invalid transition from CONFIRMED to %', p_new_status;
    END IF;

    IF v_current_status IN ('REJECTED', 'CANCELLED') THEN
        RAISE EXCEPTION 'Terminal status cannot be changed.';
    END IF;

    UPDATE public.code_finder_enquiries
    SET status = p_new_status,
        confirmed_at = CASE WHEN p_new_status = 'CONFIRMED' THEN NOW() ELSE confirmed_at END,
        internal_note = COALESCE(p_internal_note, internal_note),
        updated_at = NOW()
    WHERE id = p_enquiry_id;
END;
$$;
REVOKE ALL ON FUNCTION public.update_enquiry_status(UUID, TEXT, TEXT) FROM PUBLIC, anon;

-- submit_proposal
CREATE OR REPLACE FUNCTION public.submit_proposal(p_enquiry_id UUID, p_type TEXT, p_staff_note TEXT, p_items JSONB DEFAULT NULL)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_status TEXT;
    v_next_rev INTEGER;
    v_proposal_id UUID;
    v_item RECORD;
BEGIN
    PERFORM public.cf8_require_staff();

    IF NULLIF(BTRIM(p_staff_note), '') IS NULL THEN
      RAISE EXCEPTION 'Customer-visible explanation required';
    END IF;
    IF p_type IS NULL OR p_type NOT IN ('QUANTITY_PROPOSAL', 'CLARIFICATION') THEN
        RAISE EXCEPTION 'Invalid proposal type';
    END IF;

    SELECT status INTO v_status
    FROM public.code_finder_enquiries
    WHERE id = p_enquiry_id FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Enquiry not found';
    END IF;

    IF v_status <> 'UNDER_REVIEW' THEN
        RAISE EXCEPTION 'Enquiry must be UNDER_REVIEW to submit a proposal';
    END IF;

    SELECT COALESCE(MAX(revision), 0) + 1 INTO v_next_rev
    FROM public.code_finder_proposals
    WHERE enquiry_id = p_enquiry_id;

    -- Retain history; unresolved superseded versions no longer block confirmation.
    UPDATE public.code_finder_proposals SET superseded_at=NOW()
 WHERE enquiry_id=p_enquiry_id AND superseded_at IS NULL AND proposal_type=p_type;
    INSERT INTO public.code_finder_proposals (enquiry_id, revision, proposal_type, staff_note, submitted_by)
    VALUES (p_enquiry_id, v_next_rev, p_type, p_staff_note, auth.uid())
    RETURNING id INTO v_proposal_id;

    IF p_type = 'QUANTITY_PROPOSAL' THEN
        IF p_items IS NULL OR jsonb_typeof(p_items) <> 'array' THEN
            RAISE EXCEPTION 'Items must be an array';
        END IF;
        IF jsonb_array_length(p_items) = 0 THEN
            RAISE EXCEPTION 'Quantity proposal requires items';
        END IF;

        -- Each version is a complete quantity proposal, not a partial delta.
        IF jsonb_array_length(p_items) <> (SELECT count(*) FROM public.code_finder_enquiry_items WHERE enquiry_id=p_enquiry_id) THEN
          RAISE EXCEPTION 'Include every enquiry item exactly once';
        END IF;
        FOR v_item IN SELECT value FROM jsonb_array_elements(p_items) LOOP
            IF NOT EXISTS (
                SELECT 1 FROM public.code_finder_enquiry_items 
                WHERE id = (v_item.value->>'enquiry_item_id')::UUID 
                  AND enquiry_id = p_enquiry_id
            ) THEN
                RAISE EXCEPTION 'Invalid enquiry item provided';
            END IF;

            INSERT INTO public.code_finder_proposal_items (proposal_id, enquiry_item_id, proposed_quantity, item_note)
            VALUES (
                v_proposal_id, 
                (v_item.value->>'enquiry_item_id')::UUID, 
                (v_item.value->>'proposed_quantity')::NUMERIC,
                v_item.value->>'item_note'
            );
        END LOOP;
    END IF;

    UPDATE public.code_finder_enquiries
    SET status = 'AWAITING_CLIENT',
        updated_at = NOW()
    WHERE id = p_enquiry_id;
END;
$$;
REVOKE ALL ON FUNCTION public.submit_proposal(UUID, TEXT, TEXT, JSONB) FROM PUBLIC, anon;

-- respond_to_proposal (Service Role / Edge function only)
CREATE OR REPLACE FUNCTION public.respond_to_proposal(p_proposal_id UUID, p_user_id UUID, p_response TEXT)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_proposal RECORD;
    v_enquiry RECORD;
    v_max_rev INTEGER;
BEGIN
    IF p_user_id IS NULL OR p_response IS NULL OR NOT EXISTS
      (SELECT 1 FROM public.code_finder_users WHERE id=p_user_id AND is_active IS TRUE) THEN
      RAISE EXCEPTION 'Active customer required';
    END IF;
    -- Always lock enquiry before proposal, consistent with staff operations.
    SELECT e.* INTO v_enquiry FROM public.code_finder_enquiries e
    JOIN public.code_finder_proposals p ON p.enquiry_id=e.id
    WHERE p.id=p_proposal_id FOR UPDATE OF e;
    IF NOT FOUND OR v_enquiry.code_finder_user_id IS DISTINCT FROM p_user_id THEN
      RAISE EXCEPTION 'Enquiry unavailable';
    END IF;
    SELECT * INTO v_proposal FROM public.code_finder_proposals WHERE id=p_proposal_id FOR UPDATE;
    IF v_proposal.superseded_at IS NOT NULL THEN RAISE EXCEPTION 'Proposal superseded'; END IF;
    IF v_proposal.response = p_response AND v_proposal.responded_by = p_user_id THEN RETURN; END IF;
    IF v_enquiry.status NOT IN ('AWAITING_CLIENT','UNDER_REVIEW') OR v_proposal.response IS NOT NULL THEN
      RAISE EXCEPTION 'Proposal cannot be answered in its current state';
    END IF;
    IF p_response='REPLIED' AND v_proposal.proposal_type='QUANTITY_PROPOSAL' THEN
      RAISE EXCEPTION 'Send a chat message; a quantity proposal requires explicit acceptance';
    END IF;
    IF p_response = 'ACCEPTED' AND v_proposal.proposal_type <> 'QUANTITY_PROPOSAL' THEN
        RAISE EXCEPTION 'Cannot ACCEPT a clarification';
    END IF;

    IF p_response NOT IN ('ACCEPTED', 'REPLIED', 'CANCELLED') THEN
        RAISE EXCEPTION 'Invalid response';
    END IF;

    UPDATE public.code_finder_proposals
    SET response = p_response,
        responded_by = p_user_id,
        responded_at = NOW()
    WHERE id = p_proposal_id;

    IF p_response IN ('ACCEPTED', 'REPLIED') THEN
        UPDATE public.code_finder_enquiries
        SET status = 'UNDER_REVIEW', updated_at = NOW()
        WHERE id = v_enquiry.id;
    ELSIF p_response = 'CANCELLED' THEN
        UPDATE public.code_finder_enquiries
        SET status = 'CANCELLED', updated_at = NOW()
        WHERE id = v_enquiry.id;
    END IF;
END;
$$;
REVOKE ALL ON FUNCTION public.respond_to_proposal(UUID, UUID, TEXT) FROM PUBLIC, anon, authenticated;


-- resolve_enquiry_items
CREATE OR REPLACE FUNCTION public.resolve_enquiry_items(p_enquiry_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_result JSONB;
BEGIN
    PERFORM public.cf8_require_staff();

    SELECT jsonb_agg(
        jsonb_build_object(
            'enquiry_item_id', cei.id,
            'alternative_code_snapshot', cei.alternative_code_snapshot,
            'requested_quantity', cei.requested_quantity,
            'agreed_quantity', COALESCE(api.proposed_quantity, cei.requested_quantity),
            'product_id_snapshot', cei.product_id_snapshot,
            'current_product_id', lpc.product_id,
            'current_product_name', p.product_name,
            'current_stock', p.stock,
            'current_rate', p.rate_laminea,
            'current_calculation_type', p.calculation_type,
            'is_mapped', (lpc.product_id IS NOT NULL),
            'is_reassigned', (cei.product_id_snapshot IS NOT NULL AND lpc.product_id IS NOT NULL AND cei.product_id_snapshot <> lpc.product_id),
            'is_disabled', (lpc.id IS NOT NULL AND lpc.is_active = FALSE),
            'was_not_found', (cei.availability_status = 'CODE_NOT_FOUND')
        )
    ) INTO v_result
    FROM public.code_finder_enquiry_items cei
    LEFT JOIN public.laminea_product_codes lpc ON public.normalize_alternative_code(lpc.alternative_code) = public.normalize_alternative_code(cei.alternative_code_snapshot)
    LEFT JOIN public.products p ON p.id = lpc.product_id AND p.in_laminea = TRUE
    LEFT JOIN public.code_finder_proposals ap ON ap.enquiry_id=cei.enquiry_id
      AND ap.superseded_at IS NULL AND ap.proposal_type='QUANTITY_PROPOSAL' AND ap.response='ACCEPTED'
    LEFT JOIN public.code_finder_proposal_items api ON api.proposal_id=ap.id AND api.enquiry_item_id=cei.id
    WHERE cei.enquiry_id = p_enquiry_id;

    RETURN v_result;
END;
$$;
REVOKE ALL ON FUNCTION public.resolve_enquiry_items(UUID) FROM PUBLIC, anon;

-- create_estimate_from_enquiry
CREATE OR REPLACE FUNCTION public.create_estimate_from_enquiry(
    p_enquiry_id UUID,
    p_idempotency_key UUID,
    p_platform TEXT,
    p_doc_type TEXT,
    p_bill_date TEXT,
    p_client_id UUID,
    p_client_name TEXT,
    p_client_mobile TEXT,
    p_prepared_by TEXT,
    p_order_by TEXT,
    p_site_name TEXT,
    p_totals JSONB,
    p_items JSONB,
    p_previous_balance NUMERIC
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_enquiry RECORD;
    v_has_unresolved BOOLEAN;
    v_est_result JSONB;
    v_item JSONB;
    v_resolved JSONB;
    v_expected JSONB;
    v_est_id UUID;
    v_type TEXT;
    v_normalized_items JSONB := '[]'::jsonb;
BEGIN
    PERFORM public.cf8_require_staff();

    SELECT * INTO v_enquiry
    FROM public.code_finder_enquiries
    WHERE id = p_enquiry_id FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Enquiry not found';
    END IF;

    IF v_enquiry.status <> 'CONFIRMED' THEN
        RAISE EXCEPTION 'Enquiry must be CONFIRMED before creating an estimate';
    END IF;

    IF p_platform IS DISTINCT FROM 'laminea' OR p_doc_type NOT IN ('ESTIMATE', 'QUOTATION') THEN
      RAISE EXCEPTION 'This operation creates Laminea estimates or quotations only';
    END IF;
    IF p_idempotency_key IS NULL THEN RAISE EXCEPTION 'Idempotency key required'; END IF;
    IF NOT EXISTS (
      SELECT 1 FROM public.code_finder_users u JOIN public.clients c ON c.id=u.laminea_client_id
      WHERE u.id=v_enquiry.code_finder_user_id AND c.id=p_client_id AND c.platform='laminea'
    ) THEN RAISE EXCEPTION 'Link the customer to the correct Laminea client first'; END IF;
    IF v_enquiry.converted_estimate_id IS NOT NULL THEN
      SELECT type INTO v_type FROM public.estimates WHERE id=v_enquiry.converted_estimate_id;
      IF v_type NOT IN ('ESTIMATE', 'QUOTATION') THEN
        RAISE EXCEPTION 'Existing linked document requires internal review; do not create another';
      END IF;
      RETURN jsonb_build_object('success',true,'estimate_id',v_enquiry.converted_estimate_id,'duplicate',true);
    END IF;

    SELECT EXISTS (
        SELECT 1 FROM public.code_finder_proposals
        WHERE enquiry_id = p_enquiry_id
          AND proposal_type = 'QUANTITY_PROPOSAL'
          AND superseded_at IS NULL AND response IS DISTINCT FROM 'ACCEPTED'
    ) INTO v_has_unresolved;

    IF v_has_unresolved THEN
        RAISE EXCEPTION 'Cannot convert enquiry with an unresolved quantity proposal.';
    END IF;

    -- Stabilize mapping and product eligibility until the stock RPC completes.
    PERFORM m.id FROM public.laminea_product_codes m
    JOIN public.code_finder_enquiry_items i ON
      public.normalize_alternative_code(i.alternative_code_snapshot)=public.normalize_alternative_code(m.alternative_code)
    WHERE i.enquiry_id=p_enquiry_id ORDER BY m.id FOR SHARE OF m;
    PERFORM p.id FROM public.products p
    WHERE p.id IN (
      SELECT m.product_id FROM public.laminea_product_codes m
      JOIN public.code_finder_enquiry_items i ON
       public.normalize_alternative_code(i.alternative_code_snapshot)=public.normalize_alternative_code(m.alternative_code)
      WHERE i.enquiry_id=p_enquiry_id)
    ORDER BY p.id FOR NO KEY UPDATE;
    v_resolved := public.resolve_enquiry_items(p_enquiry_id);
    IF jsonb_typeof(p_items) IS DISTINCT FROM 'array' OR v_resolved IS NULL THEN
      RAISE EXCEPTION 'Estimate items required';
    END IF;
    IF jsonb_array_length(p_items) <> jsonb_array_length(v_resolved) THEN
      RAISE EXCEPTION 'Include every agreed enquiry item once';
    END IF;
    IF (SELECT count(DISTINCT x->>'enquiry_item_id') FROM jsonb_array_elements(p_items) x) <> jsonb_array_length(p_items) THEN
      RAISE EXCEPTION 'Duplicate or missing enquiry item IDs';
    END IF;
    FOR v_item IN SELECT value FROM jsonb_array_elements(p_items) LOOP
      SELECT x INTO v_expected FROM jsonb_array_elements(v_resolved) x
      WHERE x->>'enquiry_item_id'=v_item->>'enquiry_item_id';
      IF v_expected IS NULL OR v_expected->>'current_product_name' IS NULL
        OR (v_expected->>'is_disabled')::boolean
        OR (v_expected->>'is_reassigned')::boolean
        OR v_expected->>'product_id_snapshot' IS NULL
        OR (v_expected->>'was_not_found')::boolean THEN
        RAISE EXCEPTION 'Missing historical mapping or changed/ineligible code: resolve internally before conversion';
      END IF;
      IF v_item->>'product_id' IS DISTINCT FROM v_expected->>'current_product_id'
        OR public.normalize_alternative_code(v_item->>'alternative_code_snapshot') IS DISTINCT FROM
           public.normalize_alternative_code(v_expected->>'alternative_code_snapshot')
        OR v_item->>'calculation_type_snapshot' IS DISTINCT FROM v_expected->>'current_calculation_type'
        OR (CASE WHEN v_expected->>'current_calculation_type' IN ('SQFT','INCH','FEET')
             THEN (v_item->>'nos')::numeric ELSE (v_item->>'quantity')::numeric END)
           IS DISTINCT FROM (v_expected->>'agreed_quantity')::numeric THEN
        RAISE EXCEPTION 'Estimate item differs from the agreed enquiry';
      END IF;
      -- Preserve canonical code spelling for the existing stock RPC.
      SELECT jsonb_set(v_item,'{alternative_code_snapshot}',to_jsonb(alternative_code))
      INTO v_item FROM public.laminea_product_codes
      WHERE public.normalize_alternative_code(alternative_code)=
            public.normalize_alternative_code(v_expected->>'alternative_code_snapshot') AND is_active;
      IF v_item IS NULL THEN RAISE EXCEPTION 'Mapping unavailable'; END IF;
      v_normalized_items := v_normalized_items || jsonb_build_array(v_item);
    END LOOP;
    -- Existing RPC validates calculations and performs all stock movements.
    -- Caller-supplied prices remain editable by authorized staff as in the main editor.
    -- Call existing atomic function
    v_est_result := public.process_estimate_atomic(
        p_action => 'SAVE',
        p_estimate_id => NULL,
        p_platform => p_platform,
        p_doc_type => p_doc_type,
        p_bill_date => p_bill_date,
        p_client_name => p_client_name,
        p_prepared_by => p_prepared_by,
        p_totals => p_totals,
        p_items => v_normalized_items,
        p_client_id => p_client_id,
        p_client_mobile => p_client_mobile,
        p_order_by => p_order_by,
        p_site_name => p_site_name,
        p_previous_balance => p_previous_balance,
        p_idempotency_key => p_idempotency_key
    );

    IF (v_est_result->>'success') IS DISTINCT FROM 'true' OR v_est_result->>'estimate_id' IS NULL THEN
      RAISE EXCEPTION 'Estimate save failed; transaction rolled back';
    END IF;
    v_est_id := (v_est_result->>'estimate_id')::uuid;
    IF NOT EXISTS (SELECT 1 FROM public.estimates WHERE id=v_est_id AND platform='laminea'
       AND client_id=p_client_id AND type IN ('ESTIMATE', 'QUOTATION')) THEN
      RAISE EXCEPTION 'Unexpected estimate returned by existing RPC';
    END IF;
    IF EXISTS (SELECT 1 FROM public.code_finder_enquiries WHERE converted_estimate_id=v_est_id AND id<>p_enquiry_id) THEN
      RAISE EXCEPTION 'Estimate already linked to another enquiry';
    END IF;
    UPDATE public.code_finder_enquiries SET converted_estimate_id=v_est_id WHERE id=p_enquiry_id;
    RETURN v_est_result;
END;
$$;
REVOKE ALL ON FUNCTION public.create_estimate_from_enquiry(UUID, UUID, TEXT, TEXT, TEXT, UUID, TEXT, TEXT, TEXT, TEXT, TEXT, JSONB, JSONB, NUMERIC) FROM PUBLIC, anon;

-- Read tracking updates
CREATE OR REPLACE FUNCTION public.mark_enquiry_read(p_enquiry_id UUID)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
    PERFORM public.cf8_require_staff();

    INSERT INTO public.code_finder_enquiry_reads (enquiry_id, staff_user_id, read_at)
    VALUES (p_enquiry_id, auth.uid(), NOW())
    ON CONFLICT (enquiry_id, staff_user_id) DO UPDATE SET read_at = NOW();
END;
$$;
REVOKE ALL ON FUNCTION public.mark_enquiry_read(UUID) FROM PUBLIC, anon;

CREATE OR REPLACE FUNCTION public.update_message_read_cursor(p_cf_user_id UUID, p_message_created_at TIMESTAMPTZ, p_message_id UUID)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
    PERFORM public.cf8_require_staff();

    IF NOT EXISTS (
        SELECT 1 FROM public.code_finder_messages 
        WHERE id = p_message_id AND code_finder_user_id = p_cf_user_id
    ) THEN
        RAISE EXCEPTION 'Invalid message reference';
    END IF;

    SELECT created_at INTO p_message_created_at FROM public.code_finder_messages WHERE id=p_message_id;
    INSERT INTO public.code_finder_message_reads (code_finder_user_id, staff_user_id, last_read_message_created_at, last_read_message_id, updated_at)
    VALUES (p_cf_user_id, auth.uid(), p_message_created_at, p_message_id, NOW())
    ON CONFLICT (code_finder_user_id, staff_user_id) DO UPDATE 
    SET last_read_message_created_at = p_message_created_at,
        last_read_message_id = p_message_id,
        updated_at = NOW()
    WHERE code_finder_message_reads.last_read_message_created_at IS NULL OR
      (code_finder_message_reads.last_read_message_created_at,code_finder_message_reads.last_read_message_id)
      < (EXCLUDED.last_read_message_created_at,EXCLUDED.last_read_message_id);
END;
$$;
REVOKE ALL ON FUNCTION public.update_message_read_cursor(UUID, TIMESTAMPTZ, UUID) FROM PUBLIC, anon;

-- 9. Notification Triggers

CREATE OR REPLACE FUNCTION public.notify_new_enquiry()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
    INSERT INTO public.notification_outbox (event_type, event_payload, notification_tag, next_retry_at)
    VALUES (
        'NEW_ENQUIRY', 
        jsonb_build_object('enquiry_id', NEW.id, 'user_id', NEW.code_finder_user_id),
        'enquiry:' || NEW.id,
        NOW()
    );
    RETURN NEW;
END;
$$;
CREATE TRIGGER trigger_notify_new_enquiry AFTER INSERT ON public.code_finder_enquiries FOR EACH ROW EXECUTE FUNCTION public.notify_new_enquiry();

CREATE OR REPLACE FUNCTION public.notify_new_message()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
    IF NEW.sender_type = 'CLIENT' THEN
        INSERT INTO public.notification_outbox (event_type, event_payload, notification_tag, next_retry_at)
        VALUES (
            'NEW_MESSAGE', 
            jsonb_build_object('user_id', NEW.code_finder_user_id),
            'message:' || NEW.code_finder_user_id,
            NOW()
        );
    END IF;
    RETURN NEW;
END;
$$;
CREATE TRIGGER trigger_notify_new_message AFTER INSERT ON public.code_finder_messages FOR EACH ROW EXECUTE FUNCTION public.notify_new_message();

CREATE OR REPLACE FUNCTION public.notify_proposal_response()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
    IF NEW.response IS NOT NULL AND OLD.response IS NULL THEN
        INSERT INTO public.notification_outbox (event_type, event_payload, notification_tag, next_retry_at)
        VALUES (
            'PROPOSAL_RESPONSE', 
            jsonb_build_object('enquiry_id', NEW.enquiry_id, 'proposal_id', NEW.id, 'response', NEW.response),
            'proposal:' || NEW.id,
            NOW()
        );
    END IF;
    RETURN NEW;
END;
$$;
CREATE TRIGGER trigger_notify_proposal_response AFTER UPDATE ON public.code_finder_proposals FOR EACH ROW EXECUTE FUNCTION public.notify_proposal_response();

-- 10. Explicit privileges: grants are additive, so revoke broad defaults first.
ALTER TABLE public.notification_outbox ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.push_delivery_log ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.notification_outbox, public.push_delivery_log FROM PUBLIC, anon, authenticated;
GRANT ALL ON public.notification_outbox, public.push_delivery_log TO service_role;
REVOKE ALL ON public.code_finder_proposals, public.code_finder_proposal_items FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.code_finder_proposals, public.code_finder_proposal_items TO authenticated;
GRANT ALL ON public.code_finder_proposals, public.code_finder_proposal_items TO service_role;
REVOKE ALL ON public.code_finder_enquiry_reads, public.code_finder_message_reads FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.code_finder_enquiry_reads, public.code_finder_message_reads TO authenticated;
REVOKE ALL ON public.push_subscriptions FROM PUBLIC, anon, authenticated;
GRANT SELECT, INSERT, DELETE ON public.push_subscriptions TO authenticated;
GRANT ALL ON public.push_subscriptions TO service_role;
REVOKE INSERT, UPDATE, DELETE, TRUNCATE, REFERENCES, TRIGGER ON
 public.code_finder_enquiries, public.code_finder_enquiry_items, public.code_finder_users FROM authenticated;
GRANT EXECUTE ON FUNCTION public.update_enquiry_status(uuid,text,text),
 public.submit_proposal(uuid,text,text,jsonb), public.resolve_enquiry_items(uuid),
 public.mark_enquiry_read(uuid), public.update_message_read_cursor(uuid,timestamptz,uuid),
 public.create_estimate_from_enquiry(uuid,uuid,text,text,text,uuid,text,text,text,text,text,jsonb,jsonb,numeric)
 TO authenticated;
GRANT EXECUTE ON FUNCTION public.respond_to_proposal(uuid,uuid,text) TO service_role;
REVOKE ALL ON FUNCTION public.notify_new_enquiry(),public.notify_new_message(),
 public.notify_proposal_response() FROM PUBLIC, anon, authenticated;

-- Capture new mapping snapshots inside the enquiry transaction. Historical rows
-- remain unknown; never backfill them with today's mapping and call it historical.
CREATE FUNCTION public.cf8_capture_mapping() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=public,pg_temp AS $$
BEGIN
 NEW.product_id_snapshot := NULL;
 NEW.product_code_snapshot := NULL;
 NEW.mapping_revision_at := NULL;
 SELECT p.id,p.product_code,m.updated_at
 INTO NEW.product_id_snapshot,NEW.product_code_snapshot,NEW.mapping_revision_at
 FROM public.laminea_product_codes m JOIN public.products p ON p.id=m.product_id
 WHERE public.normalize_alternative_code(m.alternative_code)=
       public.normalize_alternative_code(NEW.alternative_code_snapshot)
   AND m.is_active AND p.in_laminea;
 RETURN NEW;
END $$;
REVOKE ALL ON FUNCTION public.cf8_capture_mapping() FROM PUBLIC,anon,authenticated;
CREATE TRIGGER cf8_capture_mapping BEFORE INSERT ON public.code_finder_enquiry_items
FOR EACH ROW EXECUTE FUNCTION public.cf8_capture_mapping();

-- An actual persisted client message resolves clarification only. Quantity
-- proposals remain pending until the explicit acceptance endpoint is called.
CREATE FUNCTION public.cf8_clarification_reply() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=public,pg_temp AS $$
DECLARE v_proposal uuid;
BEGIN
 IF NEW.sender_type <> 'CLIENT' OR NEW.enquiry_id IS NULL THEN RETURN NEW; END IF;
 PERFORM 1 FROM public.code_finder_enquiries
 WHERE id=NEW.enquiry_id AND code_finder_user_id=NEW.code_finder_user_id
 AND status='AWAITING_CLIENT' FOR UPDATE;
 IF NOT FOUND THEN RETURN NEW; END IF;
 SELECT id INTO v_proposal FROM public.code_finder_proposals
 WHERE enquiry_id=NEW.enquiry_id AND proposal_type='CLARIFICATION'
 AND superseded_at IS NULL AND response IS NULL FOR UPDATE;
 IF FOUND THEN
  UPDATE public.code_finder_proposals SET response='REPLIED',responded_at=NOW(),
    responded_by=NEW.code_finder_user_id WHERE id=v_proposal;
  UPDATE public.code_finder_enquiries SET status='UNDER_REVIEW' WHERE id=NEW.enquiry_id;
 END IF;
 RETURN NEW;
END $$;
REVOKE ALL ON FUNCTION public.cf8_clarification_reply() FROM PUBLIC,anon,authenticated;
CREATE TRIGGER cf8_clarification_reply AFTER INSERT ON public.code_finder_messages
FOR EACH ROW EXECUTE FUNCTION public.cf8_clarification_reply();

-- Lease token prevents an expired worker from acknowledging a newer worker's job.
ALTER TABLE public.notification_outbox ADD COLUMN lease_token uuid;
CREATE FUNCTION public.cf8_claim_push(p_limit integer DEFAULT 20)
RETURNS SETOF public.notification_outbox
LANGUAGE plpgsql SECURITY DEFINER SET search_path=public,pg_temp AS $$
BEGIN
 IF p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 100 THEN RAISE EXCEPTION 'Invalid batch size'; END IF;
 RETURN QUERY
 WITH candidates AS (
 SELECT id FROM public.notification_outbox
 WHERE processed_at IS NULL AND retry_count<max_retries
 AND COALESCE(next_retry_at,created_at)<=NOW()
 AND (processing_lease_until IS NULL OR processing_lease_until<NOW())
 ORDER BY created_at,id FOR UPDATE SKIP LOCKED LIMIT p_limit
 )
 UPDATE public.notification_outbox o SET processing_lease_until=NOW()+interval '2 minutes',
 lease_token=gen_random_uuid(), retry_count=retry_count+1
 FROM candidates c WHERE o.id=c.id RETURNING o.*;
END $$;
REVOKE ALL ON FUNCTION public.cf8_claim_push(integer) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.cf8_claim_push(integer) TO service_role;

-- Staff message retries: frontend supplies a stable UUID for each send attempt.
ALTER TABLE public.code_finder_messages ADD COLUMN IF NOT EXISTS client_message_key uuid;
CREATE UNIQUE INDEX cf8_staff_message_retry
ON public.code_finder_messages(sender_auth_user_id,client_message_key)
WHERE sender_type='STAFF' AND client_message_key IS NOT NULL;

COMMIT;


-- ==========================================
-- FILE: 12_link_code_finder_client.sql
-- ==========================================

BEGIN;

-- ============================================================
-- 1. Link an existing Laminea client
-- ============================================================

CREATE OR REPLACE FUNCTION public.link_code_finder_client(
    p_cf_user_id UUID,
    p_client_id UUID
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_client JSONB;
BEGIN
    PERFORM public.cf8_require_staff();

    -- Lock the Code Finder user to prevent concurrent changes
    PERFORM 1
    FROM public.code_finder_users
    WHERE id = p_cf_user_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Code Finder user not found';
    END IF;

    SELECT jsonb_build_object(
        'id', c.id,
        'name', c.name,
        'mobile', c.mobile,
        'company_name', c.company_name,
        'owner_name', c.owner_name,
        'platform', c.platform
    )
    INTO v_client
    FROM public.clients c
    WHERE c.id = p_client_id
      AND c.platform = 'laminea';

    IF v_client IS NULL THEN
        RAISE EXCEPTION 'Invalid client or client does not belong to Laminea';
    END IF;

    UPDATE public.code_finder_users
    SET laminea_client_id = p_client_id,
        updated_at = NOW()
    WHERE id = p_cf_user_id;

    RETURN v_client;
END;
$$;

REVOKE ALL
ON FUNCTION public.link_code_finder_client(UUID, UUID)
FROM PUBLIC, anon, authenticated;

GRANT EXECUTE
ON FUNCTION public.link_code_finder_client(UUID, UUID)
TO authenticated;


-- ============================================================
-- 2. Atomically create and link a Laminea client
-- ============================================================

CREATE OR REPLACE FUNCTION public.create_and_link_laminea_client(
    p_cf_user_id UUID,
    p_client_name TEXT,
    p_mobile TEXT DEFAULT NULL,
    p_contact_person TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_client_id UUID;
    v_normalized_name TEXT;
    v_normalized_mobile TEXT;
    v_client JSONB;
BEGIN
    PERFORM public.cf8_require_staff();

    IF p_client_name IS NULL OR TRIM(p_client_name) = '' THEN
        RAISE EXCEPTION 'Client name is required';
    END IF;

    -- Lock the Code Finder user
    PERFORM 1
    FROM public.code_finder_users
    WHERE id = p_cf_user_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Code Finder user not found';
    END IF;

    v_normalized_name :=
        UPPER(REGEXP_REPLACE(TRIM(p_client_name), '\s+', ' ', 'g'));

    v_normalized_mobile :=
        NULLIF(REGEXP_REPLACE(COALESCE(p_mobile, ''), '\s+', '', 'g'), '');

    -- Prevent two simultaneous requests from creating duplicates
    PERFORM pg_advisory_xact_lock(
        hashtext(
            'code-finder-client:' ||
            v_normalized_name || ':' ||
            COALESCE(v_normalized_mobile, '')
        )
    );

    IF EXISTS (
        SELECT 1
        FROM public.clients c
        WHERE c.platform = 'laminea'
          AND UPPER(REGEXP_REPLACE(TRIM(c.name), '\s+', ' ', 'g'))
              = v_normalized_name
          AND COALESCE(
                REGEXP_REPLACE(COALESCE(c.mobile, ''), '\s+', '', 'g'),
                ''
              ) = COALESCE(v_normalized_mobile, '')
    ) THEN
        RAISE EXCEPTION
            'A matching Laminea client already exists. Link the existing client instead.';
    END IF;

    INSERT INTO public.clients (
        name,
        company_name,
        owner_name,
        mobile,
        platform,
        opening_balance
    )
    VALUES (
        v_normalized_name,
        v_normalized_name,
        NULLIF(UPPER(TRIM(p_contact_person)), ''),
        v_normalized_mobile,
        'laminea',
        0
    )
    RETURNING id INTO v_client_id;

    UPDATE public.code_finder_users
    SET laminea_client_id = v_client_id,
        updated_at = NOW()
    WHERE id = p_cf_user_id;

    SELECT jsonb_build_object(
        'id', c.id,
        'name', c.name,
        'mobile', c.mobile,
        'company_name', c.company_name,
        'owner_name', c.owner_name,
        'platform', c.platform
    )
    INTO v_client
    FROM public.clients c
    WHERE c.id = v_client_id;

    RETURN v_client;
END;
$$;

REVOKE ALL
ON FUNCTION public.create_and_link_laminea_client(
    UUID,
    TEXT,
    TEXT,
    TEXT
)
FROM PUBLIC, anon, authenticated;

GRANT EXECUTE
ON FUNCTION public.create_and_link_laminea_client(
    UUID,
    TEXT,
    TEXT,
    TEXT
)
TO authenticated;

COMMIT;


-- ==========================================
-- FILE: 12_restrict_internal_tables.sql
-- ==========================================

BEGIN;

-- 1. Restrict internal ledger table
ALTER TABLE public.stock_ledger ENABLE ROW LEVEL SECURITY;

-- 2. Restrict internal sequence table
ALTER TABLE public.bill_sequence ENABLE ROW LEVEL SECURITY;

-- 3. Restrict old backup table
ALTER TABLE public.laminea_product_codes_backup_before_08 ENABLE ROW LEVEL SECURITY;

COMMIT;


-- ==========================================
-- FILE: 13_enable_realtime.sql
-- ==========================================

-- Enable Supabase Realtime for Code Finder tables

BEGIN;

-- Add Code Finder tables to the built-in supabase_realtime publication
-- This allows the PostgreSQL changes to be broadcast over WebSockets
ALTER PUBLICATION supabase_realtime ADD TABLE public.code_finder_enquiries;
ALTER PUBLICATION supabase_realtime ADD TABLE public.code_finder_messages;
ALTER PUBLICATION supabase_realtime ADD TABLE public.code_finder_proposals;

COMMIT;


-- ==========================================
-- FILE: 13_fix_message_reads_fkey.sql
-- ==========================================

BEGIN;

ALTER TABLE public.code_finder_message_reads
  DROP CONSTRAINT IF EXISTS code_finder_message_reads_last_read_message_id_fkey;

ALTER TABLE public.code_finder_message_reads
  ADD CONSTRAINT code_finder_message_reads_last_read_message_id_fkey 
  FOREIGN KEY (last_read_message_id) 
  REFERENCES public.code_finder_messages(id) 
  ON DELETE SET NULL;

COMMIT;


-- ==========================================
-- FILE: 14_simplify_enquiry_flow.sql
-- ==========================================

BEGIN;

-- =============================================================================
-- Laminea Code Finder: simplified enquiry -> order workflow
-- NEW -> READY_TO_ORDER
-- NEW/READY_TO_ORDER -> AWAITING_CLIENT -> READY_TO_ORDER
-- READY_TO_ORDER -> ORDER_PLACED
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1. Schema and legacy-data migration
-- -----------------------------------------------------------------------------

ALTER TABLE public.code_finder_enquiries
    ADD COLUMN IF NOT EXISTS confirmed_at TIMESTAMPTZ,
    ADD COLUMN IF NOT EXISTS confirmed_by UUID REFERENCES auth.users(id) ON DELETE SET NULL,
    ADD COLUMN IF NOT EXISTS order_placed_at TIMESTAMPTZ,
    ADD COLUMN IF NOT EXISTS order_idempotency_key TEXT;

-- The old constraint must be removed before writing the new status values.
ALTER TABLE public.code_finder_enquiries
    DROP CONSTRAINT IF EXISTS code_finder_enquiries_status_check;

UPDATE public.code_finder_enquiries
SET
    status = 'ORDER_PLACED',
    confirmed_at = COALESCE(confirmed_at, updated_at, created_at),
    order_placed_at = COALESCE(order_placed_at, updated_at, created_at)
WHERE status IN ('CONFIRMED', 'CONVERTED_TO_ESTIMATE');

UPDATE public.code_finder_enquiries
SET status = 'NEW'
WHERE status = 'UNDER_REVIEW';

UPDATE public.code_finder_enquiries
SET status = 'CANCELLED'
WHERE status = 'REJECTED';

ALTER TABLE public.code_finder_enquiries
    ADD CONSTRAINT code_finder_enquiries_status_check
    CHECK (status IN (
        'NEW',
        'AWAITING_CLIENT',
        'READY_TO_ORDER',
        'ORDER_PLACED',
        'CANCELLED'
    ));

CREATE UNIQUE INDEX IF NOT EXISTS code_finder_enquiries_order_idempotency_idx
    ON public.code_finder_enquiries (
        code_finder_user_id,
        order_idempotency_key
    )
    WHERE order_idempotency_key IS NOT NULL;


-- -----------------------------------------------------------------------------
-- 2. Notification routing
-- -----------------------------------------------------------------------------

ALTER TABLE public.notification_outbox
    ADD COLUMN IF NOT EXISTS target_user_id UUID
        REFERENCES auth.users(id) ON DELETE CASCADE,
    ADD COLUMN IF NOT EXISTS target_audience TEXT NOT NULL DEFAULT 'STAFF';

ALTER TABLE public.notification_outbox
    DROP CONSTRAINT IF EXISTS notification_outbox_event_type_check;

ALTER TABLE public.notification_outbox
    ADD CONSTRAINT notification_outbox_event_type_check
    CHECK (event_type IN (
        'NEW_ENQUIRY',
        'NEW_MESSAGE',
        'PROPOSAL_RESPONSE',
        'ENQUIRY_CONFIRMED',
        'PROPOSAL_SUBMITTED',
        'ORDER_PLACED'
    ));

ALTER TABLE public.notification_outbox
    DROP CONSTRAINT IF EXISTS notification_outbox_target_check;

ALTER TABLE public.notification_outbox
    ADD CONSTRAINT notification_outbox_target_check
    CHECK (
        (target_audience = 'STAFF' AND target_user_id IS NULL)
        OR
        (target_audience = 'USER' AND target_user_id IS NOT NULL)
    );

CREATE INDEX IF NOT EXISTS notification_outbox_target_user_idx
    ON public.notification_outbox(target_user_id)
    WHERE target_user_id IS NOT NULL;


-- -----------------------------------------------------------------------------
-- 3. Push subscription endpoint ownership
-- -----------------------------------------------------------------------------

-- Keep the most recently useful row if old data contains the same browser
-- endpoint under more than one user.
WITH ranked_subscriptions AS (
    SELECT
        id,
        ROW_NUMBER() OVER (
            PARTITION BY endpoint
            ORDER BY
                last_success_at DESC NULLS LAST,
                created_at DESC,
                id DESC
        ) AS row_number
    FROM public.push_subscriptions
)
DELETE FROM public.push_subscriptions ps
USING ranked_subscriptions ranked
WHERE ps.id = ranked.id
  AND ranked.row_number > 1;

CREATE UNIQUE INDEX IF NOT EXISTS push_subscriptions_endpoint_unique
    ON public.push_subscriptions(endpoint);


-- -----------------------------------------------------------------------------
-- 4. Retire the legacy generic transition workflow
-- -----------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.update_enquiry_status(
    p_enquiry_id UUID,
    p_new_status TEXT,
    p_internal_note TEXT DEFAULT NULL
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_current_status TEXT;
BEGIN
    PERFORM public.cf8_require_staff();

    SELECT status
    INTO v_current_status
    FROM public.code_finder_enquiries
    WHERE id = p_enquiry_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Enquiry not found';
    END IF;

    IF p_new_status IS DISTINCT FROM 'CANCELLED' THEN
        RAISE EXCEPTION
            'Use confirm_code_finder_enquiry, submit_proposal, or place_code_finder_order for workflow transitions';
    END IF;

    IF v_current_status = 'CANCELLED' THEN
        RETURN;
    END IF;

    UPDATE public.code_finder_enquiries
    SET
        status = 'CANCELLED',
        internal_note = COALESCE(p_internal_note, internal_note),
        updated_at = NOW()
    WHERE id = p_enquiry_id;
END;
$$;

REVOKE ALL
ON FUNCTION public.update_enquiry_status(UUID, TEXT, TEXT)
FROM PUBLIC, anon, authenticated;

GRANT EXECUTE
ON FUNCTION public.update_enquiry_status(UUID, TEXT, TEXT)
TO authenticated;


-- -----------------------------------------------------------------------------
-- 5. Staff confirms an enquiry
-- -----------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.confirm_code_finder_enquiry(
    p_enquiry_id UUID
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_enquiry public.code_finder_enquiries%ROWTYPE;
    v_customer_auth_user_id UUID;
    v_has_unresolved_proposal BOOLEAN;
BEGIN
    PERFORM public.cf8_require_staff();

    SELECT *
    INTO v_enquiry
    FROM public.code_finder_enquiries
    WHERE id = p_enquiry_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Enquiry not found';
    END IF;

    IF v_enquiry.status IS DISTINCT FROM 'NEW' THEN
        RAISE EXCEPTION 'Only NEW enquiries can be confirmed directly';
    END IF;

    IF NOT EXISTS (
        SELECT 1
        FROM public.code_finder_enquiry_items
        WHERE enquiry_id = p_enquiry_id
    ) THEN
        RAISE EXCEPTION 'Enquiry must contain at least one item';
    END IF;

    SELECT EXISTS (
        SELECT 1
        FROM public.code_finder_proposals
        WHERE enquiry_id = p_enquiry_id
          AND superseded_at IS NULL
          AND response IS DISTINCT FROM 'ACCEPTED'
    )
    INTO v_has_unresolved_proposal;

    IF v_has_unresolved_proposal THEN
        RAISE EXCEPTION 'Resolve or replace the active proposal before confirming this enquiry';
    END IF;

    SELECT auth_user_id
    INTO v_customer_auth_user_id
    FROM public.code_finder_users
    WHERE id = v_enquiry.code_finder_user_id;

    IF v_customer_auth_user_id IS NULL THEN
        RAISE EXCEPTION 'Code Finder customer account is unavailable';
    END IF;

    UPDATE public.code_finder_enquiries
    SET
        status = 'READY_TO_ORDER',
        confirmed_at = NOW(),
        confirmed_by = auth.uid(),
        updated_at = NOW()
    WHERE id = p_enquiry_id
    RETURNING * INTO v_enquiry;

    INSERT INTO public.notification_outbox (
        event_type,
        event_payload,
        notification_tag,
        next_retry_at,
        target_audience,
        target_user_id
    )
    VALUES (
        'ENQUIRY_CONFIRMED',
        jsonb_build_object(
            'enquiry_id', v_enquiry.id,
            'enquiry_number', v_enquiry.enquiry_number
        ),
        'enquiry-confirmed:' || v_enquiry.id,
        NOW(),
        'USER',
        v_customer_auth_user_id
    );

    RETURN jsonb_build_object(
        'enquiry_id', v_enquiry.id,
        'enquiry_number', v_enquiry.enquiry_number,
        'status', v_enquiry.status,
        'confirmed_at', v_enquiry.confirmed_at
    );
END;
$$;

REVOKE ALL
ON FUNCTION public.confirm_code_finder_enquiry(UUID)
FROM PUBLIC, anon, authenticated;

GRANT EXECUTE
ON FUNCTION public.confirm_code_finder_enquiry(UUID)
TO authenticated;


-- -----------------------------------------------------------------------------
-- 6. Create/edit a proposal (old versions remain immutable history)
-- -----------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.submit_proposal(
    p_enquiry_id UUID,
    p_type TEXT,
    p_staff_note TEXT,
    p_items JSONB DEFAULT NULL
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_enquiry public.code_finder_enquiries%ROWTYPE;
    v_next_revision INTEGER;
    v_proposal_id UUID;
    v_item JSONB;
    v_customer_auth_user_id UUID;
    v_expected_item_count INTEGER;
    v_distinct_item_count INTEGER;
BEGIN
    PERFORM public.cf8_require_staff();

    IF NULLIF(BTRIM(p_staff_note), '') IS NULL THEN
        RAISE EXCEPTION 'Customer-visible explanation is required';
    END IF;

    IF p_type IS NULL
       OR p_type NOT IN ('QUANTITY_PROPOSAL', 'CLARIFICATION') THEN
        RAISE EXCEPTION 'Invalid proposal type';
    END IF;

    SELECT *
    INTO v_enquiry
    FROM public.code_finder_enquiries
    WHERE id = p_enquiry_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Enquiry not found';
    END IF;

    IF v_enquiry.status NOT IN ('NEW', 'READY_TO_ORDER', 'AWAITING_CLIENT') THEN
        RAISE EXCEPTION
            'Proposal can only be submitted for NEW, READY_TO_ORDER, or AWAITING_CLIENT enquiries';
    END IF;

    SELECT auth_user_id
    INTO v_customer_auth_user_id
    FROM public.code_finder_users
    WHERE id = v_enquiry.code_finder_user_id;

    IF v_customer_auth_user_id IS NULL THEN
        RAISE EXCEPTION 'Code Finder customer account is unavailable';
    END IF;

    IF p_type = 'QUANTITY_PROPOSAL' THEN
        IF p_items IS NULL OR jsonb_typeof(p_items) IS DISTINCT FROM 'array' THEN
            RAISE EXCEPTION 'Proposal items must be an array';
        END IF;

        SELECT COUNT(*)
        INTO v_expected_item_count
        FROM public.code_finder_enquiry_items
        WHERE enquiry_id = p_enquiry_id;

        IF v_expected_item_count = 0
           OR jsonb_array_length(p_items) <> v_expected_item_count THEN
            RAISE EXCEPTION 'Include every enquiry item exactly once';
        END IF;

        SELECT COUNT(DISTINCT item->>'enquiry_item_id')
        INTO v_distinct_item_count
        FROM jsonb_array_elements(p_items) AS item;

        IF v_distinct_item_count <> v_expected_item_count THEN
            RAISE EXCEPTION 'Duplicate or missing enquiry item IDs';
        END IF;

        FOR v_item IN
            SELECT value FROM jsonb_array_elements(p_items)
        LOOP
            IF NULLIF(v_item->>'enquiry_item_id', '') IS NULL
               OR NULLIF(v_item->>'proposed_quantity', '') IS NULL THEN
                RAISE EXCEPTION 'Each proposal item requires an item ID and quantity';
            END IF;

            IF (v_item->>'proposed_quantity')::NUMERIC <= 0 THEN
                RAISE EXCEPTION 'Proposed quantities must be greater than zero';
            END IF;

            IF NOT EXISTS (
                SELECT 1
                FROM public.code_finder_enquiry_items
                WHERE id = (v_item->>'enquiry_item_id')::UUID
                  AND enquiry_id = p_enquiry_id
            ) THEN
                RAISE EXCEPTION 'Invalid enquiry item provided';
            END IF;
        END LOOP;
    END IF;

    SELECT COALESCE(MAX(revision), 0) + 1
    INTO v_next_revision
    FROM public.code_finder_proposals
    WHERE enquiry_id = p_enquiry_id;

    -- Exactly one proposal may be active for an enquiry. Editing creates a new
    -- version and preserves the previous version.
    UPDATE public.code_finder_proposals
    SET superseded_at = NOW()
    WHERE enquiry_id = p_enquiry_id
      AND superseded_at IS NULL;

    INSERT INTO public.code_finder_proposals (
        enquiry_id,
        revision,
        proposal_type,
        staff_note,
        submitted_by
    )
    VALUES (
        p_enquiry_id,
        v_next_revision,
        p_type,
        BTRIM(p_staff_note),
        auth.uid()
    )
    RETURNING id INTO v_proposal_id;

    IF p_type = 'QUANTITY_PROPOSAL' THEN
        FOR v_item IN
            SELECT value FROM jsonb_array_elements(p_items)
        LOOP
            INSERT INTO public.code_finder_proposal_items (
                proposal_id,
                enquiry_item_id,
                proposed_quantity,
                item_note
            )
            VALUES (
                v_proposal_id,
                (v_item->>'enquiry_item_id')::UUID,
                (v_item->>'proposed_quantity')::NUMERIC,
                NULLIF(BTRIM(v_item->>'item_note'), '')
            );
        END LOOP;
    END IF;

    UPDATE public.code_finder_enquiries
    SET
        status = 'AWAITING_CLIENT',
        confirmed_at = NULL,
        confirmed_by = NULL,
        updated_at = NOW()
    WHERE id = p_enquiry_id;

    INSERT INTO public.notification_outbox (
        event_type,
        event_payload,
        notification_tag,
        next_retry_at,
        target_audience,
        target_user_id
    )
    VALUES (
        'PROPOSAL_SUBMITTED',
        jsonb_build_object(
            'enquiry_id', p_enquiry_id,
            'proposal_id', v_proposal_id,
            'revision', v_next_revision
        ),
        'proposal-submitted:' || v_proposal_id,
        NOW(),
        'USER',
        v_customer_auth_user_id
    );
END;
$$;

REVOKE ALL
ON FUNCTION public.submit_proposal(UUID, TEXT, TEXT, JSONB)
FROM PUBLIC, anon, authenticated;

GRANT EXECUTE
ON FUNCTION public.submit_proposal(UUID, TEXT, TEXT, JSONB)
TO authenticated;


-- -----------------------------------------------------------------------------
-- 7. Customer responds to the latest proposal (Edge Function/service role)
-- -----------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.respond_to_proposal(
    p_proposal_id UUID,
    p_user_id UUID,
    p_response TEXT
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_proposal public.code_finder_proposals%ROWTYPE;
    v_enquiry public.code_finder_enquiries%ROWTYPE;
BEGIN
    IF p_user_id IS NULL OR NOT EXISTS (
        SELECT 1
        FROM public.code_finder_users
        WHERE id = p_user_id
          AND is_active IS TRUE
    ) THEN
        RAISE EXCEPTION 'Active customer required';
    END IF;

    IF p_response NOT IN ('ACCEPTED', 'REPLIED', 'CANCELLED') THEN
        RAISE EXCEPTION 'Invalid response';
    END IF;

    -- Always lock the enquiry first, then the proposal.
    SELECT enquiry.*
    INTO v_enquiry
    FROM public.code_finder_enquiries enquiry
    JOIN public.code_finder_proposals proposal
      ON proposal.enquiry_id = enquiry.id
    WHERE proposal.id = p_proposal_id
    FOR UPDATE OF enquiry;

    IF NOT FOUND OR v_enquiry.code_finder_user_id IS DISTINCT FROM p_user_id THEN
        RAISE EXCEPTION 'Enquiry unavailable';
    END IF;

    SELECT *
    INTO v_proposal
    FROM public.code_finder_proposals
    WHERE id = p_proposal_id
    FOR UPDATE;

    IF v_proposal.superseded_at IS NOT NULL THEN
        RAISE EXCEPTION 'Proposal has been superseded';
    END IF;

    IF v_proposal.response = p_response
       AND v_proposal.responded_by = p_user_id THEN
        RETURN;
    END IF;

    IF v_enquiry.status IS DISTINCT FROM 'AWAITING_CLIENT'
       OR v_proposal.response IS NOT NULL THEN
        RAISE EXCEPTION 'Proposal cannot be answered in its current state';
    END IF;

    IF p_response = 'ACCEPTED'
       AND v_proposal.proposal_type IS DISTINCT FROM 'QUANTITY_PROPOSAL' THEN
        RAISE EXCEPTION 'Only a quantity proposal can be accepted';
    END IF;

    IF p_response = 'REPLIED'
       AND v_proposal.proposal_type IS DISTINCT FROM 'CLARIFICATION' THEN
        RAISE EXCEPTION 'Quantity proposals require explicit acceptance';
    END IF;

    UPDATE public.code_finder_proposals
    SET
        response = p_response,
        responded_by = p_user_id,
        responded_at = NOW()
    WHERE id = p_proposal_id;

    IF p_response = 'ACCEPTED' THEN
        UPDATE public.code_finder_enquiries
        SET
            status = 'READY_TO_ORDER',
            confirmed_at = NOW(),
            confirmed_by = v_proposal.submitted_by,
            updated_at = NOW()
        WHERE id = v_enquiry.id;
    ELSIF p_response = 'REPLIED' THEN
        UPDATE public.code_finder_enquiries
        SET
            status = 'NEW',
            updated_at = NOW()
        WHERE id = v_enquiry.id;
    ELSE
        UPDATE public.code_finder_enquiries
        SET
            status = 'CANCELLED',
            updated_at = NOW()
        WHERE id = v_enquiry.id;
    END IF;

    -- The existing notify_proposal_response trigger creates the staff outbox
    -- event from this proposal update.
END;
$$;

REVOKE ALL
ON FUNCTION public.respond_to_proposal(UUID, UUID, TEXT)
FROM PUBLIC, anon, authenticated, service_role;

GRANT EXECUTE
ON FUNCTION public.respond_to_proposal(UUID, UUID, TEXT)
TO service_role;


-- -----------------------------------------------------------------------------
-- 8. Customer places an order
-- -----------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.place_code_finder_order(
    p_enquiry_id UUID,
    p_idempotency_key TEXT
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_code_finder_user_id UUID;
    v_enquiry public.code_finder_enquiries%ROWTYPE;
    v_has_unresolved_proposal BOOLEAN;
BEGIN
    SELECT id
    INTO v_code_finder_user_id
    FROM public.code_finder_users
    WHERE auth_user_id = auth.uid()
      AND is_active IS TRUE;

    IF v_code_finder_user_id IS NULL THEN
        RAISE EXCEPTION 'Active Code Finder user required';
    END IF;

    IF NULLIF(BTRIM(p_idempotency_key), '') IS NULL
       OR LENGTH(p_idempotency_key) > 200 THEN
        RAISE EXCEPTION 'Valid idempotency key required';
    END IF;

    SELECT *
    INTO v_enquiry
    FROM public.code_finder_enquiries
    WHERE id = p_enquiry_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Enquiry not found';
    END IF;

    IF v_enquiry.code_finder_user_id IS DISTINCT FROM v_code_finder_user_id THEN
        RAISE EXCEPTION 'Permission denied';
    END IF;

    IF v_enquiry.status = 'ORDER_PLACED'
       AND v_enquiry.order_idempotency_key = BTRIM(p_idempotency_key) THEN
        RETURN jsonb_build_object(
            'enquiry_id', v_enquiry.id,
            'enquiry_number', v_enquiry.enquiry_number,
            'status', v_enquiry.status,
            'order_placed_at', v_enquiry.order_placed_at,
            'duplicate', TRUE
        );
    END IF;

    IF v_enquiry.status IS DISTINCT FROM 'READY_TO_ORDER' THEN
        RAISE EXCEPTION 'Enquiry must be READY_TO_ORDER before placing an order';
    END IF;

    SELECT EXISTS (
        SELECT 1
        FROM public.code_finder_proposals
        WHERE enquiry_id = p_enquiry_id
          AND superseded_at IS NULL
          AND response IS DISTINCT FROM 'ACCEPTED'
    )
    INTO v_has_unresolved_proposal;

    IF v_has_unresolved_proposal THEN
        RAISE EXCEPTION 'Cannot place an order while a proposal is unresolved';
    END IF;

    UPDATE public.code_finder_enquiries
    SET
        status = 'ORDER_PLACED',
        order_placed_at = NOW(),
        order_idempotency_key = BTRIM(p_idempotency_key),
        updated_at = NOW()
    WHERE id = p_enquiry_id
    RETURNING * INTO v_enquiry;

    INSERT INTO public.notification_outbox (
        event_type,
        event_payload,
        notification_tag,
        next_retry_at,
        target_audience,
        target_user_id
    )
    VALUES (
        'ORDER_PLACED',
        jsonb_build_object(
            'enquiry_id', v_enquiry.id,
            'enquiry_number', v_enquiry.enquiry_number
        ),
        'order-placed:' || v_enquiry.id,
        NOW(),
        'STAFF',
        NULL
    );

    RETURN jsonb_build_object(
        'enquiry_id', v_enquiry.id,
        'enquiry_number', v_enquiry.enquiry_number,
        'status', v_enquiry.status,
        'order_placed_at', v_enquiry.order_placed_at,
        'duplicate', FALSE
    );
END;
$$;

REVOKE ALL
ON FUNCTION public.place_code_finder_order(UUID, TEXT)
FROM PUBLIC, anon, authenticated;

GRANT EXECUTE
ON FUNCTION public.place_code_finder_order(UUID, TEXT)
TO authenticated;


-- -----------------------------------------------------------------------------
-- 9. Bind/unbind the current browser push subscription
-- -----------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.bind_push_subscription(
    p_endpoint TEXT,
    p_keys_p256dh TEXT,
    p_keys_auth TEXT
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_user_id UUID := auth.uid();
BEGIN
    IF v_user_id IS NULL THEN
        RAISE EXCEPTION 'Authentication required';
    END IF;

    IF NULLIF(BTRIM(p_endpoint), '') IS NULL
       OR NULLIF(BTRIM(p_keys_p256dh), '') IS NULL
       OR NULLIF(BTRIM(p_keys_auth), '') IS NULL THEN
        RAISE EXCEPTION 'Complete push subscription details are required';
    END IF;

    INSERT INTO public.push_subscriptions (
        user_id,
        endpoint,
        keys_p256dh,
        keys_auth
    )
    VALUES (
        v_user_id,
        BTRIM(p_endpoint),
        BTRIM(p_keys_p256dh),
        BTRIM(p_keys_auth)
    )
    ON CONFLICT (endpoint)
    DO UPDATE SET
        user_id = EXCLUDED.user_id,
        keys_p256dh = EXCLUDED.keys_p256dh,
        keys_auth = EXCLUDED.keys_auth,
        failure_count = 0;
END;
$$;

CREATE OR REPLACE FUNCTION public.unbind_push_subscription(
    p_endpoint TEXT
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
    IF auth.uid() IS NULL THEN
        RAISE EXCEPTION 'Authentication required';
    END IF;

    DELETE FROM public.push_subscriptions
    WHERE endpoint = p_endpoint
      AND user_id = auth.uid();
END;
$$;

REVOKE ALL
ON FUNCTION public.bind_push_subscription(TEXT, TEXT, TEXT)
FROM PUBLIC, anon, authenticated;

REVOKE ALL
ON FUNCTION public.unbind_push_subscription(TEXT)
FROM PUBLIC, anon, authenticated;

GRANT EXECUTE
ON FUNCTION public.bind_push_subscription(TEXT, TEXT, TEXT)
TO authenticated;

GRANT EXECUTE
ON FUNCTION public.unbind_push_subscription(TEXT)
TO authenticated;


-- -----------------------------------------------------------------------------
-- 10. Clarification replies must never restore UNDER_REVIEW
-- -----------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.cf8_clarification_reply()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_proposal_id UUID;
BEGIN
    IF NEW.sender_type <> 'CLIENT' OR NEW.enquiry_id IS NULL THEN
        RETURN NEW;
    END IF;

    PERFORM 1
    FROM public.code_finder_enquiries
    WHERE id = NEW.enquiry_id
      AND code_finder_user_id = NEW.code_finder_user_id
      AND status = 'AWAITING_CLIENT'
    FOR UPDATE;

    IF NOT FOUND THEN
        RETURN NEW;
    END IF;

    SELECT id
    INTO v_proposal_id
    FROM public.code_finder_proposals
    WHERE enquiry_id = NEW.enquiry_id
      AND proposal_type = 'CLARIFICATION'
      AND superseded_at IS NULL
      AND response IS NULL
    FOR UPDATE;

    IF FOUND THEN
        UPDATE public.code_finder_proposals
        SET
            response = 'REPLIED',
            responded_at = NOW(),
            responded_by = NEW.code_finder_user_id
        WHERE id = v_proposal_id;

        UPDATE public.code_finder_enquiries
        SET
            status = 'NEW',
            updated_at = NOW()
        WHERE id = NEW.enquiry_id;
    END IF;

    RETURN NEW;
END;
$$;

REVOKE ALL
ON FUNCTION public.cf8_clarification_reply()
FROM PUBLIC, anon, authenticated;


-- -----------------------------------------------------------------------------
-- 11. Estimate creation is allowed only after the customer places the order
-- -----------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.create_estimate_from_enquiry(
    p_enquiry_id UUID,
    p_idempotency_key UUID,
    p_platform TEXT,
    p_doc_type TEXT,
    p_bill_date TEXT,
    p_client_id UUID,
    p_client_name TEXT,
    p_client_mobile TEXT,
    p_prepared_by TEXT,
    p_order_by TEXT,
    p_site_name TEXT,
    p_totals JSONB,
    p_items JSONB,
    p_previous_balance NUMERIC
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_enquiry RECORD;
    v_has_unresolved BOOLEAN;
    v_est_result JSONB;
    v_item JSONB;
    v_resolved JSONB;
    v_expected JSONB;
    v_est_id UUID;
    v_type TEXT;
    v_normalized_items JSONB := '[]'::jsonb;
BEGIN
    PERFORM public.cf8_require_staff();

    SELECT * INTO v_enquiry
    FROM public.code_finder_enquiries
    WHERE id = p_enquiry_id FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Enquiry not found';
    END IF;

    IF v_enquiry.status <> 'ORDER_PLACED' THEN
        RAISE EXCEPTION 'The customer must place the order before an estimate can be created';
    END IF;

    IF p_platform IS DISTINCT FROM 'laminea' OR (p_doc_type IS DISTINCT FROM 'ESTIMATE' AND p_doc_type IS DISTINCT FROM 'QUOTATION') THEN
        RAISE EXCEPTION 'This operation creates Laminea estimates or quotations only';
    END IF;

    IF p_idempotency_key IS NULL THEN
        RAISE EXCEPTION 'Idempotency key required';
    END IF;

    IF NOT EXISTS (
        SELECT 1
        FROM public.code_finder_users customer
        JOIN public.clients client
          ON client.id = customer.laminea_client_id
        WHERE customer.id = v_enquiry.code_finder_user_id
          AND client.id = p_client_id
          AND client.platform = 'laminea'
    ) THEN
        RAISE EXCEPTION 'Link the customer to the correct Laminea client first';
    END IF;

    IF v_enquiry.converted_estimate_id IS NOT NULL THEN
        SELECT type
        INTO v_type
        FROM public.estimates
        WHERE id = v_enquiry.converted_estimate_id;

        IF v_type IS DISTINCT FROM 'ESTIMATE' THEN
            RAISE EXCEPTION 'Existing linked document requires internal review; do not create another';
        END IF;

        RETURN jsonb_build_object(
            'success', TRUE,
            'estimate_id', v_enquiry.converted_estimate_id,
            'duplicate', TRUE
        );
    END IF;

    SELECT EXISTS (
        SELECT 1
        FROM public.code_finder_proposals
        WHERE enquiry_id = p_enquiry_id
          AND superseded_at IS NULL
          AND response IS DISTINCT FROM 'ACCEPTED'
    )
    INTO v_has_unresolved;

    IF v_has_unresolved THEN
        RAISE EXCEPTION 'Cannot convert an enquiry with an unresolved proposal';
    END IF;

    PERFORM mapping.id
    FROM public.laminea_product_codes mapping
    JOIN public.code_finder_enquiry_items item
      ON public.normalize_alternative_code(item.alternative_code_snapshot)
       = public.normalize_alternative_code(mapping.alternative_code)
    WHERE item.enquiry_id = p_enquiry_id
    ORDER BY mapping.id
    FOR SHARE OF mapping;

    PERFORM product.id
    FROM public.products product
    WHERE product.id IN (
        SELECT mapping.product_id
        FROM public.laminea_product_codes mapping
        JOIN public.code_finder_enquiry_items item
          ON public.normalize_alternative_code(item.alternative_code_snapshot)
           = public.normalize_alternative_code(mapping.alternative_code)
        WHERE item.enquiry_id = p_enquiry_id
    )
    ORDER BY product.id
    FOR NO KEY UPDATE;

    v_resolved := public.resolve_enquiry_items(p_enquiry_id);

    IF jsonb_typeof(p_items) IS DISTINCT FROM 'array'
       OR v_resolved IS NULL THEN
        RAISE EXCEPTION 'Estimate items required';
    END IF;

    IF jsonb_array_length(p_items) <> jsonb_array_length(v_resolved) THEN
        RAISE EXCEPTION 'Include every agreed enquiry item once';
    END IF;

    IF (
        SELECT COUNT(DISTINCT item->>'enquiry_item_id')
        FROM jsonb_array_elements(p_items) item
    ) <> jsonb_array_length(p_items) THEN
        RAISE EXCEPTION 'Duplicate or missing enquiry item IDs';
    END IF;

    FOR v_item IN
        SELECT value FROM jsonb_array_elements(p_items)
    LOOP
        SELECT expected
        INTO v_expected
        FROM jsonb_array_elements(v_resolved) expected
        WHERE expected->>'enquiry_item_id' = v_item->>'enquiry_item_id';

        IF v_expected IS NULL
           OR v_expected->>'current_product_name' IS NULL
           OR (v_expected->>'is_disabled')::BOOLEAN
           OR (v_expected->>'is_reassigned')::BOOLEAN
           OR v_expected->>'product_id_snapshot' IS NULL
           OR (v_expected->>'was_not_found')::BOOLEAN THEN
            RAISE EXCEPTION
                'Missing historical mapping or changed/ineligible code: resolve internally before conversion';
        END IF;

        IF v_item->>'product_id' IS DISTINCT FROM v_expected->>'current_product_id'
           OR public.normalize_alternative_code(v_item->>'alternative_code_snapshot')
              IS DISTINCT FROM
              public.normalize_alternative_code(v_expected->>'alternative_code_snapshot')
           OR v_item->>'calculation_type_snapshot'
              IS DISTINCT FROM v_expected->>'current_calculation_type'
           OR (
                CASE
                    WHEN v_expected->>'current_calculation_type' IN ('SQFT', 'INCH', 'FEET')
                        THEN (v_item->>'nos')::NUMERIC
                    ELSE (v_item->>'quantity')::NUMERIC
                END
              ) IS DISTINCT FROM (v_expected->>'agreed_quantity')::NUMERIC THEN
            RAISE EXCEPTION 'Estimate item differs from the agreed enquiry';
        END IF;

        SELECT jsonb_set(
            v_item,
            '{alternative_code_snapshot}',
            to_jsonb(mapping.alternative_code)
        )
        INTO v_item
        FROM public.laminea_product_codes mapping
        WHERE public.normalize_alternative_code(mapping.alternative_code)
              = public.normalize_alternative_code(
                    v_expected->>'alternative_code_snapshot'
                )
          AND mapping.is_active;

        IF v_item IS NULL THEN
            RAISE EXCEPTION 'Mapping unavailable';
        END IF;

        v_normalized_items :=
            v_normalized_items || jsonb_build_array(v_item);
    END LOOP;

    v_est_result := public.process_estimate_atomic(
        p_action => 'SAVE',
        p_estimate_id => NULL,
        p_platform => p_platform,
        p_doc_type => p_doc_type,
        p_bill_date => p_bill_date,
        p_client_name => p_client_name,
        p_prepared_by => p_prepared_by,
        p_totals => p_totals,
        p_items => v_normalized_items,
        p_client_id => p_client_id,
        p_client_mobile => p_client_mobile,
        p_order_by => p_order_by,
        p_site_name => p_site_name,
        p_previous_balance => p_previous_balance,
        p_idempotency_key => p_idempotency_key
    );

    IF (v_est_result->>'success') IS DISTINCT FROM 'true'
       OR v_est_result->>'estimate_id' IS NULL THEN
        RAISE EXCEPTION 'Estimate save failed; transaction rolled back';
    END IF;

    v_est_id := (v_est_result->>'estimate_id')::UUID;

    IF NOT EXISTS (
        SELECT 1
        FROM public.estimates
        WHERE id = v_est_id
          AND platform = 'laminea'
          AND client_id = p_client_id
          AND type IN ('ESTIMATE', 'QUOTATION')
    ) THEN
        RAISE EXCEPTION 'Unexpected estimate returned by existing RPC';
    END IF;

    IF EXISTS (
        SELECT 1
        FROM public.code_finder_enquiries
        WHERE converted_estimate_id = v_est_id
          AND id <> p_enquiry_id
    ) THEN
        RAISE EXCEPTION 'Estimate already linked to another enquiry';
    END IF;

    UPDATE public.code_finder_enquiries
    SET converted_estimate_id = v_est_id
    WHERE id = p_enquiry_id;

    -- Deliberately keep the customer-visible status as ORDER_PLACED.
    RETURN v_est_result;
END;
$$;

REVOKE ALL
ON FUNCTION public.create_estimate_from_enquiry(
    UUID, UUID, TEXT, TEXT, TEXT, UUID, TEXT, TEXT,
    TEXT, TEXT, TEXT, JSONB, JSONB, NUMERIC
)
FROM PUBLIC, anon, authenticated;

GRANT EXECUTE
ON FUNCTION public.create_estimate_from_enquiry(
    UUID, UUID, TEXT, TEXT, TEXT, UUID, TEXT, TEXT,
    TEXT, TEXT, TEXT, JSONB, JSONB, NUMERIC
)
TO authenticated;

COMMIT;


-- ==========================================
-- FILE: 14_staff_delete_messages.sql
-- ==========================================

BEGIN;

-- Grant DELETE permission to the authenticated role for messages
GRANT DELETE ON public.code_finder_messages TO authenticated;

-- Create an RLS policy that allows active STAFF and ADMIN to delete messages
CREATE POLICY "staff_delete_messages" ON public.code_finder_messages FOR DELETE TO authenticated
    USING (EXISTS (SELECT 1 FROM public.user_roles WHERE id = auth.uid() AND is_active AND role IN ('ADMIN','STAFF')));

COMMIT;


-- ==========================================
-- FILE: 15_add_message_replies.sql
-- ==========================================

BEGIN;

ALTER TABLE public.code_finder_messages
    ADD COLUMN IF NOT EXISTS reply_to_message_id UUID REFERENCES public.code_finder_messages(id) ON DELETE SET NULL;

COMMIT;


-- ==========================================
-- FILE: 15_recheck_enquiry_stock.sql
-- ==========================================

BEGIN;

-- Remove the stored stock snapshot if the previous script added it.
-- Live stock must always come directly from products.
ALTER TABLE public.code_finder_enquiry_items
DROP COLUMN IF EXISTS live_stock_snapshot;


-- ============================================================
-- 1. Recheck enquiry availability using live database stock
-- ============================================================

CREATE OR REPLACE FUNCTION public.recheck_enquiry_stock(
    p_enquiry_id UUID
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
    PERFORM public.cf8_require_staff();

    IF NOT EXISTS (
        SELECT 1
        FROM public.code_finder_enquiries
        WHERE id = p_enquiry_id
    ) THEN
        RAISE EXCEPTION 'Enquiry not found';
    END IF;

    WITH resolved AS (
        SELECT
            cei.id AS enquiry_item_id,
            lpc.product_id,
            lpc.is_active,
            p.id AS eligible_product_id,
            p.has_stock,
            p.stock,

            -- Use the latest accepted proposed quantity.
            -- Fall back to the originally requested quantity.
            COALESCE(
                accepted_item.proposed_quantity,
                cei.requested_quantity
            ) AS effective_quantity

        FROM public.code_finder_enquiry_items cei

        LEFT JOIN public.laminea_product_codes lpc
          ON public.normalize_alternative_code(
                 lpc.alternative_code
             ) = public.normalize_alternative_code(
                 cei.alternative_code_snapshot
             )

        LEFT JOIN public.products p
          ON p.id = lpc.product_id
         AND p.in_laminea IS TRUE

        LEFT JOIN LATERAL (
            SELECT cpi.proposed_quantity
            FROM public.code_finder_proposals cp
            JOIN public.code_finder_proposal_items cpi
              ON cpi.proposal_id = cp.id
            WHERE cp.enquiry_id = cei.enquiry_id
              AND cpi.enquiry_item_id = cei.id
              AND cp.proposal_type = 'QUANTITY_PROPOSAL'
              AND cp.response = 'ACCEPTED'
              AND cp.superseded_at IS NULL
            ORDER BY cp.revision DESC, cp.submitted_at DESC
            LIMIT 1
        ) accepted_item ON TRUE

        WHERE cei.enquiry_id = p_enquiry_id
    )

    UPDATE public.code_finder_enquiry_items cei
    SET
        availability_status = CASE
            -- Missing, inactive, or non-Laminea product
            WHEN resolved.product_id IS NULL
              OR resolved.is_active IS DISTINCT FROM TRUE
              OR resolved.eligible_product_id IS NULL
                THEN 'CODE_NOT_FOUND'

            -- Non-stock Laminea products remain valid but require confirmation
            WHEN resolved.has_stock IS DISTINCT FROM TRUE
                THEN 'PLEASE_CONFIRM'

            -- Quantities above 10 always require confirmation
            WHEN resolved.effective_quantity > 10
                THEN 'PLEASE_CONFIRM'

            -- Stock-managed product with sufficient live stock
            WHEN COALESCE(resolved.stock, 0)
                 >= resolved.effective_quantity
                THEN 'AVAILABLE'

            ELSE 'PLEASE_CONFIRM'
        END,

        checked_at = NOW()

    FROM resolved
    WHERE cei.id = resolved.enquiry_item_id;
END;
$$;

REVOKE ALL
ON FUNCTION public.recheck_enquiry_stock(UUID)
FROM PUBLIC, anon;

GRANT EXECUTE
ON FUNCTION public.recheck_enquiry_stock(UUID)
TO authenticated;


-- ============================================================
-- 2. Return live product details to staff
-- ============================================================

CREATE OR REPLACE FUNCTION public.resolve_enquiry_items(
    p_enquiry_id UUID
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_result JSONB;
BEGIN
    PERFORM public.cf8_require_staff();

    IF NOT EXISTS (
        SELECT 1
        FROM public.code_finder_enquiries
        WHERE id = p_enquiry_id
    ) THEN
        RAISE EXCEPTION 'Enquiry not found';
    END IF;

    SELECT COALESCE(
        jsonb_agg(
            jsonb_build_object(
                'enquiry_item_id',
                    cei.id,

                'alternative_code_snapshot',
                    cei.alternative_code_snapshot,

                'requested_quantity',
                    cei.requested_quantity,

                'agreed_quantity',
                    COALESCE(
                        accepted_item.proposed_quantity,
                        cei.requested_quantity
                    ),

                'product_id_snapshot',
                    cei.product_id_snapshot,

                'current_product_id',
                    lpc.product_id,

                'current_product_name',
                    p.product_name,

                'current_product_code',
                    p.product_code,

                'current_length',
                    p.length,

                'current_width',
                    p.width,

                'current_unit',
                    p.unit,

                'current_has_stock',
                    p.has_stock,

                -- Current live stock from Product Master
                'current_stock',
                    p.stock,

                'current_rate',
                    p.rate_laminea,

                'current_calculation_type',
                    p.calculation_type,

                'is_mapped',
                    (
                        lpc.product_id IS NOT NULL
                        AND p.id IS NOT NULL
                    ),

                'is_reassigned',
                    (
                        cei.product_id_snapshot IS NOT NULL
                        AND lpc.product_id IS NOT NULL
                        AND cei.product_id_snapshot <> lpc.product_id
                    ),

                'is_disabled',
                    (
                        lpc.id IS NOT NULL
                        AND lpc.is_active IS FALSE
                    ),

                'was_not_found',
                    cei.availability_status = 'CODE_NOT_FOUND'
            )
            ORDER BY cei.created_at
        ),
        '[]'::JSONB
    )
    INTO v_result

    FROM public.code_finder_enquiry_items cei

    LEFT JOIN public.laminea_product_codes lpc
      ON public.normalize_alternative_code(
             lpc.alternative_code
         ) = public.normalize_alternative_code(
             cei.alternative_code_snapshot
         )

    LEFT JOIN public.products p
      ON p.id = lpc.product_id
     AND p.in_laminea IS TRUE

    LEFT JOIN LATERAL (
        SELECT cpi.proposed_quantity
        FROM public.code_finder_proposals cp
        JOIN public.code_finder_proposal_items cpi
          ON cpi.proposal_id = cp.id
        WHERE cp.enquiry_id = cei.enquiry_id
          AND cpi.enquiry_item_id = cei.id
          AND cp.proposal_type = 'QUANTITY_PROPOSAL'
          AND cp.response = 'ACCEPTED'
          AND cp.superseded_at IS NULL
        ORDER BY cp.revision DESC, cp.submitted_at DESC
        LIMIT 1
    ) accepted_item ON TRUE

    WHERE cei.enquiry_id = p_enquiry_id;

    RETURN v_result;
END;
$$;

REVOKE ALL
ON FUNCTION public.resolve_enquiry_items(UUID)
FROM PUBLIC, anon;

GRANT EXECUTE
ON FUNCTION public.resolve_enquiry_items(UUID)
TO authenticated;

COMMIT;


-- ==========================================
-- FILE: 16_push_webhooks_and_cron.sql
-- ==========================================

BEGIN;

-- ============================================================
-- 1. Required extensions
-- ============================================================

CREATE EXTENSION IF NOT EXISTS pg_net
WITH SCHEMA extensions;

CREATE EXTENSION IF NOT EXISTS pg_cron
WITH SCHEMA extensions;

CREATE EXTENSION IF NOT EXISTS supabase_vault
WITH SCHEMA vault;


-- ============================================================
-- 2. Verify required Vault configuration
-- ============================================================

DO $$
DECLARE
    v_webhook_secret TEXT;
    v_send_url TEXT;
    v_retry_url TEXT;
BEGIN
    SELECT decrypted_secret
    INTO v_webhook_secret
    FROM vault.decrypted_secrets
    WHERE name = 'push_webhook_secret'
    LIMIT 1;

    SELECT decrypted_secret
    INTO v_send_url
    FROM vault.decrypted_secrets
    WHERE name = 'send_push_function_url'
    LIMIT 1;

    SELECT decrypted_secret
    INTO v_retry_url
    FROM vault.decrypted_secrets
    WHERE name = 'process_push_retries_function_url'
    LIMIT 1;

    IF NULLIF(TRIM(v_webhook_secret), '') IS NULL THEN
        RAISE EXCEPTION
            'Vault secret push_webhook_secret is missing or empty';
    END IF;

    IF NULLIF(TRIM(v_send_url), '') IS NULL THEN
        RAISE EXCEPTION
            'Vault secret send_push_function_url is missing or empty';
    END IF;

    IF NULLIF(TRIM(v_retry_url), '') IS NULL THEN
        RAISE EXCEPTION
            'Vault secret process_push_retries_function_url is missing or empty';
    END IF;

    IF v_send_url NOT LIKE 'https://%' THEN
        RAISE EXCEPTION
            'send_push_function_url must use HTTPS';
    END IF;

    IF v_retry_url NOT LIKE 'https://%' THEN
        RAISE EXCEPTION
            'process_push_retries_function_url must use HTTPS';
    END IF;
END;
$$;


-- ============================================================
-- 3. Outbox webhook
-- ============================================================

CREATE OR REPLACE FUNCTION public.notify_push_webhook()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $$
DECLARE
    v_webhook_secret TEXT;
    v_send_url TEXT;
    v_request_id BIGINT;
BEGIN
    SELECT decrypted_secret
    INTO v_webhook_secret
    FROM vault.decrypted_secrets
    WHERE name = 'push_webhook_secret'
    LIMIT 1;

    SELECT decrypted_secret
    INTO v_send_url
    FROM vault.decrypted_secrets
    WHERE name = 'send_push_function_url'
    LIMIT 1;

    -- Notification configuration must never block enquiry creation.
    IF NULLIF(TRIM(v_webhook_secret), '') IS NULL
       OR NULLIF(TRIM(v_send_url), '') IS NULL THEN
        RAISE WARNING
            'Push notification configuration is missing';
        RETURN NEW;
    END IF;

    BEGIN
        v_request_id := net.http_post(
            url := v_send_url,
            body := jsonb_build_object(
                'record',
                jsonb_build_object('id', NEW.id)
            ),
            headers := jsonb_build_object(
                'Content-Type', 'application/json',
                'Authorization', 'Bearer ' || v_webhook_secret
            ),
            timeout_milliseconds := 5000
        );
    EXCEPTION
        WHEN OTHERS THEN
            -- Do not roll back the enquiry because push failed.
            RAISE WARNING
                'Could not enqueue push webhook for outbox %: %',
                NEW.id,
                SQLERRM;
    END;

    RETURN NEW;
END;
$$;

REVOKE ALL
ON FUNCTION public.notify_push_webhook()
FROM PUBLIC, anon, authenticated;


DROP TRIGGER IF EXISTS trigger_notification_outbox_push
ON public.notification_outbox;

CREATE TRIGGER trigger_notification_outbox_push
AFTER INSERT ON public.notification_outbox
FOR EACH ROW
EXECUTE FUNCTION public.notify_push_webhook();


-- ============================================================
-- 4. Retry invocation function
-- ============================================================

CREATE OR REPLACE FUNCTION public.invoke_process_push_retries()
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $$
DECLARE
    v_webhook_secret TEXT;
    v_retry_url TEXT;
    v_request_id BIGINT;
BEGIN
    SELECT decrypted_secret
    INTO v_webhook_secret
    FROM vault.decrypted_secrets
    WHERE name = 'push_webhook_secret'
    LIMIT 1;

    SELECT decrypted_secret
    INTO v_retry_url
    FROM vault.decrypted_secrets
    WHERE name = 'process_push_retries_function_url'
    LIMIT 1;

    IF NULLIF(TRIM(v_webhook_secret), '') IS NULL THEN
        RAISE EXCEPTION
            'Vault secret push_webhook_secret is missing';
    END IF;

    IF NULLIF(TRIM(v_retry_url), '') IS NULL THEN
        RAISE EXCEPTION
            'Vault secret process_push_retries_function_url is missing';
    END IF;

    v_request_id := net.http_post(
        url := v_retry_url,
        body := '{}'::jsonb,
        headers := jsonb_build_object(
            'Content-Type', 'application/json',
            'Authorization', 'Bearer ' || v_webhook_secret
        ),
        timeout_milliseconds := 5000
    );
END;
$$;

REVOKE ALL
ON FUNCTION public.invoke_process_push_retries()
FROM PUBLIC, anon, authenticated;


-- ============================================================
-- 5. Idempotent retry schedule
-- ============================================================

DO $$
BEGIN
    IF EXISTS (
        SELECT 1
        FROM cron.job
        WHERE jobname = 'process_push_retries_job'
    ) THEN
        PERFORM cron.unschedule('process_push_retries_job');
    END IF;

    PERFORM cron.schedule(
        'process_push_retries_job',
        '*/5 * * * *',
        $cron$
            SELECT public.invoke_process_push_retries();
        $cron$
    );
END;
$$;

COMMIT;


-- ==========================================
-- FILE: 17_staff_to_client_push.sql
-- ==========================================

BEGIN;

CREATE OR REPLACE FUNCTION public.notify_new_message()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
    IF NEW.sender_type = 'CLIENT' THEN
        INSERT INTO public.notification_outbox (event_type, event_payload, notification_tag, next_retry_at)
        VALUES (
            'NEW_MESSAGE', 
            jsonb_build_object('user_id', NEW.code_finder_user_id),
            'message:' || NEW.code_finder_user_id,
            NOW()
        );
    ELSIF NEW.sender_type = 'STAFF' THEN
        DECLARE
            v_target_user_id UUID;
        BEGIN
            SELECT auth_user_id INTO v_target_user_id FROM public.code_finder_users WHERE id = NEW.code_finder_user_id;
            
            IF v_target_user_id IS NOT NULL THEN
                INSERT INTO public.notification_outbox (event_type, event_payload, notification_tag, target_audience, target_user_id, next_retry_at)
                VALUES (
                    'NEW_STAFF_MESSAGE', 
                    jsonb_build_object('code_finder_user_id', NEW.code_finder_user_id),
                    'staff_message:' || NEW.code_finder_user_id,
                    'USER',
                    v_target_user_id,
                    NOW()
                );
            END IF;
        END;
    END IF;
    RETURN NEW;
END;
$$;

ALTER TABLE public.notification_outbox
    DROP CONSTRAINT IF EXISTS notification_outbox_event_type_check;

ALTER TABLE public.notification_outbox
    ADD CONSTRAINT notification_outbox_event_type_check
    CHECK (event_type IN (
        'NEW_ENQUIRY',
        'NEW_MESSAGE',
        'NEW_STAFF_MESSAGE',
        'PROPOSAL_RESPONSE',
        'ENQUIRY_CONFIRMED',
        'PROPOSAL_SUBMITTED',
        'ORDER_PLACED'
    ));

COMMIT;


-- ==========================================
-- FILE: 06_code_finder_rpc.sql
-- ==========================================

BEGIN;

CREATE OR REPLACE FUNCTION public.check_laminea_stock_availability(
    p_requests JSONB
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_request_count INTEGER;
    v_result JSONB;
BEGIN
    ---------------------------------------------------------------------------
    -- Validate request structure
    ---------------------------------------------------------------------------

    IF p_requests IS NULL
       OR jsonb_typeof(p_requests) IS DISTINCT FROM 'array' THEN
        RAISE EXCEPTION 'Requests must be provided as a JSON array';
    END IF;

    v_request_count := jsonb_array_length(p_requests);

    IF v_request_count = 0 THEN
        RAISE EXCEPTION 'At least one request is required';
    END IF;

    IF v_request_count > 25 THEN
        RAISE EXCEPTION 'Maximum 25 codes are allowed per request';
    END IF;

    IF EXISTS (
        SELECT 1
        FROM jsonb_array_elements(p_requests) AS request(value)
        WHERE jsonb_typeof(request.value) IS DISTINCT FROM 'object'
    ) THEN
        RAISE EXCEPTION 'Every request must be a JSON object';
    END IF;

    IF EXISTS (
        SELECT 1
        FROM jsonb_array_elements(p_requests) AS request(value)
        WHERE LENGTH(COALESCE(request.value ->> 'code', '')) > 100
    ) THEN
        RAISE EXCEPTION 'Alternative code cannot exceed 100 characters';
    END IF;

    ---------------------------------------------------------------------------
    -- Normalize, aggregate, resolve mapping and calculate availability
    ---------------------------------------------------------------------------

    WITH input_rows AS (
        SELECT
            request.ordinality::INTEGER AS input_order,
            NULLIF(TRIM(request.value ->> 'code'), '') AS display_code,

            public.normalize_alternative_code(
                request.value ->> 'code'
            ) AS normalized_code,

            CASE
                WHEN request.value ->> 'quantity'
                     ~ '^[+]?(?:[0-9]+(?:\.[0-9]*)?|\.[0-9]+)$'
                THEN (request.value ->> 'quantity')::NUMERIC
                ELSE NULL
            END AS requested_quantity
        FROM jsonb_array_elements(p_requests)
             WITH ORDINALITY AS request(value, ordinality)
    ),

    aggregated AS (
        SELECT
            normalized_code,

            (
                ARRAY_AGG(
                    UPPER(display_code)
                    ORDER BY input_order
                )
            )[1] AS display_code,

            MIN(input_order) AS first_input_order,

            BOOL_OR(
                requested_quantity IS NULL
                OR requested_quantity <= 0
                OR requested_quantity = 'NaN'::NUMERIC
            ) AS has_invalid_quantity,

            SUM(
                requested_quantity
            ) FILTER (
                WHERE requested_quantity IS NOT NULL
                  AND requested_quantity > 0
                  AND requested_quantity <> 'NaN'::NUMERIC
            ) AS total_quantity

        FROM input_rows
        WHERE normalized_code IS NOT NULL
          AND normalized_code <> ''
        GROUP BY normalized_code
    ),

    resolved AS (
        SELECT
            aggregated.normalized_code,
            aggregated.display_code,
            aggregated.first_input_order,
            aggregated.has_invalid_quantity,
            aggregated.total_quantity,

            mapping.product_id,
            product.stock

        FROM aggregated

        LEFT JOIN public.laminea_product_codes AS mapping
          ON mapping.is_active IS TRUE
         AND public.normalize_alternative_code(
                 mapping.alternative_code
             ) = aggregated.normalized_code

        LEFT JOIN public.products AS product
          ON product.id = mapping.product_id
    )

    SELECT COALESCE(
        JSONB_AGG(
            CASE
                WHEN has_invalid_quantity THEN
                    JSONB_BUILD_OBJECT(
                        'code',
                        COALESCE(display_code, normalized_code),

                        'requestedQuantity',
                        'Invalid',

                        'status',
                        'INVALID QUANTITY'
                    )

                WHEN product_id IS NULL THEN
                    JSONB_BUILD_OBJECT(
                        'code',
                        COALESCE(display_code, normalized_code),

                        'requestedQuantity',
                        total_quantity,

                        'status',
                        'CODE NOT FOUND'
                    )

                ELSE
                    JSONB_BUILD_OBJECT(
                        'code',
                        COALESCE(display_code, normalized_code),

                        'requestedQuantity',
                        total_quantity,

                        'status',
                        CASE
                            -- This preserves your current maximum-10 rule.
                            WHEN total_quantity BETWEEN 1 AND 10
                             AND COALESCE(stock, 0) >= total_quantity
                                THEN 'AVAILABLE'
                            ELSE 'PLEASE CONFIRM WITH US'
                        END
                    )
            END
            ORDER BY first_input_order
        ),
        '[]'::JSONB
    )
    INTO v_result
    FROM resolved;

    IF v_result = '[]'::JSONB THEN
        RAISE EXCEPTION 'No valid alternative codes were provided';
    END IF;

    RETURN v_result;
END;
$$;

REVOKE ALL
ON FUNCTION public.check_laminea_stock_availability(JSONB)
FROM PUBLIC, anon, authenticated;

GRANT EXECUTE
ON FUNCTION public.check_laminea_stock_availability(JSONB)
TO service_role;

COMMIT;

-- ==========================================
-- FILE: 07_send_message_rpc.sql
-- ==========================================

BEGIN;

CREATE OR REPLACE FUNCTION public.send_code_finder_message(
    p_message TEXT,
    p_enquiry_id UUID DEFAULT NULL,
    p_reply_to_message_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_auth_user_id UUID;
    v_cf_user_id UUID;
    v_effective_enquiry_id UUID;
    v_reply_enquiry_id UUID;
    v_message TEXT;
    v_message_id UUID;
    v_result JSONB;
    v_rate_result JSONB;
BEGIN
    ---------------------------------------------------------------------------
    -- 1. Authenticate caller
    ---------------------------------------------------------------------------

    v_auth_user_id := auth.uid();

    IF v_auth_user_id IS NULL THEN
        RAISE EXCEPTION 'Not authenticated';
    END IF;

    ---------------------------------------------------------------------------
    -- 2. Resolve active Code Finder account
    ---------------------------------------------------------------------------

    SELECT id
    INTO v_cf_user_id
    FROM public.code_finder_users
    WHERE auth_user_id = v_auth_user_id
      AND is_active IS TRUE
      AND must_change_password IS FALSE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Invalid or inactive Code Finder account';
    END IF;

    ---------------------------------------------------------------------------
    -- 3. Validate message
    ---------------------------------------------------------------------------

    v_message := BTRIM(p_message);

    IF v_message IS NULL
       OR REGEXP_REPLACE(
              v_message,
              '[[:space:]]',
              '',
              'g'
          ) = ''
       OR CHAR_LENGTH(v_message) > 2000 THEN
        RAISE EXCEPTION 'Message must be between 1 and 2000 characters';
    END IF;

    ---------------------------------------------------------------------------
    -- 4. Database-side safety rate limit
    --
    -- Keep the Vercel user+IP rate limit as well. A separate namespace avoids
    -- counting the same request twice in the existing "message" namespace.
    ---------------------------------------------------------------------------

    SELECT public.check_rate_limit_v2(
        'message_rpc',
        v_auth_user_id::TEXT,
        20,
        60
    )
    INTO v_rate_result;

    IF COALESCE(
        (v_rate_result ->> 'allowed')::BOOLEAN,
        FALSE
    ) IS NOT TRUE THEN
        RAISE EXCEPTION 'Too many messages. Please wait.';
    END IF;

    v_effective_enquiry_id := p_enquiry_id;

    ---------------------------------------------------------------------------
    -- 5. Validate reply ownership
    ---------------------------------------------------------------------------

    IF p_reply_to_message_id IS NOT NULL THEN
        SELECT enquiry_id
        INTO v_reply_enquiry_id
        FROM public.code_finder_messages
        WHERE id = p_reply_to_message_id
          AND code_finder_user_id = v_cf_user_id;

        IF NOT FOUND THEN
            RAISE EXCEPTION 'Reply message not found or access denied';
        END IF;

        -- When replying to an enquiry-linked message, inherit its enquiry.
        IF v_effective_enquiry_id IS NULL
           AND v_reply_enquiry_id IS NOT NULL THEN
            v_effective_enquiry_id := v_reply_enquiry_id;
        END IF;

        -- Prevent linking a reply to a different enquiry.
        IF v_effective_enquiry_id IS NOT NULL
           AND v_reply_enquiry_id IS NOT NULL
           AND v_effective_enquiry_id <> v_reply_enquiry_id THEN
            RAISE EXCEPTION 'Reply message belongs to a different enquiry';
        END IF;
    END IF;

    ---------------------------------------------------------------------------
    -- 6. Validate enquiry ownership
    ---------------------------------------------------------------------------

    IF v_effective_enquiry_id IS NOT NULL THEN
        PERFORM 1
        FROM public.code_finder_enquiries
        WHERE id = v_effective_enquiry_id
          AND code_finder_user_id = v_cf_user_id;

        IF NOT FOUND THEN
            RAISE EXCEPTION 'Enquiry not found or access denied';
        END IF;
    END IF;

    ---------------------------------------------------------------------------
    -- 7. Insert message
    --
    -- Existing triggers will:
    -- - create the staff push-notification outbox record;
    -- - process clarification replies when enquiry_id is present.
    ---------------------------------------------------------------------------

    INSERT INTO public.code_finder_messages (
        code_finder_user_id,
        enquiry_id,
        sender_type,
        sender_auth_user_id,
        message,
        reply_to_message_id
    )
    VALUES (
        v_cf_user_id,
        v_effective_enquiry_id,
        'CLIENT',
        v_auth_user_id,
        v_message,
        p_reply_to_message_id
    )
    RETURNING id
    INTO v_message_id;

    ---------------------------------------------------------------------------
    -- 8. Return safe message fields
    ---------------------------------------------------------------------------

    SELECT JSONB_BUILD_OBJECT(
        'id', message.id,
        'enquiry_id', message.enquiry_id,
        'sender_type', message.sender_type,
        'message', message.message,
        'created_at', message.created_at,
        'reply_to_message_id', message.reply_to_message_id
    )
    INTO v_result
    FROM public.code_finder_messages AS message
    WHERE message.id = v_message_id;

    RETURN v_result;
END;
$$;

REVOKE ALL
ON FUNCTION public.send_code_finder_message(TEXT, UUID, UUID)
FROM PUBLIC, anon, authenticated;

GRANT EXECUTE
ON FUNCTION public.send_code_finder_message(TEXT, UUID, UUID)
TO authenticated;

COMMIT;

-- ==========================================
-- FILE: 18_client_maintain_ledger.sql
-- ==========================================

BEGIN;

ALTER TABLE public.clients
ADD COLUMN maintain_ledger BOOLEAN NOT NULL DEFAULT true;

-- Update the RPC to accept opening_balance and maintain_ledger
CREATE OR REPLACE FUNCTION public.create_and_link_laminea_client(
    p_cf_user_id UUID,
    p_client_name TEXT,
    p_mobile TEXT DEFAULT NULL,
    p_contact_person TEXT DEFAULT NULL,
    p_opening_balance NUMERIC DEFAULT 0,
    p_maintain_ledger BOOLEAN DEFAULT true
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_client_id UUID;
    v_normalized_name TEXT;
    v_normalized_mobile TEXT;
    v_client JSONB;
BEGIN
    PERFORM public.cf8_require_staff();

    IF p_client_name IS NULL OR TRIM(p_client_name) = '' THEN
        RAISE EXCEPTION 'Client name is required';
    END IF;

    -- Lock the Code Finder user
    PERFORM 1
    FROM public.code_finder_users
    WHERE id = p_cf_user_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Code Finder user not found';
    END IF;

    v_normalized_name :=
        UPPER(REGEXP_REPLACE(TRIM(p_client_name), '\s+', ' ', 'g'));

    v_normalized_mobile :=
        NULLIF(REGEXP_REPLACE(COALESCE(p_mobile, ''), '\s+', '', 'g'), '');

    -- Prevent two simultaneous requests from creating duplicates
    PERFORM pg_advisory_xact_lock(
        hashtext(
            'code-finder-client:' ||
            v_normalized_name || ':' ||
            COALESCE(v_normalized_mobile, '')
        )
    );

    IF EXISTS (
        SELECT 1
        FROM public.clients c
        WHERE c.platform = 'laminea'
          AND UPPER(REGEXP_REPLACE(TRIM(c.name), '\s+', ' ', 'g'))
              = v_normalized_name
          AND COALESCE(
                REGEXP_REPLACE(COALESCE(c.mobile, ''), '\s+', '', 'g'),
                ''
              ) = COALESCE(v_normalized_mobile, '')
    ) THEN
        RAISE EXCEPTION
            'A matching Laminea client already exists. Link the existing client instead.';
    END IF;

    INSERT INTO public.clients (
        name,
        company_name,
        owner_name,
        mobile,
        platform,
        opening_balance,
        maintain_ledger
    )
    VALUES (
        v_normalized_name,
        v_normalized_name,
        NULLIF(UPPER(TRIM(p_contact_person)), ''),
        v_normalized_mobile,
        'laminea',
        p_opening_balance,
        p_maintain_ledger
    )
    RETURNING id INTO v_client_id;

    UPDATE public.code_finder_users
    SET laminea_client_id = v_client_id,
        updated_at = NOW()
    WHERE id = p_cf_user_id;

    SELECT jsonb_build_object(
        'id', c.id,
        'name', c.name,
        'mobile', c.mobile,
        'company_name', c.company_name,
        'owner_name', c.owner_name,
        'platform', c.platform,
        'maintain_ledger', c.maintain_ledger
    )
    INTO v_client
    FROM public.clients c
    WHERE c.id = v_client_id;

    RETURN v_client;
END;
$$;

COMMIT;

-- ==========================================
-- FILE: 19_add_ordered_by_to_enquiries.sql
-- ==========================================

BEGIN;

ALTER TABLE public.code_finder_enquiries
ADD COLUMN IF NOT EXISTS ordered_by TEXT;

ALTER TABLE public.code_finder_enquiries
DROP CONSTRAINT IF EXISTS code_finder_enquiries_ordered_by_check;

ALTER TABLE public.code_finder_enquiries
ADD CONSTRAINT code_finder_enquiries_ordered_by_check
CHECK (
    ordered_by IS NULL
    OR LENGTH(TRIM(ordered_by)) BETWEEN 1 AND 100
);

CREATE UNIQUE INDEX IF NOT EXISTS code_finder_enquiries_idempotency_idx
ON public.code_finder_enquiries (
    code_finder_user_id,
    idempotency_key
)
WHERE idempotency_key IS NOT NULL;

--
-- p_user_id must be public.code_finder_users.id,
-- not auth.users.id.
-- =============================================================================

DROP FUNCTION IF EXISTS public.create_code_finder_enquiry(
    UUID, JSONB, TEXT, TIMESTAMPTZ, TEXT
);

CREATE OR REPLACE FUNCTION public.create_code_finder_enquiry(
    p_user_id UUID,
    p_items JSONB,
    p_client_note TEXT DEFAULT NULL,
    p_checked_at TIMESTAMPTZ DEFAULT NOW(),
    p_idempotency_key TEXT DEFAULT NULL,
    p_ordered_by TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_enquiry_id UUID;
    v_enquiry_number BIGINT;
    v_existing RECORD;
    v_item JSONB;

    v_code TEXT;
    v_status TEXT;
    v_quantity NUMERIC(12,2);

    v_checked_at TIMESTAMPTZ;
    v_idempotency_key TEXT;
BEGIN
    ---------------------------------------------------------------------------
    -- Validate Code Finder user
    ---------------------------------------------------------------------------

    IF p_user_id IS NULL THEN
        RAISE EXCEPTION 'Code Finder user ID is required.';
    END IF;

    PERFORM 1
    FROM public.code_finder_users
    WHERE id = p_user_id
      AND is_active = TRUE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Code Finder user is inactive or does not exist.';
    END IF;


    ---------------------------------------------------------------------------
    -- Validate idempotency key
    ---------------------------------------------------------------------------

    v_idempotency_key := NULLIF(TRIM(p_idempotency_key), '');

    IF v_idempotency_key IS NULL THEN
        RAISE EXCEPTION 'Idempotency key is required.';
    END IF;

    IF LENGTH(v_idempotency_key) NOT BETWEEN 8 AND 100 THEN
        RAISE EXCEPTION 'Idempotency key must contain between 8 and 100 characters.';
    END IF;


    ---------------------------------------------------------------------------
    -- Validate enquiry
    ---------------------------------------------------------------------------

    IF p_client_note IS NOT NULL
       AND LENGTH(p_client_note) > 2000 THEN
        RAISE EXCEPTION 'Client note cannot exceed 2000 characters.';
    END IF;

    IF p_ordered_by IS NOT NULL
       AND LENGTH(TRIM(p_ordered_by)) > 100 THEN
        RAISE EXCEPTION 'Ordered by cannot exceed 100 characters.';
    END IF;

    IF p_items IS NULL
       OR jsonb_typeof(p_items) IS DISTINCT FROM 'array' THEN
        RAISE EXCEPTION 'Items must be provided as a JSON array.';
    END IF;

    IF jsonb_array_length(p_items) = 0 THEN
        RAISE EXCEPTION 'At least one enquiry item is required.';
    END IF;

    IF jsonb_array_length(p_items) > 25 THEN
        RAISE EXCEPTION 'Maximum 25 items are allowed per enquiry.';
    END IF;

    v_checked_at := COALESCE(p_checked_at, NOW());


    ---------------------------------------------------------------------------
    -- Validate every item before creating the enquiry
    ---------------------------------------------------------------------------

    FOR v_item IN
        SELECT value
        FROM jsonb_array_elements(p_items)
    LOOP
        IF jsonb_typeof(v_item) IS DISTINCT FROM 'object' THEN
            RAISE EXCEPTION 'Every enquiry item must be a JSON object.';
        END IF;

        v_code := NULLIF(
            TRIM(v_item ->> 'alternative_code_snapshot'),
            ''
        );

        IF v_code IS NULL THEN
            RAISE EXCEPTION 'Alternative code is required for every item.';
        END IF;

        IF LENGTH(v_code) > 100 THEN
            RAISE EXCEPTION 'Alternative code cannot exceed 100 characters.';
        END IF;

        BEGIN
            v_quantity :=
                (v_item ->> 'requested_quantity')::NUMERIC(12,2);
        EXCEPTION
            WHEN invalid_text_representation
              OR numeric_value_out_of_range THEN
                RAISE EXCEPTION
                    'Invalid requested quantity for alternative code %.',
                    v_code;
        END;

        IF v_quantity IS NULL OR v_quantity <= 0 THEN
            RAISE EXCEPTION
                'Requested quantity must be greater than zero for alternative code %.',
                v_code;
        END IF;

        v_status := v_item ->> 'availability_status';

        IF v_status IS NULL
           OR v_status NOT IN (
               'AVAILABLE',
               'PLEASE_CONFIRM',
               'CODE_NOT_FOUND'
           ) THEN
            RAISE EXCEPTION
                'Invalid availability status for alternative code %.',
                v_code;
        END IF;
    END LOOP;


    ---------------------------------------------------------------------------
    -- Prevent duplicate normalized codes inside the same enquiry payload
    ---------------------------------------------------------------------------

    IF EXISTS (
        SELECT 1
        FROM jsonb_array_elements(p_items) AS item(value)
        GROUP BY UPPER(
            REGEXP_REPLACE(
                TRIM(item.value ->> 'alternative_code_snapshot'),
                '\s+',
                '',
                'g'
            )
        )
        HAVING COUNT(*) > 1
    ) THEN
        RAISE EXCEPTION
            'Duplicate alternative codes were found in the enquiry.';
    END IF;


    ---------------------------------------------------------------------------
    -- Insert enquiry atomically.
    --
    -- ON CONFLICT makes concurrent retries safe. Only one enquiry is created.
    ---------------------------------------------------------------------------

    INSERT INTO public.code_finder_enquiries (
        code_finder_user_id,
        status,
        client_note,
        checked_at,
        idempotency_key,
        ordered_by
    )
    VALUES (
        p_user_id,
        'NEW',
        NULLIF(TRIM(p_client_note), ''),
        v_checked_at,
        v_idempotency_key,
        NULLIF(TRIM(p_ordered_by), '')
    )
    ON CONFLICT (
        code_finder_user_id,
        idempotency_key
    )
    WHERE idempotency_key IS NOT NULL
    DO NOTHING
    RETURNING id, enquiry_number
    INTO v_enquiry_id, v_enquiry_number;


    ---------------------------------------------------------------------------
    -- Existing request with the same idempotency key
    ---------------------------------------------------------------------------

    IF v_enquiry_id IS NULL THEN
        SELECT id, enquiry_number
        INTO v_existing
        FROM public.code_finder_enquiries
        WHERE code_finder_user_id = p_user_id
          AND idempotency_key = v_idempotency_key;

        IF NOT FOUND THEN
            RAISE EXCEPTION
                'Unable to resolve the existing idempotent enquiry.';
        END IF;

        RETURN jsonb_build_object(
            'success', TRUE,
            'enquiry_id', v_existing.id,
            'enquiry_number', v_existing.enquiry_number,
            'duplicate', TRUE
        );
    END IF;


    ---------------------------------------------------------------------------
    -- Insert all enquiry items
    ---------------------------------------------------------------------------

    INSERT INTO public.code_finder_enquiry_items (
        enquiry_id,
        alternative_code_snapshot,
        requested_quantity,
        availability_status,
        checked_at
    )
    SELECT
        v_enquiry_id,
        TRIM(item.value ->> 'alternative_code_snapshot'),
        (item.value ->> 'requested_quantity')::NUMERIC(12,2),
        item.value ->> 'availability_status',
        v_checked_at
    FROM jsonb_array_elements(p_items) AS item(value);


    RETURN jsonb_build_object(
        'success', TRUE,
        'enquiry_id', v_enquiry_id,
        'enquiry_number', v_enquiry_number,
        'duplicate', FALSE
    );
END;
$$;


-- The RPC can only be called using the service-role key.

REVOKE ALL ON FUNCTION public.create_code_finder_enquiry(
    UUID,
    JSONB,
    TEXT,
    TIMESTAMPTZ,
    TEXT,
    TEXT
) FROM PUBLIC, anon, authenticated;

GRANT EXECUTE ON FUNCTION public.create_code_finder_enquiry(
    UUID,
    JSONB,
    TEXT,
    TIMESTAMPTZ,
    TEXT,
    TEXT
) TO service_role;

COMMIT;

-- ==========================================
-- FILE: fix_bill_sequence.sql
-- ==========================================

CREATE OR REPLACE FUNCTION get_next_bill_number(p_platform TEXT)
RETURNS BIGINT
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_prefix INTEGER;
    v_max_val INTEGER;
    v_next_val INTEGER;
BEGIN
    -- prefix format: YYMM (e.g. 2610 for Oct 2026)
    v_prefix := TO_CHAR(CURRENT_DATE, 'YYMM')::INTEGER;
    
    -- Find max for the given platform that starts with this prefix
    SELECT MAX(bill_number) INTO v_max_val
    FROM estimates
    WHERE platform = p_platform
      AND bill_number >= (v_prefix * 1000)
      AND bill_number < ((v_prefix + 1) * 1000);
      
    IF v_max_val IS NULL THEN
        -- First bill of the month: 2610001
        v_next_val := (v_prefix * 1000) + 1;
    ELSE
        v_next_val := v_max_val + 1;
    END IF;
    
    RETURN v_next_val;
END;
$$;

-- ==========================================
-- FILE: fix_cf8_staff_access.sql
-- ==========================================

-- Fix cf8_require_staff to allow Supabase Edge Functions (which use the service_role key)
-- to execute RPC calls that require staff permissions.

CREATE OR REPLACE FUNCTION public.cf8_require_staff() RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
 -- Allow execution if called with the service_role key (e.g. from Edge Functions)
 IF current_setting('request.jwt.claims', true)::jsonb ->> 'role' = 'service_role' THEN
  RETURN;
 END IF;

 IF NOT EXISTS (SELECT 1 FROM public.user_roles
 WHERE id=auth.uid() AND is_active IS TRUE AND role IN ('ADMIN','STAFF'))
 OR public.is_active_staff() IS DISTINCT FROM TRUE THEN
 RAISE EXCEPTION 'Active internal staff access required'; END IF;
END $$;

-- ==========================================
-- FILE: fix_product_delete.sql
-- ==========================================

-- Fix product deletion being blocked by laminea_product_codes

ALTER TABLE laminea_product_codes 
DROP CONSTRAINT IF EXISTS laminea_product_codes_product_id_fkey;

ALTER TABLE laminea_product_codes 
ADD CONSTRAINT laminea_product_codes_product_id_fkey 
FOREIGN KEY (product_id) 
REFERENCES products(id) 
ON DELETE CASCADE;

-- Update the immutable trigger to allow ON DELETE SET NULL cascades to modify the foreign keys
CREATE OR REPLACE FUNCTION check_laminea_code_audit_immutable()
RETURNS TRIGGER AS $$
BEGIN
    IF TG_OP = 'UPDATE' THEN
        -- Allow updates if they are only setting foreign keys to NULL (due to ON DELETE SET NULL)
        IF NEW.id = OLD.id 
           AND NEW.action = OLD.action 
           AND NEW.alternative_code = OLD.alternative_code
           AND NEW.reason IS NOT DISTINCT FROM OLD.reason
           AND NEW.import_batch_id IS NOT DISTINCT FROM OLD.import_batch_id
           AND NEW.created_at = OLD.created_at
           AND (NEW.previous_product_id IS NOT DISTINCT FROM OLD.previous_product_id OR NEW.previous_product_id IS NULL)
           AND (NEW.new_product_id IS NOT DISTINCT FROM OLD.new_product_id OR NEW.new_product_id IS NULL)
           AND (NEW.actor IS NOT DISTINCT FROM OLD.actor OR NEW.actor IS NULL)
        THEN
            RETURN NEW;
        END IF;
    END IF;

    RAISE EXCEPTION 'Audit records are immutable and cannot be updated or deleted.';
END;
$$ LANGUAGE plpgsql;

-- ==========================================
-- FILE: fix_user_deletion.sql
-- ==========================================

-- Fix code_finder_user deletion being blocked by enquiries and messages

-- 1. Fix code_finder_enquiries -> code_finder_users
ALTER TABLE public.code_finder_enquiries 
DROP CONSTRAINT IF EXISTS code_finder_enquiries_code_finder_user_id_fkey;

ALTER TABLE public.code_finder_enquiries 
ADD CONSTRAINT code_finder_enquiries_code_finder_user_id_fkey 
FOREIGN KEY (code_finder_user_id) 
REFERENCES public.code_finder_users(id) 
ON DELETE CASCADE;

-- 2. Fix code_finder_messages -> code_finder_enquiries
ALTER TABLE public.code_finder_messages 
DROP CONSTRAINT IF EXISTS code_finder_messages_enquiry_id_code_finder_user_id_fkey,
DROP CONSTRAINT IF EXISTS code_finder_messages_enquiry_id_fkey; -- Just in case it was named this

ALTER TABLE public.code_finder_messages 
ADD CONSTRAINT code_finder_messages_enquiry_id_code_finder_user_id_fkey 
FOREIGN KEY (enquiry_id, code_finder_user_id) 
REFERENCES public.code_finder_enquiries(id, code_finder_user_id) 
ON DELETE CASCADE;

-- ==========================================
-- FILE: 20_reusable_code_groups_and_prefixes.sql
-- ==========================================

-- =============================================================================
-- File: 20_reusable_code_groups_and_prefixes.sql
-- Description: Reusable alternative-code groups and customer-specific hidden
--              prefixes for the Laminea Estimate App and Code Finder portal.
-- =============================================================================

BEGIN;

-- Corrected revision, 18 October 2026. Upgrade for the existing Estimate App;
-- NOT a fresh-schema installation. Apply INSTEAD OF the supplied draft.
-- All changes are transactional. Staging verification is still required.
-- Calculation reference: available review20 CreateEstimate.jsx snapshot:
-- rate is NET of discount; do not deduct discount_percent a second time.
-- Preserve monthly purchase isolation, historical snapshots, and customer status.
-- Concurrency tradeoff: stock/mapping/document writers use one transaction lock.
-- This deliberately serializes writes, not SELECT/live availability reads.
-- Every custom RPC that takes row locks in these tables must obey this order:
-- enquiry row (conversion only), cf20 mutation lock, mappings, then products.
-- Validation: 32 local regression checks passed in PGlite/PostgreSQL using a
-- representative pre-group schema and simulated Supabase authentication.
-- This is NOT a test against the live Supabase database or multiple sessions.
-- Deploy matching API/frontend group/prefix fields and explicit response
-- allowlists together with this migration. Enable/check admin-only controls.
-- Legacy idempotent documents with no original request metadata require manual
-- review on retry; the script does not invent their original payloads.
-- Run the COMPLETE file in staging first, during a coordinated deployment.

CREATE OR REPLACE FUNCTION public.cf20_take_mutation_lock()
RETURNS void LANGUAGE sql SET search_path = pg_catalog AS $$
    SELECT pg_catalog.pg_advisory_xact_lock(741853, 20);
$$;
REVOKE ALL ON FUNCTION public.cf20_take_mutation_lock() FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.cf20_lock_before_statement()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
BEGIN
    PERFORM public.cf20_take_mutation_lock();
    RETURN NULL;
END;
$$;
REVOKE ALL ON FUNCTION public.cf20_lock_before_statement() FROM PUBLIC, anon, authenticated;

-- Store original request intent rather than comparing against edited documents.
ALTER TABLE public.estimates ADD COLUMN IF NOT EXISTS cf20_request_payload JSONB;
ALTER TABLE public.code_finder_enquiries
    ADD COLUMN IF NOT EXISTS cf20_request_payload JSONB,
    ADD COLUMN IF NOT EXISTS cf20_conversion_request JSONB,
    ADD COLUMN IF NOT EXISTS cf20_conversion_key UUID;

CREATE OR REPLACE FUNCTION public.cf20_estimate_request(
    p_platform TEXT, p_doc_type TEXT, p_bill_date TEXT, p_client_id UUID,
    p_client_name TEXT, p_client_mobile TEXT, p_prepared_by TEXT,
    p_order_by TEXT, p_site_name TEXT, p_totals JSONB, p_items JSONB,
    p_previous_balance NUMERIC
) RETURNS JSONB LANGUAGE sql IMMUTABLE SET search_path = pg_catalog AS $$
    SELECT jsonb_build_object(
        'platform', lower(btrim(p_platform)), 'type', upper(btrim(p_doc_type)),
        'bill_date', btrim(p_bill_date), 'client_id', p_client_id,
        'client_name', upper(btrim(p_client_name)), 'client_mobile', btrim(p_client_mobile),
        'prepared_by', upper(btrim(p_prepared_by)), 'order_by', upper(btrim(p_order_by)),
        'site_name', nullif(upper(btrim(p_site_name)), ''),
        'totals', p_totals, 'previous_balance', coalesce(p_previous_balance, 0),
        'items', coalesce((
            SELECT jsonb_agg(value - 'id' - 'estimate_item_id' - 'base_rate' ORDER BY ord)
            FROM jsonb_array_elements(p_items) WITH ORDINALITY AS x(value,ord)
        ), '[]'::jsonb)
    );
$$;
REVOKE ALL ON FUNCTION public.cf20_estimate_request(TEXT,TEXT,TEXT,UUID,TEXT,TEXT,TEXT,TEXT,TEXT,JSONB,JSONB,NUMERIC)
FROM PUBLIC, anon, authenticated;

-- =============================================================================
-- 1. CODE GROUPS TABLE & HELPERS
-- =============================================================================

CREATE OR REPLACE FUNCTION public.normalize_customer_prefix(p_prefix TEXT)
RETURNS TEXT
LANGUAGE SQL
IMMUTABLE
PARALLEL SAFE
AS $$
    SELECT NULLIF(
        UPPER(
            REGEXP_REPLACE(
                BTRIM(COALESCE(p_prefix, '')),
                '\s+',
                '',
                'g'
            )
        ),
        ''
    );
$$;

CREATE TABLE IF NOT EXISTS public.laminea_code_groups (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    name TEXT NOT NULL
        CHECK (LENGTH(BTRIM(name)) BETWEEN 1 AND 100),
    normalized_name TEXT GENERATED ALWAYS AS (
        public.normalize_alternative_code(name)
    ) STORED,
    description TEXT
        CHECK (description IS NULL OR LENGTH(description) <= 500),
    is_active BOOLEAN NOT NULL DEFAULT TRUE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    disabled_at TIMESTAMPTZ,
    disabled_by UUID REFERENCES public.user_roles(id) ON DELETE SET NULL
);

CREATE UNIQUE INDEX IF NOT EXISTS laminea_code_groups_normalized_name_idx
    ON public.laminea_code_groups(normalized_name);

DROP TRIGGER IF EXISTS laminea_code_groups_updated_at ON public.laminea_code_groups;
CREATE TRIGGER laminea_code_groups_updated_at
    BEFORE UPDATE ON public.laminea_code_groups
    FOR EACH ROW
    EXECUTE FUNCTION public.update_updated_at();

CREATE OR REPLACE FUNCTION public.trg_laminea_code_groups_normalize()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    NEW.name := UPPER(REGEXP_REPLACE(BTRIM(COALESCE(NEW.name, '')), '\s+', ' ', 'g'));
    IF NEW.name = '' THEN
        RAISE EXCEPTION 'Group name cannot be blank.';
    END IF;

    IF TG_OP = 'INSERT' THEN
        IF NEW.is_active = FALSE THEN
            NEW.disabled_at := COALESCE(NEW.disabled_at, NOW());
            NEW.disabled_by := COALESCE(NEW.disabled_by, auth.uid());
        END IF;
    ELSIF TG_OP = 'UPDATE' THEN
        IF NEW.is_active = FALSE AND OLD.is_active = TRUE THEN
            NEW.disabled_at := NOW();
            NEW.disabled_by := auth.uid();
        ELSIF NEW.is_active = TRUE AND OLD.is_active = FALSE THEN
            NEW.disabled_at := NULL;
            NEW.disabled_by := NULL;
        END IF;
    END IF;

    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_laminea_code_groups_normalize ON public.laminea_code_groups;
CREATE TRIGGER trg_laminea_code_groups_normalize
    BEFORE INSERT OR UPDATE ON public.laminea_code_groups
    FOR EACH ROW
    EXECUTE FUNCTION public.trg_laminea_code_groups_normalize();


-- =============================================================================
-- 2. ATTACH laminea_product_codes TO GROUPS & BACKFILL LEGACY MAPPINGS
--    (ON DELETE RESTRICT — groups are disabled, never cascade-deleted)
-- =============================================================================

ALTER TABLE public.laminea_product_codes
    ADD COLUMN IF NOT EXISTS group_id UUID;

ALTER TABLE public.laminea_code_audit
    ADD COLUMN IF NOT EXISTS group_id UUID
        REFERENCES public.laminea_code_groups(id)
        ON DELETE SET NULL,
    ADD COLUMN IF NOT EXISTS group_name_snapshot TEXT;

-- Temporarily disable mapping triggers while backfilling group_id on legacy rows
-- so historical mappings (including any legacy products with > 5 active codes)
-- are preserved without modification or deletion.
ALTER TABLE public.laminea_product_codes
    DISABLE TRIGGER trg_check_laminea_mapping_validity;
ALTER TABLE public.laminea_product_codes
    DISABLE TRIGGER trg_audit_laminea_mapping;

DO $$
DECLARE
    v_legacy_group_id UUID;
    v_overlimit RECORD;
    v_overlimit_count INTEGER := 0;
BEGIN
    -- Create or locate the initial group if legacy ungrouped mappings exist
    -- or if no groups exist yet.
    IF EXISTS (SELECT 1 FROM public.laminea_product_codes WHERE group_id IS NULL)
       OR NOT EXISTS (SELECT 1 FROM public.laminea_code_groups) THEN

        SELECT id
        INTO v_legacy_group_id
        FROM public.laminea_code_groups
        WHERE normalized_name = 'LEGACYDEFAULTGROUP'
        ORDER BY created_at ASC
        LIMIT 1;

        IF v_legacy_group_id IS NULL THEN
            INSERT INTO public.laminea_code_groups (name, description, is_active)
            VALUES (
                'LEGACY DEFAULT GROUP',
                'Automatically created during migration to preserve existing alternative code mappings.',
                TRUE
            )
            RETURNING id INTO v_legacy_group_id;
        END IF;

        UPDATE public.laminea_product_codes
        SET group_id = v_legacy_group_id
        WHERE group_id IS NULL;
    END IF;

    -- Diagnostic report: log any products that currently have > 5 active codes in a group.
    -- Existing mappings are preserved; staff can review them via get_overlimit_group_products().
    FOR v_overlimit IN
        SELECT
            g.name AS group_name,
            p.product_code,
            p.product_name,
            COUNT(*) AS active_code_count
        FROM public.laminea_product_codes lpc
        JOIN public.laminea_code_groups g ON g.id = lpc.group_id
        LEFT JOIN public.products p ON p.id = lpc.product_id
        WHERE lpc.is_active = TRUE
        GROUP BY g.id, g.name, lpc.product_id, p.product_code, p.product_name
        HAVING COUNT(*) > 5
        ORDER BY COUNT(*) DESC
    LOOP
        v_overlimit_count := v_overlimit_count + 1;
        RAISE NOTICE 'Legacy product exceeds 5 active codes in group "%": [%] % (% active codes preserved)',
            v_overlimit.group_name,
            COALESCE(v_overlimit.product_code, 'NO-CODE'),
            COALESCE(v_overlimit.product_name, 'Unknown'),
            v_overlimit.active_code_count;
    END LOOP;

    IF v_overlimit_count > 0 THEN
        RAISE NOTICE 'Total products with > 5 preserved active codes: %. Use SELECT * FROM public.get_overlimit_group_products() to inspect.',
            v_overlimit_count;
    END IF;
END;
$$;

ALTER TABLE public.laminea_product_codes
    ENABLE TRIGGER trg_check_laminea_mapping_validity;
ALTER TABLE public.laminea_product_codes
    ENABLE TRIGGER trg_audit_laminea_mapping;

ALTER TABLE public.laminea_product_codes
    ALTER COLUMN group_id SET NOT NULL;

ALTER TABLE public.laminea_product_codes
    DROP CONSTRAINT IF EXISTS laminea_product_codes_group_id_fkey;

ALTER TABLE public.laminea_product_codes
    ADD CONSTRAINT laminea_product_codes_group_id_fkey
    FOREIGN KEY (group_id)
    REFERENCES public.laminea_code_groups(id)
    ON DELETE RESTRICT;

-- Replace global unique index with per-group unique index
DROP INDEX IF EXISTS public.laminea_active_alternative_code_unique;
DROP INDEX IF EXISTS public.laminea_alternative_code_unique;

CREATE UNIQUE INDEX IF NOT EXISTS laminea_group_alternative_code_unique
    ON public.laminea_product_codes (
        group_id,
        public.normalize_alternative_code(alternative_code)
    );

CREATE INDEX IF NOT EXISTS laminea_product_codes_group_product_idx
    ON public.laminea_product_codes (group_id, product_id);

-- Helper RPC for staff/admins to inspect any legacy products with > 5 active codes
CREATE OR REPLACE FUNCTION public.get_overlimit_group_products()
RETURNS TABLE (
    group_id UUID,
    group_name TEXT,
    product_id UUID,
    product_code TEXT,
    product_name TEXT,
    active_code_count BIGINT,
    active_codes TEXT[]
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
    PERFORM public.cf8_require_staff();

    RETURN QUERY
    SELECT
        g.id AS group_id,
        g.name AS group_name,
        p.id AS product_id,
        p.product_code,
        p.product_name,
        COUNT(*) AS active_code_count,
        ARRAY_AGG(lpc.alternative_code ORDER BY lpc.alternative_code) AS active_codes
    FROM public.laminea_product_codes lpc
    JOIN public.laminea_code_groups g ON g.id = lpc.group_id
    JOIN public.products p ON p.id = lpc.product_id
    WHERE lpc.is_active = TRUE
    GROUP BY g.id, g.name, p.id, p.product_code, p.product_name
    HAVING COUNT(*) > 5
    ORDER BY COUNT(*) DESC, p.product_name ASC;
END;
$$;

REVOKE ALL ON FUNCTION public.get_overlimit_group_products() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_overlimit_group_products() TO authenticated;


-- =============================================================================
-- 3. GROUP-AWARE VALIDATION & AUDIT TRIGGERS
-- =============================================================================

CREATE OR REPLACE FUNCTION public.check_laminea_mapping_validity()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
DECLARE
    prod_in_laminea BOOLEAN;
    prod_has_stock BOOLEAN;
    prod_unit TEXT;
    prod_code TEXT;
    norm_new_alt TEXT;
    v_active_count INTEGER;
BEGIN
    IF NEW.group_id IS NULL THEN
        RAISE EXCEPTION 'Alternative code group is required.';
    END IF;

    IF NOT EXISTS (
        SELECT 1
        FROM public.laminea_code_groups
        WHERE id = NEW.group_id
    ) THEN
        RAISE EXCEPTION 'Selected alternative code group does not exist.';
    END IF;

    -- Preserve display formatting with uppercase and single internal spaces
    NEW.alternative_code := UPPER(REGEXP_REPLACE(BTRIM(COALESCE(NEW.alternative_code, '')), '\s+', ' ', 'g'));
    norm_new_alt := public.normalize_alternative_code(NEW.alternative_code);

    IF BTRIM(NEW.alternative_code) = '' OR norm_new_alt = '' THEN
        RAISE EXCEPTION 'Alternative code cannot be blank.';
    END IF;

    IF LENGTH(NEW.alternative_code) > 30 THEN
        RAISE EXCEPTION 'Alternative code length exceeds 30 characters.';
    END IF;

    -- Consistent locking order across all mapping mutations:
    -- 1. Group-level advisory lock
    -- 2. (group_id, product_id) advisory lock
    -- 3. Product row lock (FOR NO KEY UPDATE)
    PERFORM pg_advisory_xact_lock(
        hashtext('laminea_code_group:' || NEW.group_id::TEXT)
    );
    PERFORM pg_advisory_xact_lock(
        hashtext('laminea_grp_prod:' || NEW.group_id::TEXT || ':' || NEW.product_id::TEXT)
    );

    -- Lock the product and check eligibility
    SELECT in_laminea, has_stock, unit, product_code
    INTO prod_in_laminea, prod_has_stock, prod_unit, prod_code
    FROM public.products
    WHERE id = NEW.product_id
    FOR NO KEY UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Product not found.';
    END IF;

    IF NEW.is_active = TRUE THEN
        IF prod_code IS NULL OR BTRIM(prod_code) = '' THEN
            RAISE EXCEPTION 'Product does not have an actual product code. Update the product code first.';
        END IF;

        IF norm_new_alt = public.normalize_alternative_code(prod_code) THEN
            RAISE EXCEPTION 'Alternative code cannot be identical to its actual product code.';
        END IF;

        IF prod_in_laminea IS DISTINCT FROM TRUE THEN
            RAISE EXCEPTION 'Product is not enabled in Laminea.';
        END IF;

        IF prod_has_stock IS DISTINCT FROM TRUE THEN
            RAISE EXCEPTION 'Product does not have stock management enabled.';
        END IF;

        IF prod_unit IS NULL OR UPPER(BTRIM(prod_unit)) NOT IN ('NOS.', 'SHEET', 'SHEETS', 'PCS', 'PCS.') THEN
            RAISE EXCEPTION 'Product must use a supported unit (Nos., Sheet, Pcs).';
        END IF;

        IF EXISTS (
            SELECT 1
            FROM public.products
            WHERE product_code IS NOT NULL
              AND BTRIM(product_code) <> ''
              AND public.normalize_alternative_code(product_code) = norm_new_alt
        ) THEN
            RAISE EXCEPTION 'Alternative code conflicts with an actual product code.';
        END IF;

        -- Enforce maximum 5 ACTIVE codes per product within a group whenever adding,
        -- reactivating, or moving a code to a different product/group.
        IF TG_OP = 'INSERT'
           OR OLD.is_active IS DISTINCT FROM TRUE
           OR NEW.product_id IS DISTINCT FROM OLD.product_id
           OR NEW.group_id IS DISTINCT FROM OLD.group_id THEN

            SELECT COUNT(*)
            INTO v_active_count
            FROM public.laminea_product_codes
            WHERE group_id = NEW.group_id
              AND product_id = NEW.product_id
              AND is_active = TRUE
              AND id IS DISTINCT FROM NEW.id;

            IF v_active_count >= 5 THEN
                RAISE EXCEPTION 'A product can have at most 5 active alternative codes within a group.';
            END IF;
        END IF;
    END IF;

    RETURN NEW;
END;
$$;

CREATE OR REPLACE FUNCTION public.check_product_code_conflict()
RETURNS TRIGGER
SECURITY DEFINER
SET search_path = public, pg_temp
LANGUAGE plpgsql
AS $$
BEGIN
    IF NEW.product_code IS NOT NULL AND BTRIM(NEW.product_code) <> '' THEN
        IF EXISTS (
            SELECT 1
            FROM public.laminea_product_codes
            WHERE public.normalize_alternative_code(alternative_code) = public.normalize_alternative_code(NEW.product_code)
        ) THEN
            RAISE EXCEPTION 'Actual product code conflicts with an existing alternative code.';
        END IF;
    END IF;

    -- If product is rendered ineligible (including NULL unit or missing product_code), automatically disable its mappings
    IF NEW.in_laminea IS DISTINCT FROM TRUE
       OR NEW.has_stock IS DISTINCT FROM TRUE
       OR NEW.product_code IS NULL
       OR BTRIM(NEW.product_code) = ''
       OR NEW.unit IS NULL
       OR UPPER(BTRIM(NEW.unit)) NOT IN ('NOS.', 'SHEET', 'SHEETS', 'PCS', 'PCS.') THEN
        UPDATE public.laminea_product_codes
        SET is_active = FALSE
        WHERE product_id = NEW.id
          AND is_active = TRUE;
    END IF;

    RETURN NEW;
END;
$$;

REVOKE ALL ON FUNCTION public.check_product_code_conflict() FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.check_laminea_code_audit_immutable()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    IF TG_OP = 'UPDATE' THEN
        -- Allow updates ONLY when foreign keys are set to NULL due to ON DELETE SET NULL
        IF NEW.id = OLD.id
           AND NEW.action = OLD.action
           AND NEW.alternative_code = OLD.alternative_code
           AND NEW.reason IS NOT DISTINCT FROM OLD.reason
           AND NEW.import_batch_id IS NOT DISTINCT FROM OLD.import_batch_id
           AND NEW.group_name_snapshot IS NOT DISTINCT FROM OLD.group_name_snapshot
           AND NEW.created_at = OLD.created_at
           AND (NEW.previous_product_id IS NOT DISTINCT FROM OLD.previous_product_id OR NEW.previous_product_id IS NULL)
           AND (NEW.new_product_id IS NOT DISTINCT FROM OLD.new_product_id OR NEW.new_product_id IS NULL)
           AND (NEW.actor IS NOT DISTINCT FROM OLD.actor OR NEW.actor IS NULL)
           AND (NEW.group_id IS NOT DISTINCT FROM OLD.group_id OR NEW.group_id IS NULL)
        THEN
            RETURN NEW;
        END IF;
    END IF;

    RAISE EXCEPTION 'Audit records are immutable and cannot be updated or deleted.';
END;
$$;

CREATE OR REPLACE FUNCTION public.audit_laminea_mapping()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
DECLARE
    v_action TEXT;
    v_actor UUID := CASE
        WHEN COALESCE(auth.jwt()->>'role', '') = 'service_role'
            THEN NULLIF(current_setting('app.laminea_audit_actor', true), '')::UUID
        ELSE auth.uid()
    END;
    v_reason TEXT := NULLIF(BTRIM(COALESCE(current_setting('app.laminea_audit_reason', true), '')), '');
    v_group_name TEXT;
BEGIN
    SELECT name
    INTO v_group_name
    FROM public.laminea_code_groups
    WHERE id = NEW.group_id;

    IF TG_OP = 'INSERT' THEN
        v_action := 'CREATE';

        IF NEW.is_active = FALSE THEN
            NEW.disabled_at := NOW();
            NEW.disabled_by := v_actor;
        END IF;

        INSERT INTO public.laminea_code_audit (
            action,
            alternative_code,
            new_product_id,
            group_id,
            group_name_snapshot,
            reason,
            actor
        )
        VALUES (
            v_action,
            NEW.alternative_code,
            NEW.product_id,
            NEW.group_id,
            v_group_name,
            v_reason,
            v_actor
        );

    ELSIF TG_OP = 'UPDATE' THEN
        IF NEW.is_active = FALSE AND OLD.is_active = TRUE THEN
            v_action := 'DISABLE';
            NEW.disabled_at := NOW();
            NEW.disabled_by := v_actor;

            INSERT INTO public.laminea_code_audit (
                action,
                alternative_code,
                previous_product_id,
                group_id,
                group_name_snapshot,
                reason,
                actor
            )
            VALUES (
                v_action,
                NEW.alternative_code,
                OLD.product_id,
                NEW.group_id,
                v_group_name,
                v_reason,
                v_actor
            );

        ELSIF NEW.is_active = TRUE AND OLD.is_active = FALSE THEN
            v_action := 'REACTIVATE';
            NEW.disabled_at := NULL;
            NEW.disabled_by := NULL;

            INSERT INTO public.laminea_code_audit (
                action,
                alternative_code,
                new_product_id,
                group_id,
                group_name_snapshot,
                reason,
                actor
            )
            VALUES (
                v_action,
                NEW.alternative_code,
                NEW.product_id,
                NEW.group_id,
                v_group_name,
                v_reason,
                v_actor
            );

        ELSIF NEW.product_id IS DISTINCT FROM OLD.product_id
           OR NEW.alternative_code IS DISTINCT FROM OLD.alternative_code
           OR NEW.group_id IS DISTINCT FROM OLD.group_id THEN
            v_action := 'REASSIGN';

            INSERT INTO public.laminea_code_audit (
                action,
                alternative_code,
                previous_product_id,
                new_product_id,
                group_id,
                group_name_snapshot,
                reason,
                actor
            )
            VALUES (
                v_action,
                NEW.alternative_code,
                OLD.product_id,
                NEW.product_id,
                NEW.group_id,
                v_group_name,
                v_reason,
                v_actor
            );
        END IF;
    END IF;

    RETURN NEW;
END;
$$;


-- =============================================================================
-- 4. RLS & PERMISSIONS FOR CODE GROUPS AND MAPPINGS
--    (Active staff can SELECT; only ADMIN can INSERT/UPDATE; DELETE revoked)
-- =============================================================================

ALTER TABLE public.laminea_code_groups ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON public.laminea_code_groups FROM PUBLIC, anon;
REVOKE DELETE ON public.laminea_code_groups FROM authenticated;
GRANT SELECT, INSERT, UPDATE ON public.laminea_code_groups TO authenticated;
GRANT ALL ON public.laminea_code_groups TO service_role;

DROP POLICY IF EXISTS "Staff can read code groups" ON public.laminea_code_groups;
DROP POLICY IF EXISTS "Staff can manage code groups" ON public.laminea_code_groups;
DROP POLICY IF EXISTS "Admins can insert code groups" ON public.laminea_code_groups;
DROP POLICY IF EXISTS "Admins can update code groups" ON public.laminea_code_groups;

CREATE POLICY "Staff can read code groups"
    ON public.laminea_code_groups
    FOR SELECT
    TO authenticated
    USING (public.is_active_staff());

CREATE POLICY "Admins can insert code groups"
    ON public.laminea_code_groups
    FOR INSERT
    TO authenticated
    WITH CHECK (public.is_admin());

CREATE POLICY "Admins can update code groups"
    ON public.laminea_code_groups
    FOR UPDATE
    TO authenticated
    USING (public.is_admin())
    WITH CHECK (public.is_admin());

-- Active staff (ADMIN and STAFF) can read mappings; only ADMIN can insert/update mappings;
-- hard DELETE is revoked from authenticated to preserve mapping history.
REVOKE ALL ON public.laminea_product_codes FROM PUBLIC, anon;
REVOKE DELETE ON public.laminea_product_codes FROM authenticated;
GRANT SELECT, INSERT, UPDATE ON public.laminea_product_codes TO authenticated;
GRANT ALL ON public.laminea_product_codes TO service_role;

DROP POLICY IF EXISTS "Staff can read active mappings" ON public.laminea_product_codes;
DROP POLICY IF EXISTS "Staff can read all mappings" ON public.laminea_product_codes;
DROP POLICY IF EXISTS "Staff can manage mappings" ON public.laminea_product_codes;
DROP POLICY IF EXISTS "Admins can manage mappings" ON public.laminea_product_codes;
DROP POLICY IF EXISTS "Admins can insert mappings" ON public.laminea_product_codes;
DROP POLICY IF EXISTS "Admins can update mappings" ON public.laminea_product_codes;

CREATE POLICY "Staff can read all mappings"
    ON public.laminea_product_codes
    FOR SELECT
    TO authenticated
    USING (public.is_active_staff());

CREATE POLICY "Admins can insert mappings"
    ON public.laminea_product_codes
    FOR INSERT
    TO authenticated
    WITH CHECK (public.is_admin());

CREATE POLICY "Admins can update mappings"
    ON public.laminea_product_codes
    FOR UPDATE
    TO authenticated
    USING (public.is_admin())
    WITH CHECK (public.is_admin());


-- =============================================================================
-- 5. GROUP MANAGEMENT, 5-SLOT PRODUCT CONFIGURATOR & GROUP-SCOPED IMPORT RPCs
-- =============================================================================

-- Establish a lock BEFORE row-level triggers/direct UPDATE tuple locks.
-- RPCs below take the same lock before their SELECT ... FOR UPDATE/SHARE calls.
DO $cf20$
DECLARE v_table text;
BEGIN
    FOREACH v_table IN ARRAY ARRAY[
        'products','laminea_product_codes','laminea_code_groups','estimates','estimate_items'
    ] LOOP
        EXECUTE format('DROP TRIGGER IF EXISTS cf20_serialize_writes ON public.%I', v_table);
        EXECUTE format(
            'CREATE TRIGGER cf20_serialize_writes BEFORE INSERT OR UPDATE OR DELETE ON public.%I '
            'FOR EACH STATEMENT EXECUTE FUNCTION public.cf20_lock_before_statement()', v_table
        );
    END LOOP;
END;
$cf20$;

-- Concurrency: group-local locks remain useful inside this global write fence.

CREATE OR REPLACE FUNCTION public.save_laminea_code_group(
    p_group_id UUID DEFAULT NULL,
    p_name TEXT DEFAULT NULL,
    p_description TEXT DEFAULT NULL,
    p_is_active BOOLEAN DEFAULT TRUE
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_jwt_role TEXT := COALESCE(current_setting('request.jwt.claims', true)::jsonb ->> 'role', '');
    v_clean_name TEXT;
    v_norm_name TEXT;
    v_group public.laminea_code_groups%ROWTYPE;
BEGIN
    IF v_jwt_role <> 'service_role' AND public.is_admin() IS DISTINCT FROM TRUE THEN
        RAISE EXCEPTION 'Unauthorized: admin access required to manage code groups.';
    END IF;
    PERFORM public.cf20_take_mutation_lock();

    v_clean_name := UPPER(REGEXP_REPLACE(BTRIM(COALESCE(p_name, '')), '\s+', ' ', 'g'));
    v_norm_name := public.normalize_alternative_code(v_clean_name);

    IF v_clean_name = '' OR v_norm_name = '' THEN
        RAISE EXCEPTION 'Group name is required.';
    END IF;

    IF LENGTH(v_clean_name) > 100 THEN
        RAISE EXCEPTION 'Group name cannot exceed 100 characters.';
    END IF;

    IF EXISTS (
        SELECT 1
        FROM public.laminea_code_groups
        WHERE normalized_name = v_norm_name
          AND (p_group_id IS NULL OR id <> p_group_id)
    ) THEN
        RAISE EXCEPTION 'A code group with the name "%" already exists.', v_clean_name;
    END IF;

    IF p_group_id IS NULL THEN
        INSERT INTO public.laminea_code_groups (name, description, is_active)
        VALUES (
            v_clean_name,
            NULLIF(BTRIM(COALESCE(p_description, '')), ''),
            COALESCE(p_is_active, TRUE)
        )
        RETURNING * INTO v_group;
    ELSE
        UPDATE public.laminea_code_groups
        SET
            name = v_clean_name,
            description = NULLIF(BTRIM(COALESCE(p_description, '')), ''),
            is_active = COALESCE(p_is_active, is_active),
            updated_at = NOW()
        WHERE id = p_group_id
        RETURNING * INTO v_group;

        IF NOT FOUND THEN
            RAISE EXCEPTION 'Code group not found.';
        END IF;
    END IF;

    RETURN jsonb_build_object(
        'id', v_group.id,
        'name', v_group.name,
        'description', v_group.description,
        'is_active', v_group.is_active,
        'created_at', v_group.created_at,
        'updated_at', v_group.updated_at
    );
END;
$$;

REVOKE ALL ON FUNCTION public.save_laminea_code_group(UUID, TEXT, TEXT, BOOLEAN) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.save_laminea_code_group(UUID, TEXT, TEXT, BOOLEAN) TO authenticated, service_role;


-- Configure the predefined set of up to 5 base alternative codes for a product within a group
DROP FUNCTION IF EXISTS public.save_group_product_codes(UUID, UUID, JSONB);

CREATE OR REPLACE FUNCTION public.save_group_product_codes(
    p_group_id UUID,
    p_product_id UUID,
    p_codes JSONB,
    p_reason TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_jwt_role TEXT := COALESCE(current_setting('request.jwt.claims', true)::jsonb ->> 'role', '');
    v_raw_code TEXT;
    v_display_code TEXT;
    v_norm_code TEXT;
    v_display_codes TEXT[] := '{}';
    v_norm_codes TEXT[] := '{}';
    v_existing RECORD;
    v_idx INTEGER;
    v_created INTEGER := 0;
    v_reactivated INTEGER := 0;
    v_disabled INTEGER := 0;
    v_updated INTEGER := 0;
BEGIN
    IF v_jwt_role <> 'service_role' AND public.is_admin() IS DISTINCT FROM TRUE THEN
        RAISE EXCEPTION 'Unauthorized: admin access required to configure product codes.';
    END IF;
    PERFORM public.cf20_take_mutation_lock();

    IF p_group_id IS NULL OR p_product_id IS NULL THEN
        RAISE EXCEPTION 'Both group and product are required.';
    END IF;

    IF p_codes IS NULL OR jsonb_typeof(p_codes) IS DISTINCT FROM 'array' THEN
        RAISE EXCEPTION 'Codes must be provided as a JSON array.';
    END IF;

    PERFORM set_config('app.laminea_audit_reason', COALESCE(BTRIM(p_reason), ''), true);

    -- Consistent locking strategy:
    -- 1. Group-level advisory lock (prevents concurrent reassignment races in the same group)
    -- 2. (group_id, product_id) advisory lock
    PERFORM pg_advisory_xact_lock(
        hashtext('laminea_code_group:' || p_group_id::TEXT)
    );
    PERFORM pg_advisory_xact_lock(
        hashtext('laminea_grp_prod:' || p_group_id::TEXT || ':' || p_product_id::TEXT)
    );

    IF NOT EXISTS (SELECT 1 FROM public.laminea_code_groups WHERE id = p_group_id) THEN
        RAISE EXCEPTION 'Code group not found.';
    END IF;

    -- Collect and validate non-blank codes (up to 5 slots)
    FOR v_raw_code IN
        SELECT value #>> '{}'
        FROM jsonb_array_elements(p_codes)
    LOOP
        v_display_code := UPPER(REGEXP_REPLACE(BTRIM(COALESCE(v_raw_code, '')), '\s+', ' ', 'g'));
        v_norm_code := public.normalize_alternative_code(v_display_code);

        IF v_norm_code IS NULL OR v_norm_code = '' THEN
            CONTINUE;
        END IF;

        IF v_norm_code = ANY(v_norm_codes) THEN
            RAISE EXCEPTION 'Duplicate base code "%" entered for this product.', v_display_code;
        END IF;

        v_display_codes := array_append(v_display_codes, v_display_code);
        v_norm_codes := array_append(v_norm_codes, v_norm_code);
    END LOOP;

    IF COALESCE(array_length(v_norm_codes, 1), 0) > 5 THEN
        RAISE EXCEPTION 'A product can have at most 5 base alternative codes within a group.';
    END IF;

    -- Lock existing mappings for this product or matching normalized codes in this group (ordered by id)
    PERFORM lpc.id
    FROM public.laminea_product_codes lpc
    WHERE lpc.group_id = p_group_id
      AND (
          lpc.product_id = p_product_id
          OR public.normalize_alternative_code(lpc.alternative_code) = ANY(v_norm_codes)
      )
    ORDER BY lpc.id
    FOR UPDATE OF lpc;

    -- Lock target product row
    PERFORM p.id
    FROM public.products p
    WHERE p.id = p_product_id
    FOR NO KEY UPDATE OF p;

    -- Check for conflicts with OTHER products in the same group while holding locks
    IF COALESCE(array_length(v_norm_codes, 1), 0) > 0 THEN
        FOR v_existing IN
            SELECT lpc.alternative_code, p.product_code, p.product_name
            FROM public.laminea_product_codes lpc
            LEFT JOIN public.products p ON p.id = lpc.product_id
            WHERE lpc.group_id = p_group_id
              AND lpc.product_id <> p_product_id
              AND public.normalize_alternative_code(lpc.alternative_code) = ANY(v_norm_codes)
        LOOP
            RAISE EXCEPTION 'Base code "%" is already assigned to product [%] % in this group.',
                v_existing.alternative_code,
                COALESCE(v_existing.product_code, '—'),
                COALESCE(v_existing.product_name, 'Unknown');
        END LOOP;
    END IF;

    -- 1. Disable active codes for this (group, product) that were removed from the slots
    WITH disabled_rows AS (
        UPDATE public.laminea_product_codes
        SET is_active = FALSE
        WHERE group_id = p_group_id
          AND product_id = p_product_id
          AND is_active = TRUE
          AND NOT (public.normalize_alternative_code(alternative_code) = ANY(v_norm_codes))
        RETURNING id
    )
    SELECT COUNT(*) INTO v_disabled FROM disabled_rows;

    -- 2. Insert or reactivate each configured slot
    IF COALESCE(array_length(v_norm_codes, 1), 0) > 0 THEN
        FOR v_idx IN 1..array_length(v_norm_codes, 1) LOOP
            v_display_code := v_display_codes[v_idx];
            v_norm_code := v_norm_codes[v_idx];

            SELECT *
            INTO v_existing
            FROM public.laminea_product_codes
            WHERE group_id = p_group_id
              AND public.normalize_alternative_code(alternative_code) = v_norm_code
            FOR UPDATE;

            IF FOUND THEN
                IF v_existing.product_id <> p_product_id THEN
                    RAISE EXCEPTION 'Base code "%" is already assigned to another product in this group.', v_display_code;
                END IF;

                IF v_existing.is_active = FALSE THEN
                    UPDATE public.laminea_product_codes
                    SET
                        is_active = TRUE,
                        alternative_code = v_display_code
                    WHERE id = v_existing.id
                      AND product_id = p_product_id;
                    v_reactivated := v_reactivated + 1;
                ELSIF v_existing.alternative_code IS DISTINCT FROM v_display_code THEN
                    UPDATE public.laminea_product_codes
                    SET alternative_code = v_display_code
                    WHERE id = v_existing.id
                      AND product_id = p_product_id;
                    v_updated := v_updated + 1;
                END IF;
            ELSE
                INSERT INTO public.laminea_product_codes (
                    group_id,
                    product_id,
                    alternative_code,
                    is_active
                )
                VALUES (
                    p_group_id,
                    p_product_id,
                    v_display_code,
                    TRUE
                );
                v_created := v_created + 1;
            END IF;
        END LOOP;
    END IF;

    RETURN jsonb_build_object(
        'success', TRUE,
        'created', v_created,
        'reactivated', v_reactivated,
        'updated', v_updated,
        'disabled', v_disabled
    );
END;
$$;

REVOKE ALL ON FUNCTION public.save_group_product_codes(UUID, UUID, JSONB, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.save_group_product_codes(UUID, UUID, JSONB, TEXT) TO authenticated, service_role;


-- Replace global import RPC with multi-group / auto-group-creating atomic import
DROP FUNCTION IF EXISTS public.import_laminea_alternative_codes(JSONB, TEXT);
DROP FUNCTION IF EXISTS public.import_laminea_alternative_codes(JSONB, TEXT, UUID);
DROP FUNCTION IF EXISTS public.import_laminea_alternative_codes(JSONB, TEXT, UUID, UUID);

CREATE OR REPLACE FUNCTION public.import_laminea_alternative_codes(
    p_rows JSONB,
    p_mode TEXT,
    p_group_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_jwt_role TEXT := COALESCE(current_setting('request.jwt.claims', true)::jsonb ->> 'role', '');
    r JSONB;
    v_row_group_id UUID;
    v_raw_group_name TEXT;
    v_clean_group_name TEXT;
    v_norm_group_name TEXT;
    v_raw_group_id TEXT;
    v_group_active BOOLEAN;
    v_norm_code TEXT;
    v_new_code TEXT;
    v_prod_id UUID;
    v_prod_code TEXT;
    v_existing_id UUID;
    v_existing_prod_id UUID;
    v_existing_active BOOLEAN;
    v_created INT := 0;
    v_reactivated INT := 0;
    v_unchanged INT := 0;
    v_disabled INT := 0;
    v_groups_created INT := 0;
    v_seen_group_norm_codes TEXT[] := '{}';
    v_group_norm_key TEXT;
    v_normalized_rows JSONB := '[]'::JSONB;
    v_overlimit_prod RECORD;
    v_grp_id UUID;
BEGIN
    IF v_jwt_role <> 'service_role' AND public.is_admin() IS DISTINCT FROM TRUE THEN
        RAISE EXCEPTION 'Unauthorized: admin access required to import alternative codes.';
    END IF;
    PERFORM public.cf20_take_mutation_lock();

    p_mode := UPPER(BTRIM(COALESCE(p_mode, '')));
    IF p_mode NOT IN ('MERGE', 'REPLACE') THEN
        RAISE EXCEPTION 'Invalid mode. Must be MERGE or REPLACE.';
    END IF;

    IF p_rows IS NULL OR jsonb_typeof(p_rows) <> 'array' THEN
        RAISE EXCEPTION 'Input must be a JSON array';
    END IF;

    IF p_mode = 'REPLACE' AND jsonb_array_length(p_rows) = 0 THEN
        RAISE EXCEPTION 'REPLACE mode cannot be used with an empty array (would disable all mappings in the group).';
    END IF;

    -- Validate format, resolve or create group per row (or fallback to p_group_id),
    -- resolve targetProductId (supporting both targetProductId and product_code),
    -- and extract all normalized codes
    FOR r IN SELECT * FROM jsonb_array_elements(p_rows) LOOP
        IF jsonb_typeof(r) IS DISTINCT FROM 'object' THEN
            RAISE EXCEPTION 'Each import row must be a JSON object.';
        END IF;

        v_new_code := UPPER(REGEXP_REPLACE(BTRIM(COALESCE(r->>'alternativeCode', r->>'alternative_code', '')), '\s+', ' ', 'g'));
        v_norm_code := public.normalize_alternative_code(v_new_code);

        IF v_norm_code IS NULL OR v_norm_code = '' THEN
            RAISE EXCEPTION 'Blank alternative code encountered in import.';
        END IF;

        IF LENGTH(v_new_code) > 30 THEN
            RAISE EXCEPTION 'Alternative code length exceeds 30 characters: %', v_new_code;
        END IF;

        -- Resolve group from row (group / groupName / group_name / groupId / group_id) or fallback p_group_id
        v_row_group_id := NULL;
        v_raw_group_name := BTRIM(COALESCE(r->>'group', r->>'groupName', r->>'group_name', ''));
        v_raw_group_id := BTRIM(COALESCE(r->>'groupId', r->>'group_id', ''));

        IF v_raw_group_name <> '' THEN
            v_clean_group_name := UPPER(REGEXP_REPLACE(v_raw_group_name, '\s+', ' ', 'g'));
            v_norm_group_name := public.normalize_alternative_code(v_clean_group_name);

            IF v_norm_group_name IS NULL OR v_norm_group_name = '' THEN
                RAISE EXCEPTION 'Invalid group name "%" for alternative code %', v_raw_group_name, v_new_code;
            END IF;

            IF LENGTH(v_clean_group_name) > 100 THEN
                RAISE EXCEPTION 'Group name cannot exceed 100 characters: %', v_clean_group_name;
            END IF;

            SELECT id, is_active
            INTO v_row_group_id, v_group_active
            FROM public.laminea_code_groups
            WHERE normalized_name = v_norm_group_name
            FOR UPDATE;

            IF NOT FOUND THEN
                INSERT INTO public.laminea_code_groups (name, is_active)
                VALUES (v_clean_group_name, TRUE)
                RETURNING id INTO v_row_group_id;
                v_groups_created := v_groups_created + 1;
            ELSIF v_group_active IS DISTINCT FROM TRUE THEN
                UPDATE public.laminea_code_groups
                SET is_active = TRUE,
                    updated_at = NOW()
                WHERE id = v_row_group_id;
            END IF;
        ELSIF v_raw_group_id <> '' THEN
            IF NOT (v_raw_group_id ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$') THEN
                RAISE EXCEPTION 'Invalid group ID format for alternative code %', v_new_code;
            END IF;
            v_row_group_id := v_raw_group_id::UUID;
            IF NOT EXISTS (
                SELECT 1 FROM public.laminea_code_groups WHERE id = v_row_group_id AND is_active = TRUE
            ) THEN
                RAISE EXCEPTION 'Target code group does not exist or is inactive for code %.', v_new_code;
            END IF;
        ELSIF p_group_id IS NOT NULL THEN
            v_row_group_id := p_group_id;
            IF NOT EXISTS (
                SELECT 1 FROM public.laminea_code_groups WHERE id = v_row_group_id AND is_active = TRUE
            ) THEN
                RAISE EXCEPTION 'Target code group does not exist or is inactive.';
            END IF;
        ELSE
            RAISE EXCEPTION 'Group is required for alternative code %.', v_new_code;
        END IF;

        v_group_norm_key := v_row_group_id::TEXT || ':' || v_norm_code;
        IF v_group_norm_key = ANY(v_seen_group_norm_codes) THEN
            RAISE EXCEPTION 'Duplicate alternative code "%" in the same group within import file.', v_new_code;
        END IF;

        v_prod_id := NULL;
        IF COALESCE(r->>'targetProductId', '') <> '' THEN
            IF NOT (r->>'targetProductId' ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$') THEN
                RAISE EXCEPTION 'Invalid target product ID format for code %', v_new_code;
            END IF;
            v_prod_id := (r->>'targetProductId')::UUID;
        ELSIF COALESCE(r->>'product_code', r->>'productCode', '') <> '' THEN
            v_prod_code := public.normalize_alternative_code(COALESCE(r->>'product_code', r->>'productCode'));
            SELECT p.id
            INTO v_prod_id
            FROM public.products p
            WHERE p.product_code IS NOT NULL
              AND BTRIM(p.product_code) <> ''
              AND public.normalize_alternative_code(p.product_code) = v_prod_code
            LIMIT 1;

            IF v_prod_id IS NULL THEN
                RAISE EXCEPTION 'Product not found for product code "%" (alternative code %)', COALESCE(r->>'product_code', r->>'productCode'), v_new_code;
            END IF;
        ELSE
            RAISE EXCEPTION 'Missing target product for code %', v_new_code;
        END IF;

        v_seen_group_norm_codes := array_append(v_seen_group_norm_codes, v_group_norm_key);
        v_normalized_rows := v_normalized_rows || jsonb_build_array(
            jsonb_build_object(
                'groupId', v_row_group_id,
                'alternativeCode', v_new_code,
                'normCode', v_norm_code,
                'targetProductId', v_prod_id
            )
        );
    END LOOP;

    -- 1. Group-level advisory locks in deterministic order
    FOR v_grp_id IN
        SELECT DISTINCT (row_el.val->>'groupId')::UUID AS grp_id
        FROM jsonb_array_elements(v_normalized_rows) AS row_el(val)
        ORDER BY grp_id
    LOOP
        PERFORM pg_advisory_xact_lock(
            hashtext('laminea_code_group:' || v_grp_id::TEXT)
        );
    END LOOP;

    -- 2. Lock existing mappings in affected groups (ordered by id)
    PERFORM lpc.id
    FROM public.laminea_product_codes lpc
    WHERE lpc.group_id IN (
        SELECT DISTINCT (row_el.val->>'groupId')::UUID
        FROM jsonb_array_elements(v_normalized_rows) AS row_el(val)
    )
    ORDER BY lpc.id
    FOR UPDATE OF lpc;

    -- 3. Lock referenced products (ordered by id)
    PERFORM p.id
    FROM public.products p
    WHERE p.id IN (
        SELECT DISTINCT (row_el.val->>'targetProductId')::UUID
        FROM jsonb_array_elements(v_normalized_rows) AS row_el(val)
    )
    ORDER BY p.id
    FOR NO KEY UPDATE OF p;

    -- Validate that no incoming code conflicts with a different product in its target group
    FOR r IN SELECT * FROM jsonb_array_elements(v_normalized_rows) LOOP
        v_row_group_id := (r->>'groupId')::UUID;
        v_new_code := r->>'alternativeCode';
        v_norm_code := r->>'normCode';
        v_prod_id := (r->>'targetProductId')::UUID;

        SELECT id, product_id, is_active
        INTO v_existing_id, v_existing_prod_id, v_existing_active
        FROM public.laminea_product_codes
        WHERE group_id = v_row_group_id
          AND public.normalize_alternative_code(alternative_code) = v_norm_code;

        IF FOUND AND v_existing_prod_id <> v_prod_id THEN
            RAISE EXCEPTION 'Conflict: Code % is already assigned to another product in this group.', v_new_code;
        END IF;
    END LOOP;

    -- Validate combined active code count per (group, product) (<= 5 in BOTH MERGE and REPLACE modes)
    SELECT
        combined.group_id,
        g.name AS group_name,
        combined.product_id,
        p.product_code,
        p.product_name,
        COUNT(DISTINCT combined.norm_code) AS total_active_codes
    INTO v_overlimit_prod
    FROM (
        SELECT
            (row_el.val->>'groupId')::UUID AS group_id,
            (row_el.val->>'targetProductId')::UUID AS product_id,
            row_el.val->>'normCode' AS norm_code
        FROM jsonb_array_elements(v_normalized_rows) AS row_el(val)
        UNION
        SELECT
            lpc.group_id,
            lpc.product_id,
            public.normalize_alternative_code(lpc.alternative_code) AS norm_code
        FROM public.laminea_product_codes lpc
        WHERE p_mode = 'MERGE'
          AND lpc.is_active = TRUE
          AND (lpc.group_id, lpc.product_id) IN (
              SELECT DISTINCT
                  (r2.val->>'groupId')::UUID,
                  (r2.val->>'targetProductId')::UUID
              FROM jsonb_array_elements(v_normalized_rows) AS r2(val)
          )
    ) AS combined
    LEFT JOIN public.laminea_code_groups g ON g.id = combined.group_id
    LEFT JOIN public.products p ON p.id = combined.product_id
    GROUP BY combined.group_id, g.name, combined.product_id, p.product_code, p.product_name
    HAVING COUNT(DISTINCT combined.norm_code) > 5
    LIMIT 1;

    IF FOUND THEN
        RAISE EXCEPTION 'Import exceeds the maximum of 5 active alternative codes in group "%" for product [%] % (% codes).',
            COALESCE(v_overlimit_prod.group_name, '—'),
            COALESCE(v_overlimit_prod.product_code, '—'),
            COALESCE(v_overlimit_prod.product_name, 'Unknown'),
            v_overlimit_prod.total_active_codes;
    END IF;

    -- REPLACE mode logic (Disable first — scoped strictly to the groups included in the import)
    IF p_mode = 'REPLACE' THEN
        WITH to_disable AS (
            UPDATE public.laminea_product_codes lpc
            SET is_active = FALSE
            WHERE lpc.group_id IN (
                SELECT DISTINCT (row_el.val->>'groupId')::UUID
                FROM jsonb_array_elements(v_normalized_rows) AS row_el(val)
            )
              AND lpc.is_active = TRUE
              AND NOT (
                  (lpc.group_id::TEXT || ':' || public.normalize_alternative_code(lpc.alternative_code))
                  = ANY(v_seen_group_norm_codes)
              )
            RETURNING lpc.id
        )
        SELECT COUNT(*) INTO v_disabled FROM to_disable;
    END IF;

    -- Process each row within its resolved v_row_group_id
    FOR r IN SELECT * FROM jsonb_array_elements(v_normalized_rows) LOOP
        v_row_group_id := (r->>'groupId')::UUID;
        v_new_code := r->>'alternativeCode';
        v_norm_code := r->>'normCode';
        v_prod_id := (r->>'targetProductId')::UUID;

        SELECT id, product_id, is_active
        INTO v_existing_id, v_existing_prod_id, v_existing_active
        FROM public.laminea_product_codes
        WHERE group_id = v_row_group_id
          AND public.normalize_alternative_code(alternative_code) = v_norm_code
        FOR UPDATE;

        IF FOUND THEN
            IF v_existing_prod_id <> v_prod_id THEN
                RAISE EXCEPTION 'Conflict: Code % is already assigned to another product in this group.', v_new_code;
            END IF;

            IF v_existing_active THEN
                v_unchanged := v_unchanged + 1;
            ELSE
                UPDATE public.laminea_product_codes
                SET
                    is_active = TRUE,
                    alternative_code = v_new_code
                WHERE id = v_existing_id;
                v_reactivated := v_reactivated + 1;
            END IF;
        ELSE
            INSERT INTO public.laminea_product_codes (group_id, alternative_code, product_id, is_active)
            VALUES (v_row_group_id, v_new_code, v_prod_id, TRUE);
            v_created := v_created + 1;
        END IF;
    END LOOP;

    RETURN jsonb_build_object(
        'created', v_created,
        'reactivated', v_reactivated,
        'unchanged', v_unchanged,
        'disabled', v_disabled,
        'groups_created', v_groups_created
    );
END;
$$;

REVOKE ALL ON FUNCTION public.import_laminea_alternative_codes(JSONB, TEXT, UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.import_laminea_alternative_codes(JSONB, TEXT, UUID) TO authenticated, service_role;

-- 4-argument overload supporting (rows, mode, actor_id, target_group_id)
CREATE OR REPLACE FUNCTION public.import_laminea_alternative_codes(
    rows JSONB,
    mode TEXT,
    actor_id UUID,
    target_group_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
    IF COALESCE(auth.jwt()->>'role', '') = 'service_role' THEN
        -- Trusted backend must verify the acting administrator before invoking this.
        IF actor_id IS NULL OR NOT EXISTS (
            SELECT 1 FROM public.user_roles
            WHERE id = actor_id AND role = 'ADMIN' AND is_active IS TRUE
        ) THEN
            RAISE EXCEPTION 'Verified active admin actor is required for server import';
        END IF;
        PERFORM set_config('app.laminea_audit_actor', actor_id::TEXT, true);
    ELSE
        IF public.is_admin() IS DISTINCT FROM TRUE THEN
            RAISE EXCEPTION 'Admin access required';
        END IF;
        IF actor_id IS NOT NULL AND actor_id IS DISTINCT FROM auth.uid() THEN
            RAISE EXCEPTION 'Cannot attribute an import to another user';
        END IF;
        PERFORM set_config('app.laminea_audit_actor', auth.uid()::TEXT, true);
    END IF;

    RETURN public.import_laminea_alternative_codes(
        p_rows => rows,
        p_mode => mode,
        p_group_id => target_group_id
    );
END;
$$;

REVOKE ALL ON FUNCTION public.import_laminea_alternative_codes(JSONB, TEXT, UUID, UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.import_laminea_alternative_codes(JSONB, TEXT, UUID, UUID) TO authenticated, service_role;


-- =============================================================================
-- 6. CUSTOMER ACCOUNT SETTINGS ON code_finder_users
--    (Group reference + normalized unique customer prefix)
-- =============================================================================

ALTER TABLE public.code_finder_users
    ADD COLUMN IF NOT EXISTS code_group_id UUID
        REFERENCES public.laminea_code_groups(id)
        ON DELETE RESTRICT,
    ADD COLUMN IF NOT EXISTS customer_prefix TEXT;

ALTER TABLE public.code_finder_users
    ADD COLUMN IF NOT EXISTS normalized_prefix TEXT
    GENERATED ALWAYS AS (
        public.normalize_customer_prefix(customer_prefix)
    ) STORED;

ALTER TABLE public.code_finder_users
    DROP CONSTRAINT IF EXISTS code_finder_users_prefix_format_check;

ALTER TABLE public.code_finder_users
    ADD CONSTRAINT code_finder_users_prefix_format_check
    CHECK (
        normalized_prefix IS NULL
        OR normalized_prefix ~ '^[A-Z0-9]{1,10}$'
    );

CREATE UNIQUE INDEX IF NOT EXISTS code_finder_users_normalized_prefix_idx
    ON public.code_finder_users(normalized_prefix)
    WHERE normalized_prefix IS NOT NULL;

CREATE INDEX IF NOT EXISTS code_finder_users_code_group_id_idx
    ON public.code_finder_users(code_group_id);

CREATE OR REPLACE FUNCTION public.trg_validate_code_finder_user_settings()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
DECLARE
    v_group_active BOOLEAN;
    v_jwt_role TEXT := COALESCE(current_setting('request.jwt.claims', true)::jsonb ->> 'role', '');
BEGIN
    NEW.customer_prefix := public.normalize_customer_prefix(NEW.customer_prefix);

    IF NEW.customer_prefix IS NOT NULL
       AND NEW.customer_prefix !~ '^[A-Z0-9]{1,10}$' THEN
        RAISE EXCEPTION 'Customer prefix must be 1 to 10 alphanumeric characters (A-Z, 0-9).';
    END IF;

    -- Direct (non-service_role) inserts MUST provide both a code group and a customer prefix.
    -- Service-role inserts from an older deployed Edge Function may insert the base row first
    -- and immediately populate group + prefix via update_code_finder_customer_settings.
    IF TG_OP = 'INSERT' AND v_jwt_role <> 'service_role' THEN
        IF NEW.code_group_id IS NULL THEN
            RAISE EXCEPTION 'Alternative-code group is required when creating a Code Finder account.';
        END IF;
        IF NEW.customer_prefix IS NULL THEN
            RAISE EXCEPTION 'Customer prefix/initials is required when creating a Code Finder account.';
        END IF;
    END IF;

    -- Once assigned on an existing account, prevent clearing group or prefix to NULL
    IF TG_OP = 'UPDATE' THEN
        IF OLD.code_group_id IS NOT NULL AND NEW.code_group_id IS NULL THEN
            RAISE EXCEPTION 'Alternative-code group cannot be cleared once assigned.';
        END IF;
        IF OLD.customer_prefix IS NOT NULL AND NEW.customer_prefix IS NULL THEN
            RAISE EXCEPTION 'Customer prefix cannot be cleared once assigned.';
        END IF;
    END IF;

    -- Validate group is active whenever group is assigned or changed
    IF NEW.code_group_id IS NOT NULL
       AND (TG_OP = 'INSERT' OR NEW.code_group_id IS DISTINCT FROM OLD.code_group_id) THEN
        SELECT is_active
        INTO v_group_active
        FROM public.laminea_code_groups
        WHERE id = NEW.code_group_id;

        IF NOT FOUND THEN
            RAISE EXCEPTION 'Selected alternative-code group does not exist.';
        END IF;

        IF v_group_active IS DISTINCT FROM TRUE THEN
            RAISE EXCEPTION 'Cannot assign customer to an inactive alternative-code group.';
        END IF;
    END IF;

    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_validate_code_finder_user_settings ON public.code_finder_users;
CREATE TRIGGER trg_validate_code_finder_user_settings
    BEFORE INSERT OR UPDATE ON public.code_finder_users
    FOR EACH ROW
    EXECUTE FUNCTION public.trg_validate_code_finder_user_settings();


-- Staff RPC to update Code Finder customer account settings (group, prefix, profile)
CREATE OR REPLACE FUNCTION public.update_code_finder_customer_settings(
    p_cf_user_id UUID,
    p_code_group_id UUID,
    p_customer_prefix TEXT,
    p_client_name TEXT DEFAULT NULL,
    p_contact_person TEXT DEFAULT NULL,
    p_mobile TEXT DEFAULT NULL,
    p_is_active BOOLEAN DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_clean_prefix TEXT;
    v_user public.code_finder_users%ROWTYPE;
    v_group_name TEXT;
BEGIN
    PERFORM public.cf8_require_staff();

    IF p_cf_user_id IS NULL THEN
        RAISE EXCEPTION 'Customer ID is required.';
    END IF;

    IF p_code_group_id IS NULL THEN
        RAISE EXCEPTION 'Alternative-code group is required.';
    END IF;

    v_clean_prefix := public.normalize_customer_prefix(p_customer_prefix);
    IF v_clean_prefix IS NULL OR v_clean_prefix !~ '^[A-Z0-9]{1,10}$' THEN
        RAISE EXCEPTION 'Customer prefix must be 1 to 10 alphanumeric characters (e.g. NJ).';
    END IF;

    SELECT name
    INTO v_group_name
    FROM public.laminea_code_groups
    WHERE id = p_code_group_id
      AND is_active = TRUE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Selected alternative-code group does not exist or is inactive.';
    END IF;

    SELECT *
    INTO v_user
    FROM public.code_finder_users
    WHERE id = p_cf_user_id OR auth_user_id = p_cf_user_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Code Finder customer not found.';
    END IF;

    IF EXISTS (
        SELECT 1
        FROM public.code_finder_users
        WHERE normalized_prefix = v_clean_prefix
          AND id <> v_user.id
    ) THEN
        RAISE EXCEPTION 'Customer prefix "%" is already assigned to another customer account.', v_clean_prefix;
    END IF;

    UPDATE public.code_finder_users
    SET
        code_group_id = p_code_group_id,
        customer_prefix = v_clean_prefix,
        client_name = COALESCE(NULLIF(BTRIM(p_client_name), ''), client_name),
        contact_person = CASE
            WHEN p_contact_person IS NULL THEN contact_person
            ELSE NULLIF(BTRIM(p_contact_person), '')
        END,
        mobile = CASE
            WHEN p_mobile IS NULL THEN mobile
            ELSE NULLIF(BTRIM(p_mobile), '')
        END,
        is_active = COALESCE(p_is_active, is_active),
        updated_at = NOW()
    WHERE id = v_user.id
    RETURNING * INTO v_user;

    RETURN jsonb_build_object(
        'id', v_user.id,
        'username', v_user.username,
        'client_name', v_user.client_name,
        'contact_person', v_user.contact_person,
        'mobile', v_user.mobile,
        'is_active', v_user.is_active,
        'laminea_client_id', v_user.laminea_client_id,
        'code_group_id', v_user.code_group_id,
        'code_group_name', v_group_name,
        'customer_prefix', v_user.customer_prefix
    );
END;
$$;

REVOKE ALL ON FUNCTION public.update_code_finder_customer_settings(UUID, UUID, TEXT, TEXT, TEXT, TEXT, BOOLEAN) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.update_code_finder_customer_settings(UUID, UUID, TEXT, TEXT, TEXT, TEXT, BOOLEAN) TO authenticated, service_role;


-- Ensure link_code_finder_client and create_and_link_laminea_client are callable by
-- both authenticated staff and service_role (Edge Function), without overload ambiguity.
REVOKE ALL ON FUNCTION public.link_code_finder_client(UUID, UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.link_code_finder_client(UUID, UUID) TO authenticated, service_role;

DROP FUNCTION IF EXISTS public.create_and_link_laminea_client(UUID, TEXT, TEXT, TEXT);

CREATE OR REPLACE FUNCTION public.create_and_link_laminea_client(
    p_cf_user_id UUID,
    p_client_name TEXT,
    p_mobile TEXT DEFAULT NULL,
    p_contact_person TEXT DEFAULT NULL,
    p_opening_balance NUMERIC DEFAULT 0,
    p_maintain_ledger BOOLEAN DEFAULT TRUE
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_client_id UUID;
    v_normalized_name TEXT;
    v_normalized_mobile TEXT;
    v_client JSONB;
BEGIN
    PERFORM public.cf8_require_staff();

    IF p_client_name IS NULL OR TRIM(p_client_name) = '' THEN
        RAISE EXCEPTION 'Client name is required';
    END IF;

    PERFORM 1
    FROM public.code_finder_users
    WHERE id = p_cf_user_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Code Finder user not found';
    END IF;

    v_normalized_name :=
        UPPER(REGEXP_REPLACE(TRIM(p_client_name), '\s+', ' ', 'g'));

    v_normalized_mobile :=
        NULLIF(REGEXP_REPLACE(COALESCE(p_mobile, ''), '\s+', '', 'g'), '');

    PERFORM pg_advisory_xact_lock(
        hashtext(
            'code-finder-client:' ||
            v_normalized_name || ':' ||
            COALESCE(v_normalized_mobile, '')
        )
    );

    IF EXISTS (
        SELECT 1
        FROM public.clients c
        WHERE c.platform = 'laminea'
          AND UPPER(REGEXP_REPLACE(TRIM(c.name), '\s+', ' ', 'g'))
              = v_normalized_name
          AND COALESCE(
                REGEXP_REPLACE(COALESCE(c.mobile, ''), '\s+', '', 'g'),
                ''
              ) = COALESCE(v_normalized_mobile, '')
    ) THEN
        RAISE EXCEPTION
            'A matching Laminea client already exists. Link the existing client instead.';
    END IF;

    INSERT INTO public.clients (
        name,
        company_name,
        owner_name,
        mobile,
        platform,
        opening_balance,
        maintain_ledger
    )
    VALUES (
        v_normalized_name,
        v_normalized_name,
        NULLIF(UPPER(TRIM(p_contact_person)), ''),
        v_normalized_mobile,
        'laminea',
        COALESCE(p_opening_balance, 0),
        COALESCE(p_maintain_ledger, TRUE)
    )
    RETURNING id INTO v_client_id;

    UPDATE public.code_finder_users
    SET laminea_client_id = v_client_id,
        updated_at = NOW()
    WHERE id = p_cf_user_id;

    SELECT jsonb_build_object(
        'id', c.id,
        'name', c.name,
        'mobile', c.mobile,
        'company_name', c.company_name,
        'owner_name', c.owner_name,
        'platform', c.platform,
        'maintain_ledger', c.maintain_ledger
    )
    INTO v_client
    FROM public.clients c
    WHERE c.id = v_client_id;

    RETURN v_client;
END;
$$;

REVOKE ALL ON FUNCTION public.create_and_link_laminea_client(UUID, TEXT, TEXT, TEXT, NUMERIC, BOOLEAN) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.create_and_link_laminea_client(UUID, TEXT, TEXT, TEXT, NUMERIC, BOOLEAN) TO authenticated, service_role;


-- Ensure ledger-aware client link RPC aliases called by CustomerAccountManager exist
-- Preserves existing client opening_balance unless p_opening_balance is explicitly supplied.
CREATE OR REPLACE FUNCTION public.link_code_finder_client_with_ledger(
    p_cf_user_id UUID,
    p_client_id UUID,
    p_opening_balance NUMERIC DEFAULT NULL,
    p_maintain_ledger BOOLEAN DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_client JSONB;
BEGIN
    PERFORM public.cf8_require_staff();

    IF p_opening_balance IS NOT NULL
       AND p_opening_balance IN ('NaN'::NUMERIC, 'Infinity'::NUMERIC, '-Infinity'::NUMERIC) THEN
        RAISE EXCEPTION 'Invalid opening balance.';
    END IF;

    v_client := public.link_code_finder_client(p_cf_user_id, p_client_id);

    UPDATE public.clients
    SET
        maintain_ledger = COALESCE(p_maintain_ledger, maintain_ledger),
        opening_balance = CASE
            WHEN p_opening_balance IS NOT NULL THEN p_opening_balance
            ELSE COALESCE(opening_balance, 0)
        END
    WHERE id = p_client_id
      AND platform = 'laminea';

    SELECT to_jsonb(c) INTO v_client FROM public.clients c WHERE c.id = p_client_id;
    RETURN v_client;
END;
$$;

REVOKE ALL ON FUNCTION public.link_code_finder_client_with_ledger(UUID, UUID, NUMERIC, BOOLEAN) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.link_code_finder_client_with_ledger(UUID, UUID, NUMERIC, BOOLEAN) TO authenticated, service_role;

CREATE OR REPLACE FUNCTION public.create_and_link_laminea_client_with_ledger(
    p_cf_user_id UUID,
    p_client_name TEXT,
    p_mobile TEXT DEFAULT NULL,
    p_contact_person TEXT DEFAULT NULL,
    p_opening_balance NUMERIC DEFAULT 0,
    p_maintain_ledger BOOLEAN DEFAULT TRUE
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
    IF p_opening_balance IS NOT NULL
       AND p_opening_balance IN ('NaN'::NUMERIC, 'Infinity'::NUMERIC, '-Infinity'::NUMERIC) THEN
        RAISE EXCEPTION 'Invalid opening balance.';
    END IF;

    RETURN public.create_and_link_laminea_client(
        p_cf_user_id,
        p_client_name,
        p_mobile,
        p_contact_person,
        COALESCE(p_opening_balance, 0),
        COALESCE(p_maintain_ledger, TRUE)
    );
END;
$$;

REVOKE ALL ON FUNCTION public.create_and_link_laminea_client_with_ledger(UUID, TEXT, TEXT, TEXT, NUMERIC, BOOLEAN) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.create_and_link_laminea_client_with_ledger(UUID, TEXT, TEXT, TEXT, NUMERIC, BOOLEAN) TO authenticated, service_role;


-- =============================================================================
-- 7. STRICT GROUP-SCOPED STOCK AVAILABILITY LOOKUP
--    (Drops legacy global lookup signatures; preserves exact status rules)
-- =============================================================================

DROP FUNCTION IF EXISTS public.search_laminea_availability_codes(TEXT[]);
DROP FUNCTION IF EXISTS public.check_laminea_stock_availability(JSONB);

CREATE OR REPLACE FUNCTION public.check_laminea_stock_availability(
    p_requests JSONB,
    p_cf_user_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_auth_uid UUID := auth.uid();
    v_jwt_role TEXT := COALESCE(current_setting('request.jwt.claims', true)::jsonb ->> 'role', '');
    v_resolved_user_id UUID;
    v_group_id UUID;
    v_prefix TEXT;
    v_group_active BOOLEAN := FALSE;
    v_request_count INTEGER;
    v_result JSONB;
BEGIN
    ---------------------------------------------------------------------------
    -- 1. Explicit customer identity resolution
    --    - User-token calls derive the customer from auth.uid().
    --    - Service-role calls require p_cf_user_id after server authentication.
    --    - Never fall back to current_user inside SECURITY DEFINER.
    ---------------------------------------------------------------------------
    IF v_auth_uid IS NOT NULL THEN
        SELECT id, code_group_id, normalized_prefix
        INTO v_resolved_user_id, v_group_id, v_prefix
        FROM public.code_finder_users
        WHERE auth_user_id = v_auth_uid
          AND is_active IS TRUE
          AND must_change_password IS FALSE;

        IF NOT FOUND THEN
            RAISE EXCEPTION 'Unauthorized or inactive Code Finder account';
        END IF;

        IF p_cf_user_id IS NOT NULL AND p_cf_user_id <> v_resolved_user_id THEN
            RAISE EXCEPTION 'Cannot override authenticated customer identity';
        END IF;
    ELSIF v_jwt_role = 'service_role' THEN
        IF p_cf_user_id IS NULL THEN
            RAISE EXCEPTION 'Customer ID is required for server availability checks';
        END IF;

        SELECT id, code_group_id, normalized_prefix
        INTO v_resolved_user_id, v_group_id, v_prefix
        FROM public.code_finder_users
        WHERE id = p_cf_user_id
          AND is_active IS TRUE
          AND must_change_password IS FALSE;

        IF NOT FOUND THEN
            RAISE EXCEPTION 'Unauthorized or inactive Code Finder account';
        END IF;
    ELSE
        RAISE EXCEPTION 'Authentication required';
    END IF;

    IF v_group_id IS NOT NULL AND v_prefix IS NOT NULL THEN
        SELECT is_active
        INTO v_group_active
        FROM public.laminea_code_groups
        WHERE id = v_group_id;
    END IF;

    ---------------------------------------------------------------------------
    -- 2. Validate request structure
    ---------------------------------------------------------------------------
    IF p_requests IS NULL
       OR jsonb_typeof(p_requests) IS DISTINCT FROM 'array' THEN
        RAISE EXCEPTION 'Requests must be provided as a JSON array';
    END IF;

    v_request_count := jsonb_array_length(p_requests);

    IF v_request_count = 0 THEN
        RAISE EXCEPTION 'At least one request is required';
    END IF;

    IF v_request_count > 25 THEN
        RAISE EXCEPTION 'Maximum 25 codes are allowed per request';
    END IF;

    IF EXISTS (
        SELECT 1
        FROM jsonb_array_elements(p_requests) AS request(value)
        WHERE jsonb_typeof(request.value) IS DISTINCT FROM 'object'
    ) THEN
        RAISE EXCEPTION 'Every request must be a JSON object';
    END IF;

    IF EXISTS (
        SELECT 1
        FROM jsonb_array_elements(p_requests) AS request(value)
        WHERE LENGTH(COALESCE(request.value ->> 'code', '')) > 100
    ) THEN
        RAISE EXCEPTION 'Alternative code cannot exceed 100 characters';
    END IF;

    ---------------------------------------------------------------------------
    -- 3. Normalize, aggregate, resolve strictly within v_group_id, and
    --    compute availability using existing status rules:
    --    AVAILABLE, PLEASE CONFIRM WITH US, CODE NOT FOUND, INVALID QUANTITY
    ---------------------------------------------------------------------------
    WITH input_rows AS (
        SELECT
            request.ordinality::INTEGER AS input_order,
            NULLIF(BTRIM(request.value ->> 'code'), '') AS display_code,
            public.normalize_alternative_code(request.value ->> 'code') AS normalized_code,
            CASE
                WHEN request.value ->> 'quantity'
                     ~ '^[+]?(?:[0-9]+(?:\.[0-9]*)?|\.[0-9]+)$'
                THEN (request.value ->> 'quantity')::NUMERIC
                ELSE NULL
            END AS requested_quantity
        FROM jsonb_array_elements(p_requests)
             WITH ORDINALITY AS request(value, ordinality)
    ),

    aggregated AS (
        SELECT
            normalized_code,
            (
                ARRAY_AGG(
                    UPPER(REGEXP_REPLACE(display_code, '\s+', ' ', 'g'))
                    ORDER BY input_order
                )
            )[1] AS display_code,
            MIN(input_order) AS first_input_order,
            BOOL_OR(
                requested_quantity IS NULL
                OR requested_quantity <= 0
                OR requested_quantity IN ('NaN'::NUMERIC, 'Infinity'::NUMERIC, '-Infinity'::NUMERIC)
            ) AS has_invalid_quantity,
            SUM(requested_quantity) FILTER (
                WHERE requested_quantity IS NOT NULL
                  AND requested_quantity > 0
                  AND requested_quantity NOT IN ('NaN'::NUMERIC, 'Infinity'::NUMERIC, '-Infinity'::NUMERIC)
            ) AS total_quantity
        FROM input_rows
        WHERE normalized_code IS NOT NULL
          AND normalized_code <> ''
        GROUP BY normalized_code
    ),

    resolved AS (
        SELECT
            aggregated.normalized_code,
            aggregated.display_code,
            aggregated.first_input_order,
            aggregated.has_invalid_quantity,
            aggregated.total_quantity,
            mapping.alternative_code AS canonical_base_code,
            product.id AS product_id,
            product.has_stock,
            product.stock
        FROM aggregated
        LEFT JOIN public.laminea_product_codes AS mapping
          ON v_group_id IS NOT NULL
         AND v_prefix IS NOT NULL
         AND v_group_active IS TRUE
         AND mapping.group_id = v_group_id
         AND mapping.is_active IS TRUE
         AND public.normalize_alternative_code(mapping.alternative_code) = aggregated.normalized_code
        LEFT JOIN public.products AS product
          ON product.id = mapping.product_id
         AND product.in_laminea IS TRUE
    )

    SELECT COALESCE(
        JSONB_AGG(
            CASE
                WHEN has_invalid_quantity THEN
                    JSONB_BUILD_OBJECT(
                        'code',
                        COALESCE(canonical_base_code, display_code, normalized_code),
                        'requestedQuantity',
                        'Invalid',
                        'status',
                        'INVALID QUANTITY'
                    )

                WHEN product_id IS NULL THEN
                    JSONB_BUILD_OBJECT(
                        'code',
                        COALESCE(display_code, normalized_code),
                        'requestedQuantity',
                        total_quantity,
                        'status',
                        'CODE NOT FOUND'
                    )

                ELSE
                    JSONB_BUILD_OBJECT(
                        'code',
                        COALESCE(canonical_base_code, display_code, normalized_code),
                        'requestedQuantity',
                        total_quantity,
                        'status',
                        CASE
                            WHEN has_stock IS TRUE
                             AND total_quantity > 0 AND total_quantity <= 10
                             AND COALESCE(stock, 0) >= total_quantity
                                THEN 'AVAILABLE'
                            ELSE 'PLEASE CONFIRM WITH US'
                        END
                    )
            END
            ORDER BY first_input_order
        ),
        '[]'::JSONB
    )
    INTO v_result
    FROM resolved;

    IF v_result = '[]'::JSONB THEN
        RAISE EXCEPTION 'No valid alternative codes were provided';
    END IF;

    RETURN v_result;
END;
$$;

REVOKE ALL ON FUNCTION public.check_laminea_stock_availability(JSONB, UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.check_laminea_stock_availability(JSONB, UUID) TO authenticated, service_role;


-- =============================================================================
-- 8. HISTORICAL SNAPSHOTS ON ENQUIRIES, ENQUIRY ITEMS & ESTIMATE ITEMS
-- =============================================================================

ALTER TABLE public.code_finder_enquiries
    ADD COLUMN IF NOT EXISTS code_group_id_snapshot UUID
        REFERENCES public.laminea_code_groups(id)
        ON DELETE RESTRICT,
    ADD COLUMN IF NOT EXISTS code_group_name_snapshot TEXT,
    ADD COLUMN IF NOT EXISTS customer_prefix_snapshot TEXT;

ALTER TABLE public.code_finder_enquiry_items
    ADD COLUMN IF NOT EXISTS mapping_id_snapshot UUID
        REFERENCES public.laminea_product_codes(id)
        ON DELETE SET NULL,
    ADD COLUMN IF NOT EXISTS code_group_id_snapshot UUID
        REFERENCES public.laminea_code_groups(id)
        ON DELETE RESTRICT,
    ADD COLUMN IF NOT EXISTS customer_prefix_snapshot TEXT,
    ADD COLUMN IF NOT EXISTS prefixed_code_snapshot TEXT,
    ADD COLUMN IF NOT EXISTS live_stock_snapshot NUMERIC(12,2);

ALTER TABLE public.estimate_items
    ADD COLUMN IF NOT EXISTS mapping_id_snapshot UUID
        REFERENCES public.laminea_product_codes(id)
        ON DELETE SET NULL,
    ADD COLUMN IF NOT EXISTS code_group_id_snapshot UUID
        REFERENCES public.laminea_code_groups(id)
        ON DELETE RESTRICT,
    ADD COLUMN IF NOT EXISTS base_alternative_code_snapshot TEXT,
    ADD COLUMN IF NOT EXISTS customer_prefix_snapshot TEXT;

-- Link client_purchases directly to estimates(id) so monthly bill_number resets
-- or cross-month edits/deletes never affect another month's purchase records.
ALTER TABLE public.client_purchases
    ADD COLUMN IF NOT EXISTS estimate_id UUID
        REFERENCES public.estimates(id)
        ON DELETE CASCADE;

CREATE INDEX IF NOT EXISTS client_purchases_estimate_id_idx
    ON public.client_purchases(estimate_id);

-- Idempotent backfill for pre-migration enquiries, items, and client_purchases ONLY.
-- Re-running this migration will never alter snapshots created after deployment.
DO $$
DECLARE
    v_legacy_group_id UUID;
    v_legacy_group_name TEXT;
BEGIN
    SELECT id, name
    INTO v_legacy_group_id, v_legacy_group_name
    FROM public.laminea_code_groups
    WHERE normalized_name = 'LEGACYDEFAULTGROUP'
    ORDER BY created_at ASC
    LIMIT 1;

    IF v_legacy_group_id IS NOT NULL THEN
        -- Backfill legacy enquiry headers that predate group snapshots
        UPDATE public.code_finder_enquiries ce
        SET
            code_group_id_snapshot = v_legacy_group_id,
            code_group_name_snapshot = v_legacy_group_name
        WHERE ce.code_group_id_snapshot IS NULL
          AND ce.code_group_name_snapshot IS NULL
          AND ce.customer_prefix_snapshot IS NULL;

        -- Backfill legacy enquiry items that predate group/prefix snapshots
        UPDATE public.code_finder_enquiry_items cei
        SET
            code_group_id_snapshot = COALESCE(ce.code_group_id_snapshot, v_legacy_group_id),
            prefixed_code_snapshot = cei.alternative_code_snapshot,
            mapping_id_snapshot = COALESCE(
                cei.mapping_id_snapshot,
                (
                    SELECT lpc.id
                    FROM public.laminea_product_codes lpc
                    WHERE lpc.group_id = COALESCE(ce.code_group_id_snapshot, v_legacy_group_id)
                      AND public.normalize_alternative_code(lpc.alternative_code)
                          = public.normalize_alternative_code(cei.alternative_code_snapshot)
                    LIMIT 1
                )
            )
        FROM public.code_finder_enquiries ce
        WHERE ce.id = cei.enquiry_id
          AND cei.code_group_id_snapshot IS NULL
          AND cei.prefixed_code_snapshot IS NULL;
    END IF;

    -- Backfill base_alternative_code_snapshot on legacy estimate_items where missing
    UPDATE public.estimate_items
    SET base_alternative_code_snapshot = alternative_code_snapshot
    WHERE alternative_code_snapshot IS NOT NULL
      AND base_alternative_code_snapshot IS NULL;

    -- Backfill estimate_id on existing client_purchases where platform + bill_number + bill_date + client_id
    -- (or unambiguous platform + bill_number) identifies a single estimate.
    UPDATE public.client_purchases cp
    SET estimate_id = matched.id
    FROM (
        SELECT
            cp_inner.id AS purchase_id,
            (ARRAY_AGG(e.id ORDER BY e.created_at DESC))[1] AS id,
            COUNT(*) AS match_count
        FROM public.client_purchases cp_inner
        JOIN public.estimates e
          ON e.platform = cp_inner.platform
         AND e.bill_number::TEXT = cp_inner.bill_number
         AND (cp_inner.bill_date IS NULL OR e.bill_date = cp_inner.bill_date)
         AND (cp_inner.client_id IS NULL OR e.client_id IS NULL OR e.client_id = cp_inner.client_id)
        WHERE cp_inner.estimate_id IS NULL
        GROUP BY cp_inner.id
    ) AS matched
    WHERE cp.id = matched.purchase_id
      AND matched.match_count = 1;
END;
$$;


-- Update BEFORE INSERT trigger on code_finder_enquiry_items to resolve snapshots
-- strictly from the parent enquiry's snapshotted group and prefix.
-- Item-level columns never override the parent enquiry.
CREATE OR REPLACE FUNCTION public.cf8_capture_mapping()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_enquiry_group_id UUID;
    v_enquiry_prefix TEXT;
    v_canonical_base_code TEXT;
    v_prod_has_stock BOOLEAN;
    v_prod_stock NUMERIC(12,2);
BEGIN
    SELECT code_group_id_snapshot, customer_prefix_snapshot
    INTO v_enquiry_group_id, v_enquiry_prefix
    FROM public.code_finder_enquiries
    WHERE id = NEW.enquiry_id;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Parent enquiry not found for enquiry item.';
    END IF;

    -- Unconditionally inherit group and prefix from the parent enquiry
    NEW.code_group_id_snapshot := v_enquiry_group_id;
    NEW.customer_prefix_snapshot := v_enquiry_prefix;

    -- Normalize base code formatting
    NEW.alternative_code_snapshot := UPPER(
        REGEXP_REPLACE(BTRIM(COALESCE(NEW.alternative_code_snapshot, '')), '\s+', ' ', 'g')
    );

    NEW.mapping_id_snapshot := NULL;
    NEW.product_id_snapshot := NULL;
    NEW.product_code_snapshot := NULL;
    NEW.mapping_revision_at := NULL;
    NEW.live_stock_snapshot := NULL;

    IF NEW.code_group_id_snapshot IS NOT NULL THEN
        SELECT
            m.id,
            m.alternative_code,
            p.id,
            p.product_code,
            m.updated_at,
            p.has_stock,
            p.stock
        INTO
            NEW.mapping_id_snapshot,
            v_canonical_base_code,
            NEW.product_id_snapshot,
            NEW.product_code_snapshot,
            NEW.mapping_revision_at,
            v_prod_has_stock,
            v_prod_stock
        FROM public.laminea_product_codes m
        JOIN public.products p ON p.id = m.product_id
        WHERE m.group_id = NEW.code_group_id_snapshot
          AND public.normalize_alternative_code(m.alternative_code)
              = public.normalize_alternative_code(NEW.alternative_code_snapshot)
          AND m.is_active IS TRUE
          AND p.in_laminea IS TRUE
        LIMIT 1;

        IF v_canonical_base_code IS NOT NULL THEN
            NEW.alternative_code_snapshot := v_canonical_base_code;
        END IF;

        IF NEW.product_id_snapshot IS NOT NULL AND v_prod_has_stock IS TRUE THEN
            NEW.live_stock_snapshot := COALESCE(v_prod_stock, 0);
        END IF;
    END IF;

    -- Compute the immutable staff-visible prefixed code snapshot (e.g. NJ01SMT)
    IF NEW.customer_prefix_snapshot IS NOT NULL AND BTRIM(NEW.customer_prefix_snapshot) <> '' THEN
        NEW.prefixed_code_snapshot :=
            public.normalize_customer_prefix(NEW.customer_prefix_snapshot)
            || public.normalize_alternative_code(NEW.alternative_code_snapshot);
    ELSE
        NEW.prefixed_code_snapshot := NEW.alternative_code_snapshot;
    END IF;

    RETURN NEW;
END;
$$;

REVOKE ALL ON FUNCTION public.cf8_capture_mapping() FROM PUBLIC, anon, authenticated;

DO $cf20$
DECLARE t record;
BEGIN
    FOR t IN SELECT tgname FROM pg_catalog.pg_trigger
        WHERE tgrelid = 'public.code_finder_enquiry_items'::regclass
          AND tgfoid = 'public.cf8_capture_mapping()'::regprocedure
          AND NOT tgisinternal
    LOOP
        EXECUTE format('DROP TRIGGER %I ON public.code_finder_enquiry_items', t.tgname);
    END LOOP;
END;
$cf20$;
CREATE TRIGGER cf8_capture_mapping BEFORE INSERT ON public.code_finder_enquiry_items
FOR EACH ROW EXECUTE FUNCTION public.cf8_capture_mapping();



-- =============================================================================
-- 9. ATOMIC ENQUIRY CREATION WITH SERVER-RESOLVED GROUP & PREFIX SNAPSHOTS
-- =============================================================================

CREATE OR REPLACE FUNCTION public.create_code_finder_enquiry(
    p_user_id UUID,
    p_items JSONB,
    p_client_note TEXT DEFAULT NULL,
    p_checked_at TIMESTAMPTZ DEFAULT NOW(),
    p_idempotency_key TEXT DEFAULT NULL,
    p_ordered_by TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_auth_uid UUID := auth.uid();
    v_jwt_role TEXT := COALESCE(current_setting('request.jwt.claims', true)::jsonb ->> 'role', '');
    v_cf_user RECORD;
    v_group RECORD;
    v_enquiry_id UUID;
    v_enquiry_number BIGINT;
    v_existing RECORD;
    v_existing_items_sig JSONB;
    v_incoming_items_sig JSONB;
    v_item JSONB;
    v_code TEXT;
    v_quantity NUMERIC(12,2);
    v_checked_at TIMESTAMPTZ;
    v_idempotency_key TEXT;
    v_request JSONB;
BEGIN
    PERFORM public.cf20_take_mutation_lock();
    ---------------------------------------------------------------------------
    -- 1. Validate caller & resolve customer's trusted group and prefix
    --    - Never fall back to current_user inside SECURITY DEFINER.
    ---------------------------------------------------------------------------
    IF v_auth_uid IS NOT NULL THEN
        SELECT id, code_group_id, normalized_prefix
        INTO v_cf_user
        FROM public.code_finder_users
        WHERE auth_user_id = v_auth_uid
          AND is_active = TRUE
          AND must_change_password = FALSE;

        IF NOT FOUND THEN
            RAISE EXCEPTION 'Code Finder user is inactive or does not exist.';
        END IF;

        IF p_user_id IS NOT NULL AND p_user_id <> v_cf_user.id THEN
            RAISE EXCEPTION 'Cannot override authenticated customer identity.';
        END IF;
    ELSIF v_jwt_role = 'service_role' THEN
        IF p_user_id IS NULL THEN
            RAISE EXCEPTION 'Code Finder user ID is required.';
        END IF;

        SELECT id, code_group_id, normalized_prefix
        INTO v_cf_user
        FROM public.code_finder_users
        WHERE id = p_user_id
          AND is_active = TRUE
          AND must_change_password = FALSE;

        IF NOT FOUND THEN
            RAISE EXCEPTION 'Code Finder user is inactive or does not exist.';
        END IF;
    ELSE
        RAISE EXCEPTION 'Authentication required.';
    END IF;

    ---------------------------------------------------------------------------
    -- 2. Validate idempotency key & enquiry metadata
    ---------------------------------------------------------------------------
    v_idempotency_key := NULLIF(BTRIM(p_idempotency_key), '');

    IF v_idempotency_key IS NULL THEN
        RAISE EXCEPTION 'Idempotency key is required.';
    END IF;

    IF LENGTH(v_idempotency_key) NOT BETWEEN 8 AND 100 THEN
        RAISE EXCEPTION 'Idempotency key must contain between 8 and 100 characters.';
    END IF;

    IF p_client_note IS NOT NULL AND LENGTH(p_client_note) > 2000 THEN
        RAISE EXCEPTION 'Client note cannot exceed 2000 characters.';
    END IF;

    IF p_ordered_by IS NOT NULL AND LENGTH(BTRIM(p_ordered_by)) > 100 THEN
        RAISE EXCEPTION 'Ordered by cannot exceed 100 characters.';
    END IF;

    IF p_items IS NULL OR jsonb_typeof(p_items) IS DISTINCT FROM 'array' THEN
        RAISE EXCEPTION 'Items must be provided as a JSON array.';
    END IF;

    IF jsonb_array_length(p_items) = 0 THEN
        RAISE EXCEPTION 'At least one enquiry item is required.';
    END IF;

    IF jsonb_array_length(p_items) > 25 THEN
        RAISE EXCEPTION 'Maximum 25 items are allowed per enquiry.';
    END IF;

    v_checked_at := COALESCE(p_checked_at, NOW());

    ---------------------------------------------------------------------------
    -- 3. Validate every item
    ---------------------------------------------------------------------------
    FOR v_item IN
        SELECT value
        FROM jsonb_array_elements(p_items)
    LOOP
        IF jsonb_typeof(v_item) IS DISTINCT FROM 'object' THEN
            RAISE EXCEPTION 'Every enquiry item must be a JSON object.';
        END IF;

        v_code := NULLIF(
            BTRIM(COALESCE(v_item ->> 'alternative_code_snapshot', v_item ->> 'code')),
            ''
        );

        IF v_code IS NULL OR public.normalize_alternative_code(v_code) = '' THEN
            RAISE EXCEPTION 'Alternative code is required for every item.';
        END IF;

        IF LENGTH(v_code) > 100 THEN
            RAISE EXCEPTION 'Alternative code cannot exceed 100 characters.';
        END IF;

        BEGIN
            v_quantity := (COALESCE(v_item ->> 'requested_quantity', v_item ->> 'quantity'))::NUMERIC(12,2);
        EXCEPTION
            WHEN invalid_text_representation OR numeric_value_out_of_range THEN
                RAISE EXCEPTION 'Invalid requested quantity for alternative code %.', v_code;
        END;

        IF v_quantity IS NULL
           OR v_quantity IN ('NaN'::NUMERIC, 'Infinity'::NUMERIC, '-Infinity'::NUMERIC)
           OR v_quantity <= 0 THEN
            RAISE EXCEPTION 'Requested quantity must be greater than zero for alternative code %.', v_code;
        END IF;
    END LOOP;

    -- Prevent duplicate normalized codes inside the same enquiry payload
    IF EXISTS (
        SELECT 1
        FROM jsonb_array_elements(p_items) AS item(value)
        GROUP BY public.normalize_alternative_code(
            COALESCE(item.value ->> 'alternative_code_snapshot', item.value ->> 'code')
        )
        HAVING COUNT(*) > 1
    ) THEN
        RAISE EXCEPTION 'Duplicate alternative codes were found in the enquiry.';
    END IF;

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'code', public.normalize_alternative_code(COALESCE(x.value->>'alternative_code_snapshot', x.value->>'code')),
        'qty', (COALESCE(x.value->>'requested_quantity', x.value->>'quantity'))::numeric(12,2)
    ) ORDER BY public.normalize_alternative_code(COALESCE(x.value->>'alternative_code_snapshot', x.value->>'code'))), '[]'::jsonb)
    INTO v_incoming_items_sig FROM jsonb_array_elements(p_items) AS x(value);
    v_request := jsonb_build_object('items', v_incoming_items_sig,
        'client_note', NULLIF(BTRIM(p_client_note), ''), 'ordered_by', NULLIF(BTRIM(p_ordered_by), ''));

    SELECT id, enquiry_number, client_note, ordered_by, cf20_request_payload
    INTO v_existing FROM public.code_finder_enquiries
    WHERE code_finder_user_id = v_cf_user.id AND idempotency_key = v_idempotency_key;
    IF FOUND THEN
        IF v_existing.cf20_request_payload IS NOT NULL THEN
            IF v_existing.cf20_request_payload IS DISTINCT FROM v_request THEN
                RAISE EXCEPTION 'Idempotency key has already been used with a different enquiry payload.';
            END IF;
        ELSE
            -- Legacy requests have no stored intent: compare original item quantities/codes.
            SELECT COALESCE(jsonb_agg(jsonb_build_object(
                'code', public.normalize_alternative_code(cei.alternative_code_snapshot),
                'qty', cei.requested_quantity::numeric(12,2)
            ) ORDER BY public.normalize_alternative_code(cei.alternative_code_snapshot)), '[]'::jsonb)
            INTO v_existing_items_sig FROM public.code_finder_enquiry_items cei WHERE cei.enquiry_id = v_existing.id;
            IF v_existing_items_sig IS DISTINCT FROM v_incoming_items_sig
               OR v_existing.client_note IS DISTINCT FROM NULLIF(BTRIM(p_client_note), '')
               OR v_existing.ordered_by IS DISTINCT FROM NULLIF(BTRIM(p_ordered_by), '') THEN
                RAISE EXCEPTION 'Idempotency key has already been used with a different enquiry payload.';
            END IF;
        END IF;
        RETURN jsonb_build_object('success',true,'enquiry_id',v_existing.id,
            'enquiry_number',v_existing.enquiry_number,'duplicate',true);
    END IF;

    IF v_cf_user.code_group_id IS NULL OR v_cf_user.normalized_prefix IS NULL THEN
        RAISE EXCEPTION 'Customer account is not assigned an alternative-code group and prefix.';
    END IF;

    SELECT id, name, is_active
    INTO v_group
    FROM public.laminea_code_groups
    WHERE id = v_cf_user.code_group_id;

    IF NOT FOUND OR v_group.is_active IS DISTINCT FROM TRUE THEN
        RAISE EXCEPTION 'Assigned alternative-code group is unavailable or inactive.';
    END IF;

    ---------------------------------------------------------------------------
    -- 4. Insert enquiry header with server-resolved group & prefix snapshots
    ---------------------------------------------------------------------------
    INSERT INTO public.code_finder_enquiries (
        code_finder_user_id,
        status,
        client_note,
        checked_at,
        idempotency_key,
        ordered_by,
        code_group_id_snapshot,
        code_group_name_snapshot,
        customer_prefix_snapshot,
        cf20_request_payload
    )
    VALUES (
        v_cf_user.id,
        'NEW',
        NULLIF(BTRIM(p_client_note), ''),
        v_checked_at,
        v_idempotency_key,
        NULLIF(BTRIM(p_ordered_by), ''),
        v_group.id,
        v_group.name,
        v_cf_user.normalized_prefix,
        v_request
    )
    ON CONFLICT (code_finder_user_id, idempotency_key)
    WHERE idempotency_key IS NOT NULL
    DO NOTHING
    RETURNING id, enquiry_number
    INTO v_enquiry_id, v_enquiry_number;

    IF v_enquiry_id IS NULL THEN
        SELECT id, enquiry_number, client_note, ordered_by
        INTO v_existing
        FROM public.code_finder_enquiries
        WHERE code_finder_user_id = v_cf_user.id
          AND idempotency_key = v_idempotency_key;

        IF NOT FOUND THEN
            RAISE EXCEPTION 'Unable to resolve the existing idempotent enquiry.';
        END IF;

        -- Verify that the existing enquiry payload matches the incoming request
        SELECT COALESCE(
            jsonb_agg(
                jsonb_build_object(
                    'code', public.normalize_alternative_code(cei.alternative_code_snapshot),
                    'qty', cei.requested_quantity::NUMERIC(12,2)
                )
                ORDER BY public.normalize_alternative_code(cei.alternative_code_snapshot)
            ),
            '[]'::JSONB
        )
        INTO v_existing_items_sig
        FROM public.code_finder_enquiry_items cei
        WHERE cei.enquiry_id = v_existing.id;

        SELECT COALESCE(
            jsonb_agg(
                jsonb_build_object(
                    'code', public.normalize_alternative_code(COALESCE(item.value ->> 'alternative_code_snapshot', item.value ->> 'code')),
                    'qty', (COALESCE(item.value ->> 'requested_quantity', item.value ->> 'quantity'))::NUMERIC(12,2)
                )
                ORDER BY public.normalize_alternative_code(COALESCE(item.value ->> 'alternative_code_snapshot', item.value ->> 'code'))
            ),
            '[]'::JSONB
        )
        INTO v_incoming_items_sig
        FROM jsonb_array_elements(p_items) AS item(value);

        IF v_existing.client_note IS DISTINCT FROM NULLIF(BTRIM(p_client_note), '')
           OR v_existing.ordered_by IS DISTINCT FROM NULLIF(BTRIM(p_ordered_by), '')
           OR v_existing_items_sig IS DISTINCT FROM v_incoming_items_sig THEN
            RAISE EXCEPTION 'Idempotency key has already been used with a different enquiry payload.';
        END IF;

        RETURN jsonb_build_object(
            'success', TRUE,
            'enquiry_id', v_existing.id,
            'enquiry_number', v_existing.enquiry_number,
            'duplicate', TRUE
        );
    END IF;

    ---------------------------------------------------------------------------
    -- 5. Insert enquiry items, computing availability strictly against
    --    the customer's assigned group on the server (never trusting client status)
    ---------------------------------------------------------------------------
    INSERT INTO public.code_finder_enquiry_items (
        enquiry_id,
        alternative_code_snapshot,
        requested_quantity,
        availability_status,
        live_stock_snapshot,
        checked_at,
        code_group_id_snapshot,
        customer_prefix_snapshot
    )
    SELECT
        v_enquiry_id,
        COALESCE(
            mapping.alternative_code,
            UPPER(REGEXP_REPLACE(BTRIM(COALESCE(item.value ->> 'alternative_code_snapshot', item.value ->> 'code')), '\s+', ' ', 'g'))
        ),
        req.qty,
        CASE
            WHEN mapping.id IS NULL OR product.id IS NULL THEN 'CODE_NOT_FOUND'
            WHEN product.has_stock IS DISTINCT FROM TRUE THEN 'PLEASE_CONFIRM'
            WHEN req.qty > 10 THEN 'PLEASE_CONFIRM'
            WHEN COALESCE(product.stock, 0) >= req.qty THEN 'AVAILABLE'
            ELSE 'PLEASE_CONFIRM'
        END,
        CASE
            WHEN mapping.id IS NOT NULL AND product.id IS NOT NULL AND product.has_stock IS TRUE
                THEN COALESCE(product.stock, 0)
            ELSE NULL
        END,
        v_checked_at,
        v_group.id,
        v_cf_user.normalized_prefix
    FROM jsonb_array_elements(p_items) WITH ORDINALITY AS item(value, ord)
    CROSS JOIN LATERAL (
        SELECT
            (COALESCE(item.value ->> 'requested_quantity', item.value ->> 'quantity'))::NUMERIC(12,2) AS qty,
            public.normalize_alternative_code(
                COALESCE(item.value ->> 'alternative_code_snapshot', item.value ->> 'code')
            ) AS norm_code
    ) AS req
    LEFT JOIN public.laminea_product_codes AS mapping
      ON mapping.group_id = v_group.id
     AND mapping.is_active IS TRUE
     AND public.normalize_alternative_code(mapping.alternative_code) = req.norm_code
    LEFT JOIN public.products AS product
      ON product.id = mapping.product_id
     AND product.in_laminea IS TRUE
    ORDER BY item.ord;

    RETURN jsonb_build_object(
        'success', TRUE,
        'enquiry_id', v_enquiry_id,
        'enquiry_number', v_enquiry_number,
        'duplicate', FALSE
    );
END;
$$;

REVOKE ALL ON FUNCTION public.create_code_finder_enquiry(UUID, JSONB, TEXT, TIMESTAMPTZ, TEXT, TEXT) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.create_code_finder_enquiry(UUID, JSONB, TEXT, TIMESTAMPTZ, TEXT, TEXT) TO service_role;


-- =============================================================================
-- 10. HISTORICAL-GROUP-AWARE recheck_enquiry_stock & resolve_enquiry_items
--     (Always uses the enquiry's snapshotted group & prefix, never current user settings)
-- =============================================================================

CREATE OR REPLACE FUNCTION public.recheck_enquiry_stock(
    p_enquiry_id UUID
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_enquiry_group_id UUID;
BEGIN
    PERFORM public.cf8_require_staff();

    SELECT code_group_id_snapshot
    INTO v_enquiry_group_id
    FROM public.code_finder_enquiries
    WHERE id = p_enquiry_id;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Enquiry not found';
    END IF;

    WITH resolved AS (
        SELECT
            cei.id AS enquiry_item_id,
            lpc.product_id,
            lpc.is_active,
            grp.is_active AS group_is_active,
            p.id AS eligible_product_id,
            p.has_stock,
            p.stock,
            COALESCE(
                accepted_item.proposed_quantity,
                cei.requested_quantity
            ) AS effective_quantity
        FROM public.code_finder_enquiry_items cei
        LEFT JOIN public.laminea_code_groups grp
          ON grp.id = COALESCE(cei.code_group_id_snapshot, v_enquiry_group_id)
        LEFT JOIN public.laminea_product_codes lpc
          ON lpc.group_id = COALESCE(cei.code_group_id_snapshot, v_enquiry_group_id)
         AND public.normalize_alternative_code(lpc.alternative_code)
             = public.normalize_alternative_code(cei.alternative_code_snapshot)
        LEFT JOIN public.products p
          ON p.id = lpc.product_id
         AND p.in_laminea IS TRUE
        LEFT JOIN LATERAL (
            SELECT cpi.proposed_quantity
            FROM public.code_finder_proposals cp
            JOIN public.code_finder_proposal_items cpi
              ON cpi.proposal_id = cp.id
            WHERE cp.enquiry_id = cei.enquiry_id
              AND cpi.enquiry_item_id = cei.id
              AND cp.proposal_type = 'QUANTITY_PROPOSAL'
              AND cp.response = 'ACCEPTED'
              AND cp.superseded_at IS NULL
            ORDER BY cp.revision DESC, cp.submitted_at DESC
            LIMIT 1
        ) accepted_item ON TRUE
        WHERE cei.enquiry_id = p_enquiry_id
    )
    UPDATE public.code_finder_enquiry_items cei
    SET
        availability_status = CASE
            WHEN resolved.product_id IS NULL
              OR resolved.is_active IS DISTINCT FROM TRUE
              OR resolved.group_is_active IS DISTINCT FROM TRUE
              OR resolved.eligible_product_id IS NULL
                THEN 'CODE_NOT_FOUND'
            WHEN resolved.has_stock IS DISTINCT FROM TRUE
                THEN 'PLEASE_CONFIRM'
            WHEN resolved.effective_quantity > 10
                THEN 'PLEASE_CONFIRM'
            WHEN COALESCE(resolved.stock, 0) >= resolved.effective_quantity
                THEN 'AVAILABLE'
            ELSE 'PLEASE_CONFIRM'
        END,
        live_stock_snapshot = CASE
            WHEN resolved.product_id IS NULL
              OR resolved.is_active IS DISTINCT FROM TRUE
              OR resolved.group_is_active IS DISTINCT FROM TRUE
              OR resolved.eligible_product_id IS NULL
              OR resolved.has_stock IS DISTINCT FROM TRUE
                THEN NULL
            ELSE COALESCE(resolved.stock, 0)
        END,
        checked_at = NOW()
    FROM resolved
    WHERE cei.id = resolved.enquiry_item_id;
END;
$$;

REVOKE ALL ON FUNCTION public.recheck_enquiry_stock(UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.recheck_enquiry_stock(UUID) TO authenticated;


CREATE OR REPLACE FUNCTION public.resolve_enquiry_items(
    p_enquiry_id UUID
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_enquiry RECORD;
    v_result JSONB;
BEGIN
    PERFORM public.cf8_require_staff();

    SELECT id, code_group_id_snapshot, code_group_name_snapshot, customer_prefix_snapshot
    INTO v_enquiry
    FROM public.code_finder_enquiries
    WHERE id = p_enquiry_id;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Enquiry not found';
    END IF;

    SELECT COALESCE(
        jsonb_agg(
            jsonb_build_object(
                'enquiry_item_id',
                    cei.id,
                'mapping_id_snapshot',
                    cei.mapping_id_snapshot,
                'current_mapping_id',
                    lpc.id,
                'code_group_id_snapshot',
                    COALESCE(cei.code_group_id_snapshot, v_enquiry.code_group_id_snapshot),
                'code_group_name_snapshot',
                    v_enquiry.code_group_name_snapshot,
                'current_code_group_name',
                    grp.name,
                'customer_prefix_snapshot',
                    COALESCE(cei.customer_prefix_snapshot, v_enquiry.customer_prefix_snapshot),
                'base_alternative_code_snapshot',
                    cei.alternative_code_snapshot,
                'alternative_code_snapshot',
                    cei.alternative_code_snapshot,
                'prefixed_code_snapshot',
                    COALESCE(
                        cei.prefixed_code_snapshot,
                        CASE
                            WHEN COALESCE(cei.customer_prefix_snapshot, v_enquiry.customer_prefix_snapshot) IS NOT NULL
                                THEN COALESCE(cei.customer_prefix_snapshot, v_enquiry.customer_prefix_snapshot)
                                     || public.normalize_alternative_code(cei.alternative_code_snapshot)
                            ELSE cei.alternative_code_snapshot
                        END
                    ),
                'requested_quantity',
                    cei.requested_quantity,
                'agreed_quantity',
                    COALESCE(
                        accepted_item.proposed_quantity,
                        cei.requested_quantity
                    ),
                'product_id_snapshot',
                    cei.product_id_snapshot,
                'current_product_id',
                    lpc.product_id,
                'current_product_name',
                    p.product_name,
                'current_product_code',
                    p.product_code,
                'current_length',
                    p.length,
                'current_width',
                    p.width,
                'current_unit',
                    p.unit,
                'current_has_stock',
                    p.has_stock,
                'current_stock',
                    p.stock,
                'current_rate',
                    p.rate_laminea,
                'current_calculation_type',
                    p.calculation_type,
                'is_mapped',
                    (
                        lpc.product_id IS NOT NULL
                        AND p.id IS NOT NULL
                    ),
                'is_reassigned',
                    (
                        cei.product_id_snapshot IS NOT NULL
                        AND lpc.product_id IS NOT NULL
                        AND cei.product_id_snapshot <> lpc.product_id
                    ),
                'is_disabled',
                    (
                        (lpc.id IS NOT NULL AND lpc.is_active IS FALSE)
                        OR (grp.id IS NOT NULL AND grp.is_active IS FALSE)
                    ),
                'was_not_found',
                    cei.availability_status = 'CODE_NOT_FOUND'
            )
            ORDER BY cei.created_at
        ),
        '[]'::JSONB
    )
    INTO v_result
    FROM public.code_finder_enquiry_items cei
    LEFT JOIN public.laminea_code_groups grp
      ON grp.id = COALESCE(cei.code_group_id_snapshot, v_enquiry.code_group_id_snapshot)
    LEFT JOIN public.laminea_product_codes lpc
      ON lpc.group_id = COALESCE(cei.code_group_id_snapshot, v_enquiry.code_group_id_snapshot)
     AND public.normalize_alternative_code(lpc.alternative_code)
         = public.normalize_alternative_code(cei.alternative_code_snapshot)
    LEFT JOIN public.products p
      ON p.id = lpc.product_id
     AND p.in_laminea IS TRUE
    LEFT JOIN LATERAL (
        SELECT cpi.proposed_quantity
        FROM public.code_finder_proposals cp
        JOIN public.code_finder_proposal_items cpi
          ON cpi.proposal_id = cp.id
        WHERE cp.enquiry_id = cei.enquiry_id
          AND cpi.enquiry_item_id = cei.id
          AND cp.proposal_type = 'QUANTITY_PROPOSAL'
          AND cp.response = 'ACCEPTED'
          AND cp.superseded_at IS NULL
        ORDER BY cp.revision DESC, cp.submitted_at DESC
        LIMIT 1
    ) accepted_item ON TRUE
    WHERE cei.enquiry_id = p_enquiry_id;

    RETURN v_result;
END;
$$;

REVOKE ALL ON FUNCTION public.resolve_enquiry_items(UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.resolve_enquiry_items(UUID) TO authenticated;


-- =============================================================================
-- 11. Group & Prefix Aware process_estimate_atomic + create_estimate_from_enquiry
-- =============================================================================

CREATE OR REPLACE FUNCTION public.process_estimate_atomic(
    p_action TEXT,
    p_estimate_id UUID,
    p_idempotency_key UUID,
    p_platform TEXT,
    p_doc_type TEXT,
    p_bill_number INTEGER DEFAULT NULL,
    p_bill_date TEXT DEFAULT NULL,
    p_client_id UUID DEFAULT NULL,
    p_client_name TEXT DEFAULT NULL,
    p_client_mobile TEXT DEFAULT NULL,
    p_prepared_by TEXT DEFAULT NULL,
    p_order_by TEXT DEFAULT NULL,
    p_site_name TEXT DEFAULT NULL,
    p_totals JSONB DEFAULT NULL,
    p_items JSONB DEFAULT NULL,
    p_previous_balance NUMERIC DEFAULT 0
) RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_est_id UUID;
    v_bill_num INTEGER;
    v_old_doc_type TEXT;

    v_item JSONB;
    v_item_id UUID;
    v_new_item JSONB;
    v_old_items JSONB := '[]'::JSONB;
    v_new_items JSONB := '[]'::JSONB;
    v_old_match JSONB;
    v_mapping_unchanged BOOLEAN;
    v_match_count INTEGER;
    v_idx INTEGER := 1;

    v_input_pid UUID;
    v_pid UUID;
    v_product_name TEXT;
    v_platform_enabled BOOLEAN;
    v_has_stock BOOLEAN;
    v_alt_code TEXT;
    v_base_alt_code TEXT;
    v_customer_prefix TEXT;
    v_mapping_id UUID;
    v_code_group_id UUID;
    v_lookup_norm_code TEXT;
    v_actual_code TEXT;
    v_calc_type TEXT;
    v_unit TEXT;
    v_remark TEXT;

    v_length NUMERIC;
    v_width NUMERIC;
    v_eff_l NUMERIC;
    v_eff_w NUMERIC;
    v_nos NUMERIC;
    v_quantity NUMERIC;
    v_rate NUMERIC;
    v_discount NUMERIC;
    v_amount NUMERIC;
    v_expected_quantity NUMERIC;
    v_expected_amount NUMERIC;
    v_qty NUMERIC;

    v_total_nos NUMERIC;
    v_total_quantity NUMERIC;
    v_sub_total NUMERIC;
    v_gst_percent NUMERIC;
    v_gst_amount NUMERIC;
    v_grand_total NUMERIC;

    v_calc_total_nos NUMERIC := 0;
    v_calc_total_qty NUMERIC := 0;
    v_calc_sub_total NUMERIC := 0;
    v_expected_gst_amount NUMERIC;
    v_expected_grand_total NUMERIC;

    v_old_effect NUMERIC;
    v_new_effect NUMERIC;
    v_delta NUMERIC;
    v_product_ids UUID[];
    v_history_type TEXT;
    v_rec RECORD;
    v_request JSONB;
    v_saved_request JSONB;
BEGIN
    IF public.is_active_staff() IS DISTINCT FROM TRUE THEN
        RAISE EXCEPTION 'Unauthorized: active staff session required.';
    END IF;
    PERFORM public.cf20_take_mutation_lock();

    p_action := UPPER(BTRIM(COALESCE(p_action, '')));
    p_platform := LOWER(BTRIM(COALESCE(p_platform, '')));
    p_doc_type := UPPER(BTRIM(COALESCE(p_doc_type, '')));

    IF p_action NOT IN ('SAVE', 'DELETE', 'REVERT') THEN
        RAISE EXCEPTION 'Invalid action: %', p_action;
    END IF;

    IF p_platform NOT IN ('ccai', 'dc', 'laminea', 'phs') THEN
        RAISE EXCEPTION 'Invalid platform: %', p_platform;
    END IF;

    IF p_action = 'SAVE' AND p_doc_type NOT IN ('ESTIMATE', 'QUOTATION', 'RETURN') THEN
        RAISE EXCEPTION 'Invalid document type for SAVE: %', p_doc_type;
    END IF;

    IF p_action = 'SAVE' AND p_estimate_id IS NULL THEN
        IF jsonb_typeof(p_items) IS DISTINCT FROM 'array' THEN
            RAISE EXCEPTION 'SAVE requires an items array';
        END IF;
        v_request := public.cf20_estimate_request(p_platform,p_doc_type,p_bill_date,p_client_id,
            p_client_name,p_client_mobile,p_prepared_by,p_order_by,p_site_name,p_totals,p_items,p_previous_balance);
        IF p_idempotency_key IS NULL THEN
            RAISE EXCEPTION 'Idempotency key is required when creating a document.';
        END IF;

        PERFORM pg_catalog.pg_advisory_xact_lock(
            pg_catalog.hashtextextended(p_idempotency_key::TEXT, 0)
        );

        SELECT e.id, e.bill_number, e.cf20_request_payload
        INTO v_est_id, v_bill_num, v_saved_request
        FROM public.estimates e
        WHERE e.idempotency_key = p_idempotency_key
          AND e.platform = p_platform
        LIMIT 1;

        IF FOUND THEN
            IF v_saved_request IS NULL THEN
                RAISE EXCEPTION 'Legacy document retry has no stored request; review the existing document instead of creating another';
            END IF;
            IF v_saved_request IS DISTINCT FROM v_request THEN
                RAISE EXCEPTION 'Idempotency key already belongs to a different document request';
            END IF;
            RETURN jsonb_build_object(
                'success', TRUE,
                'estimate_id', v_est_id,
                'bill_number', v_bill_num,
                'message', 'Already processed'
            );
        END IF;
    END IF;

    -- =========================================================================
    -- REVERT: ESTIMATE -> QUOTATION
    -- =========================================================================
    IF p_action = 'REVERT' THEN
        IF p_estimate_id IS NULL THEN
            RAISE EXCEPTION 'Estimate ID is required for REVERT.';
        END IF;

        SELECT e.type, e.bill_number, e.site_name
        INTO v_old_doc_type, v_bill_num, p_site_name
        FROM public.estimates e
        WHERE e.id = p_estimate_id
          AND e.platform = p_platform
        FOR UPDATE;

        IF NOT FOUND THEN
            RAISE EXCEPTION 'Estimate not found on this platform.';
        END IF;

        IF v_old_doc_type = 'QUOTATION' THEN
            RETURN jsonb_build_object('success', TRUE, 'message', 'Already a quotation');
        END IF;

        IF v_old_doc_type <> 'ESTIMATE' THEN
            RAISE EXCEPTION 'Only an ESTIMATE can be reverted to QUOTATION.';
        END IF;

        v_product_ids := ARRAY(
            SELECT DISTINCT ei.product_id
            FROM public.estimate_items ei
            WHERE ei.estimate_id = p_estimate_id
               AND ei.product_id IS NOT NULL
            ORDER BY ei.product_id
        );

        IF COALESCE(array_length(v_product_ids, 1), 0) > 0 THEN
            FOR v_rec IN
                SELECT p.id, COALESCE(p.stock, 0) AS stock
                FROM public.products p
                WHERE p.id = ANY(v_product_ids)
                  AND p.has_stock = TRUE
                ORDER BY p.id
                FOR NO KEY UPDATE
            LOOP
                SELECT COALESCE(SUM(
                    CASE
                        WHEN ei.calculation_type_snapshot IN ('SQFT', 'INCH', 'FEET')
                            THEN COALESCE(ei.nos, 0)
                        ELSE COALESCE(ei.quantity, 0)
                    END
                ), 0)
                INTO v_delta
                FROM public.estimate_items ei
                WHERE ei.estimate_id = p_estimate_id
                  AND ei.product_id = v_rec.id;

                IF v_delta > 0 THEN
                    UPDATE public.products
                    SET stock = COALESCE(stock, 0) + v_delta
                    WHERE id = v_rec.id;

                    INSERT INTO public.stock_history (
                        platform, product_id, change_type, quantity_changed,
                        estimate_id, bill_number, site_name, alternative_code
                    )
                    SELECT
                        p_platform,
                        v_rec.id,
                        'REVERT_TO_QUOTATION',
                        SUM(CASE
                            WHEN ei.calculation_type_snapshot IN ('SQFT', 'INCH', 'FEET')
                                THEN COALESCE(ei.nos, 0)
                            ELSE COALESCE(ei.quantity, 0)
                        END),
                        p_estimate_id,
                        v_bill_num::TEXT,
                        p_site_name,
                        NULLIF(public.normalize_laminea_code(ei.alternative_code_snapshot), '')
                    FROM public.estimate_items ei
                    WHERE ei.estimate_id = p_estimate_id
                      AND ei.product_id = v_rec.id
                    GROUP BY NULLIF(public.normalize_laminea_code(ei.alternative_code_snapshot), '')
                    HAVING SUM(CASE
                        WHEN ei.calculation_type_snapshot IN ('SQFT', 'INCH', 'FEET')
                            THEN COALESCE(ei.nos, 0)
                        ELSE COALESCE(ei.quantity, 0)
                    END) <> 0;
                END IF;
            END LOOP;
        END IF;

        DELETE FROM public.client_purchases
        WHERE platform = p_platform
          AND estimate_id = p_estimate_id;

        UPDATE public.estimates
        SET type = 'QUOTATION',
            is_archived = FALSE,
            updated_at = NOW()
        WHERE id = p_estimate_id;

        RETURN jsonb_build_object('success', TRUE, 'message', 'Reverted to quotation successfully');
    END IF;

    -- =========================================================================
    -- DELETE
    -- =========================================================================
    IF p_action = 'DELETE' THEN
        IF p_estimate_id IS NULL THEN
            RAISE EXCEPTION 'Estimate ID is required for DELETE.';
        END IF;

        SELECT e.type, e.bill_number, e.site_name
        INTO v_old_doc_type, v_bill_num, p_site_name
        FROM public.estimates e
        WHERE e.id = p_estimate_id
          AND e.platform = p_platform
        FOR UPDATE;

        IF NOT FOUND THEN
            RAISE EXCEPTION 'Estimate not found on this platform.';
        END IF;

        IF v_old_doc_type IN ('DELETED_ESTIMATE', 'DELETED_RETURN') THEN
            RETURN jsonb_build_object('success', TRUE, 'message', 'Already deleted');
        END IF;

        IF v_old_doc_type = 'QUOTATION' THEN
            DELETE FROM public.client_purchases
            WHERE platform = p_platform
              AND estimate_id = p_estimate_id;

            DELETE FROM public.estimates
            WHERE id = p_estimate_id;

            RETURN jsonb_build_object('success', TRUE, 'message', 'Quotation deleted successfully');
        END IF;

        IF v_old_doc_type NOT IN ('ESTIMATE', 'RETURN') THEN
            RAISE EXCEPTION 'Unsupported document state for DELETE: %', v_old_doc_type;
        END IF;

        v_product_ids := ARRAY(
            SELECT DISTINCT ei.product_id
            FROM public.estimate_items ei
            WHERE ei.estimate_id = p_estimate_id
              AND ei.product_id IS NOT NULL
            ORDER BY ei.product_id
        );

        IF COALESCE(array_length(v_product_ids, 1), 0) > 0 THEN
            FOR v_rec IN
                SELECT p.id, COALESCE(p.stock, 0) AS stock
                FROM public.products p
                WHERE p.id = ANY(v_product_ids)
                  AND p.has_stock = TRUE
                ORDER BY p.id
                FOR NO KEY UPDATE
            LOOP
                SELECT COALESCE(SUM(
                    CASE
                        WHEN ei.calculation_type_snapshot IN ('SQFT', 'INCH', 'FEET')
                            THEN COALESCE(ei.nos, 0)
                        ELSE COALESCE(ei.quantity, 0)
                    END
                ), 0)
                INTO v_qty
                FROM public.estimate_items ei
                WHERE ei.estimate_id = p_estimate_id
                  AND ei.product_id = v_rec.id;

                IF v_qty > 0 THEN
                    v_delta := CASE
                        WHEN v_old_doc_type = 'ESTIMATE' THEN v_qty
                        ELSE -v_qty
                    END;


                    UPDATE public.products
                    SET stock = COALESCE(stock, 0) + v_delta
                    WHERE id = v_rec.id;

                    v_history_type := CASE
                        WHEN v_old_doc_type = 'ESTIMATE' THEN 'ESTIMATE_DELETED_RESTORE'
                        ELSE 'RETURN_DELETED_DEDUCT'
                    END;

                    INSERT INTO public.stock_history (
                        platform, product_id, change_type, quantity_changed,
                        estimate_id, bill_number, site_name, alternative_code
                    )
                    SELECT
                        p_platform,
                        v_rec.id,
                        v_history_type,
                        SUM(CASE
                            WHEN ei.calculation_type_snapshot IN ('SQFT', 'INCH', 'FEET')
                                THEN COALESCE(ei.nos, 0)
                            ELSE COALESCE(ei.quantity, 0)
                        END) * CASE WHEN v_old_doc_type = 'ESTIMATE' THEN 1 ELSE -1 END,
                        p_estimate_id,
                        v_bill_num::TEXT,
                        p_site_name,
                        NULLIF(public.normalize_laminea_code(ei.alternative_code_snapshot), '')
                    FROM public.estimate_items ei
                    WHERE ei.estimate_id = p_estimate_id
                      AND ei.product_id = v_rec.id
                    GROUP BY NULLIF(public.normalize_laminea_code(ei.alternative_code_snapshot), '')
                    HAVING SUM(CASE
                        WHEN ei.calculation_type_snapshot IN ('SQFT', 'INCH', 'FEET')
                            THEN COALESCE(ei.nos, 0)
                        ELSE COALESCE(ei.quantity, 0)
                    END) <> 0;
                END IF;
            END LOOP;
        END IF;

        UPDATE public.estimates
        SET type = CASE
                WHEN v_old_doc_type = 'ESTIMATE' THEN 'DELETED_ESTIMATE'
                ELSE 'DELETED_RETURN'
            END,
            is_archived = TRUE,
            updated_at = NOW()
        WHERE id = p_estimate_id;

        UPDATE public.client_purchases
        SET is_archived = TRUE
        WHERE platform = p_platform
          AND estimate_id = p_estimate_id;

        RETURN jsonb_build_object('success', TRUE, 'message', 'Deleted successfully');
    END IF;

    -- =========================================================================
    -- SAVE: validate items, then CREATE or UPDATE
    -- =========================================================================
    IF jsonb_typeof(p_items) IS DISTINCT FROM 'array' THEN
        RAISE EXCEPTION 'SAVE requires items to be a JSON array.';
    END IF;

    IF jsonb_array_length(p_items) = 0 THEN
        RAISE EXCEPTION 'SAVE requires at least one item.';
    END IF;

    IF jsonb_typeof(p_totals) IS DISTINCT FROM 'object' THEN
        RAISE EXCEPTION 'SAVE requires a totals JSON object.';
    END IF;

    v_total_nos := COALESCE(NULLIF(BTRIM(p_totals->>'total_nos'), '')::NUMERIC, 0);
    v_total_quantity := COALESCE(NULLIF(BTRIM(p_totals->>'total_quantity'), '')::NUMERIC, 0);
    v_sub_total := COALESCE(NULLIF(BTRIM(p_totals->>'sub_total'), '')::NUMERIC, 0);
    v_gst_percent := COALESCE(NULLIF(BTRIM(p_totals->>'gst_percent'), '')::NUMERIC, 0);
    v_gst_amount := COALESCE(NULLIF(BTRIM(p_totals->>'gst_amount'), '')::NUMERIC, 0);
    v_grand_total := COALESCE(NULLIF(BTRIM(p_totals->>'grand_total'), '')::NUMERIC, 0);

    IF p_bill_date IS NULL OR BTRIM(p_bill_date) = '' THEN
        RAISE EXCEPTION 'Bill date is required for SAVE.';
    END IF;

    -- Explicitly reject NaN / Infinity in header totals and previous balance
    IF v_total_nos IN ('NaN'::NUMERIC, 'Infinity'::NUMERIC, '-Infinity'::NUMERIC)
       OR v_total_quantity IN ('NaN'::NUMERIC, 'Infinity'::NUMERIC, '-Infinity'::NUMERIC)
       OR v_sub_total IN ('NaN'::NUMERIC, 'Infinity'::NUMERIC, '-Infinity'::NUMERIC)
       OR v_gst_percent IN ('NaN'::NUMERIC, 'Infinity'::NUMERIC, '-Infinity'::NUMERIC)
       OR v_gst_amount IN ('NaN'::NUMERIC, 'Infinity'::NUMERIC, '-Infinity'::NUMERIC)
       OR v_grand_total IN ('NaN'::NUMERIC, 'Infinity'::NUMERIC, '-Infinity'::NUMERIC)
       OR (p_previous_balance IS NOT NULL AND p_previous_balance IN ('NaN'::NUMERIC, 'Infinity'::NUMERIC, '-Infinity'::NUMERIC)) THEN
        RAISE EXCEPTION 'Document totals and balances must be finite numbers.';
    END IF;

    IF v_total_nos < 0 OR v_total_quantity < 0 OR v_sub_total < 0
       OR v_gst_percent < 0 OR v_gst_amount < 0 OR v_grand_total < 0 THEN
        RAISE EXCEPTION 'Document totals cannot be negative.';
    END IF;

    IF v_gst_percent > 100 THEN
        RAISE EXCEPTION 'GST percentage cannot exceed 100.';
    END IF;

    IF p_client_id IS NOT NULL AND NOT EXISTS (
        SELECT 1
        FROM public.clients c
        WHERE c.id = p_client_id
          AND c.platform = p_platform
    ) THEN
        RAISE EXCEPTION 'Client does not belong to this platform.';
    END IF;

    IF p_estimate_id IS NOT NULL THEN
        v_est_id := p_estimate_id;

        SELECT e.type, e.bill_number
        INTO v_old_doc_type, v_bill_num
        FROM public.estimates e
        WHERE e.id = v_est_id
          AND e.platform = p_platform
        FOR UPDATE;

        IF NOT FOUND THEN
            RAISE EXCEPTION 'Estimate not found on this platform.';
        END IF;

        IF v_old_doc_type IN ('DELETED_ESTIMATE', 'DELETED_RETURN') THEN
            RAISE EXCEPTION 'Deleted documents cannot be edited.';
        END IF;

        IF v_old_doc_type NOT IN ('ESTIMATE', 'QUOTATION', 'RETURN') THEN
            RAISE EXCEPTION 'Unsupported existing document type: %', v_old_doc_type;
        END IF;

        SELECT COALESCE(
            jsonb_agg(to_jsonb(ei) ORDER BY ei.serial_number),
            '[]'::JSONB
        )
        INTO v_old_items
        FROM public.estimate_items ei
        WHERE ei.estimate_id = v_est_id;
    END IF;

    -- Reject duplicate saved item IDs in p_items
    IF EXISTS (
        SELECT 1
        FROM jsonb_array_elements(p_items) AS item_el(val)
        WHERE NULLIF(BTRIM(COALESCE(item_el.val->>'id', item_el.val->>'estimate_item_id')), '') IS NOT NULL
        GROUP BY NULLIF(BTRIM(COALESCE(item_el.val->>'id', item_el.val->>'estimate_item_id')), '')::UUID
        HAVING COUNT(*) > 1
    ) THEN
        RAISE EXCEPTION 'Duplicate estimate item IDs in save payload.';
    END IF;

    -- Consistent locking strategy before mapping validation and stock mutation:
    -- 1. Lock referenced laminea_product_codes rows in deterministic order (FOR SHARE)
    -- 2. Lock referenced products rows in deterministic order (FOR NO KEY UPDATE)
    IF p_platform = 'laminea' THEN
        PERFORM lpc.id
        FROM public.laminea_product_codes lpc
        WHERE lpc.id IN (
            SELECT DISTINCT NULLIF(BTRIM(item_el.val->>'mapping_id_snapshot'), '')::UUID
            FROM jsonb_array_elements(p_items) AS item_el(val)
            WHERE NULLIF(BTRIM(item_el.val->>'mapping_id_snapshot'), '') IS NOT NULL
        )
        OR public.normalize_alternative_code(lpc.alternative_code) IN (
            SELECT DISTINCT public.normalize_alternative_code(
                COALESCE(NULLIF(BTRIM(item_el.val->>'base_alternative_code_snapshot'), ''), NULLIF(BTRIM(item_el.val->>'alternative_code_snapshot'), ''))
            )
            FROM jsonb_array_elements(p_items) AS item_el(val)
            WHERE COALESCE(NULLIF(BTRIM(item_el.val->>'base_alternative_code_snapshot'), ''), NULLIF(BTRIM(item_el.val->>'alternative_code_snapshot'), '')) IS NOT NULL
        )
        ORDER BY lpc.id
        FOR SHARE OF lpc;
    END IF;

    PERFORM p.id
    FROM public.products p
    WHERE p.id IN (
        SELECT DISTINCT ids.pid
        FROM (
            SELECT NULLIF(BTRIM(item_el.val->>'product_id'), '')::UUID AS pid
            FROM jsonb_array_elements(p_items) AS item_el(val)
            UNION
            SELECT NULLIF(BTRIM(old_el.val->>'product_id'), '')::UUID AS pid
            FROM jsonb_array_elements(v_old_items) AS old_el(val)
            UNION
            SELECT lpc.product_id AS pid
            FROM public.laminea_product_codes lpc
            WHERE p_platform = 'laminea'
              AND (
                  lpc.id IN (
                      SELECT DISTINCT NULLIF(BTRIM(item_el.val->>'mapping_id_snapshot'), '')::UUID
                      FROM jsonb_array_elements(p_items) AS item_el(val)
                      WHERE NULLIF(BTRIM(item_el.val->>'mapping_id_snapshot'), '') IS NOT NULL
                  )
                  OR public.normalize_alternative_code(lpc.alternative_code) IN (
                      SELECT DISTINCT public.normalize_alternative_code(
                          COALESCE(NULLIF(BTRIM(item_el.val->>'base_alternative_code_snapshot'), ''), NULLIF(BTRIM(item_el.val->>'alternative_code_snapshot'), ''))
                      )
                      FROM jsonb_array_elements(p_items) AS item_el(val)
                      WHERE COALESCE(NULLIF(BTRIM(item_el.val->>'base_alternative_code_snapshot'), ''), NULLIF(BTRIM(item_el.val->>'alternative_code_snapshot'), '')) IS NOT NULL
                  )
              )
        ) AS ids
        WHERE ids.pid IS NOT NULL
    )
    ORDER BY p.id
    FOR NO KEY UPDATE OF p;

    FOR v_item IN
        SELECT value FROM jsonb_array_elements(p_items)
    LOOP
        IF jsonb_typeof(v_item) IS DISTINCT FROM 'object' THEN
            RAISE EXCEPTION 'Every estimate item must be a JSON object.';
        END IF;

        v_item_id := NULLIF(BTRIM(COALESCE(v_item->>'id', v_item->>'estimate_item_id')), '')::UUID;
        v_input_pid := NULLIF(BTRIM(v_item->>'product_id'), '')::UUID;
        v_pid := v_input_pid;
        v_has_stock := NULL;
        v_alt_code := NULLIF(BTRIM(v_item->>'alternative_code_snapshot'), '');
        v_base_alt_code := NULLIF(BTRIM(v_item->>'base_alternative_code_snapshot'), '');
        v_customer_prefix := NULLIF(public.normalize_customer_prefix(v_item->>'customer_prefix_snapshot'), '');
        v_mapping_id := NULLIF(BTRIM(v_item->>'mapping_id_snapshot'), '')::UUID;
        v_code_group_id := NULLIF(BTRIM(v_item->>'code_group_id_snapshot'), '')::UUID;
        v_actual_code := NULLIF(BTRIM(v_item->>'actual_code_snapshot'), '');
        v_product_name := NULLIF(BTRIM(v_item->>'product_name_snapshot'), '');
        v_calc_type := UPPER(BTRIM(COALESCE(v_item->>'calculation_type_snapshot', '')));
        v_unit := NULLIF(BTRIM(v_item->>'unit_snapshot'), '');
        v_remark := NULLIF(BTRIM(v_item->>'remark'), '');

        v_length := NULLIF(BTRIM(v_item->>'length_snapshot'), '')::NUMERIC;
        v_width := NULLIF(BTRIM(v_item->>'width_snapshot'), '')::NUMERIC;
        v_nos := COALESCE(NULLIF(BTRIM(v_item->>'nos'), '')::NUMERIC, 0);
        v_quantity := COALESCE(NULLIF(BTRIM(v_item->>'quantity'), '')::NUMERIC, 0);
        v_rate := COALESCE(NULLIF(BTRIM(v_item->>'rate'), '')::NUMERIC, 0);
        v_discount := COALESCE(NULLIF(BTRIM(v_item->>'discount_percent'), '')::NUMERIC, 0);
        v_amount := COALESCE(NULLIF(BTRIM(v_item->>'amount'), '')::NUMERIC, 0);

        IF v_calc_type NOT IN ('QUANTITY', 'SQFT', 'INCH', 'FEET') THEN
            RAISE EXCEPTION 'Invalid calculation type for item %: %', v_idx, v_calc_type;
        END IF;

        -- Explicitly reject NaN / Infinity in item numbers
        IF (v_length IS NOT NULL AND v_length IN ('NaN'::NUMERIC, 'Infinity'::NUMERIC, '-Infinity'::NUMERIC))
           OR (v_width IS NOT NULL AND v_width IN ('NaN'::NUMERIC, 'Infinity'::NUMERIC, '-Infinity'::NUMERIC))
           OR v_nos IN ('NaN'::NUMERIC, 'Infinity'::NUMERIC, '-Infinity'::NUMERIC)
           OR v_quantity IN ('NaN'::NUMERIC, 'Infinity'::NUMERIC, '-Infinity'::NUMERIC)
           OR v_rate IN ('NaN'::NUMERIC, 'Infinity'::NUMERIC, '-Infinity'::NUMERIC)
           OR v_discount IN ('NaN'::NUMERIC, 'Infinity'::NUMERIC, '-Infinity'::NUMERIC)
           OR v_amount IN ('NaN'::NUMERIC, 'Infinity'::NUMERIC, '-Infinity'::NUMERIC) THEN
            RAISE EXCEPTION 'Item % contains non-finite numeric values.', v_idx;
        END IF;

        IF v_length < 0 OR v_width < 0 OR v_nos < 0 OR v_quantity < 0
           OR v_rate < 0 OR v_amount < 0 OR v_discount < 0 OR v_discount > 100 THEN
            RAISE EXCEPTION 'Invalid negative value or discount for item %.', v_idx;
        END IF;

        -- Verify item quantity and amount against repository calculation & rounding rules
        -- rate is already NET of discount in CreateEstimate.jsx.
        IF v_calc_type = 'SQFT' THEN
            v_expected_quantity := ROUND(COALESCE(v_length, 0) * COALESCE(v_width, 0) * v_nos, 2);
            v_expected_amount := CEIL((COALESCE(v_length, 0) * COALESCE(v_width, 0) * v_nos) * v_rate);
            IF ABS(v_quantity - v_expected_quantity) > 0.01 THEN
                RAISE EXCEPTION 'Item % SQFT quantity (%) does not match length * width * nos (%).', v_idx, v_quantity, v_expected_quantity;
            END IF;
            IF v_amount <> v_expected_amount THEN
                RAISE EXCEPTION 'Item % SQFT amount (%) does not match calculated amount (%).', v_idx, v_amount, v_expected_amount;
            END IF;
        ELSIF v_calc_type IN ('INCH', 'FEET') THEN
            v_eff_l := CASE WHEN v_length IS NULL OR v_length <= 0 THEN 1 ELSE v_length END;
            v_eff_w := CASE WHEN v_width IS NULL OR v_width <= 0 THEN 1 ELSE v_width END;
            v_expected_amount := CEIL(v_eff_l * v_eff_w * v_nos * v_rate);
            IF v_amount <> v_expected_amount THEN
                RAISE EXCEPTION 'Item % % amount (%) does not match calculated amount (%).', v_idx, v_calc_type, v_amount, v_expected_amount;
            END IF;
        ELSE
            v_expected_amount := CEIL(v_quantity * v_rate);
            IF v_amount <> v_expected_amount THEN
                RAISE EXCEPTION 'Item % QUANTITY amount (%) does not match calculated amount (%).', v_idx, v_amount, v_expected_amount;
            END IF;
        END IF;

        v_calc_total_nos := v_calc_total_nos + CASE WHEN v_calc_type IN ('SQFT','INCH','FEET') THEN v_nos ELSE v_quantity END;
        v_calc_total_qty := v_calc_total_qty + v_quantity;
        v_calc_sub_total := v_calc_sub_total + v_amount;

        v_qty := CASE
            WHEN v_calc_type IN ('SQFT', 'INCH', 'FEET') THEN v_nos
            ELSE v_quantity
        END;

        -- Match existing saved item explicitly by its stable item ID when editing an estimate
        v_old_match := NULL;
        IF p_estimate_id IS NOT NULL AND v_item_id IS NOT NULL THEN
            SELECT x.val
            INTO v_old_match
            FROM jsonb_array_elements(v_old_items) AS x(val)
            WHERE NULLIF(x.val->>'id', '')::UUID = v_item_id;

            IF v_old_match IS NULL THEN
                RAISE EXCEPTION 'Saved estimate item % does not belong to this estimate.', v_item_id;
            END IF;
        END IF;

        IF p_platform = 'laminea' THEN
            IF v_alt_code IS NOT NULL OR v_base_alt_code IS NOT NULL OR v_mapping_id IS NOT NULL THEN
                v_mapping_unchanged := FALSE;

                -- If this item is an existing saved item on the estimate and staff did NOT deliberately
                -- change its mapping, product, or alternative code, preserve its exact historical context
                -- without reloading current mappings or allowing incoming group/prefix values to overwrite it.
                IF v_old_match IS NOT NULL
                   AND (
                       NULLIF(v_old_match->>'alternative_code_snapshot', '') IS NOT NULL
                       OR NULLIF(v_old_match->>'base_alternative_code_snapshot', '') IS NOT NULL
                       OR NULLIF(v_old_match->>'mapping_id_snapshot', '') IS NOT NULL
                   )
                   AND (v_input_pid IS NULL OR v_input_pid = NULLIF(v_old_match->>'product_id', '')::UUID)
                   AND (
                       v_mapping_id IS NULL
                       OR NULLIF(v_old_match->>'mapping_id_snapshot', '') IS NULL
                       OR v_mapping_id = NULLIF(v_old_match->>'mapping_id_snapshot', '')::UUID
                   )
                   AND (
                       v_code_group_id IS NULL
                       OR NULLIF(v_old_match->>'code_group_id_snapshot', '') IS NULL
                       OR v_code_group_id = NULLIF(v_old_match->>'code_group_id_snapshot', '')::UUID
                   )
                   AND (
                       v_alt_code IS NULL
                       OR public.normalize_alternative_code(v_alt_code)
                          = public.normalize_alternative_code(v_old_match->>'alternative_code_snapshot')
                       OR public.normalize_alternative_code(v_alt_code)
                          = public.normalize_alternative_code(COALESCE(NULLIF(v_old_match->>'base_alternative_code_snapshot', ''), v_old_match->>'alternative_code_snapshot'))
                   )
                   AND (
                       v_base_alt_code IS NULL
                       OR public.normalize_alternative_code(v_base_alt_code)
                          = public.normalize_alternative_code(COALESCE(NULLIF(v_old_match->>'base_alternative_code_snapshot', ''), v_old_match->>'alternative_code_snapshot'))
                   ) THEN
                    v_mapping_unchanged := TRUE;
                END IF;

                IF v_mapping_unchanged THEN
                    v_pid := NULLIF(v_old_match->>'product_id', '')::UUID;
                    v_mapping_id := NULLIF(v_old_match->>'mapping_id_snapshot', '')::UUID;
                    v_code_group_id := NULLIF(v_old_match->>'code_group_id_snapshot', '')::UUID;
                    v_base_alt_code := COALESCE(
                        NULLIF(v_old_match->>'base_alternative_code_snapshot', ''),
                        NULLIF(v_old_match->>'alternative_code_snapshot', '')
                    );
                    v_customer_prefix := NULLIF(public.normalize_customer_prefix(v_old_match->>'customer_prefix_snapshot'), '');
                    v_alt_code := NULLIF(v_old_match->>'alternative_code_snapshot', '');
                    v_actual_code := NULLIF(v_old_match->>'actual_code_snapshot', '');
                    v_product_name := COALESCE(NULLIF(v_old_match->>'product_name_snapshot', ''), v_product_name);

                    IF v_pid IS NOT NULL THEN
                        SELECT p.has_stock
                        INTO v_has_stock
                        FROM public.products p
                        WHERE p.id = v_pid;

                        IF NOT FOUND THEN
                            RAISE EXCEPTION 'Product for historical Laminea item % not found.', v_idx;
                        END IF;
                    END IF;
                ELSE
                    -- New item or staff deliberately changed the mapping/code
                    v_lookup_norm_code := public.normalize_alternative_code(COALESCE(v_base_alt_code, v_alt_code));
                    IF v_base_alt_code IS NULL
                       AND v_customer_prefix IS NOT NULL
                       AND v_lookup_norm_code LIKE (v_customer_prefix || '%')
                       AND LENGTH(v_lookup_norm_code) > LENGTH(v_customer_prefix) THEN
                        v_lookup_norm_code := SUBSTRING(v_lookup_norm_code FROM LENGTH(v_customer_prefix) + 1);
                    END IF;

                    IF v_mapping_id IS NOT NULL THEN
                        SELECT
                            lpc.id,
                            lpc.group_id,
                            lpc.product_id,
                            lpc.alternative_code,
                            p.product_code,
                            p.product_name,
                            p.has_stock
                        INTO
                            v_mapping_id,
                            v_code_group_id,
                            v_pid,
                            v_base_alt_code,
                            v_actual_code,
                            v_product_name,
                            v_has_stock
                        FROM public.laminea_product_codes lpc
                        JOIN public.products p ON p.id = lpc.product_id
                        JOIN public.laminea_code_groups lcg ON lcg.id = lpc.group_id
                        WHERE lpc.id = v_mapping_id
                          AND (v_code_group_id IS NULL OR lpc.group_id = v_code_group_id)
                          AND lpc.is_active = TRUE
                          AND lcg.is_active = TRUE
                          AND p.in_laminea = TRUE
                          AND p.has_stock = TRUE
                          AND p.product_code IS NOT NULL
                          AND BTRIM(p.product_code) <> ''
                        FOR SHARE OF lpc;

                        IF NOT FOUND THEN
                            RAISE EXCEPTION 'Selected Laminea mapping is unavailable or inactive for item %.', v_idx;
                        END IF;

                        IF v_lookup_norm_code IS NOT NULL
                           AND v_lookup_norm_code <> ''
                           AND public.normalize_alternative_code(v_base_alt_code) <> v_lookup_norm_code THEN
                            RAISE EXCEPTION 'Alternative code does not match the selected mapping for item %.', v_idx;
                        END IF;
                    ELSIF v_code_group_id IS NOT NULL THEN
                        SELECT
                            lpc.id,
                            lpc.group_id,
                            lpc.product_id,
                            lpc.alternative_code,
                            p.product_code,
                            p.product_name,
                            p.has_stock
                        INTO
                            v_mapping_id,
                            v_code_group_id,
                            v_pid,
                            v_base_alt_code,
                            v_actual_code,
                            v_product_name,
                            v_has_stock
                        FROM public.laminea_product_codes lpc
                        JOIN public.products p ON p.id = lpc.product_id
                        JOIN public.laminea_code_groups lcg ON lcg.id = lpc.group_id
                        WHERE lpc.group_id = v_code_group_id
                          AND public.normalize_alternative_code(lpc.alternative_code) = v_lookup_norm_code
                          AND lpc.is_active = TRUE
                          AND lcg.is_active = TRUE
                          AND p.in_laminea = TRUE
                          AND p.has_stock = TRUE
                          AND p.product_code IS NOT NULL
                          AND BTRIM(p.product_code) <> ''
                        FOR SHARE OF lpc;

                        IF NOT FOUND THEN
                            RAISE EXCEPTION 'No active Laminea mapping found in the selected group for alternative code % (item %).',
                                COALESCE(v_base_alt_code, v_alt_code), v_idx;
                        END IF;
                    ELSE
                        -- Neither mapping_id nor code_group_id was supplied:
                        -- Reject ambiguous codes that exist in multiple active groups; never silently pick one.
                        SELECT COUNT(*)
                        INTO v_match_count
                        FROM public.laminea_product_codes lpc
                        JOIN public.products p ON p.id = lpc.product_id
                        JOIN public.laminea_code_groups lcg ON lcg.id = lpc.group_id
                        WHERE public.normalize_alternative_code(lpc.alternative_code) = v_lookup_norm_code
                          AND lpc.is_active = TRUE
                          AND lcg.is_active = TRUE
                          AND p.in_laminea = TRUE
                          AND p.has_stock = TRUE
                          AND p.product_code IS NOT NULL
                          AND BTRIM(p.product_code) <> '';

                        IF v_match_count = 0 THEN
                            RAISE EXCEPTION 'No active Laminea mapping found for alternative code %.', COALESCE(v_base_alt_code, v_alt_code);
                        ELSIF v_match_count > 1 THEN
                            RAISE EXCEPTION 'Alternative code % exists in multiple groups; select a specific group or mapping for item %.',
                                COALESCE(v_base_alt_code, v_alt_code), v_idx;
                        END IF;

                        SELECT
                            lpc.id,
                            lpc.group_id,
                            lpc.product_id,
                            lpc.alternative_code,
                            p.product_code,
                            p.product_name,
                            p.has_stock
                        INTO
                            v_mapping_id,
                            v_code_group_id,
                            v_pid,
                            v_base_alt_code,
                            v_actual_code,
                            v_product_name,
                            v_has_stock
                        FROM public.laminea_product_codes lpc
                        JOIN public.products p ON p.id = lpc.product_id
                        JOIN public.laminea_code_groups lcg ON lcg.id = lpc.group_id
                        WHERE public.normalize_alternative_code(lpc.alternative_code) = v_lookup_norm_code
                          AND lpc.is_active = TRUE
                          AND lcg.is_active = TRUE
                          AND p.in_laminea = TRUE
                          AND p.has_stock = TRUE
                          AND p.product_code IS NOT NULL
                          AND BTRIM(p.product_code) <> ''
                        FOR SHARE OF lpc;
                    END IF;

                    IF v_input_pid IS NOT NULL AND v_input_pid <> v_pid THEN
                        RAISE EXCEPTION 'Alternative code does not match the submitted product for item %.', v_idx;
                    END IF;

                    IF v_customer_prefix IS NOT NULL THEN
                        v_alt_code := v_customer_prefix || public.normalize_alternative_code(v_base_alt_code);
                    ELSE
                        v_alt_code := v_base_alt_code;
                    END IF;
                END IF;
            ELSIF v_input_pid IS NOT NULL THEN
                SELECT
                    p.product_name,
                    p.in_laminea,
                    p.has_stock,
                    NULLIF(BTRIM(p.product_code), '')
                INTO
                    v_product_name,
                    v_platform_enabled,
                    v_has_stock,
                    v_actual_code
                FROM public.products p
                WHERE p.id = v_input_pid;

                IF NOT FOUND THEN
                    RAISE EXCEPTION 'Product not found for item %.', v_idx;
                END IF;

                IF v_platform_enabled IS DISTINCT FROM TRUE THEN
                    RAISE EXCEPTION 'Product is not enabled for platform laminea.';
                END IF;

                v_pid := v_input_pid;
                v_alt_code := NULL;
                v_base_alt_code := NULL;
                v_customer_prefix := NULL;
                v_mapping_id := NULL;
                v_code_group_id := NULL;
            ELSIF v_actual_code IS NOT NULL THEN
                RAISE EXCEPTION 'Actual code cannot be supplied for an unmapped manual Laminea item.';
            END IF;
        ELSE
            v_alt_code := NULL;
            v_base_alt_code := NULL;
            v_customer_prefix := NULL;
            v_mapping_id := NULL;
            v_code_group_id := NULL;
            v_actual_code := NULL;

            IF v_pid IS NOT NULL THEN
                SELECT
                    p.product_name,
                    p.has_stock,
                    CASE p_platform
                        WHEN 'ccai' THEN p.in_ccai
                        WHEN 'dc' THEN p.in_dc
                        WHEN 'phs' THEN p.in_phs
                        ELSE FALSE
                    END
                INTO v_product_name, v_has_stock, v_platform_enabled
                FROM public.products p
                WHERE p.id = v_pid;

                IF NOT FOUND THEN
                    RAISE EXCEPTION 'Product not found for item %.', v_idx;
                END IF;

                IF v_platform_enabled IS DISTINCT FROM TRUE THEN
                    RAISE EXCEPTION 'Product is not enabled for platform %.', p_platform;
                END IF;
            END IF;
        END IF;

        IF v_product_name IS NULL THEN
            RAISE EXCEPTION 'Product name is required for item %.', v_idx;
        END IF;

        v_new_effect := CASE
            WHEN v_pid IS NULL OR v_has_stock IS DISTINCT FROM TRUE THEN 0
            WHEN p_doc_type = 'ESTIMATE' THEN -v_qty
            WHEN p_doc_type = 'RETURN' THEN v_qty
            ELSE 0
        END;

        v_new_item := jsonb_build_object(
            'id', CASE WHEN p_estimate_id IS NULL THEN gen_random_uuid() ELSE COALESCE(v_item_id, gen_random_uuid()) END,
            'serial_number', v_idx,
            'product_id', v_pid,
            'product_name_snapshot', v_product_name,
            'length_snapshot', v_length,
            'width_snapshot', v_width,
            'nos', v_nos,
            'quantity', v_quantity,
            'unit_snapshot', v_unit,
            'rate', v_rate,
            'discount_percent', v_discount,
            'calculation_type_snapshot', v_calc_type,
            'amount', v_amount,
            'remark', v_remark,
            'actual_code_snapshot', v_actual_code,
            'alternative_code_snapshot', v_alt_code,
            'base_alternative_code_snapshot', v_base_alt_code,
            'customer_prefix_snapshot', v_customer_prefix,
            'code_group_id_snapshot', v_code_group_id,
            'mapping_id_snapshot', v_mapping_id,
            'new_effect', v_new_effect
        );

        v_new_items := v_new_items || jsonb_build_array(v_new_item);
        v_idx := v_idx + 1;
    END LOOP;

    -- Verify header totals against calculated item sums and GST rounding rules
    v_gst_percent := ROUND(v_gst_percent);
    v_expected_gst_amount := ROUND(v_calc_sub_total * (v_gst_percent / 100.0));
    v_expected_grand_total := v_calc_sub_total + v_expected_gst_amount;

    IF ABS(v_total_nos - v_calc_total_nos) > 0.01 THEN
        RAISE EXCEPTION 'Document total_nos (%) does not match sum of item nos (%).', v_total_nos, v_calc_total_nos;
    END IF;

    IF ABS(v_total_quantity - v_calc_total_qty) > 0.01 THEN
        RAISE EXCEPTION 'Document total_quantity (%) does not match sum of item quantities (%).', v_total_quantity, v_calc_total_qty;
    END IF;

    IF v_sub_total <> v_calc_sub_total THEN
        RAISE EXCEPTION 'Document sub_total (%) does not match sum of item amounts (%).', v_sub_total, v_calc_sub_total;
    END IF;

    IF v_gst_amount <> v_expected_gst_amount THEN
        RAISE EXCEPTION 'Document gst_amount (%) does not match calculated GST (%).', v_gst_amount, v_expected_gst_amount;
    END IF;

    IF v_grand_total <> v_expected_grand_total THEN
        RAISE EXCEPTION 'Document grand_total (%) does not match sub_total + gst_amount (%).', v_grand_total, v_expected_grand_total;
    END IF;

    IF p_estimate_id IS NOT NULL THEN
        DELETE FROM public.estimate_items
        WHERE estimate_id = v_est_id;

        UPDATE public.estimates
        SET bill_date = p_bill_date,
            transport = UPPER(BTRIM(p_client_name)),
            client_name = UPPER(BTRIM(p_client_name)),
            client_mobile = BTRIM(p_client_mobile),
            order_by = UPPER(BTRIM(p_order_by)),
            client_id = p_client_id,
            prepared_by = UPPER(BTRIM(p_prepared_by)),
            site_name = NULLIF(UPPER(BTRIM(p_site_name)), ''),
            type = p_doc_type,
            total_nos = v_calc_total_nos,
            total_quantity = ROUND(v_calc_total_qty, 2),
            sub_total = v_calc_sub_total,
            gst_percent = v_gst_percent,
            gst_amount = v_expected_gst_amount,
            grand_total = v_expected_grand_total,
            previous_balance = COALESCE(p_previous_balance, 0),
            is_archived = FALSE,
            updated_at = NOW()
        WHERE id = v_est_id;
    ELSE
        v_bill_num := public.get_next_bill_number(p_platform)::INTEGER;

        INSERT INTO public.estimates (
            bill_number, platform, platform_estimate_number, bill_date,
            transport, client_name, client_mobile, order_by, client_id,
            prepared_by, site_name, type, idempotency_key,
            total_nos, total_quantity, sub_total, gst_percent, gst_amount,
            grand_total, previous_balance, is_archived, cf20_request_payload
        ) VALUES (
            v_bill_num,
            p_platform,
            v_bill_num,
            p_bill_date,
            UPPER(BTRIM(p_client_name)),
            UPPER(BTRIM(p_client_name)),
            BTRIM(p_client_mobile),
            UPPER(BTRIM(p_order_by)),
            p_client_id,
            UPPER(BTRIM(p_prepared_by)),
            NULLIF(UPPER(BTRIM(p_site_name)), ''),
            p_doc_type,
            p_idempotency_key,
            v_calc_total_nos,
            ROUND(v_calc_total_qty, 2),
            v_calc_sub_total,
            v_gst_percent,
            v_expected_gst_amount,
            v_expected_grand_total,
            COALESCE(p_previous_balance, 0),
            FALSE,
            v_request
        )
        RETURNING id INTO v_est_id;
    END IF;

    INSERT INTO public.estimate_items (
        id, estimate_id, serial_number, product_id, product_name_snapshot,
        length_snapshot, width_snapshot, nos, quantity, unit_snapshot,
        rate, discount_percent, calculation_type_snapshot, amount, remark,
        actual_code_snapshot, alternative_code_snapshot,
        base_alternative_code_snapshot, customer_prefix_snapshot,
        code_group_id_snapshot, mapping_id_snapshot
    )
    SELECT
        COALESCE(NULLIF(x.value->>'id', '')::UUID, gen_random_uuid()),
        v_est_id,
        (x.value->>'serial_number')::INTEGER,
        NULLIF(x.value->>'product_id', '')::UUID,
        x.value->>'product_name_snapshot',
        NULLIF(x.value->>'length_snapshot', '')::NUMERIC,
        NULLIF(x.value->>'width_snapshot', '')::NUMERIC,
        COALESCE(NULLIF(x.value->>'nos', '')::NUMERIC, 0),
        COALESCE(NULLIF(x.value->>'quantity', '')::NUMERIC, 0),
        x.value->>'unit_snapshot',
        COALESCE(NULLIF(x.value->>'rate', '')::NUMERIC, 0),
        COALESCE(NULLIF(x.value->>'discount_percent', '')::NUMERIC, 0),
        x.value->>'calculation_type_snapshot',
        COALESCE(NULLIF(x.value->>'amount', '')::NUMERIC, 0),
        x.value->>'remark',
        x.value->>'actual_code_snapshot',
        x.value->>'alternative_code_snapshot',
        NULLIF(x.value->>'base_alternative_code_snapshot', ''),
        NULLIF(x.value->>'customer_prefix_snapshot', ''),
        NULLIF(x.value->>'code_group_id_snapshot', '')::UUID,
        NULLIF(x.value->>'mapping_id_snapshot', '')::UUID
    FROM jsonb_array_elements(v_new_items) AS x(value)
    ORDER BY (x.value->>'serial_number')::INTEGER;

    v_product_ids := ARRAY(
        SELECT DISTINCT ids.id
        FROM (
            SELECT NULLIF(x.value->>'product_id', '')::UUID AS id
            FROM jsonb_array_elements(v_new_items) AS x(value)
            UNION
            SELECT NULLIF(x.value->>'product_id', '')::UUID AS id
            FROM jsonb_array_elements(v_old_items) AS x(value)
        ) ids
        WHERE ids.id IS NOT NULL
        ORDER BY ids.id
    );

    IF COALESCE(array_length(v_product_ids, 1), 0) > 0 THEN
        FOR v_rec IN
            SELECT p.id, COALESCE(p.stock, 0) AS stock
            FROM public.products p
            WHERE p.id = ANY(v_product_ids)
              AND p.has_stock = TRUE
            ORDER BY p.id
            FOR NO KEY UPDATE
        LOOP
            SELECT COALESCE(SUM(
                CASE
                    WHEN v_old_doc_type = 'ESTIMATE' THEN
                        -CASE
                            WHEN x.value->>'calculation_type_snapshot' IN ('SQFT', 'INCH', 'FEET')
                                THEN COALESCE(NULLIF(x.value->>'nos', '')::NUMERIC, 0)
                            ELSE COALESCE(NULLIF(x.value->>'quantity', '')::NUMERIC, 0)
                        END
                    WHEN v_old_doc_type = 'RETURN' THEN
                        CASE
                            WHEN x.value->>'calculation_type_snapshot' IN ('SQFT', 'INCH', 'FEET')
                                THEN COALESCE(NULLIF(x.value->>'nos', '')::NUMERIC, 0)
                            ELSE COALESCE(NULLIF(x.value->>'quantity', '')::NUMERIC, 0)
                        END
                    ELSE 0
                END
            ), 0)
            INTO v_old_effect
            FROM jsonb_array_elements(v_old_items) AS x(value)
            WHERE NULLIF(x.value->>'product_id', '')::UUID = v_rec.id;

            SELECT COALESCE(SUM(
                COALESCE(NULLIF(x.value->>'new_effect', '')::NUMERIC, 0)
            ), 0)
            INTO v_new_effect
            FROM jsonb_array_elements(v_new_items) AS x(value)
            WHERE NULLIF(x.value->>'product_id', '')::UUID = v_rec.id;

            v_delta := v_new_effect - v_old_effect;

            IF v_delta <> 0 THEN

                UPDATE public.products
                SET stock = COALESCE(stock, 0) + v_delta
                WHERE id = v_rec.id;
            END IF;

            -- Record per-code stock history even when v_delta = 0 (e.g. when an item's
            -- alternative code changed while keeping the same product and quantity).
            v_history_type := CASE
                WHEN p_estimate_id IS NULL AND p_doc_type = 'ESTIMATE' THEN 'ESTIMATE_DEDUCT'
                WHEN p_estimate_id IS NULL AND p_doc_type = 'RETURN' THEN 'RETURN_ADD'
                WHEN v_old_doc_type = 'QUOTATION' AND p_doc_type = 'ESTIMATE' THEN 'QUOTATION_CONVERT'
                WHEN v_old_doc_type = 'ESTIMATE' AND p_doc_type = 'QUOTATION' THEN 'REVERT_TO_QUOTATION'
                WHEN v_old_doc_type = p_doc_type AND p_doc_type = 'ESTIMATE' THEN 'ESTIMATE_UPDATE'
                WHEN v_old_doc_type = p_doc_type AND p_doc_type = 'RETURN' THEN 'RETURN_UPDATE'
                ELSE COALESCE(v_old_doc_type, 'NEW') || '_TO_' || p_doc_type
            END;

            WITH old_code_effects AS (
                SELECT
                    COALESCE(
                        NULLIF(public.normalize_laminea_code(x.value->>'alternative_code_snapshot'), ''),
                        ''
                    ) AS code_key,
                    SUM(CASE
                        WHEN v_old_doc_type = 'ESTIMATE' THEN
                            -CASE
                                WHEN x.value->>'calculation_type_snapshot' IN ('SQFT', 'INCH', 'FEET')
                                    THEN COALESCE(NULLIF(x.value->>'nos', '')::NUMERIC, 0)
                                ELSE COALESCE(NULLIF(x.value->>'quantity', '')::NUMERIC, 0)
                            END
                        WHEN v_old_doc_type = 'RETURN' THEN
                            CASE
                                WHEN x.value->>'calculation_type_snapshot' IN ('SQFT', 'INCH', 'FEET')
                                    THEN COALESCE(NULLIF(x.value->>'nos', '')::NUMERIC, 0)
                                ELSE COALESCE(NULLIF(x.value->>'quantity', '')::NUMERIC, 0)
                            END
                        ELSE 0
                    END) AS effect
                FROM jsonb_array_elements(v_old_items) AS x(value)
                WHERE NULLIF(x.value->>'product_id', '')::UUID = v_rec.id
                GROUP BY 1
            ),
            new_code_effects AS (
                SELECT
                    COALESCE(
                        NULLIF(public.normalize_laminea_code(x.value->>'alternative_code_snapshot'), ''),
                        ''
                    ) AS code_key,
                    SUM(COALESCE(NULLIF(x.value->>'new_effect', '')::NUMERIC, 0)) AS effect
                FROM jsonb_array_elements(v_new_items) AS x(value)
                WHERE NULLIF(x.value->>'product_id', '')::UUID = v_rec.id
                GROUP BY 1
            ),
            code_keys AS (
                SELECT code_key FROM old_code_effects
                UNION
                SELECT code_key FROM new_code_effects
            )
            INSERT INTO public.stock_history (
                platform, product_id, change_type, quantity_changed,
                estimate_id, bill_number, site_name, alternative_code
            )
            SELECT
                p_platform,
                v_rec.id,
                v_history_type,
                COALESCE(n.effect, 0) - COALESCE(o.effect, 0),
                v_est_id,
                v_bill_num::TEXT,
                p_site_name,
                NULLIF(k.code_key, '')
            FROM code_keys k
            LEFT JOIN old_code_effects o USING (code_key)
            LEFT JOIN new_code_effects n USING (code_key)
            WHERE COALESCE(n.effect, 0) - COALESCE(o.effect, 0) <> 0;
        END LOOP;
    END IF;

    DELETE FROM public.client_purchases
    WHERE platform = p_platform
      AND estimate_id = v_est_id;

    IF p_doc_type IN ('ESTIMATE', 'RETURN') AND p_client_id IS NOT NULL THEN
        INSERT INTO public.client_purchases (
            estimate_id, client_id, product_id, product_name, quantity, unit, rate, amount,
            bill_number, bill_date, platform, is_archived
        )
        SELECT
            v_est_id,
            p_client_id,
            NULLIF(x.value->>'product_id', '')::UUID,
            COALESCE(NULLIF(x.value->>'product_name_snapshot', ''), 'Manual Item'),
            CASE WHEN p_doc_type = 'RETURN' THEN -1 ELSE 1 END *
                CASE
                    WHEN x.value->>'calculation_type_snapshot' IN ('SQFT', 'INCH', 'FEET')
                        THEN COALESCE(NULLIF(x.value->>'nos', '')::NUMERIC, 0)
                    ELSE COALESCE(NULLIF(x.value->>'quantity', '')::NUMERIC, 0)
                END,
            CASE
                WHEN x.value->>'calculation_type_snapshot' IN ('SQFT', 'INCH', 'FEET') THEN 'Nos.'
                ELSE COALESCE(x.value->>'unit_snapshot', '')
            END,
            COALESCE(NULLIF(x.value->>'rate', '')::NUMERIC, 0),
            CASE WHEN p_doc_type = 'RETURN' THEN -1 ELSE 1 END *
                COALESCE(NULLIF(x.value->>'amount', '')::NUMERIC, 0),
            v_bill_num::TEXT,
            p_bill_date,
            p_platform,
            FALSE
        FROM jsonb_array_elements(v_new_items) AS x(value)
        WHERE
            CASE
                WHEN x.value->>'calculation_type_snapshot' IN ('SQFT', 'INCH', 'FEET')
                    THEN COALESCE(NULLIF(x.value->>'nos', '')::NUMERIC, 0)
                ELSE COALESCE(NULLIF(x.value->>'quantity', '')::NUMERIC, 0)
            END > 0
            OR COALESCE(NULLIF(x.value->>'amount', '')::NUMERIC, 0) > 0;
    END IF;

    IF p_site_name IS NOT NULL AND BTRIM(p_site_name) <> '' THEN
        INSERT INTO public.sites (site_name, platform)
        VALUES (UPPER(BTRIM(p_site_name)), p_platform)
        ON CONFLICT (platform, site_name) DO NOTHING;
    END IF;

    RETURN jsonb_build_object(
        'success', TRUE,
        'estimate_id', v_est_id,
        'bill_number', v_bill_num
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.create_estimate_from_enquiry(
    p_enquiry_id UUID,
    p_idempotency_key UUID,
    p_platform TEXT,
    p_doc_type TEXT,
    p_bill_date TEXT,
    p_client_id UUID,
    p_client_name TEXT,
    p_client_mobile TEXT,
    p_prepared_by TEXT,
    p_order_by TEXT,
    p_site_name TEXT,
    p_totals JSONB,
    p_items JSONB,
    p_previous_balance NUMERIC
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_enquiry RECORD;
    v_has_unresolved BOOLEAN;
    v_est_result JSONB;
    v_item JSONB;
    v_resolved JSONB;
    v_expected JSONB;
    v_est_id UUID;
    v_type TEXT;
    v_existing_bill_num INTEGER;
    v_group_id UUID;
    v_base_code_lookup TEXT;
    v_mapping RECORD;
    v_prefix TEXT;
    v_display_code TEXT;
    v_normalized_items JSONB := '[]'::jsonb;
    v_request JSONB;
BEGIN
    PERFORM public.cf8_require_staff();

    p_platform := LOWER(BTRIM(COALESCE(p_platform, '')));
    p_doc_type := UPPER(BTRIM(COALESCE(p_doc_type, '')));

    SELECT * INTO v_enquiry
    FROM public.code_finder_enquiries
    WHERE id = p_enquiry_id FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Enquiry not found';
    END IF;

    PERFORM public.cf20_take_mutation_lock();

    IF v_enquiry.status <> 'ORDER_PLACED' THEN
        RAISE EXCEPTION 'The customer must place the order before an estimate can be created';
    END IF;

    IF p_platform IS DISTINCT FROM 'laminea' OR p_doc_type NOT IN ('ESTIMATE', 'QUOTATION') THEN
        RAISE EXCEPTION 'This operation creates Laminea estimates or quotations only';
    END IF;

    IF p_idempotency_key IS NULL THEN
        RAISE EXCEPTION 'Idempotency key required';
    END IF;

    IF NOT EXISTS (
        SELECT 1
        FROM public.code_finder_users customer
        JOIN public.clients client
          ON client.id = customer.laminea_client_id
        WHERE customer.id = v_enquiry.code_finder_user_id
          AND client.id = p_client_id
          AND client.platform = 'laminea'
    ) THEN
        RAISE EXCEPTION 'Link the customer to the correct Laminea client first';
    END IF;

    IF jsonb_typeof(p_items) IS DISTINCT FROM 'array' THEN
        RAISE EXCEPTION 'Estimate items required';
    END IF;
    v_request := public.cf20_estimate_request(p_platform,p_doc_type,p_bill_date,p_client_id,
        p_client_name,p_client_mobile,p_prepared_by,p_order_by,p_site_name,p_totals,p_items,p_previous_balance);

    IF v_enquiry.converted_estimate_id IS NOT NULL THEN
        IF v_enquiry.cf20_conversion_key IS NULL OR v_enquiry.cf20_conversion_request IS NULL THEN
            RAISE EXCEPTION 'Legacy linked document exists; open it for review rather than creating another';
        END IF;
        IF v_enquiry.cf20_conversion_key IS DISTINCT FROM p_idempotency_key
           OR v_enquiry.cf20_conversion_request IS DISTINCT FROM v_request THEN
            RAISE EXCEPTION 'Conversion retry key or payload differs from the original request';
        END IF;
        SELECT type, bill_number
        INTO v_type, v_existing_bill_num
        FROM public.estimates
        WHERE id = v_enquiry.converted_estimate_id;

        IF v_type IN ('ESTIMATE', 'QUOTATION') AND v_type = p_doc_type THEN
            RETURN jsonb_build_object(
                'success', TRUE,
                'estimate_id', v_enquiry.converted_estimate_id,
                'bill_number', v_existing_bill_num,
                'duplicate', TRUE
            );
        END IF;

        RAISE EXCEPTION 'Existing linked document (%) requires internal review or differs from requested type (%); do not create another',
            COALESCE(v_type, 'MISSING'), p_doc_type;
    END IF;

    SELECT EXISTS (
        SELECT 1
        FROM public.code_finder_proposals
        WHERE enquiry_id = p_enquiry_id
          AND superseded_at IS NULL
          AND response IS DISTINCT FROM 'ACCEPTED'
    )
    INTO v_has_unresolved;

    IF v_has_unresolved THEN
        RAISE EXCEPTION 'Cannot convert an enquiry with an unresolved proposal';
    END IF;

    -- Require backfilled/snapshotted historical group context on every enquiry item;
    -- never fall back to a hardcoded UUID.
    IF EXISTS (
        SELECT 1
        FROM public.code_finder_enquiry_items item
        WHERE item.enquiry_id = p_enquiry_id
          AND COALESCE(item.code_group_id_snapshot, v_enquiry.code_group_id_snapshot) IS NULL
    ) THEN
        RAISE EXCEPTION 'Missing historical code group snapshot on enquiry; cannot convert enquiry';
    END IF;

    PERFORM mapping.id
    FROM public.laminea_product_codes mapping
    JOIN public.code_finder_enquiry_items item
      ON mapping.group_id = COALESCE(item.code_group_id_snapshot, v_enquiry.code_group_id_snapshot)
     AND public.normalize_alternative_code(item.alternative_code_snapshot)
       = public.normalize_alternative_code(mapping.alternative_code)
    WHERE item.enquiry_id = p_enquiry_id
    ORDER BY mapping.id
    FOR SHARE OF mapping;

    PERFORM product.id
    FROM public.products product
    WHERE product.id IN (
        SELECT mapping.product_id
        FROM public.laminea_product_codes mapping
        JOIN public.code_finder_enquiry_items item
          ON mapping.group_id = COALESCE(item.code_group_id_snapshot, v_enquiry.code_group_id_snapshot)
         AND public.normalize_alternative_code(item.alternative_code_snapshot)
           = public.normalize_alternative_code(mapping.alternative_code)
        WHERE item.enquiry_id = p_enquiry_id
    )
    ORDER BY product.id
    FOR NO KEY UPDATE;

    v_resolved := public.resolve_enquiry_items(p_enquiry_id);

    IF jsonb_typeof(p_items) IS DISTINCT FROM 'array'
       OR v_resolved IS NULL THEN
        RAISE EXCEPTION 'Estimate items required';
    END IF;

    IF jsonb_array_length(p_items) <> jsonb_array_length(v_resolved) THEN
        RAISE EXCEPTION 'Include every agreed enquiry item once';
    END IF;

    IF (
        SELECT COUNT(DISTINCT item->>'enquiry_item_id')
        FROM jsonb_array_elements(p_items) item
    ) <> jsonb_array_length(p_items) THEN
        RAISE EXCEPTION 'Duplicate or missing enquiry item IDs';
    END IF;

    FOR v_item IN
        SELECT value FROM jsonb_array_elements(p_items)
    LOOP
        SELECT expected
        INTO v_expected
        FROM jsonb_array_elements(v_resolved) expected
        WHERE expected->>'enquiry_item_id' = v_item->>'enquiry_item_id';

        IF v_expected IS NULL
           OR v_expected->>'current_product_name' IS NULL
           OR (v_expected->>'is_disabled')::BOOLEAN
           OR (v_expected->>'is_reassigned')::BOOLEAN
           OR v_expected->>'product_id_snapshot' IS NULL
           OR (v_expected->>'was_not_found')::BOOLEAN THEN
            RAISE EXCEPTION
                'Missing historical mapping or changed/ineligible code: resolve internally before conversion';
        END IF;

        v_base_code_lookup := COALESCE(
            NULLIF(v_expected->>'base_alternative_code_snapshot', ''),
            v_expected->>'alternative_code_snapshot'
        );

        IF v_item->>'product_id' IS DISTINCT FROM v_expected->>'current_product_id'
           OR (
                public.normalize_alternative_code(COALESCE(NULLIF(v_item->>'base_alternative_code_snapshot', ''), v_item->>'alternative_code_snapshot'))
                   IS DISTINCT FROM public.normalize_alternative_code(v_base_code_lookup)
                AND public.normalize_alternative_code(v_item->>'alternative_code_snapshot')
                   IS DISTINCT FROM public.normalize_alternative_code(v_expected->>'prefixed_code_snapshot')
           )
           OR v_item->>'calculation_type_snapshot'
              IS DISTINCT FROM v_expected->>'current_calculation_type'
           OR (
                CASE
                    WHEN v_expected->>'current_calculation_type' IN ('SQFT', 'INCH', 'FEET')
                        THEN (v_item->>'nos')::NUMERIC
                    ELSE (v_item->>'quantity')::NUMERIC
                END
              ) IS DISTINCT FROM (v_expected->>'agreed_quantity')::NUMERIC THEN
            RAISE EXCEPTION 'Estimate item differs from the agreed enquiry';
        END IF;

        v_group_id := COALESCE(
            NULLIF(v_expected->>'code_group_id_snapshot', '')::UUID,
            v_enquiry.code_group_id_snapshot
        );

        IF v_group_id IS NULL THEN
            RAISE EXCEPTION 'Missing historical code group snapshot for enquiry item; cannot convert enquiry';
        END IF;

        -- Look up mapping strictly by base_alternative_code_snapshot (never prefixed_code_snapshot)
        SELECT mapping.id, mapping.group_id, mapping.alternative_code
        INTO v_mapping
        FROM public.laminea_product_codes mapping
        WHERE mapping.group_id = v_group_id
          AND public.normalize_alternative_code(mapping.alternative_code)
              = public.normalize_alternative_code(v_base_code_lookup)
          AND mapping.is_active
        LIMIT 1;

        IF NOT FOUND THEN
            RAISE EXCEPTION 'Mapping unavailable';
        END IF;

        v_prefix := NULLIF(public.normalize_customer_prefix(COALESCE(
            NULLIF(v_expected->>'customer_prefix_snapshot', ''),
            v_enquiry.customer_prefix_snapshot
        )), '');

        v_display_code := COALESCE(
            NULLIF(v_expected->>'prefixed_code_snapshot', ''),
            CASE
                WHEN v_prefix IS NOT NULL THEN v_prefix || public.normalize_alternative_code(v_mapping.alternative_code)
                ELSE v_mapping.alternative_code
            END
        );

        v_item := v_item || jsonb_build_object(
            'mapping_id_snapshot', v_mapping.id,
            'code_group_id_snapshot', v_mapping.group_id,
            'base_alternative_code_snapshot', v_mapping.alternative_code,
            'customer_prefix_snapshot', v_prefix,
            'alternative_code_snapshot', v_display_code
        );

        v_normalized_items := v_normalized_items || jsonb_build_array(v_item);
    END LOOP;

    -- An unlinked enquiry must never adopt a document created by another request,
    -- even if its customer/items happen to match. No partial save can exist from
    -- this conversion RPC: document creation and linkage share one transaction.
    IF EXISTS (SELECT 1 FROM public.estimates WHERE idempotency_key = p_idempotency_key) THEN
        RAISE EXCEPTION 'Idempotency key already belongs to another document; use a new conversion key';
    END IF;

    v_est_result := public.process_estimate_atomic(
        p_action => 'SAVE',
        p_estimate_id => NULL,
        p_platform => p_platform,
        p_doc_type => p_doc_type,
        p_bill_date => p_bill_date,
        p_client_name => p_client_name,
        p_prepared_by => p_prepared_by,
        p_totals => p_totals,
        p_items => v_normalized_items,
        p_client_id => p_client_id,
        p_client_mobile => p_client_mobile,
        p_order_by => p_order_by,
        p_site_name => p_site_name,
        p_previous_balance => p_previous_balance,
        p_idempotency_key => p_idempotency_key
    );

    IF (v_est_result->>'success') IS DISTINCT FROM 'true'
       OR v_est_result->>'estimate_id' IS NULL THEN
        RAISE EXCEPTION 'Estimate save failed; transaction rolled back';
    END IF;

    v_est_id := (v_est_result->>'estimate_id')::UUID;

    IF NOT EXISTS (
        SELECT 1
        FROM public.estimates
        WHERE id = v_est_id
          AND platform = 'laminea'
          AND client_id = p_client_id
          AND type IN ('ESTIMATE', 'QUOTATION')
    ) THEN
        RAISE EXCEPTION 'Unexpected estimate returned by existing RPC';
    END IF;

    IF EXISTS (
        SELECT 1
        FROM public.code_finder_enquiries
        WHERE converted_estimate_id = v_est_id
          AND id <> p_enquiry_id
    ) THEN
        RAISE EXCEPTION 'Estimate already linked to another enquiry';
    END IF;

    UPDATE public.code_finder_enquiries
    SET converted_estimate_id = v_est_id,
        cf20_conversion_key = p_idempotency_key,
        cf20_conversion_request = v_request
    WHERE id = p_enquiry_id;

    -- Deliberately keep the customer-visible status as ORDER_PLACED.
    RETURN v_est_result;
END;
$$;

REVOKE ALL
ON FUNCTION public.create_estimate_from_enquiry(
    UUID, UUID, TEXT, TEXT, TEXT, UUID, TEXT, TEXT,
    TEXT, TEXT, TEXT, JSONB, JSONB, NUMERIC
)
FROM PUBLIC, anon;

GRANT EXECUTE
ON FUNCTION public.create_estimate_from_enquiry(
    UUID, UUID, TEXT, TEXT, TEXT, UUID, TEXT, TEXT,
    TEXT, TEXT, TEXT, JSONB, JSONB, NUMERIC
)
TO authenticated;


DO $cf20$
DECLARE n bigint;
BEGIN
    SELECT count(*) INTO n FROM public.client_purchases WHERE estimate_id IS NULL;
    IF n > 0 THEN
        RAISE NOTICE '% legacy purchase rows remain unlinked and are preserved. Reconcile explicitly; do not match by bill number alone.', n;
    END IF;
END;
$cf20$;
REVOKE ALL ON FUNCTION public.process_estimate_atomic(TEXT,UUID,UUID,TEXT,TEXT,INTEGER,TEXT,UUID,TEXT,TEXT,TEXT,TEXT,TEXT,JSONB,JSONB,NUMERIC)
FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.process_estimate_atomic(TEXT,UUID,UUID,TEXT,TEXT,INTEGER,TEXT,UUID,TEXT,TEXT,TEXT,TEXT,TEXT,JSONB,JSONB,NUMERIC)
TO authenticated;

COMMIT;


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


-- =============================================================================
-- 24. Client category: Ledger / Immediate / Short term
-- Additive only: one new nullable column on estimates, one new small table.
-- Nothing existing is renamed or removed; the app keeps working before and after.
--
--   estimates.client_category   category chosen when the bill was made
--                                (LEDGER / IMMEDIATE / SHORT_TERM)
--   client_categories            current category of a non-ledger client name
--                                (IMMEDIATE / SHORT_TERM). Ledger clients are the
--                                clients with maintain_ledger = true and are not
--                                stored here.
--
-- Existing bills are filled in once: bills of ledger clients = LEDGER,
-- every other bill = IMMEDIATE.
-- Run this in the Supabase SQL editor.
-- =============================================================================

BEGIN;

ALTER TABLE public.estimates
    ADD COLUMN IF NOT EXISTS client_category TEXT;

ALTER TABLE public.estimates
    DROP CONSTRAINT IF EXISTS estimates_client_category_check;
ALTER TABLE public.estimates
    ADD CONSTRAINT estimates_client_category_check
    CHECK (client_category IS NULL OR client_category IN ('LEDGER', 'IMMEDIATE', 'SHORT_TERM'));

-- Fill in existing bills (only those not set yet).
UPDATE public.estimates e
SET client_category = CASE
        WHEN EXISTS (
            SELECT 1 FROM public.clients c
            WHERE c.id = e.client_id AND c.maintain_ledger = true
        ) THEN 'LEDGER'
        ELSE 'IMMEDIATE'
    END
WHERE e.client_category IS NULL;

CREATE TABLE IF NOT EXISTS public.client_categories (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    platform TEXT NOT NULL,
    name TEXT NOT NULL,
    category TEXT NOT NULL CHECK (category IN ('IMMEDIATE', 'SHORT_TERM')),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    UNIQUE (platform, name)
);

ALTER TABLE public.client_categories ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON public.client_categories FROM PUBLIC, anon;
GRANT SELECT, INSERT, UPDATE ON public.client_categories TO authenticated;
GRANT ALL ON public.client_categories TO service_role;

DROP POLICY IF EXISTS "Staff can read client categories" ON public.client_categories;
DROP POLICY IF EXISTS "Staff can add client categories" ON public.client_categories;
DROP POLICY IF EXISTS "Staff can change client categories" ON public.client_categories;

CREATE POLICY "Staff can read client categories"
    ON public.client_categories
    FOR SELECT
    TO authenticated
    USING (public.is_active_staff());

CREATE POLICY "Staff can add client categories"
    ON public.client_categories
    FOR INSERT
    TO authenticated
    WITH CHECK (public.is_active_staff());

CREATE POLICY "Staff can change client categories"
    ON public.client_categories
    FOR UPDATE
    TO authenticated
    USING (public.is_active_staff())
    WITH CHECK (public.is_active_staff());

COMMIT;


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


-- =============================================================================
-- 26. Admin-only "delete everything": permanent wipe of business data
--
-- Adds ONE function. Running this file deletes nothing; data is deleted only when
-- an admin presses the SDAD button on the Home screen (no confirmation).
--
-- public.admin_wipe_business_data(p_confirm TEXT)
--   * admins only (public.is_admin()); p_confirm must be exactly 'DELETE EVERYTHING'
--     (the app sends it; it only stops accidental calls from other code)
--   * ALL platforms (ccai, dc, laminea, phs)
--   * hard delete (rows are gone, not archived)
--   * never stops on one table: a blocked table is retried up to 3 passes, and
--     anything still not deleted is reported back instead of undoing the rest
--
-- DELETED: estimates / quotations / returns and their items, client purchases,
--          payments, clients, client sites (site details), saved site names,
--          client categories, ledger book sheets, stock history,
--          Code Finder enquiries, enquiry items, messages, proposals, read marks
--
-- KEPT:    products (Product Master, with today's stock), staff logins (user_roles,
--          auth users), Code Finder customer logins, alternative codes and groups,
--          alternative-code audit log (it cannot be deleted by design),
--          catalogue, selection sheets (and their images), push subscriptions
--
-- Bill numbers: they are YYMM + running number, worked out from existing bills,
-- so after the wipe the next bill of each platform starts at YYMM001 by itself.
-- =============================================================================

BEGIN;

CREATE OR REPLACE FUNCTION public.admin_wipe_business_data(p_confirm TEXT)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    -- children before parents
    v_tables TEXT[] := ARRAY[
        'code_finder_proposal_items',
        'code_finder_proposals',
        'code_finder_message_reads',
        'code_finder_messages',
        'code_finder_enquiry_reads',
        'code_finder_enquiry_items',
        'code_finder_enquiries',
        'stock_history',
        'client_purchases',
        'estimate_items',
        'estimates',
        'payments',
        'ledger_book_sheets',
        'client_sites',
        'client_categories',
        'sites',
        'clients'
    ];
    v_table TEXT;
    v_count BIGINT;
    v_result JSONB := '{}'::jsonb;
    v_errors JSONB := '{}'::jsonb;
    v_failed TEXT[] := ARRAY[]::TEXT[];
    v_pass INT;
BEGIN
    IF public.is_admin() IS DISTINCT FROM TRUE THEN
        RAISE EXCEPTION 'Only an admin can delete all data.';
    END IF;
    IF p_confirm IS DISTINCT FROM 'DELETE EVERYTHING' THEN
        RAISE EXCEPTION 'Confirmation text does not match.';
    END IF;

    -- Never stops on one table: each delete runs on its own; a table that is blocked
    -- (e.g. by a link from a table not yet emptied) is retried in the next pass.
    FOR v_pass IN 1..3 LOOP
        v_failed := ARRAY[]::TEXT[];
        v_errors := '{}'::jsonb; -- only the last pass's errors are reported
        FOREACH v_table IN ARRAY v_tables LOOP
            IF to_regclass('public.' || v_table) IS NULL THEN CONTINUE; END IF;
            BEGIN
                EXECUTE format('DELETE FROM public.%I WHERE true', v_table);
                GET DIAGNOSTICS v_count = ROW_COUNT;
                v_result := v_result || jsonb_build_object(v_table,
                    COALESCE((v_result ->> v_table)::BIGINT, 0) + v_count);
            EXCEPTION WHEN OTHERS THEN
                v_failed := v_failed || v_table;
                v_errors := v_errors || jsonb_build_object(v_table, SQLERRM);
            END;
        END LOOP;
        EXIT WHEN cardinality(v_failed) = 0;
        v_tables := v_failed;
    END LOOP;

    RETURN jsonb_build_object('deleted', v_result, 'not_deleted', v_errors);
END;
$$;

REVOKE ALL ON FUNCTION public.admin_wipe_business_data(TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_wipe_business_data(TEXT) TO authenticated;

COMMIT;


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


-- =============================================================================
-- 33. Signature of the person taking delivery (signed on the staff phone at the shop)
-- Additive only: one new table. No existing table, bill, payment or balance is changed.
-- One signature per estimate. Staff can add and see it; only an admin can delete it.
-- Nobody can edit one: to replace it, an admin deletes it and it is taken again.
-- Run this in the Supabase SQL editor BEFORE deploying the code that uses it. Safe to run twice.
-- =============================================================================

BEGIN;

CREATE TABLE IF NOT EXISTS public.estimate_signatures (
    estimate_id    UUID PRIMARY KEY REFERENCES public.estimates(id) ON DELETE CASCADE,
    signer_name    TEXT NOT NULL CHECK (btrim(signer_name) <> '' AND length(signer_name) <= 100),
    image          TEXT NOT NULL CHECK (image LIKE 'data:image/png;base64,%' AND length(image) <= 100000),
    items_snapshot JSONB NOT NULL,              -- what was on the bill when it was signed
    signed_at      TIMESTAMPTZ NOT NULL DEFAULT now(),
    taken_by       UUID DEFAULT auth.uid()      -- staff login that took it
);

-- Time and staff login are set here, never by the browser. Only estimates can be signed.
CREATE OR REPLACE FUNCTION public.trg_estimate_signature_guard()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM public.estimates WHERE id = NEW.estimate_id AND type = 'ESTIMATE') THEN
        RAISE EXCEPTION 'Only an estimate can be signed.';
    END IF;
    NEW.signed_at := now();
    NEW.taken_by := auth.uid();
    RETURN NEW;
END;
$$;

REVOKE ALL ON FUNCTION public.trg_estimate_signature_guard() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS estimate_signature_guard ON public.estimate_signatures;
CREATE TRIGGER estimate_signature_guard
    BEFORE INSERT ON public.estimate_signatures
    FOR EACH ROW EXECUTE FUNCTION public.trg_estimate_signature_guard();

ALTER TABLE public.estimate_signatures ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.estimate_signatures FROM anon, authenticated;
GRANT SELECT, INSERT, DELETE ON public.estimate_signatures TO authenticated;

DROP POLICY IF EXISTS estimate_signatures_select ON public.estimate_signatures;
CREATE POLICY estimate_signatures_select ON public.estimate_signatures
    FOR SELECT TO authenticated USING (public.is_active_staff());

DROP POLICY IF EXISTS estimate_signatures_insert ON public.estimate_signatures;
CREATE POLICY estimate_signatures_insert ON public.estimate_signatures
    FOR INSERT TO authenticated WITH CHECK (public.is_active_staff());

DROP POLICY IF EXISTS estimate_signatures_delete ON public.estimate_signatures;
CREATE POLICY estimate_signatures_delete ON public.estimate_signatures
    FOR DELETE TO authenticated USING (public.is_admin());

NOTIFY pgrst, 'reload schema';

COMMIT;


-- Item-wise GST and the Normal / GST split of ledger balances.
--   estimate_items.gst_included   item ticked as GST: its rate already includes GST
--   payments.gst_amount           GST part of the payment (the rest is Normal)
--   clients.opening_balance_gst   GST part of the opening balance
--
-- Only adds columns and one read-only function. No existing row is changed.
-- Empty (NULL) means "no GST". The columns stay nullable on purpose: when only some items of a
-- bill carry the tick, the others are saved as NULL, which a NOT NULL column would refuse.
-- Run this in Supabase BEFORE deploying the code that uses it. Safe to run again.

BEGIN;

ALTER TABLE public.estimate_items ADD COLUMN IF NOT EXISTS gst_included BOOLEAN;
ALTER TABLE public.payments ADD COLUMN IF NOT EXISTS gst_amount NUMERIC(12,2);
ALTER TABLE public.clients ADD COLUMN IF NOT EXISTS opening_balance_gst NUMERIC(12,2);

-- The GST part has the same sign as the payment and is never larger than it.
ALTER TABLE public.payments DROP CONSTRAINT IF EXISTS payments_gst_amount_check;
ALTER TABLE public.payments ADD CONSTRAINT payments_gst_amount_check CHECK (
  gst_amount IS NULL OR gst_amount = 0
  OR (sign(gst_amount) = sign(amount) AND abs(gst_amount) <= abs(amount))
);

CREATE INDEX IF NOT EXISTS estimate_items_gst_idx
  ON public.estimate_items (estimate_id) WHERE gst_included;

-- GST side of the balance, one row per client that has any GST.
-- Same rules as the ledger: deleted bills still count, returns are taken off, quotations and
-- archived rows do not count. Same sum as gstBalance() in src/lib/gstSplit.js.
CREATE OR REPLACE FUNCTION public.client_gst_balances(p_platform TEXT, p_client_id UUID DEFAULT NULL)
RETURNS TABLE (client_id UUID, gst_balance NUMERIC)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp
AS $$
BEGIN
  IF NOT public.is_active_staff() THEN
    RAISE EXCEPTION 'Staff only';
  END IF;

  RETURN QUERY
  SELECT x.cid, SUM(x.amt)::NUMERIC
  FROM (
    SELECT c.id AS cid, c.opening_balance_gst AS amt
    FROM public.clients c
    WHERE c.platform = p_platform AND c.opening_balance_gst <> 0

    UNION ALL
    SELECT e.client_id,
           CASE WHEN e.type IN ('RETURN', 'DELETED_RETURN') THEN -i.amount ELSE i.amount END
    FROM public.estimate_items i
    JOIN public.estimates e ON e.id = i.estimate_id
    WHERE i.gst_included AND e.platform = p_platform AND e.client_id IS NOT NULL
      AND e.is_archived IS NOT TRUE AND e.type <> 'QUOTATION'

    UNION ALL
    SELECT p.client_id, -p.gst_amount
    FROM public.payments p
    WHERE p.platform = p_platform AND p.gst_amount <> 0 AND p.is_archived IS NOT TRUE
  ) x
  WHERE p_client_id IS NULL OR x.cid = p_client_id
  GROUP BY x.cid;
END;
$$;

REVOKE ALL ON FUNCTION public.client_gst_balances(TEXT, UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.client_gst_balances(TEXT, UUID) TO authenticated;

COMMIT;


-- =============================================================================
-- 35. Signatures on quotations too (33_delivery_signatures.sql allowed estimates only)
-- Replaces one check function. No table, bill, payment or existing signature is changed.
-- A signature stays with the bill when a quotation is dispatched and becomes an estimate.
-- Run after 33, in the Supabase SQL editor, BEFORE deploying the code. Safe to run twice.
-- =============================================================================

CREATE OR REPLACE FUNCTION public.trg_estimate_signature_guard()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
    IF NOT EXISTS (
        SELECT 1 FROM public.estimates
        WHERE id = NEW.estimate_id AND type IN ('ESTIMATE', 'QUOTATION')
    ) THEN
        RAISE EXCEPTION 'Only a quotation or an estimate can be signed.';
    END IF;
    NEW.signed_at := now();
    NEW.taken_by := auth.uid();
    RETURN NEW;
END;
$$;

REVOKE ALL ON FUNCTION public.trg_estimate_signature_guard() FROM PUBLIC, anon, authenticated;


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


-- =============================================================================
-- 37. History of every quotation / estimate / return: what changed, who, when
--
-- Recorded by the DATABASE (triggers), so every screen is covered and nothing can be
-- skipped or faked: the user comes from the login (auth.uid()), the time from the server,
-- and the copy of the bill from what was actually saved.
--
-- estimate_history: one row per change, with a full copy (snapshot) of the bill after it:
--   CREATED, EDITED, DISPATCHED (quotation -> estimate), REVERTED (estimate -> quotation),
--   DELETED, RESTORED, MARKED_PAID, SIGNED, SIGNATURE_REMOVED,
--   BASELINE (a bill made before history started: how it was before its first change).
-- One save touches a bill several times (header, items, delivery name, site link): changes
-- by the same login within 60 seconds are combined into one entry.
-- Not recorded (no change to the bill itself): the automatic site link, ledger carry-forward
-- archiving, updated_at.
--
-- Everyone with a staff login can READ it. Nobody can change or delete it from the app
-- (no insert / update / delete rights; only these trigger functions write it).
-- The admin wipe (26) is replaced so it also empties estimate_history.
--
-- Additive: one new table, trigger functions and triggers. No bill is changed.
-- =============================================================================

BEGIN;

CREATE TABLE IF NOT EXISTS public.estimate_history (
    id              BIGSERIAL PRIMARY KEY,
    estimate_id     UUID NOT NULL,            -- no link: history stays after a bill is deleted
    platform        TEXT,
    bill_number     BIGINT,
    action          TEXT NOT NULL,
    note            TEXT,
    changed_by      UUID,                     -- auth user; NULL for BASELINE
    changed_by_name TEXT,
    changed_at      TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at      TIMESTAMPTZ NOT NULL DEFAULT now(),   -- last time a combined save added to it
    snapshot        JSONB NOT NULL
);
CREATE INDEX IF NOT EXISTS estimate_history_estimate_idx ON public.estimate_history (estimate_id, id);

ALTER TABLE public.estimate_history ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.estimate_history FROM anon, authenticated;
REVOKE ALL ON SEQUENCE public.estimate_history_id_seq FROM anon, authenticated;
GRANT SELECT ON public.estimate_history TO authenticated;
DROP POLICY IF EXISTS estimate_history_select ON public.estimate_history;
CREATE POLICY estimate_history_select ON public.estimate_history
    FOR SELECT TO authenticated USING (public.is_active_staff());

-- Bill header as stored, without the columns that are not part of the bill itself.
CREATE OR REPLACE FUNCTION public.estimate_history_header(p_row public.estimates)
RETURNS JSONB
LANGUAGE sql
IMMUTABLE
AS $$
    SELECT to_jsonb(p_row) - ARRAY['id', 'created_at', 'updated_at', 'is_archived', 'site_id',
                                   'idempotency_key', 'cf20_request_payload', 'client_id']
$$;

-- Header + items (+ signer) of one bill.
CREATE OR REPLACE FUNCTION public.estimate_history_snapshot(p_id UUID, p_header JSONB)
RETURNS JSONB
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
    SELECT p_header
        || jsonb_build_object('items', coalesce((
               SELECT jsonb_agg(to_jsonb(i) - ARRAY['id', 'estimate_id', 'created_at', 'product_id']
                                ORDER BY i.serial_number, i.id)
                 FROM public.estimate_items i WHERE i.estimate_id = p_id), '[]'::JSONB))
        || jsonb_build_object('signed_by', (SELECT s.signer_name FROM public.estimate_signatures s WHERE s.estimate_id = p_id))
$$;

CREATE OR REPLACE FUNCTION public.estimate_history_actor()
RETURNS TEXT
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
    SELECT coalesce(
        (SELECT coalesce(nullif(btrim(r.alias), ''), r.username) FROM public.user_roles r WHERE r.id = auth.uid()),
        (SELECT split_part(u.email, '@', 1) FROM auth.users u WHERE u.id = auth.uid()),
        'System')
$$;

-- Write one change. p_old_header: the header BEFORE this change (for the baseline of an
-- older bill); p_header: the header to store (NULL = read the bill now).
CREATE OR REPLACE FUNCTION public.estimate_history_record(
    p_estimate_id UUID, p_action TEXT, p_header JSONB DEFAULT NULL,
    p_old_header JSONB DEFAULT NULL, p_note TEXT DEFAULT NULL)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_header JSONB := p_header;
    v_snap   JSONB;
    v_last   public.estimate_history%ROWTYPE;
    v_uid    UUID := auth.uid();
BEGIN
    IF v_header IS NULL THEN
        SELECT public.estimate_history_header(e) INTO v_header FROM public.estimates e WHERE e.id = p_estimate_id;
        IF v_header IS NULL THEN RETURN; END IF;   -- bill already gone (cascade of a delete)
    END IF;

    SELECT * INTO v_last FROM public.estimate_history
     WHERE estimate_id = p_estimate_id ORDER BY id DESC LIMIT 1;

    -- A bill from before history started: keep how it was, before this first change.
    IF NOT FOUND AND p_action <> 'CREATED' THEN
        INSERT INTO public.estimate_history (estimate_id, platform, bill_number, action, changed_by, changed_by_name, snapshot)
        VALUES (p_estimate_id, v_header->>'platform', (v_header->>'bill_number')::BIGINT, 'BASELINE', NULL,
                'Before history started',
                public.estimate_history_snapshot(p_estimate_id, coalesce(p_old_header, v_header)));
        SELECT * INTO v_last FROM public.estimate_history
         WHERE estimate_id = p_estimate_id ORDER BY id DESC LIMIT 1;
    END IF;

    v_snap := public.estimate_history_snapshot(p_estimate_id, v_header);

    -- Same save (same login, within 60 s): add to the entry it started.
    IF p_action = 'EDITED' AND v_last.id IS NOT NULL
       AND v_last.changed_by IS NOT DISTINCT FROM v_uid AND v_uid IS NOT NULL
       AND v_last.action IN ('CREATED', 'EDITED', 'DISPATCHED', 'REVERTED', 'RESTORED')
       AND v_last.updated_at > now() - INTERVAL '60 seconds' THEN
        UPDATE public.estimate_history
           SET snapshot = v_snap, updated_at = now(),
               bill_number = (v_header->>'bill_number')::BIGINT
         WHERE id = v_last.id;
        -- A save that ended up changing nothing (items removed and added back the same):
        -- drop the entry so the history shows only real changes.
        IF v_last.action = 'EDITED' AND EXISTS (
            SELECT 1 FROM public.estimate_history p
             WHERE p.estimate_id = p_estimate_id AND p.id < v_last.id AND p.snapshot = v_snap
               AND p.id = (SELECT max(id) FROM public.estimate_history q WHERE q.estimate_id = p_estimate_id AND q.id < v_last.id)) THEN
            DELETE FROM public.estimate_history WHERE id = v_last.id;
        END IF;
        RETURN;
    END IF;

    -- Nothing on the bill actually changed.
    IF p_action = 'EDITED' AND v_last.id IS NOT NULL AND v_last.snapshot = v_snap THEN
        RETURN;
    END IF;

    INSERT INTO public.estimate_history (estimate_id, platform, bill_number, action, note, changed_by, changed_by_name, snapshot)
    VALUES (p_estimate_id, v_header->>'platform', (v_header->>'bill_number')::BIGINT, p_action, p_note,
            v_uid, public.estimate_history_actor(), v_snap);
END;
$$;

-- ---- Triggers ----

CREATE OR REPLACE FUNCTION public.trg_estimate_history_bill()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_old JSONB;
    v_new JSONB;
    v_action TEXT := 'EDITED';
BEGIN
    IF TG_OP = 'INSERT' THEN
        PERFORM public.estimate_history_record(NEW.id, 'CREATED');
        RETURN NEW;
    END IF;

    IF TG_OP = 'DELETE' THEN   -- BEFORE DELETE: the items are still there
        PERFORM public.estimate_history_record(OLD.id, 'DELETED', public.estimate_history_header(OLD));
        RETURN OLD;
    END IF;

    v_old := public.estimate_history_header(OLD);
    v_new := public.estimate_history_header(NEW);
    IF v_old = v_new THEN RETURN NEW; END IF;   -- only site link / archive / updated_at changed

    IF OLD.type IS DISTINCT FROM NEW.type THEN
        v_action := CASE
            WHEN OLD.type = 'QUOTATION' AND NEW.type = 'ESTIMATE' THEN 'DISPATCHED'
            WHEN OLD.type = 'ESTIMATE' AND NEW.type = 'QUOTATION' THEN 'REVERTED'
            WHEN NEW.type LIKE 'DELETED%' THEN 'DELETED'
            WHEN OLD.type LIKE 'DELETED%' THEN 'RESTORED'
            ELSE 'EDITED' END;
    ELSIF (v_old ? 'short_term_paid_at') AND (v_old->>'short_term_paid_at') IS NULL AND (v_new->>'short_term_paid_at') IS NOT NULL THEN
        v_action := 'MARKED_PAID';
    END IF;

    PERFORM public.estimate_history_record(NEW.id, v_action, v_new, v_old);
    RETURN NEW;
END;
$$;

CREATE OR REPLACE FUNCTION public.trg_estimate_history_items()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_id UUID;
BEGIN
    IF TG_OP = 'INSERT' THEN
        FOR v_id IN SELECT DISTINCT estimate_id FROM new_rows LOOP
            PERFORM public.estimate_history_record(v_id, 'EDITED');
        END LOOP;
    ELSIF TG_OP = 'DELETE' THEN
        FOR v_id IN SELECT DISTINCT estimate_id FROM old_rows LOOP
            PERFORM public.estimate_history_record(v_id, 'EDITED');
        END LOOP;
    ELSE
        FOR v_id IN SELECT estimate_id FROM new_rows UNION SELECT estimate_id FROM old_rows LOOP
            PERFORM public.estimate_history_record(v_id, 'EDITED');
        END LOOP;
    END IF;
    RETURN NULL;
END;
$$;

CREATE OR REPLACE FUNCTION public.trg_estimate_history_signature()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
    IF TG_OP = 'INSERT' THEN
        PERFORM public.estimate_history_record(NEW.estimate_id, 'SIGNED', NULL, NULL, NEW.signer_name);
        RETURN NEW;
    END IF;
    PERFORM public.estimate_history_record(OLD.estimate_id, 'SIGNATURE_REMOVED', NULL, NULL, OLD.signer_name);
    RETURN OLD;
END;
$$;

REVOKE ALL ON FUNCTION public.estimate_history_header(public.estimates) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.estimate_history_snapshot(UUID, JSONB) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.estimate_history_actor() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.estimate_history_record(UUID, TEXT, JSONB, JSONB, TEXT) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.trg_estimate_history_bill() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.trg_estimate_history_items() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.trg_estimate_history_signature() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS estimate_history_insert ON public.estimates;
CREATE TRIGGER estimate_history_insert AFTER INSERT ON public.estimates
    FOR EACH ROW EXECUTE FUNCTION public.trg_estimate_history_bill();
DROP TRIGGER IF EXISTS estimate_history_update ON public.estimates;
CREATE TRIGGER estimate_history_update AFTER UPDATE ON public.estimates
    FOR EACH ROW EXECUTE FUNCTION public.trg_estimate_history_bill();
DROP TRIGGER IF EXISTS estimate_history_delete ON public.estimates;
CREATE TRIGGER estimate_history_delete BEFORE DELETE ON public.estimates
    FOR EACH ROW EXECUTE FUNCTION public.trg_estimate_history_bill();

DROP TRIGGER IF EXISTS estimate_history_items_insert ON public.estimate_items;
CREATE TRIGGER estimate_history_items_insert AFTER INSERT ON public.estimate_items
    REFERENCING NEW TABLE AS new_rows FOR EACH STATEMENT EXECUTE FUNCTION public.trg_estimate_history_items();
DROP TRIGGER IF EXISTS estimate_history_items_update ON public.estimate_items;
CREATE TRIGGER estimate_history_items_update AFTER UPDATE ON public.estimate_items
    REFERENCING NEW TABLE AS new_rows OLD TABLE AS old_rows FOR EACH STATEMENT EXECUTE FUNCTION public.trg_estimate_history_items();
DROP TRIGGER IF EXISTS estimate_history_items_delete ON public.estimate_items;
CREATE TRIGGER estimate_history_items_delete AFTER DELETE ON public.estimate_items
    REFERENCING OLD TABLE AS old_rows FOR EACH STATEMENT EXECUTE FUNCTION public.trg_estimate_history_items();

DROP TRIGGER IF EXISTS estimate_history_signature_insert ON public.estimate_signatures;
CREATE TRIGGER estimate_history_signature_insert AFTER INSERT ON public.estimate_signatures
    FOR EACH ROW EXECUTE FUNCTION public.trg_estimate_history_signature();
DROP TRIGGER IF EXISTS estimate_history_signature_delete ON public.estimate_signatures;
CREATE TRIGGER estimate_history_signature_delete AFTER DELETE ON public.estimate_signatures
    FOR EACH ROW EXECUTE FUNCTION public.trg_estimate_history_signature();

-- ---- Admin wipe (26) again, now also emptying estimate_history ----
CREATE OR REPLACE FUNCTION public.admin_wipe_business_data(p_confirm TEXT)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    -- children before parents
    v_tables TEXT[] := ARRAY[
        'code_finder_proposal_items',
        'code_finder_proposals',
        'code_finder_message_reads',
        'code_finder_messages',
        'code_finder_enquiry_reads',
        'code_finder_enquiry_items',
        'code_finder_enquiries',
        'stock_history',
        'client_purchases',
        'estimate_items',
        'estimates',
        'payments',
        'ledger_book_sheets',
        'client_sites',
        'client_categories',
        'sites',
        'clients',
        'estimate_history'   -- last: deleting the bills above adds DELETED entries
    ];
    v_table TEXT;
    v_count BIGINT;
    v_result JSONB := '{}'::jsonb;
    v_errors JSONB := '{}'::jsonb;
    v_failed TEXT[] := ARRAY[]::TEXT[];
    v_pass INT;
BEGIN
    IF public.is_admin() IS DISTINCT FROM TRUE THEN
        RAISE EXCEPTION 'Only an admin can delete all data.';
    END IF;
    IF p_confirm IS DISTINCT FROM 'DELETE EVERYTHING' THEN
        RAISE EXCEPTION 'Confirmation text does not match.';
    END IF;

    -- Never stops on one table: each delete runs on its own; a table that is blocked
    -- (e.g. by a link from a table not yet emptied) is retried in the next pass.
    FOR v_pass IN 1..3 LOOP
        v_failed := ARRAY[]::TEXT[];
        v_errors := '{}'::jsonb; -- only the last pass's errors are reported
        FOREACH v_table IN ARRAY v_tables LOOP
            IF to_regclass('public.' || v_table) IS NULL THEN CONTINUE; END IF;
            BEGIN
                EXECUTE format('DELETE FROM public.%I WHERE true', v_table);
                GET DIAGNOSTICS v_count = ROW_COUNT;
                v_result := v_result || jsonb_build_object(v_table,
                    COALESCE((v_result ->> v_table)::BIGINT, 0) + v_count);
            EXCEPTION WHEN OTHERS THEN
                v_failed := v_failed || v_table;
                v_errors := v_errors || jsonb_build_object(v_table, SQLERRM);
            END;
        END LOOP;
        EXIT WHEN cardinality(v_failed) = 0;
        v_tables := v_failed;
    END LOOP;

    RETURN jsonb_build_object('deleted', v_result, 'not_deleted', v_errors);
END;
$$;

REVOKE ALL ON FUNCTION public.admin_wipe_business_data(TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_wipe_business_data(TEXT) TO authenticated;

NOTIFY pgrst, 'reload schema';

COMMIT;
