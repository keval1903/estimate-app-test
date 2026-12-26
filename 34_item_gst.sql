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
