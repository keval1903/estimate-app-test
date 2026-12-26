// Delivery signature helpers (no database or screen code, so they can be tested).

const num = v => Math.round((Number(v) || 0) * 100) / 100
const text = v => String(v || '').trim().toUpperCase().replace(/\s+/g, ' ')

/** What was handed over: saved with the signature. Rates are left out on purpose. */
export const itemsSnapshot = items => (items || []).map(it => ({
  product: text(it.alternative_code_snapshot || it.product_name_snapshot),
  unit: text(it.unit_snapshot),
  qty: num(it.quantity),
  nos: num(it.nos)
}))

/** Has the bill changed since it was signed? Order and rates do not matter. */
export function changedSinceSigned(snapshot, items) {
  const key = list => list.map(s => [s.product, s.unit, num(s.qty), num(s.nos)].join('|')).sort().join('\n')
  return key(Array.isArray(snapshot) ? snapshot : []) !== key(itemsSnapshot(items))
}

/** Name line on the statement: "LEGACY AQUA 1103 · MAHAVEER", or one name when both are the same. */
export function signedNameText(deliveredTo, signer) {
  const a = String(deliveredTo || '').trim()
  const b = String(signer || '').trim()
  return !b || text(a) === text(b) ? a : [a, b].filter(Boolean).join(' · ')
}

/** Total length of the drawing, so an empty box or a dot is not accepted. */
export const inkLength = strokes => strokes.reduce((sum, s) =>
  sum + s.slice(1).reduce((t, p, i) => t + Math.hypot(p.x - s[i].x, p.y - s[i].y), 0), 0)

/** The table is not there yet (33_delivery_signatures.sql not run). */
export const signatureTableMissing = e =>
  e?.code === 'PGRST205' || e?.code === '42P01' || /estimate_signatures.*(schema cache|does not exist)/i.test(e?.message || '')
