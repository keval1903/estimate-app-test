// How a payment reads on the client's statement: "Cash · REF 123 · 2nd floor advance".
const clean = v => String(v || '').trim().replace(/\s+/g, ' ')

/** The remark typed with a payment. The form's own default text is not a remark. */
export function paymentRemark(p) {
  const text = clean(p.description)
  const skip = ['payment received', clean(p.paymentMode).toLowerCase(), clean(p.reference).toLowerCase()]
  return text && !skip.includes(text.toLowerCase()) ? text : ''
}

export function paymentLabel(p) {
  if (!p.paymentMode) return [p.description || 'Payment', p.reference].filter(Boolean).join(' · ')
  return [p.paymentMode, p.reference, paymentRemark(p)].filter(Boolean).join(' · ')
}

/** The same label in two parts, so only the payment method is coloured on the statement. */
export function paymentLabelParts(p) {
  const label = paymentLabel(p)
  const method = p.paymentMode && clean(p.paymentMode).toLowerCase() !== 'adjustment' ? p.paymentMode : ''
  return { method, rest: label.slice(method.length) }
}
