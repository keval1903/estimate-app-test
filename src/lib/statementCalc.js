// Pure calculation for the client Statement view.
// Mirrors the balance rules of src/pages/ClientLedger.jsx (read-only, no Supabase calls here).
// Rules copied from the ledger:
//  - BILL / DELETED_ESTIMATE / any other non-special estimate type -> debit = grand_total
//  - RETURN / DELETED_RETURN -> credit = grand_total
//  - QUOTATION -> zero effect
//  - payment amount >= 0 -> credit; amount < 0 -> "manual debit"
//  - archived rows are excluded from the active statement
//  - sort by parsed date, then by creation time (created_at) so same-day bills and
//    payments keep the order they were entered, then by bill number, then original order
//    (rows without created_at count as time 0, so old behaviour is kept when it is missing)

export function parseDate(dateStr) {
  if (!dateStr) return new Date(0)
  const s = String(dateStr).split('T')[0]
  const parts = s.replace(/\//g, '-').split('-')
  if (parts.length === 3 && parts[2].length === 4) {
    return new Date(`${parts[2]}-${parts[1]}-${parts[0]}T00:00:00`)
  }
  if (parts.length === 3 && parts[0].length === 4) {
    return new Date(`${parts[0]}-${parts[1]}-${parts[2]}T00:00:00`)
  }
  const d = new Date(dateStr)
  if (!isNaN(d.getTime())) return d
  return new Date(0)
}

export function normalizeDateString(dateStr) {
  if (!dateStr) return ''
  const s = String(dateStr).split('T')[0]
  const parts = s.replace(/\//g, '-').split('-')
  if (parts.length === 3) {
    if (parts[2].length === 4) {
      return `${parts[2]}-${parts[1].padStart(2, '0')}-${parts[0].padStart(2, '0')}`
    }
    if (parts[0].length === 4) {
      return `${parts[0]}-${parts[1].padStart(2, '0')}-${parts[2].padStart(2, '0')}`
    }
  }
  const d = new Date(dateStr)
  if (!isNaN(d.getTime())) {
    return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`
  }
  return ''
}

export const ADJUSTMENT_MODE = 'adjustment'

function isAdjustmentPayment(p) {
  return String(p.payment_mode || '').trim().toLowerCase() === ADJUSTMENT_MODE
}

const createdMs = (v) => {
  if (!v) return 0
  const t = new Date(v).getTime()
  return isNaN(t) ? 0 : t
}

const round2 = (n) => Math.round((Number(n) + Number.EPSILON) * 100) / 100

/**
 * @param {object} args
 * @param {object} args.client      row from `clients`
 * @param {Array}  args.estimates   rows from `estimates` for this client + platform
 * @param {Array}  args.payments    rows from `payments` for this client + platform
 * @param {string} [args.fromDate]  'YYYY-MM-DD' (inclusive)
 * @param {string} [args.toDate]    'YYYY-MM-DD' (inclusive)
 * @param {boolean} [args.includeQuotes=false]
 */
export function buildStatement({
  client,
  estimates = [],
  payments = [],
  fromDate = null,
  toDate = null,
  includeQuotes = false
}) {
  const entries = []

  const ob0 = Number(client?.opening_balance) || 0
  const obGst = Number(client?.opening_balance_gst) || 0
  if (ob0 || obGst) {
    entries.push({
      date: client.created_at,
      kind: 'OPENING',
      description: 'Opening Balance',
      createdAt: 0,
      debit: ob0 > 0 ? ob0 : 0,
      credit: ob0 < 0 ? Math.abs(ob0) : 0,
      gstAmount: obGst
    })
  }

  for (const e of estimates) {
    if (e.is_archived) continue
    const base = {
      date: e.bill_date,
      ref: e.id,
      billNumber: e.bill_number,
      createdAt: createdMs(e.created_at),
      grandTotal: Number(e.grand_total) || 0,
      type: e.type
    }
    if (e.type === 'QUOTATION') {
      entries.push({ ...base, kind: 'QUOTE', debit: 0, credit: 0 })
    } else if (e.type === 'RETURN') {
      entries.push({ ...base, kind: 'RETURN', debit: 0, credit: e.grand_total })
    } else if (e.type === 'DELETED_RETURN') {
      entries.push({ ...base, kind: 'RETURN', debit: 0, credit: e.grand_total, isDeleted: true })
    } else if (e.type === 'DELETED_ESTIMATE') {
      entries.push({ ...base, kind: 'BILL', debit: e.grand_total, credit: 0, isDeleted: true })
    } else {
      entries.push({ ...base, kind: 'BILL', debit: e.grand_total, credit: 0 })
    }
  }

  for (const p of payments) {
    if (p.is_archived) continue
    const adj = isAdjustmentPayment(p)
    const base = {
      date: p.payment_date,
      ref: p.id,
      createdAt: createdMs(p.created_at),
      description: p.description || '',
      paymentMode: p.payment_mode || '',
      reference: p.reference_number || '',
      isAdjustment: adj,
      gstAmount: Number(p.gst_amount) || 0 // GST part, same sign as the payment
    }
    if (Number(p.amount) < 0) {
      entries.push({ ...base, kind: 'MANUAL_DEBIT', debit: Math.abs(Number(p.amount)), credit: 0 })
    } else {
      entries.push({ ...base, kind: 'PAYMENT', debit: 0, credit: p.amount })
    }
  }

  entries.sort((a, b) => {
    const dateDiff = parseDate(a.date) - parseDate(b.date)
    if (dateDiff !== 0) return dateDiff
    const timeDiff = (a.createdAt || 0) - (b.createdAt || 0)
    if (timeDiff !== 0) return timeDiff
    if (a.billNumber && b.billNumber) return a.billNumber - b.billNumber
    return 0
  })

  let running = 0
  const withBalance = entries.map(e => {
    running = running + Number(e.debit) - Number(e.credit)
    return { ...e, balance: round2(running) }
  })

  const fd = fromDate || null
  const td = toDate || null

  let broughtForward = 0
  if (fd) {
    const prior = withBalance.filter(r => normalizeDateString(r.date) < fd)
    broughtForward = prior.length > 0 ? prior[prior.length - 1].balance : 0
  }

  let rows = withBalance.filter(r => {
    const d = normalizeDateString(r.date)
    if (fd && d < fd) return false
    if (td && d > td) return false
    return true
  })
  if (!includeQuotes) rows = rows.filter(r => r.kind !== 'QUOTE')

  const totals = {
    billed: 0,
    deletedBilled: 0,
    returns: 0,
    received: 0,
    adjustmentsNet: 0,   // positive = reduces what the client owes
    manualDebits: 0,
    openingEntry: 0
  }
  for (const r of rows) {
    if (r.kind === 'BILL') {
      totals.billed += Number(r.debit)
      if (r.isDeleted) totals.deletedBilled += Number(r.debit)
    } else if (r.kind === 'RETURN') {
      totals.returns += Number(r.credit)
    } else if (r.kind === 'PAYMENT') {
      if (r.isAdjustment) totals.adjustmentsNet += Number(r.credit)
      else totals.received += Number(r.credit)
    } else if (r.kind === 'MANUAL_DEBIT') {
      if (r.isAdjustment) totals.adjustmentsNet -= Number(r.debit)
      else totals.manualDebits += Number(r.debit)
    } else if (r.kind === 'OPENING') {
      totals.openingEntry += Number(r.debit) - Number(r.credit)
    }
  }
  for (const k of Object.keys(totals)) totals[k] = round2(totals[k])

  const allRowsInPeriod = withBalance.filter(r => {
    const d = normalizeDateString(r.date)
    if (fd && d < fd) return false
    if (td && d > td) return false
    return true
  })
  const closingBalance = allRowsInPeriod.length > 0
    ? allRowsInPeriod[allRowsInPeriod.length - 1].balance
    : round2(broughtForward)

  return { broughtForward: round2(broughtForward), rows, totals, closingBalance }
}
