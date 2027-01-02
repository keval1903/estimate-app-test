// History of one bill: who changed what, and when (37_estimate_history.sql). Read only.
import { useEffect, useState } from 'react'
import { supabase } from '../lib/supabase'
import { describeChanges, actionLabel, summary, itemQty, money } from '../lib/estimateHistory.js'

const when = ts => new Date(ts).toLocaleString('en-IN', {
  day: '2-digit', month: 'short', year: 'numeric', hour: 'numeric', minute: '2-digit', hour12: true, timeZone: 'Asia/Kolkata',
})

export default function EstimateHistory({ estimateId, onClose }) {
  const [rows, setRows] = useState(null)
  const [error, setError] = useState('')
  const [openId, setOpenId] = useState(null)

  useEffect(() => {
    supabase.from('estimate_history')
      .select('id, action, note, changed_by_name, changed_at, snapshot')
      .eq('estimate_id', estimateId).order('id')
      .then(({ data, error: e }) => {
        if (e) setError(/relation|does not exist|schema cache/i.test(e.message) ? 'Run 37_estimate_history.sql in Supabase first.' : e.message)
        else setRows(data || [])
      })
  }, [estimateId])

  // Newest first; each entry compared with the one before it.
  const entries = (rows || []).map((r, i) => ({ ...r, changes: i > 0 ? describeChanges(rows[i - 1].snapshot, r.snapshot) : [] })).reverse()

  return (
    <div className="modal-overlay" onClick={onClose}>
      <div className="modal-box" onClick={e => e.stopPropagation()}>
        <div className="modal-title">
          <span>🕘 History</span>
          <button className="btn btn-ghost btn-sm" onClick={onClose}>✕</button>
        </div>

        {error && <div style={{ color: 'var(--danger)' }}>{error}</div>}
        {!error && !rows && <div style={{ color: 'var(--text-muted)' }}>Loading…</div>}
        {rows && rows.length === 0 && (
          <div style={{ color: 'var(--text-muted)' }}>No changes recorded yet. History starts from the first change after it was switched on.</div>
        )}

        {entries.map(r => {
          const open = openId === r.id
          const showSummary = ['CREATED', 'BASELINE', 'DELETED'].includes(r.action) || (!r.changes.length && r.action !== 'SIGNED' && r.action !== 'SIGNATURE_REMOVED')
          return (
            <div key={r.id} style={{ borderLeft: '3px solid var(--accent)', padding: '2px 0 2px 12px', marginBottom: 16 }}>
              <div style={{ fontSize: 12, color: 'var(--text-muted)' }}>{when(r.changed_at)}</div>
              <div style={{ fontWeight: 700, marginTop: 2 }}>
                {actionLabel(r)}
                {r.action !== 'BASELINE' && <span style={{ fontWeight: 500, color: 'var(--text-muted)' }}> · {r.changed_by_name || 'Unknown'}</span>}
              </div>
              {r.changes.length > 0 && (
                <ul style={{ margin: '6px 0 0', paddingLeft: 18, fontSize: 14 }}>
                  {r.changes.map((c, i) => <li key={i} style={{ marginBottom: 2 }}>{c}</li>)}
                </ul>
              )}
              {showSummary && <div style={{ fontSize: 13, color: 'var(--text-muted)', marginTop: 4 }}>{summary(r.snapshot)}</div>}
              <button className="btn btn-ghost btn-sm" style={{ padding: '2px 0', marginTop: 4, color: 'var(--accent)' }} onClick={() => setOpenId(open ? null : r.id)}>
                {open ? 'Hide bill' : 'View bill as it was'}
              </button>
              {open && <Snapshot snap={r.snapshot} />}
            </div>
          )
        })}
      </div>
    </div>
  )
}

function Snapshot({ snap }) {
  const th = { textAlign: 'left', fontSize: 11, color: 'var(--text-muted)', padding: '5px 6px', background: '#faf8f1' }
  const td = { padding: '5px 6px', borderTop: '1px solid #eee', fontSize: 13 }
  return (
    <div style={{ marginTop: 6, background: '#fff', border: '1px solid var(--border-light)', borderRadius: 8, overflow: 'hidden' }}>
      <div style={{ padding: '8px 10px', fontSize: 13, lineHeight: 1.6 }}>
        <div><b>{snap.client_name || '—'}</b>{snap.site_name ? ` · ${snap.site_name}` : ''}</div>
        <div style={{ color: 'var(--text-muted)' }}>
          {snap.bill_date}{snap.prepared_by ? ` · Prepared by ${snap.prepared_by}` : ''}{snap.received_by ? ` · Delivered to ${snap.received_by}` : ''}
        </div>
      </div>
      <div style={{ overflowX: 'auto' }}>
        <table style={{ width: '100%', borderCollapse: 'collapse' }}>
          <thead><tr><th style={th}>Item</th><th style={th}>Qty</th><th style={{ ...th, textAlign: 'right' }}>Rate</th><th style={{ ...th, textAlign: 'right' }}>Amount</th></tr></thead>
          <tbody>
            {(snap.items || []).map((it, i) => (
              <tr key={i}>
                <td style={td}>{it.product_name_snapshot}{it.remark ? <div style={{ fontSize: 11, color: 'var(--text-muted)' }}>{it.remark}</div> : null}</td>
                <td style={{ ...td, whiteSpace: 'nowrap' }}>{itemQty(it)}</td>
                <td style={{ ...td, textAlign: 'right', whiteSpace: 'nowrap' }}>{money(it.rate)}</td>
                <td style={{ ...td, textAlign: 'right', whiteSpace: 'nowrap' }}>{money(it.amount)}</td>
              </tr>
            ))}
          </tbody>
          <tfoot><tr><td style={{ ...td, fontWeight: 700 }} colSpan={3}>Total</td><td style={{ ...td, textAlign: 'right', fontWeight: 700 }}>{money(snap.grand_total)}</td></tr></tfoot>
        </table>
      </div>
    </div>
  )
}
