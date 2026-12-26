// Signature of the person taking delivery, on the bill screen (estimates and quotations).
// Signed on a quotation, it stays with the bill when that is dispatched and becomes an estimate.
// Saved on its own after the bill exists, so it can never block or change a bill.
// Never part of the bill's own print, PDF or image. Hidden until 33_delivery_signatures.sql is run.
import { useEffect, useState } from 'react'
import { supabase } from '../lib/supabase'
import { changedSinceSigned, itemsSnapshot, signatureTableMissing } from '../lib/signature'
import { formatBillNumber } from '../lib/formatters'
import SignaturePad from './SignaturePad.jsx'

const same = (a, b) => String(a || '').trim().toUpperCase() === String(b || '').trim().toUpperCase()

export default function DeliverySignature({ estimate, items, platform, isAdmin, showToast }) {
  const [sig, setSig] = useState(undefined) // undefined: not known, null: not signed
  const [problem, setProblem] = useState('')
  const [open, setOpen] = useState(false)
  const [names, setNames] = useState([])
  const [deliveredTo, setDeliveredTo] = useState(estimate.received_by || '')
  const [busy, setBusy] = useState(false)

  async function load() {
    setProblem('')
    const { data, error } = await supabase.from('estimate_signatures').select('*').eq('estimate_id', estimate.id).maybeSingle()
    if (error) {
      if (!signatureTableMissing(error)) setProblem('Could not load the signature.')
      return
    }
    setSig(data || null)
  }
  // eslint-disable-next-line react-hooks/exhaustive-deps
  useEffect(() => { load() }, [estimate.id])

  async function openPad() {
    setOpen(true)
    // Earlier signers of this client, as suggestions only.
    if (!estimate.client_id) return
    const { data } = await supabase.from('estimate_signatures')
      .select('signer_name, estimates!inner(client_id)').eq('estimates.client_id', estimate.client_id)
      .order('signed_at', { ascending: false }).limit(100)
    setNames([...new Set((data || []).map(r => r.signer_name))])
  }

  async function save(name, image) {
    const { data, error } = await supabase.from('estimate_signatures')
      .insert({ estimate_id: estimate.id, signer_name: name, image, items_snapshot: itemsSnapshot(items) })
      .select().single()
    if (error?.code === '23505') {
      setOpen(false)
      await load()
      showToast('This bill was already signed', 'error', 4000)
      return ''
    }
    if (error) return `Not saved: ${error.message}. The signature is still here, press Save to try again.`
    setSig(data)
    setOpen(false)
    // The statement shows the signature on the delivery name line, so the bill needs a name.
    if (!deliveredTo.trim()) {
      const { error: nErr } = await supabase.from('estimates').update({ received_by: name })
        .eq('id', estimate.id).eq('platform', platform).is('received_by', null)
      if (nErr) {
        showToast('Signature saved, but add the delivery name from the Statement', 'error', 5000)
        return ''
      }
      setDeliveredTo(name)
    }
    showToast('Signature saved ✓')
    return ''
  }

  async function remove() {
    if (!window.confirm('Delete this signature? It cannot be brought back.')) return
    setBusy(true)
    const { data, error } = await supabase.from('estimate_signatures').delete().eq('estimate_id', estimate.id).select('estimate_id')
    setBusy(false)
    if (error || !data?.length) { showToast('Could not delete: ' + (error?.message || 'not allowed'), 'error', 4000); return }
    setSig(null)
    showToast('Signature deleted')
  }

  if (problem) {
    return <div className="no-print" style={{ padding: '8px 12px', fontSize: 13, color: '#b45309' }}>{problem} <button className="btn btn-ghost btn-sm" onClick={load}>Try again</button></div>
  }
  if (sig === undefined) return null

  const totalNos = itemsSnapshot(items).reduce((s, i) => s + (i.nos || i.qty), 0)
  return (
    <div className="no-print" style={{ margin: '8px 12px 0', padding: '10px 12px', background: '#fff', border: '1px solid var(--border, #cbd5e1)', borderRadius: 10 }}>
      {sig ? (
        <div style={{ display: 'flex', flexWrap: 'wrap', alignItems: 'center', gap: 12 }}>
          <img src={sig.image} alt={`Signature of ${sig.signer_name}`} style={{ height: 48, maxWidth: 170, objectFit: 'contain' }} />
          <div style={{ flex: 1, minWidth: 130, fontSize: 13 }}>
            <div style={{ fontWeight: 700, color: '#be185d' }}>{sig.signer_name}</div>
            <div style={{ color: 'var(--text-muted)' }}>{new Date(sig.signed_at).toLocaleString('en-IN', { timeZone: 'Asia/Kolkata', day: '2-digit', month: '2-digit', year: '2-digit', hour: 'numeric', minute: '2-digit' })}</div>
          </div>
          {isAdmin && <button className="btn btn-ghost btn-sm" disabled={busy} onClick={remove} style={{ color: '#b91c1c' }}>Delete signature</button>}
          {changedSinceSigned(sig.items_snapshot, items) && (
            <div style={{ width: '100%', fontSize: 13, color: '#b45309', fontWeight: 600 }}>⚠ Items were changed after signing</div>
          )}
        </div>
      ) : (
        <button className="btn btn-primary btn-sm" onClick={openPad}>✍ Take signature</button>
      )}
      {open && (
        <SignaturePad title={`${estimate.type === 'QUOTATION' ? 'Quotation' : 'Estimate'} #${formatBillNumber(estimate.bill_number)}`}
          summary={`${items.length} item${items.length === 1 ? '' : 's'} · ${Math.round(totalNos * 100) / 100} pieces/units`}
          initialName={same(deliveredTo, estimate.site_name) ? '' : deliveredTo}
          suggestions={names} onSave={save} onClose={() => setOpen(false)} />
      )}
    </div>
  )
}

/** Signature on the pink name line of the statement, with a staff-only mark if the bill changed. */
export function SignatureOnLine({ sig, items }) {
  if (!sig) return null
  return (
    <>
      <img src={sig.image} alt={`Signature of ${sig.signer_name}`} style={{ height: 22, maxWidth: 110, objectFit: 'contain', verticalAlign: 'middle', marginLeft: 8 }} />
      {items && changedSinceSigned(sig.items_snapshot, items) && (
        <span className="no-export" style={{ marginLeft: 6, fontSize: 10, fontWeight: 600, color: '#b45309' }}>⚠ changed after signing</span>
      )}
    </>
  )
}
