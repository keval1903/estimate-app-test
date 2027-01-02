// Sales report (ledger clients only: reads client_purchases).
//   Two views: By client (client -> product group -> product) and
//              By product group (group -> product -> client).
//   Summary strip, and three charts: monthly sales, top 10 clients, sales by product group.
//   Qty is shown only at product level and below (a group total would mix units).
//   Search and the date range filter everything: strip, charts and table.
//   Tapping a month on the graph filters everything below it to that month (tap again to clear).
import React, { useState, useEffect, useMemo } from 'react'
import { useNavigate } from 'react-router-dom'
import { usePlatform, PLATFORM_NAMES } from '../context/PlatformContext'
import { supabase } from '../lib/supabase'
import { useToast } from '../hooks/useToast.jsx'

function getNormalizedDateString(dateStr) {
  if (!dateStr) return '';
  const s = String(dateStr).split('T')[0];
  const parts = s.replace(/\//g, '-').split('-');
  if (parts.length === 3) {
    if (parts[2].length === 4) {
      return `${parts[2]}-${parts[1].padStart(2, '0')}-${parts[0].padStart(2, '0')}`;
    }
    if (parts[0].length === 4) {
      return `${parts[0]}-${parts[1].padStart(2, '0')}-${parts[2].padStart(2, '0')}`;
    }
  }
  const d = new Date(dateStr);
  if (!isNaN(d.getTime())) {
    return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`;
  }
  return '';
}

const ACCENT = 'var(--accent)'
const MONTHS = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec']

const money = n => '₹' + (Number(n) || 0).toLocaleString('en-IN', { minimumFractionDigits: 2, maximumFractionDigits: 2 })
const moneyShort = n => {
  const v = Number(n) || 0
  if (v >= 1e7) return `₹${(v / 1e7).toFixed(v >= 1e8 ? 0 : 1)}Cr`
  if (v >= 1e5) return `₹${(v / 1e5).toFixed(v >= 1e6 ? 0 : 1)}L`
  if (v >= 1e3) return `₹${(v / 1e3).toFixed(v >= 1e4 ? 0 : 1)}K`
  return `₹${Math.round(v)}`
}
const qtyText = n => {
  const v = Number(n) || 0
  return Number.isInteger(v) ? String(v) : v.toFixed(2).replace(/\.?0+$/, '')
}
const monthLabel = ym => { const [y, m] = ym.split('-'); return `${MONTHS[Number(m) - 1]} ${y.slice(2)}` }
const todayYM = () => {
  const ist = new Date(new Date().toLocaleString('en-US', { timeZone: 'Asia/Kolkata' }))
  return `${ist.getFullYear()}-${String(ist.getMonth() + 1).padStart(2, '0')}`
}
const addMonths = (ym, k) => {
  const [y, m] = ym.split('-').map(Number)
  const d = new Date(y, m - 1 + k, 1)
  return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}`
}

// Nested totals: levels like ['client', 'group', 'product'].
function buildTree(rows, levels, depth = 0, prefix = '') {
  const field = levels[depth]
  const map = new Map()
  for (const r of rows) {
    const name = r[field]
    if (!map.has(name)) map.set(name, { name, amount: 0, qty: 0, unit: '', rows: [] })
    const n = map.get(name)
    n.amount += r.amount
    n.qty += r.qty
    if (!n.unit && r.unit) n.unit = r.unit
    n.rows.push(r)
  }
  return [...map.values()]
    .sort((a, b) => depth === 0 ? a.name.localeCompare(b.name) : b.amount - a.amount)
    .map(n => {
      const key = `${prefix}/${n.name}`
      return {
        key, name: n.name, amount: n.amount, qty: n.qty, unit: n.unit, field,
        children: depth + 1 < levels.length ? buildTree(n.rows, levels, depth + 1, key) : null,
      }
    })
}

export default function SalesReport() {
  const navigate = useNavigate()
  const { activePlatform } = usePlatform()
  const { showToast } = useToast()

  const [loading, setLoading] = useState(true)
  const [data, setData] = useState([])
  const [search, setSearch] = useState('')
  const [fromDate, setFromDate] = useState('')
  const [toDate, setToDate] = useState('')
  const [view, setView] = useState('client') // 'client' | 'group'
  const [expanded, setExpanded] = useState(new Set())
  const [pickedMonth, setPickedMonth] = useState(null) // 'yyyy-mm' tapped on the graph

  useEffect(() => {
    fetchData()
  }, [activePlatform]) // eslint-disable-line react-hooks/exhaustive-deps

  async function fetchData() {
    setLoading(true)
    // Every row, 1000 at a time (one request returns at most 1000).
    const purchases = []
    let error = null
    for (let from = 0; ; from += 1000) {
      const { data: page, error: pErr } = await supabase
        .from('client_purchases')
        .select(`
          *,
          clients!inner(name),
          products(product_group)
        `)
        .eq('platform', activePlatform)
        .order('created_at', { ascending: false })
        .order('id')
        .range(from, from + 999)
      if (pErr) { error = pErr; break }
      purchases.push(...(page || []))
      if (!page || page.length < 1000) break
    }

    if (error) {
      showToast('Failed to load sales data: ' + error.message, 'error')
    } else {
      setData(purchases || [])
    }
    setLoading(false)
  }

  // Filtered, flat rows used by everything below.
  const rows = useMemo(() => {
    const query = search.toLowerCase().trim()
    const out = []
    for (const p of data) {
      const date = getNormalizedDateString(p.bill_date || p.created_at)
      if (fromDate && date < fromDate) continue
      if (toDate && date > toDate) continue
      const client = p.clients?.name || 'Unknown Client'
      const product = p.product_name || 'Manual Item'
      const group = p.products?.product_group || 'Uncategorized'
      if (query && !client.toLowerCase().includes(query) && !product.toLowerCase().includes(query) && !group.toLowerCase().includes(query)) continue
      out.push({ client, product, group, unit: p.unit || '', qty: Number(p.quantity) || 0, amount: Number(p.amount) || 0, month: date.slice(0, 7) })
    }
    return out
  }, [data, search, fromDate, toDate])

  // Everything below the graph: the tapped month only, if one is picked.
  const shownRows = useMemo(() => pickedMonth ? rows.filter(r => r.month === pickedMonth) : rows, [rows, pickedMonth])

  const tree = useMemo(
    () => buildTree(shownRows, view === 'client' ? ['client', 'group', 'product'] : ['group', 'product', 'client']),
    [shownRows, view])

  const summary = useMemo(() => {
    const total = shownRows.reduce((s, r) => s + r.amount, 0)
    const byClient = new Map(), byGroup = new Map()
    for (const r of shownRows) {
      byClient.set(r.client, (byClient.get(r.client) || 0) + r.amount)
      byGroup.set(r.group, (byGroup.get(r.group) || 0) + r.amount)
    }
    const sortDesc = m => [...m.entries()].map(([name, amount]) => ({ name, amount })).sort((a, b) => b.amount - a.amount)
    const clients = sortDesc(byClient), groups = sortDesc(byGroup)
    return { total, clientCount: clients.length, topGroup: groups[0], topClients: clients.slice(0, 10), groups }
  }, [shownRows])

  // Months on the trend chart: the chosen range (at most the last 24 months of it), else the last 12.
  const monthly = useMemo(() => {
    const valid = rows.map(r => r.month).filter(m => /^\d{4}-\d{2}$/.test(m))
    let end = toDate ? toDate.slice(0, 7) : todayYM()
    let start = fromDate ? fromDate.slice(0, 7) : addMonths(end, -11)
    if (!toDate && fromDate && valid.length) end = valid.reduce((a, b) => (a > b ? a : b), end)
    const list = []
    for (let m = start; m <= end && list.length < 300; m = addMonths(m, 1)) list.push(m)
    const months = list.slice(-24)
    const sums = new Map(months.map(m => [m, 0]))
    for (const r of rows) if (sums.has(r.month)) sums.set(r.month, sums.get(r.month) + r.amount)
    return months.map(m => ({ month: m, amount: sums.get(m) }))
  }, [rows, fromDate, toDate])

  useEffect(() => {
    if (pickedMonth && !monthly.some(m => m.month === pickedMonth)) setPickedMonth(null)
  }, [monthly, pickedMonth])
  useEffect(() => { setPickedMonth(null) }, [activePlatform])
  const pickMonth = m => { setPickedMonth(p => (p === m ? null : m)); setExpanded(new Set()) }

  const toggle = key => {
    const next = new Set(expanded)
    if (next.has(key)) next.delete(key); else next.add(key)
    setExpanded(next)
  }
  const switchView = v => { setView(v); setExpanded(new Set()) }

  // Qty only where all lines are one product: the product level and below.
  const productDepth = view === 'client' ? 2 : 1
  const renderNodes = (nodes, depth) => nodes.map(n => {
    const open = expanded.has(n.key)
    const canOpen = !!n.children?.length
    return (
      <React.Fragment key={n.key}>
        <tr onClick={() => canOpen && toggle(n.key)}
          style={{ borderBottom: '1px solid #f1f0ea', background: depth === 0 ? (open ? '#fdf6e3' : '#fff') : '#fcfbf7', cursor: canOpen ? 'pointer' : 'default' }}>
          <td style={{ padding: '9px 12px', paddingLeft: 12 + depth * 18, fontWeight: depth === 0 ? 700 : depth === 1 ? 600 : 400, color: depth === 2 ? 'var(--text-muted)' : 'var(--text)' }}>
            <span style={{ display: 'inline-block', width: 16, color: ACCENT, fontSize: 11 }}>{canOpen ? (open ? '▼' : '▶') : ''}</span>
            {n.name}
          </td>
          <td style={{ padding: '9px 12px', textAlign: 'right', whiteSpace: 'nowrap', color: 'var(--text-muted)' }}>
            {depth >= productDepth ? `${qtyText(n.qty)} ${n.unit}` : ''}
          </td>
          <td style={{ padding: '9px 12px', textAlign: 'right', whiteSpace: 'nowrap', fontWeight: depth === 0 ? 700 : 500 }}>{money(n.amount)}</td>
        </tr>
        {open && canOpen && renderNodes(n.children, depth + 1)}
      </React.Fragment>
    )
  })

  const levelNames = view === 'client' ? 'Client → Product group → Product' : 'Product group → Product → Client'

  return (
    <div className="app-container">
      <div className="top-nav">
        <button className="nav-back" onClick={() => navigate(-1)} title="Back">←</button>
        <button className="nav-home" onClick={() => navigate(`/${activePlatform}`)} title="Home">🏠</button>
        <span className="nav-title">Sales Report - {PLATFORM_NAMES[activePlatform]}</span>
      </div>

      <div className="page">
        {/* Filters: one row above everything */}
        <div style={{ display: 'flex', gap: 12, marginBottom: 12, flexWrap: 'wrap' }}>
          <div className="search-bar" style={{ flex: 1, margin: 0, minWidth: 200 }}>
            <span>🔍</span>
            <input placeholder="Search client, product, or group..." value={search} onChange={e => setSearch(e.target.value)} />
            {search && <button className="btn btn-ghost btn-sm" onClick={() => setSearch('')}>✕</button>}
          </div>
          <div style={{ display: 'flex', gap: 8, alignItems: 'center', background: '#fff', padding: '0 12px', borderRadius: 8, border: '1px solid var(--border-light)' }}>
            <span style={{ fontSize: 13, color: 'var(--text-muted)' }}>From:</span>
            <input type="date" value={fromDate} onChange={e => setFromDate(e.target.value)} style={{ border: 'none', background: 'transparent', outline: 'none', padding: '8px 0' }} />
          </div>
          <div style={{ display: 'flex', gap: 8, alignItems: 'center', background: '#fff', padding: '0 12px', borderRadius: 8, border: '1px solid var(--border-light)' }}>
            <span style={{ fontSize: 13, color: 'var(--text-muted)' }}>To:</span>
            <input type="date" value={toDate} onChange={e => setToDate(e.target.value)} style={{ border: 'none', background: 'transparent', outline: 'none', padding: '8px 0' }} />
          </div>
          {(fromDate || toDate) && (
            <button className="btn btn-ghost btn-sm" style={{ color: ACCENT }} onClick={() => { setFromDate(''); setToDate('') }}>Clear dates</button>
          )}
        </div>
        <div style={{ fontSize: 12, color: 'var(--text-muted)', marginBottom: 12 }}>Ledger clients only.</div>

        {loading ? (
          <div className="card" style={{ textAlign: 'center', padding: 32 }}><div className="spinner" style={{ display: 'inline-block' }} /></div>
        ) : (
          <>
            {rows.length > 0 && <MonthlyChart months={monthly} picked={pickedMonth} onPick={pickMonth} />}
            {pickedMonth && (
              <div style={{ display: 'flex', alignItems: 'center', gap: 10, background: '#fdf6e3', border: '1px solid #e3d3a4', borderRadius: 8, padding: '8px 12px', marginBottom: 12, fontSize: 14 }}>
                <span style={{ flex: 1 }}>Showing <b>{monthLabel(pickedMonth)}</b> only</span>
                <button className="btn btn-sm" onClick={() => pickMonth(pickedMonth)} style={{ background: '#fff', border: '1px solid var(--border-light)' }}>✕ Show all months</button>
              </div>
            )}

            {/* Summary strip */}
            <div style={{ display: 'grid', gridTemplateColumns: 'repeat(auto-fit, minmax(150px, 1fr))', gap: 10, marginBottom: 12 }}>
              <Stat label="Total sales" value={money(summary.total)} />
              <Stat label="Clients" value={summary.clientCount} />
              <Stat label="Top product group" value={summary.topGroup ? summary.topGroup.name : '—'}
                sub={summary.topGroup ? money(summary.topGroup.amount) : ''} />
            </div>

            {shownRows.length > 0 && (
              <>
                <div style={{ display: 'grid', gridTemplateColumns: 'repeat(auto-fit, minmax(280px, 1fr))', gap: 12 }}>
                  <BarList title="Top 10 clients" items={summary.topClients} />
                  <BarList title="Sales by product group" items={summary.groups.slice(0, 10)}
                    note={summary.groups.length > 10 ? `Top 10 of ${summary.groups.length} groups` : ''} />
                </div>
              </>
            )}

            {/* View switch + table */}
            <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between', flexWrap: 'wrap', gap: 8, margin: '4px 0 10px' }}>
              <div style={{ display: 'flex', gap: 4, background: '#ebe8dc', padding: 4, borderRadius: 10 }}>
                {[['client', 'By client'], ['group', 'By product group']].map(([id, label]) => (
                  <button key={id} onClick={() => switchView(id)} style={{ border: 'none', borderRadius: 8, padding: '8px 14px', cursor: 'pointer', fontWeight: 600, fontSize: 14,
                    background: view === id ? '#fff' : 'transparent', color: view === id ? ACCENT : 'var(--text-muted)', boxShadow: view === id ? '0 1px 3px rgba(0,0,0,.08)' : 'none' }}>
                    {label}
                  </button>
                ))}
              </div>
              <span style={{ fontSize: 12, color: 'var(--text-muted)' }}>{levelNames} · tap a row to open</span>
            </div>

            <div className="card" style={{ overflowX: 'auto', padding: 0 }}>
              <table style={{ width: '100%', borderCollapse: 'collapse', fontSize: 13 }}>
                <thead>
                  <tr style={{ background: '#faf8f1', borderBottom: '2px solid #ebe8dc' }}>
                    <th style={{ padding: '10px 12px', textAlign: 'left' }}>{view === 'client' ? 'Client / Group / Product' : 'Group / Product / Client'}</th>
                    <th style={{ padding: '10px 12px', textAlign: 'right' }}>Qty</th>
                    <th style={{ padding: '10px 12px', textAlign: 'right' }}>Amount</th>
                  </tr>
                </thead>
                <tbody>
                  {tree.length === 0
                    ? <tr><td colSpan={3} style={{ textAlign: 'center', padding: '32px 16px', color: 'var(--text-muted)' }}>No sales found for the selected criteria.</td></tr>
                    : renderNodes(tree, 0)}
                </tbody>
                {tree.length > 0 && (
                  <tfoot>
                    <tr style={{ borderTop: '2px solid #ebe8dc', background: '#faf8f1' }}>
                      <td style={{ padding: '10px 12px', fontWeight: 700 }}>Total</td>
                      <td />
                      <td style={{ padding: '10px 12px', textAlign: 'right', fontWeight: 700 }}>{money(summary.total)}</td>
                    </tr>
                  </tfoot>
                )}
              </table>
            </div>
          </>
        )}
      </div>
    </div>
  )
}

function Stat({ label, value, sub }) {
  return (
    <div className="card" style={{ margin: 0, padding: '12px 14px' }}>
      <div style={{ fontSize: 12, color: 'var(--text-muted)', marginBottom: 4 }}>{label}</div>
      <div style={{ fontSize: 20, fontWeight: 700, overflow: 'hidden', textOverflow: 'ellipsis', whiteSpace: 'nowrap' }} title={String(value)}>{value}</div>
      {sub && <div style={{ fontSize: 13, color: 'var(--text-muted)', marginTop: 2 }}>{sub}</div>}
    </div>
  )
}

// Vertical bars, one per month. Hover or tap a month: its value shows in the readout line.
// Tap a month: it becomes the report's month filter (picked); hover only previews the value.
function MonthlyChart({ months, picked, onPick }) {
  const [hover, setHover] = useState(null)
  const pickedIdx = months.findIndex(m => m.month === picked)
  const active = hover != null ? hover : (pickedIdx >= 0 ? pickedIdx : null)
  const max = Math.max(...months.map(m => m.amount), 0)
  const total = months.reduce((s, m) => s + m.amount, 0)
  const sel = active != null ? months[active] : null
  const every = months.length > 12 ? 2 : 1

  return (
    <div className="card" style={{ marginBottom: 12 }}>
      <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'baseline', gap: 8, flexWrap: 'wrap', marginBottom: 10 }}>
        <div style={{ fontWeight: 700 }}>Monthly sales</div>
        <div style={{ fontSize: 13, color: 'var(--text-muted)' }} aria-live="polite">
          {sel
            ? <><b style={{ color: 'var(--text)' }}>{money(sel.amount)}</b> · {monthLabel(sel.month)}</>
            : <><b style={{ color: 'var(--text)' }}>{money(total)}</b> · {months.length} months · tap a month to filter</>}
        </div>
      </div>
      <div style={{ position: 'relative', height: 150, display: 'flex', alignItems: 'flex-end', gap: 2, borderBottom: '1px solid var(--border-light)' }}
        onMouseLeave={() => setHover(null)}>
        {max > 0 && (
          <div style={{ position: 'absolute', left: 0, right: 0, top: 0, borderTop: '1px dashed #e6e3d8', pointerEvents: 'none' }}>
            <span style={{ position: 'absolute', top: -1, left: 0, transform: 'translateY(-100%)', fontSize: 11, color: 'var(--text-muted)' }}>{moneyShort(max)}</span>
          </div>
        )}
        {months.map((m, i) => (
          <button key={m.month} type="button" aria-label={`${monthLabel(m.month)}: ${money(m.amount)}`}
            aria-pressed={pickedIdx === i}
            onMouseEnter={() => setHover(i)} onFocus={() => setHover(i)} onBlur={() => setHover(null)} onClick={() => { setHover(null); onPick(m.month) }}
            style={{ flex: 1, height: '100%', display: 'flex', alignItems: 'flex-end', justifyContent: 'center', background: 'none', border: 'none', padding: 0, cursor: 'pointer' }}>
            <span style={{ width: '70%', maxWidth: 28, height: max ? `${Math.max(m.amount, 0) / max * 100}%` : 0, minHeight: m.amount > 0 ? 2 : 0,
              background: ACCENT, opacity: active == null || active === i ? 1 : 0.45, borderRadius: '4px 4px 0 0' }} />
          </button>
        ))}
      </div>
      <div style={{ display: 'flex', gap: 2, marginTop: 4 }}>
        {months.map((m, i) => (
          <span key={m.month} style={{ flex: 1, textAlign: 'center', fontSize: 10, color: 'var(--text-muted)', whiteSpace: 'nowrap', overflow: 'hidden' }}>
            {i % every === 0 ? monthLabel(m.month).split(' ')[0] : ''}
          </span>
        ))}
      </div>
    </div>
  )
}

// Horizontal bars with the name and value written on each row.
function BarList({ title, items, note }) {
  const max = Math.max(...items.map(i => i.amount), 0)
  return (
    <div className="card" style={{ marginBottom: 12 }}>
      <div style={{ fontWeight: 700, marginBottom: 10 }}>{title}</div>
      {items.map(it => (
        <div key={it.name} style={{ marginBottom: 9 }}>
          <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'flex-start', gap: 10, fontSize: 13, marginBottom: 3 }}>
            <span style={{ minWidth: 0, overflowWrap: 'anywhere', lineHeight: 1.3 }}>{it.name}</span>
            <span style={{ fontWeight: 600, whiteSpace: 'nowrap' }}>{money(it.amount)}</span>
          </div>
          <div style={{ height: 8, background: '#f1efe7', borderRadius: 4 }}>
            <div style={{ width: max ? `${Math.max((it.amount / max) * 100, 1)}%` : 0, height: '100%', background: ACCENT, borderRadius: '0 4px 4px 0' }} />
          </div>
        </div>
      ))}
      {note && <div style={{ fontSize: 12, color: 'var(--text-muted)' }}>{note}</div>}
    </div>
  )
}
