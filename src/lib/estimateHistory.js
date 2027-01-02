// Plain-words description of a bill's history (37_estimate_history.sql).
// Each history row holds a full copy of the bill after the change; the changes are found by
// comparing it with the copy before it.

import { formatBillNumber } from './formatters.js'

const PIECE = new Set(['SQFT', 'INCH', 'FEET'])

const HEADER_FIELDS = [
  ['type', 'Type'],
  ['bill_number', 'Bill no.'],
  ['bill_date', 'Date'],
  ['client_name', 'Client'],
  ['client_mobile', 'Mobile'],
  ['client_category', 'Category'],
  ['site_name', 'Site'],
  ['order_by', 'Order by'],
  ['received_by', 'Delivered to'],
  ['prepared_by', 'Prepared by'],
  ['transport', 'Transport'],
  ['gst_percent', 'GST %'],
  ['grand_total', 'Total'],
]

const TYPE_NAMES = { QUOTATION: 'Quotation', ESTIMATE: 'Estimate', RETURN: 'Sales return', DELETED_ESTIMATE: 'Deleted estimate', DELETED_RETURN: 'Deleted return' }

const blank = v => v === null || v === undefined || String(v).trim() === ''
const n = v => {
  const x = Math.round((Number(v) || 0) * 100) / 100
  return Number.isInteger(x) ? String(x) : x.toFixed(2).replace(/\.?0+$/, '')
}
export const money = v => '₹' + (Number(v) || 0).toLocaleString('en-IN', { minimumFractionDigits: 2, maximumFractionDigits: 2 })

function headerValue(key, v) {
  if (blank(v)) return '(blank)'
  if (key === 'type') return TYPE_NAMES[v] || v
  if (key === 'bill_number') return formatBillNumber(v)
  if (key === 'grand_total') return money(v)
  if (key === 'gst_percent') return `${n(v)}%`
  return String(v)
}

// Quantity of one item as shown on the bill.
export function itemQty(it) {
  if (PIECE.has(it.calculation_type_snapshot)) {
    const size = it.length_snapshot && it.width_snapshot ? ` (${n(it.length_snapshot)}×${n(it.width_snapshot)})` : ''
    return `${n(it.nos)} Nos.${size}`
  }
  return `${n(it.quantity)} ${it.unit_snapshot || ''}`.trim()
}

const itemKey = it => `${it.product_name_snapshot}|${it.length_snapshot ?? ''}|${it.width_snapshot ?? ''}`

function itemLine(it) {
  let s = `${it.product_name_snapshot} — ${itemQty(it)} @ ${money(it.rate)}`
  if (Number(it.discount_percent)) s += `, ${n(it.discount_percent)}% off`
  if (!blank(it.remark)) s += ` (${it.remark})`
  return s
}

function itemChanges(a, b) {
  const out = []
  const qa = PIECE.has(a.calculation_type_snapshot) ? a.nos : a.quantity
  const qb = PIECE.has(b.calculation_type_snapshot) ? b.nos : b.quantity
  if (Number(qa) !== Number(qb)) out.push(`qty ${n(qa)} → ${n(qb)}`)
  if (Number(a.rate) !== Number(b.rate)) out.push(`rate ${money(a.rate)} → ${money(b.rate)}`)
  if (Number(a.discount_percent || 0) !== Number(b.discount_percent || 0)) out.push(`discount ${n(a.discount_percent)}% → ${n(b.discount_percent)}%`)
  if ((a.remark || '') !== (b.remark || '')) out.push(`remark "${a.remark || ''}" → "${b.remark || ''}"`)
  if (!!a.gst_included !== !!b.gst_included) out.push(b.gst_included ? 'marked GST' : 'GST removed')
  if (!out.length && Number(a.amount) !== Number(b.amount)) out.push(`amount ${money(a.amount)} → ${money(b.amount)}`)
  return out
}

// List of plain-words changes from one copy of the bill to the next.
export function describeChanges(prev, cur) {
  if (!prev || !cur) return []
  const lines = []
  for (const [key, label] of HEADER_FIELDS) {
    const a = prev[key], b = cur[key]
    if (blank(a) && blank(b)) continue
    if (key === 'grand_total' || key === 'gst_percent' ? Number(a) === Number(b) : String(a ?? '') === String(b ?? '')) continue
    lines.push(`${label}: ${headerValue(key, a)} → ${headerValue(key, b)}`)
  }

  // Items: matched by product and size; duplicates are paired in order.
  const before = new Map(), after = new Map()
  for (const it of prev.items || []) { const k = itemKey(it); if (!before.has(k)) before.set(k, []); before.get(k).push(it) }
  for (const it of cur.items || []) { const k = itemKey(it); if (!after.has(k)) after.set(k, []); after.get(k).push(it) }
  const keys = [...new Set([...before.keys(), ...after.keys()])]
  const itemLines = []
  for (const k of keys) {
    const a = before.get(k) || [], b = after.get(k) || []
    for (let i = 0; i < Math.max(a.length, b.length); i++) {
      if (a[i] && b[i]) {
        const ch = itemChanges(a[i], b[i])
        if (ch.length) itemLines.push(`${b[i].product_name_snapshot}: ${ch.join(', ')}`)
      } else if (b[i]) itemLines.push(`Added: ${itemLine(b[i])}`)
      else itemLines.push(`Removed: ${itemLine(a[i])}`)
    }
  }
  // Total last, after the item lines it comes from.
  const totalIdx = lines.findIndex(l => l.startsWith('Total:'))
  const total = totalIdx >= 0 ? lines.splice(totalIdx, 1) : []
  return [...lines, ...itemLines, ...total]
}

export function actionLabel(row) {
  const type = TYPE_NAMES[row.snapshot?.type] || 'Bill'
  switch (row.action) {
    case 'CREATED': return `Created as ${type.toLowerCase()}`
    case 'EDITED': return 'Edited'
    case 'DISPATCHED': return 'Dispatched (quotation → estimate)'
    case 'REVERTED': return 'Reverted to quotation'
    case 'DELETED': return 'Deleted'
    case 'RESTORED': return 'Restored'
    case 'MARKED_PAID': return 'Marked paid'
    case 'SIGNED': return row.note ? `Signed by ${row.note}` : 'Signed'
    case 'SIGNATURE_REMOVED': return 'Signature removed'
    case 'BASELINE': return 'Before history started'
    default: return row.action
  }
}

// Short summary of a whole copy (for entries with nothing to compare against).
export function summary(snap) {
  const items = snap?.items || []
  return `${items.length} ${items.length === 1 ? 'item' : 'items'} · Total ${money(snap?.grand_total)}`
}
