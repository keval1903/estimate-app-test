// Admin view of what a CCAI portal client sees: their sites, and per site the delivered
// materials, returns and selection sheet. Same database functions as the portal, admin
// variants (32_ccai_portal_admin_view.sql). No rates or amounts, as in the portal.
import { useEffect, useMemo, useState } from 'react'
import { supabase } from '../lib/supabase'
import { formatBillNumber } from '../lib/formatters'

const fmtDate = d => {
  const [y, m, day] = String(d || '').slice(0, 10).split('-')
  return y && m && day ? `${day}/${m}/${y}` : (d || '')
}
const fmtQty = n => {
  const v = Number(n) || 0
  return Number.isInteger(v) ? String(v) : v.toFixed(2).replace(/\.?0+$/, '')
}

function summarise(lines, kind) {
  const map = new Map()
  for (const l of lines) {
    if (l.kind !== kind) continue
    const key = `${l.product}\u0000${l.unit}`
    if (!map.has(key)) map.set(key, { key, product: l.product, unit: l.unit, qty: 0, bills: [] })
    const m = map.get(key)
    m.qty += Number(l.qty) || 0
    m.bills.push(l)
  }
  return [...map.values()].sort((a, b) => a.product.localeCompare(b.product))
}

const box = { background: '#fff', borderRadius: 8, boxShadow: 'var(--shadow)', marginBottom: 8, overflow: 'hidden' }
const th = { textAlign: 'left', fontSize: 12, color: 'var(--text-muted)', padding: '6px 12px', background: '#faf8f1' }
const td = { padding: '7px 12px', borderTop: '1px solid #eee', fontSize: 14 }

export default function PortalSiteView({ clientId }) {
  const [sites, setSites] = useState(null)
  const [site, setSite] = useState(null)
  const [error, setError] = useState('')

  useEffect(() => {
    let alive = true
    setSites(null); setSite(null); setError('')
    supabase.rpc('ccai_portal_admin_sites', { p_client_id: clientId }).then(({ data, error: e }) => {
      if (!alive) return
      if (e) setError(/function|does not exist/i.test(e.message) ? 'Run 32_ccai_portal_admin_view.sql in Supabase first.' : e.message)
      else setSites(data || [])
    })
    return () => { alive = false }
  }, [clientId])

  if (error) return <div className="card" style={{ color: 'var(--danger)' }}>{error}</div>
  if (!sites) return <div className="card">Loading sites…</div>

  return (
    <div className="card">
      <div style={{ fontWeight: 700, marginBottom: 4 }}>What the client sees</div>
      <div style={{ fontSize: 13, color: 'var(--text-muted)', marginBottom: 12 }}>
        Delivered materials, returns and selection sheet for each site. No rates or amounts.
      </div>
      {!sites.length && <div style={{ color: 'var(--text-muted)' }}>No deliveries yet.</div>}
      {sites.map(s => {
        const on = site && (site.site_id || 'g') === (s.site_id || 'g')
        return (
          <div key={s.site_id || 'general'} style={{ border: `1px solid ${on ? '#d4c08a' : 'var(--border-light)'}`, borderRadius: 8, marginBottom: 8, overflow: 'hidden' }}>
            <button onClick={() => setSite(on ? null : s)} style={{ display: 'flex', alignItems: 'center', gap: 10, width: '100%', textAlign: 'left',
              background: on ? 'var(--accent)' : '#fff', color: on ? '#fff' : 'var(--text)', border: 'none', padding: '11px 12px', cursor: 'pointer' }}>
              <span style={{ flex: 1 }}>
                <span style={{ fontWeight: 700, fontSize: 15 }}>{s.site_name}</span>
                <span style={{ display: 'block', fontSize: 12, opacity: .75, marginTop: 2 }}>
                  {s.bills} {s.bills === 1 ? 'delivery' : 'deliveries'}{s.returns ? ` · ${s.returns} ${s.returns === 1 ? 'return' : 'returns'}` : ''}
                  {s.last_date ? ` · last ${fmtDate(s.last_date)}` : ''}
                </span>
              </span>
              <span style={{ fontSize: 18 }}>{on ? '▾' : '›'}</span>
            </button>
            {on && <div style={{ padding: 12, background: '#faf8f1' }}><SiteDetail clientId={clientId} site={site} /></div>}
          </div>
        )
      })}
    </div>
  )
}

function SiteDetail({ clientId, site }) {
  const [lines, setLines] = useState(null)
  const [selection, setSelection] = useState([])
  const [tab, setTab] = useState('materials')
  const [open, setOpen] = useState(null)

  useEffect(() => {
    let alive = true
    setLines(null); setOpen(null); setTab('materials')
    Promise.all([
      supabase.rpc('ccai_portal_admin_site_lines', { p_client_id: clientId, p_site_id: site.site_id }),
      site.site_id ? supabase.rpc('ccai_portal_admin_site_selection', { p_client_id: clientId, p_site_id: site.site_id }) : Promise.resolve({ data: [] }),
    ]).then(([l, s]) => { if (alive) { setLines(l.data || []); setSelection(s.data || []) } })
    return () => { alive = false }
  }, [clientId, site.site_id])

  const delivered = useMemo(() => summarise(lines || [], 'ESTIMATE'), [lines])
  const returned = useMemo(() => summarise(lines || [], 'RETURN'), [lines])
  if (!lines) return <div>Loading…</div>

  const tabs = [['materials', 'Materials', delivered.length], ['returns', 'Returns', returned.length],
    ...(site.site_id ? [['selection', 'Selection sheet', selection.length]] : [])]
  const items = tab === 'materials' ? delivered : returned

  return (
    <div>
      <div style={{ display: 'flex', gap: 16, marginBottom: 10, borderBottom: '1px solid var(--border-light)' }}>
        {tabs.map(([id, label, n]) => (
          <button key={id} onClick={() => setTab(id)} style={{ background: 'none', border: 'none', padding: '8px 2px', cursor: 'pointer',
            fontWeight: tab === id ? 700 : 500, color: tab === id ? 'var(--accent)' : 'var(--text-muted)',
            borderBottom: tab === id ? '2px solid var(--accent)' : '2px solid transparent' }}>
            {label} ({n})
          </button>
        ))}
      </div>

      {tab !== 'selection' && (
        items.length === 0
          ? <div style={{ color: 'var(--text-muted)', padding: 8 }}>{tab === 'materials' ? 'No materials delivered to this site yet.' : 'No returns for this site.'}</div>
          : items.map(m => (
            <div key={m.key} style={{ ...box, border: open === m.key ? '1px solid #d4c08a' : '1px solid transparent' }}>
              <button onClick={() => setOpen(open === m.key ? null : m.key)} style={{ display: 'flex', justifyContent: 'space-between', gap: 10,
                width: '100%', background: 'none', border: 'none', padding: '10px 12px', textAlign: 'left', cursor: 'pointer', fontSize: 14 }}>
                <span style={{ fontWeight: 600 }}>{m.product}</span>
                <span style={{ fontWeight: 700, color: 'var(--accent)', whiteSpace: 'nowrap' }}>{fmtQty(m.qty)} <small style={{ color: 'var(--text-muted)', fontWeight: 500 }}>{m.unit}</small></span>
              </button>
              {open === m.key && (
                <table style={{ width: '100%', borderCollapse: 'collapse' }}>
                  <thead><tr><th style={th}>{tab === 'returns' ? 'Return no.' : 'Bill no.'}</th><th style={th}>Date</th><th style={{ ...th, textAlign: 'right' }}>Qty</th></tr></thead>
                  <tbody>{m.bills.map((b, i) => (
                    <tr key={i}><td style={td}>{formatBillNumber(b.bill_number)}</td><td style={td}>{fmtDate(b.bill_date)}</td><td style={{ ...td, textAlign: 'right' }}>{fmtQty(b.qty)}</td></tr>
                  ))}</tbody>
                </table>
              )}
            </div>
          ))
      )}

      {tab === 'selection' && (
        selection.length === 0
          ? <div style={{ color: 'var(--text-muted)', padding: 8 }}>No selection sheet for this site yet.</div>
          : <div style={{ ...box, overflowX: 'auto' }}>
            <table style={{ width: '100%', borderCollapse: 'collapse' }}>
              <thead><tr><th style={th}>Room</th><th style={th}>Code</th><th style={th}>Remark</th><th style={{ ...th, textAlign: 'right' }}>Qty</th></tr></thead>
              <tbody>{selection.map((r, i) => (
                <tr key={i}><td style={td}>{r.room}</td><td style={td}>{r.code}</td><td style={td}>{r.remark}</td><td style={{ ...td, textAlign: 'right' }}>{r.qty}</td></tr>
              ))}</tbody>
            </table>
          </div>
      )}
    </div>
  )
}
