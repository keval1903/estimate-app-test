// "This payment is for: Normal / GST / Split" - shared by the payment forms of ClientLedger and
// ClientStatement. Shown only when the client has GST; other clients never see it and their
// payments are saved exactly as before.
import { useRef, useState } from 'react'
import { fetchClientGst } from '../lib/clientGst'
import { paymentGstPart, paymentKind, splitBalance } from '../lib/gstSplit'

const money = n => (Number(n) || 0).toLocaleString('en-IN', { maximumFractionDigits: 2 })
const sideText = n => n < 0 ? `₹${money(-n)} advance` : `₹${money(n)}`

export function usePaymentGst(platform, clientId) {
  const [status, setStatus] = useState('no') // no | loading | yes | error
  const [gst, setGst] = useState(0)
  const [kind, setKind] = useState('')
  const [part, setPart] = useState('')
  const [isEdit, setIsEdit] = useState(false)
  const [problem, setProblem] = useState('')
  const run = useRef(0)

  async function check() {
    if (platform !== 'ccai') { setStatus('no'); return }
    const mine = ++run.current
    setStatus('loading')
    try {
      const r = await fetchClientGst(platform, clientId)
      if (mine !== run.current) return
      setGst(r.gst)
      setStatus(r.hasGst ? 'yes' : 'no')
    } catch (e) {
      console.error('GST check failed:', e)
      if (mine === run.current) setStatus('error')
    }
  }

  /** Call when the payment form opens. Pass the payment when editing. */
  function start(payment = null) {
    const k = payment ? paymentKind(payment) : ''
    setIsEdit(!!payment)
    setKind(k)
    setPart(k === 'SPLIT' ? String(Math.abs(Number(payment.gst_amount))) : '')
    setProblem('')
    check()
  }

  /** Call on save. Returns { fields } to add to the payment, or { error } when it must not be saved yet. */
  function resolve(amount) {
    if (status === 'no') return { fields: {} }
    if (status === 'loading') return fail('Checking GST for this client. Tap Save again in a moment.')
    if (status === 'error') { check(); return fail('Could not check GST for this client. Trying again, then tap Save.') }
    const r = paymentGstPart(kind, amount, part)
    return r.error ? fail(r.error) : { fields: { gst_amount: r.gstAmount } }
  }
  function fail(error) { setProblem(error); return { error } }

  return {
    start, resolve,
    props: { status, gst, kind, part, isEdit, problem, onKind: k => { setKind(k); setProblem('') }, onPart: v => { setPart(v); setProblem('') } }
  }
}

/** @param {number} balance  the client's full outstanding now */
export default function PaymentGstField({ status, gst, kind, part, isEdit, problem, onKind, onPart, amount, balance }) {
  if (status !== 'yes') {
    return problem && status !== 'no' ? <div role="alert" style={{ fontSize: 13, color: '#b91c1c' }}>{problem}</div> : null
  }
  const s = splitBalance(balance, gst)
  const normalPart = Math.abs(Number(amount) || 0) - (Number(part) || 0)
  return (
    <fieldset style={{ border: '1px solid #cbd5e1', borderRadius: 6, padding: '8px 10px', margin: 0, minWidth: 0 }}>
      <legend style={{ fontSize: 12, fontWeight: 600, padding: '0 4px' }}>This payment is for *</legend>
      {!isEdit && (
        <div style={{ fontSize: 12, color: '#475569', marginBottom: 6 }}>
          Outstanding: Normal {sideText(s.normal)} · GST {sideText(s.gst)}
        </div>
      )}
      <div style={{ display: 'flex', gap: 6 }}>
        {[['NORMAL', 'Normal'], ['GST', 'GST'], ['SPLIT', 'Split']].map(([val, label]) => (
          <label key={val} style={{ flex: 1, display: 'flex', alignItems: 'center', justifyContent: 'center', gap: 6, minHeight: 40, fontSize: 14, fontWeight: 600, borderRadius: 6, cursor: 'pointer', border: `1px solid ${kind === val ? '#1e40af' : '#cbd5e1'}`, background: kind === val ? '#dbeafe' : '#fff', color: kind === val ? '#1e40af' : '#334155' }}>
            <input type="radio" name="payment-gst-kind" checked={kind === val} onChange={() => onKind(val)} style={{ margin: 0, width: 16, height: 16 }} />
            {label}
          </label>
        ))}
      </div>
      {kind === 'SPLIT' && (
        <div style={{ marginTop: 8 }}>
          <label style={{ fontSize: 12, fontWeight: 600 }}>GST part (₹)
            <input type="number" step="0.01" inputMode="decimal" value={part} onChange={e => onPart(e.target.value)} style={{ display: 'block', width: '100%', padding: 8, border: '1px solid #ccc', borderRadius: 4 }} />
          </label>
          {Number(part) > 0 && normalPart > 0 && <div style={{ fontSize: 12, color: '#475569', marginTop: 4 }}>Normal part: ₹{money(normalPart)}</div>}
        </div>
      )}
      {problem && <div role="alert" style={{ fontSize: 13, color: '#b91c1c', marginTop: 6 }}>{problem}</div>}
    </fieldset>
  )
}
