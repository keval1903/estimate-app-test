// Small pieces for the GST split on statement sheets. Part of what the party sees.
import { splitBalance } from '../lib/gstSplit'
import { FINAL_COLOR } from './PaymentLabel.jsx'

const money = n => {
  const v = Number(n) || 0
  return v.toLocaleString('en-IN', { minimumFractionDigits: v % 1 === 0 ? 0 : 2, maximumFractionDigits: 2 })
}
export const sideText = n => n < 0 ? `${money(-n)} advance` : money(n)

/** "GST" when the whole amount is GST, "GST 30,000 · Normal 20,000" when only a part is, nothing otherwise. */
export function GstTag({ amount, gst }) {
  const a = Number(amount) || 0
  const g = Number(gst) || 0
  if (!g) return null
  const s = a < 0 ? -1 : 1
  const text = Math.abs(a - g) < 0.005 ? 'GST' : `GST ${money(g * s)} · Normal ${money((a - g) * s)}`
  return <span style={{ marginLeft: 6, padding: '0 4px', border: '1px solid #1e40af', borderRadius: 3, color: '#1e40af', fontSize: 10, fontWeight: 700, whiteSpace: 'nowrap' }}>{text}</span>
}

/** Normal, GST and Total outstanding, under a sheet (not one of its lines). */
export function GstOutstanding({ total, gst }) {
  const s = splitBalance(total, gst)
  const cell = { border: '1px solid #000', padding: '3px 6px', fontSize: 12 }
  const row = (label, value, bold) => (
    <tr style={bold ? { background: '#f8fafc', fontWeight: 700 } : {}}>
      <td style={cell}>{label}</td>
      <td style={{ ...cell, textAlign: 'right', whiteSpace: 'nowrap', ...(bold ? { background: FINAL_COLOR } : {}) }}>{sideText(value)}</td>
    </tr>
  )
  return (
    <table style={{ borderCollapse: 'collapse', margin: '8px 0 0 auto', minWidth: 240 }}>
      <tbody>
        {row('Normal outstanding', s.normal)}
        {row('GST outstanding', s.gst)}
        {row('Total outstanding', total, true)}
      </tbody>
    </table>
  )
}
