// Normal / GST split of a ledger client's balance (pure functions, no Supabase calls).
//
//  - An item ticked as GST (estimate_items.gst_included) has GST inside its rate. Its full
//    amount counts on the GST side; nothing is ever added on top.
//  - payments.gst_amount is the GST part of that payment. The rest of it is Normal.
//  - clients.opening_balance_gst is the GST part of the opening balance.
//  - Normal is always "total minus GST", so the two sides always add up to the ledger balance.
//
// The same sum is done in the database by client_gst_balances() (34_item_gst.sql).
// If a rule changes here, change it there too.

const num = (v) => { const n = Number(v); return Number.isFinite(n) ? n : 0 }
const round2 = (n) => {
  const r = Math.round((Math.abs(n) + Number.EPSILON) * 100) / 100
  return r === 0 ? 0 : (n < 0 ? -r : r)
}

/** Is this item ticked as GST? Empty (old items) means no. */
export const itemIsGst = (item) => item?.gst_included === true

/** Total amount of the GST items of one bill. */
export function billGstAmount(items = []) {
  return round2(items.reduce((sum, it) => sum + (itemIsGst(it) ? num(it.amount) : 0), 0))
}

/** How a bill type counts: +1 adds to the balance, -1 takes off, 0 not counted (same as the ledger). */
export function billSign(type) {
  if (type === 'QUOTATION') return 0
  if (type === 'RETURN' || type === 'DELETED_RETURN') return -1
  return 1
}

/**
 * GST side of a client's balance.
 * @param {object} args.client      row from `clients`
 * @param {Array}  args.estimates   rows from `estimates` of this client
 * @param {object} args.itemsById   { [estimateId]: estimate_items rows }
 * @param {Array}  args.payments    rows from `payments` of this client
 * @returns {{ gst: number, hasGst: boolean }}
 */
export function gstBalance({ client, estimates = [], itemsById = {}, payments = [] }) {
  const opening = num(client?.opening_balance_gst)
  let gst = opening
  let hasGst = opening !== 0

  for (const e of estimates) {
    if (e.is_archived) continue
    const sign = billSign(e.type)
    const items = itemsById[e.id] || []
    if (sign === 0 || !items.some(itemIsGst)) continue
    hasGst = true
    gst += sign * billGstAmount(items)
  }
  for (const p of payments) {
    if (p.is_archived) continue
    const part = num(p.gst_amount)
    if (part === 0) continue
    hasGst = true
    gst -= part
  }
  return { gst: round2(gst), hasGst }
}

/** Split a balance into its two sides. A minus side is an advance and stays on its own side. */
export function splitBalance(total, gst) {
  const g = round2(num(gst))
  return { gst: g, normal: round2(num(total) - g) }
}

/**
 * The GST part to save for a payment.
 * @param {'NORMAL'|'GST'|'SPLIT'} kind  what staff picked
 * @param {number|string} amount         the full payment (minus for a manual debit)
 * @param {number|string} [gstPart]      only for SPLIT, typed without a minus
 * @returns {{ gstAmount: number|null, error: string }}
 */
export function paymentGstPart(kind, amount, gstPart) {
  const total = round2(num(amount))
  if (total === 0) return { gstAmount: null, error: 'Enter the amount' }
  if (kind === 'NORMAL') return { gstAmount: 0, error: '' }
  if (kind === 'GST') return { gstAmount: total, error: '' }
  if (kind === 'SPLIT') {
    const part = round2(num(gstPart))
    if (part <= 0) return { gstAmount: null, error: 'Enter the GST part' }
    if (part >= Math.abs(total)) return { gstAmount: null, error: 'The GST part must be less than the full amount' }
    return { gstAmount: total < 0 ? -part : part, error: '' }
  }
  return { gstAmount: null, error: 'Choose Normal, GST or Split' }
}

/** What was picked for a saved payment. A payment with no GST part saved counts as Normal. */
export function paymentKind(payment) {
  const part = round2(num(payment?.gst_amount))
  if (part === 0) return 'NORMAL'
  return part === round2(num(payment.amount)) ? 'GST' : 'SPLIT'
}
