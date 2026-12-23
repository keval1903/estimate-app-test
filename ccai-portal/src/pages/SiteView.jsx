import { useEffect, useMemo, useState } from 'react'
import { supabase, fmtDate, fmtQty, fmtBill } from '../supabase'

// Sums the lines of one kind (ESTIMATE = delivered, RETURN = returned) per product + unit.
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

export default function SiteView({ site }) {
  const [lines, setLines] = useState(null)
  const [selection, setSelection] = useState([])
  const [error, setError] = useState('')
  const [tab, setTab] = useState('materials')

  const load = async () => {
    setError('')
    const [l, s] = await Promise.all([
      supabase.rpc('ccai_portal_site_lines', { p_site_id: site.site_id }),
      site.site_id ? supabase.rpc('ccai_portal_site_selection', { p_site_id: site.site_id }) : Promise.resolve({ data: [] }),
    ])
    if (l.error || s.error) { setError('Could not load this site. Please try again.'); return }
    setLines(l.data || []); setSelection(s.data || [])
  }
  useEffect(() => { load() }, [site.site_id]) // eslint-disable-line react-hooks/exhaustive-deps

  const delivered = useMemo(() => summarise(lines || [], 'ESTIMATE'), [lines])
  const returned = useMemo(() => summarise(lines || [], 'RETURN'), [lines])

  if (error) return <div className="card"><p className="error">{error}</p><button className="btn primary" onClick={load}>Try again</button></div>
  if (!lines) return <div className="center"><div className="spinner" /></div>

  const tabs = [
    { id: 'materials', label: 'Materials', count: delivered.length },
    { id: 'returns', label: 'Returns', count: returned.length },
    ...(site.site_id ? [{ id: 'selection', label: 'Selection sheet', count: selection.length }] : []),
  ]

  return (
    <>
      <div className="tabs">
        {tabs.map(t => (
          <button key={t.id} className={tab === t.id ? 'tab active' : 'tab'} onClick={() => setTab(t.id)}>
            {t.label}{t.count ? <span className="tab-count">{t.count}</span> : null}
          </button>
        ))}
      </div>
      {tab === 'materials' && <MaterialList items={delivered} empty="No materials delivered to this site yet." />}
      {tab === 'returns' && <MaterialList items={returned} empty="No returns for this site." isReturn />}
      {tab === 'selection' && <SelectionSheet rows={selection} />}
    </>
  )
}

function MaterialList({ items, empty, isReturn }) {
  const [q, setQ] = useState('')
  const [open, setOpen] = useState(null)
  const shown = q.trim() ? items.filter(i => i.product.toLowerCase().includes(q.trim().toLowerCase())) : items

  if (!items.length) return <div className="card empty">{empty}</div>
  return (
    <>
      {items.length > 6 && (
        <input className="search" placeholder="Search material" value={q} onChange={e => setQ(e.target.value)} />
      )}
      <p className="hint">Tap a material to see {isReturn ? 'which return it was on' : 'which bills it came on'}.</p>
      <div className="list">
        {shown.map(m => (
          <div key={m.key} className={open === m.key ? 'mat open' : 'mat'}>
            <button className="mat-head" onClick={() => setOpen(open === m.key ? null : m.key)}>
              <span className="mat-name">{m.product}</span>
              <span className="mat-qty">{fmtQty(m.qty)} <small>{m.unit}</small></span>
            </button>
            {open === m.key && (
              <table className="bills">
                <thead><tr><th>{isReturn ? 'Return no.' : 'Bill no.'}</th><th>Date</th><th className="num">Qty</th></tr></thead>
                <tbody>
                  {m.bills.map((b, i) => (
                    <tr key={i}><td>{fmtBill(b.bill_number)}</td><td>{fmtDate(b.bill_date)}</td><td className="num">{fmtQty(b.qty)}</td></tr>
                  ))}
                </tbody>
              </table>
            )}
          </div>
        ))}
        {!shown.length && <div className="card empty">No material matches "{q}".</div>}
      </div>
    </>
  )
}

function SelectionSheet({ rows }) {
  if (!rows.length) return <div className="card empty">No selection sheet for this site yet.</div>
  return (
    <div className="card table-wrap">
      <table className="bills">
        <thead><tr><th>Room</th><th>Code</th><th>Remark</th><th className="num">Qty</th></tr></thead>
        <tbody>
          {rows.map((r, i) => (
            <tr key={i}><td>{r.room}</td><td>{r.code}</td><td>{r.remark}</td><td className="num">{r.qty}</td></tr>
          ))}
        </tbody>
      </table>
    </div>
  )
}
