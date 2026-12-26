// Outstanding list: Ledger clients and Short term clients, in two sections on one page.
//   Ledger:     balance = opening balance + estimates − returns − payments
//               (same sum as the Clients & Ledger page). Only clients who owe money are listed.
//               CCAI: split into Normal and GST for clients who have GST (34_item_gst.sql).
//   Short term: every Short term estimate not yet marked paid, grouped by client name.
//               "Mark paid" sets estimates.short_term_paid_at (25_short_term_paid.sql).
import { useState, useEffect, useMemo } from 'react'
import { useNavigate } from 'react-router-dom'
import { usePlatform } from '../context/PlatformContext'
import { useToast } from '../hooks/useToast.jsx'
import { supabase } from '../lib/supabase'
import { formatBillNumber } from '../lib/formatters'
import { parseDate } from '../lib/statementCalc'
import { splitBalance } from '../lib/gstSplit'
import { sideText } from '../components/GstSplit.jsx'

const money = n => {
  const v = Number(n) || 0
  return v.toLocaleString('en-IN', { minimumFractionDigits: v % 1 === 0 ? 0 : 2, maximumFractionDigits: 2 })
}

function showDate(d) {
  const x = parseDate(d)
  if (!x.getTime()) return d || ''
  return `${String(x.getDate()).padStart(2, '0')}/${String(x.getMonth() + 1).padStart(2, '0')}/${String(x.getFullYear()).slice(2)}`
}

// All rows of a query (one request returns at most 1000).
async function fetchAll(build) {
  const out = []
  for (let from = 0; ; from += 1000) {
    const { data, error } = await build().range(from, from + 999)
    if (error) throw error
    out.push(...(data || []))
    if (!data || data.length < 1000) break
  }
  return out
}

export default function Outstanding() {
  const navigate = useNavigate()
  const { activePlatform } = usePlatform()
  const { showToast, ToastEl } = useToast()
  const [loading, setLoading] = useState(true)
  const [error, setError] = useState('')
  const [ledger, setLedger] = useState([])
  const [shortBills, setShortBills] = useState([])
  const [shortReady, setShortReady] = useState(true)
  const [open, setOpen] = useState({})
  const [busyId, setBusyId] = useState(null)
  const [side, setSide] = useState('ALL') // Ledger list: ALL | NORMAL | GST
  const [gstNote, setGstNote] = useState('')
  const [tab, setTab] = useState('LEDGER') // only one list shows at a time
  const [fromDate, setFromDate] = useState('') // Short term date filter (yyyy-mm-dd), on the bill date
  const [toDate, setToDate] = useState('')

  async function load() {
    setLoading(true)
    setError('')
    try {
      const [clients, ests, pays] = await Promise.all([
        fetchAll(() => supabase.from('clients').select('id, name, party_code, opening_balance')
          .eq('platform', activePlatform).eq('maintain_ledger', true).order('id')),
        fetchAll(() => supabase.from('estimates').select('id, client_id, grand_total, type, is_archived')
          .eq('platform', activePlatform).not('client_id', 'is', null)
          .in('type', ['ESTIMATE', 'DELETED_ESTIMATE', 'RETURN', 'DELETED_RETURN']).order('id')),
        fetchAll(() => supabase.from('payments').select('id, client_id, amount, is_archived')
          .eq('platform', activePlatform).order('id'))
      ])
      const bal = new Map(clients.map(c => [c.id, Number(c.opening_balance) || 0]))
      for (const e of ests) {
        if (e.is_archived || !bal.has(e.client_id)) continue
        const amt = Number(e.grand_total) || 0
        const sign = (e.type === 'RETURN' || e.type === 'DELETED_RETURN') ? -1 : 1
        bal.set(e.client_id, bal.get(e.client_id) + sign * amt)
      }
      for (const p of pays) {
        if (p.is_archived || !bal.has(p.client_id)) continue
        bal.set(p.client_id, bal.get(p.client_id) - (Number(p.amount) || 0))
      }
      // GST side per client. If it cannot be read, the page shows full balances as before.
      const gstById = new Map()
      setGstNote('')
      if (activePlatform === 'ccai') {
        try {
          const g = await fetchAll(() => supabase.rpc('client_gst_balances', { p_platform: activePlatform }).order('client_id'))
          for (const x of g) gstById.set(x.client_id, Number(x.gst_balance) || 0)
        } catch (e) {
          console.error('GST split:', e)
          if (e.code !== 'PGRST202' && e.code !== '42883') setGstNote('Could not load the Normal / GST split. Balances below are the full amounts.')
        }
      }
      setLedger(clients
        .map(c => {
          const balance = Math.round(bal.get(c.id) * 100) / 100
          return { ...c, balance, hasGst: gstById.has(c.id), ...splitBalance(balance, gstById.get(c.id) || 0) }
        })
        // With GST, also keep a client who still owes on one side while the total is zero or less.
        .filter(c => c.balance > 0.009 || (c.hasGst && (c.gst > 0.009 || c.normal > 0.009)))
        .sort((a, b) => b.balance - a.balance))

      // Short term (needs 24_client_category.sql and 25_short_term_paid.sql)
      try {
        const bills = await fetchAll(() => supabase.from('estimates')
          .select('id, bill_number, bill_date, client_name, site_name, grand_total, is_archived')
          .eq('platform', activePlatform).eq('type', 'ESTIMATE').eq('client_category', 'SHORT_TERM')
          .is('short_term_paid_at', null).order('id'))
        setShortBills(bills.filter(b => !b.is_archived))
        setShortReady(true)
      } catch (e) {
        console.error('Short term list:', e)
        setShortBills([])
        setShortReady(false)
      }
    } catch (e) {
      setError(e.message || String(e))
    }
    setLoading(false)
  }

  useEffect(() => { load() }, [activePlatform]) // eslint-disable-line react-hooks/exhaustive-deps

  const shortGroups = useMemo(() => {
    const m = new Map()
    const from = fromDate ? new Date(`${fromDate}T00:00:00`).getTime() : null
    const to = toDate ? new Date(`${toDate}T00:00:00`).getTime() : null
    for (const b of shortBills) {
      const t = parseDate(b.bill_date).getTime()
      if (from !== null && t < from) continue
      if (to !== null && t > to) continue
      const name = (b.client_name || '').trim().toUpperCase() || '(NO NAME)'
      if (!m.has(name)) m.set(name, { name, bills: [], total: 0 })
      const g = m.get(name)
      g.bills.push(b)
      g.total = Math.round((g.total + (Number(b.grand_total) || 0)) * 100) / 100
    }
    for (const g of m.values()) g.bills.sort((a, b) => parseDate(a.bill_date).getTime() - parseDate(b.bill_date).getTime())
    return [...m.values()].sort((a, b) => b.total - a.total)
  }, [shortBills, fromDate, toDate])

  const ledgerTotal = Math.round(ledger.reduce((s, c) => s + c.balance, 0) * 100) / 100
  const anyGst = ledger.some(c => c.hasGst)
  const ledgerSplit = splitBalance(ledgerTotal, ledger.reduce((s, c) => s + c.gst, 0))
  const sideKey = anyGst ? { NORMAL: 'normal', GST: 'gst' }[side] : undefined
  const shownLedger = sideKey
    ? ledger.filter(c => Math.abs(c[sideKey]) > 0.009).sort((a, b) => b[sideKey] - a[sideKey])
    : ledger
  const shownTotal = sideKey ? ledgerSplit[sideKey] : ledgerTotal
  const shortTotal = shortGroups.reduce((s, g) => s + g.total, 0)
  // Grand total: all ledger balances + every unpaid Short term bill (ignores the date filter).
  const shortAllTotal = shortBills.reduce((s, b) => s + (Number(b.grand_total) || 0), 0)
  const grandTotal = Math.round((ledgerTotal + shortAllTotal) * 100) / 100

  async function markPaid(bill) {
    if (!window.confirm(`Mark Estimate #${formatBillNumber(bill.bill_number)} (₹${money(bill.grand_total)}) as paid?`)) return
    setBusyId(bill.id)
    const { error: uErr } = await supabase.from('estimates')
      .update({ short_term_paid_at: new Date().toISOString() })
      .eq('id', bill.id).eq('platform', activePlatform)
    setBusyId(null)
    if (uErr) { showToast('Could not save: ' + uErr.message, 'error', 4000); return }
    setShortBills(prev => prev.filter(b => b.id !== bill.id))
    showToast(`#${formatBillNumber(bill.bill_number)} marked paid ✓`)
  }

  const box = { background: 'white', border: '1px solid var(--border, #e2e8f0)', borderRadius: 10, padding: 12 }
  const sectionHead = { display: 'flex', justifyContent: 'space-between', alignItems: 'baseline', margin: '18px 0 8px' }

  return (
    <div className="app-container">
      <div className="header">
        <div style={{ display: 'flex', gap: 6 }}>
          <button className="back-btn" onClick={() => navigate(-1)}>← Back</button>
          <button className="back-btn" onClick={() => navigate(`/${activePlatform}`)} title="Home">🏠 Home</button>
        </div>
        <h1>Outstanding</h1>
        <div style={{ width: 60 }} />
      </div>

      <div className="page" style={{ padding: 16 }}>
        {!loading && !error && (
          <div style={{ ...box, marginBottom: 10, display: 'flex', justifyContent: 'space-between', alignItems: 'center', gap: 10 }}>
            <div>
              <div style={{ fontSize: 13, color: 'var(--text-muted)' }}>Total outstanding</div>
              <div style={{ fontSize: 12, color: 'var(--text-muted)' }}>Ledger ₹{money(ledgerTotal)} + Short term ₹{money(shortAllTotal)}</div>
            </div>
            <div style={{ fontSize: 22, fontWeight: 800, color: '#b91c1c', whiteSpace: 'nowrap' }}>₹{money(grandTotal)}</div>
          </div>
        )}
        <div style={{ display: 'flex', gap: 6, marginBottom: 4 }}>
          {[['LEDGER', 'Ledger', ledgerTotal], ['SHORT', 'Short term', shortTotal]].map(([val, label, total]) => (
            <button key={val} type="button" onClick={() => setTab(val)}
              className={`btn ${tab === val ? 'btn-primary' : 'btn-ghost'}`}
              style={{ flex: 1, flexDirection: 'column', gap: 2, padding: '8px 6px', ...(tab === val ? {} : { border: '1px solid var(--border, #cbd5e1)' }) }}>
              <span style={{ fontWeight: 700 }}>{label}</span>
              {!loading && !error && <span style={{ fontSize: 12, fontWeight: 500 }}>₹{money(total)}</span>}
            </button>
          ))}
        </div>
        {loading ? (
          <div style={{ textAlign: 'center', padding: 20 }}>Loading...</div>
        ) : error ? (
          <div style={{ ...box, color: '#b91c1c' }}>Could not load: {error}</div>
        ) : (
          <>
            {/* ── Ledger ── */}
            {tab === 'LEDGER' && (<>
            <div style={sectionHead}>
              <div style={{ fontWeight: 700, fontSize: 17 }}>Ledger clients <span style={{ fontWeight: 400, fontSize: 13, color: 'var(--text-muted)' }}>({shownLedger.length})</span></div>
              <div style={{ fontWeight: 700 }}>₹{sideText(shownTotal)}</div>
            </div>
            {gstNote && <div style={{ ...box, color: '#b45309', marginBottom: 8, fontSize: 13 }}>{gstNote}</div>}
            {anyGst && (<>
              <div style={{ display: 'grid', gridTemplateColumns: '1fr 1fr', gap: 8, marginBottom: 8 }}>
                {[['Normal', ledgerSplit.normal, undefined], ['GST', ledgerSplit.gst, '#1e40af']].map(([label, value, color]) => (
                  <div key={label} style={{ ...box, padding: '8px 12px' }}>
                    <div style={{ fontSize: 12, color: 'var(--text-muted)' }}>{label}</div>
                    <div style={{ fontWeight: 700, fontSize: 16, color }}>₹{sideText(value)}</div>
                  </div>
                ))}
              </div>
              <div style={{ display: 'flex', gap: 6, marginBottom: 8 }}>
                {[['ALL', 'All'], ['NORMAL', 'Normal'], ['GST', 'GST']].map(([val, label]) => (
                  <button key={val} type="button" onClick={() => setSide(val)} aria-pressed={side === val}
                    className={`btn btn-sm ${side === val ? 'btn-primary' : 'btn-ghost'}`}
                    style={{ flex: 1, ...(side === val ? {} : { border: '1px solid var(--border, #cbd5e1)' }) }}>{label}</button>
                ))}
              </div>
            </>)}
            {shownLedger.length === 0 ? (
              <div style={{ ...box, color: 'var(--text-muted)' }}>No ledger client has an outstanding balance{sideKey ? ' on this side' : ''}.</div>
            ) : (
              <div style={{ ...box, padding: 0 }}>
                {shownLedger.map((c, i) => {
                  const value = sideKey ? c[sideKey] : c.balance
                  return (
                  <div key={c.id} onClick={() => navigate(`/${activePlatform}/clients/${c.id}/statement`)}
                    style={{ display: 'flex', justifyContent: 'space-between', gap: 10, padding: '10px 12px', cursor: 'pointer', borderTop: i ? '1px solid #f1f5f9' : 'none' }}>
                    <div style={{ minWidth: 0 }}>
                      <div style={{ fontWeight: 600 }}>{c.name}</div>
                      {c.party_code && <div style={{ fontSize: 12, color: 'var(--text-muted)' }}>{c.party_code}</div>}
                      {c.hasGst && !sideKey && <div style={{ fontSize: 12, color: 'var(--text-muted)' }}>Normal ₹{sideText(c.normal)} · <span style={{ color: '#1e40af' }}>GST ₹{sideText(c.gst)}</span></div>}
                    </div>
                    <div style={{ fontWeight: 700, whiteSpace: 'nowrap', color: value < 0 ? '#15803d' : '#b91c1c' }}>₹{sideText(value)}</div>
                  </div>
                  )
                })}
              </div>
            )}

            </>)}

            {/* ── Short term ── */}
            {tab === 'SHORT' && (<>
            <div style={{ display: 'flex', gap: 8, alignItems: 'flex-end', flexWrap: 'wrap', marginTop: 12 }}>
              <label style={{ fontSize: 12, color: 'var(--text-muted)', flex: 1, minWidth: 130 }}>From
                <input type="date" value={fromDate} onChange={e => setFromDate(e.target.value)} style={{ display: 'block', width: '100%' }} />
              </label>
              <label style={{ fontSize: 12, color: 'var(--text-muted)', flex: 1, minWidth: 130 }}>To
                <input type="date" value={toDate} onChange={e => setToDate(e.target.value)} style={{ display: 'block', width: '100%' }} />
              </label>
              {(fromDate || toDate) && (
                <button type="button" className="btn btn-sm btn-ghost" onClick={() => { setFromDate(''); setToDate('') }}>Clear</button>
              )}
            </div>
            <div style={sectionHead}>
              <div style={{ fontWeight: 700, fontSize: 17 }}>Short term clients <span style={{ fontWeight: 400, fontSize: 13, color: 'var(--text-muted)' }}>({shortGroups.length})</span></div>
              <div style={{ fontWeight: 700 }}>₹{money(shortTotal)}</div>
            </div>
            {!shortReady ? (
              <div style={{ ...box, color: '#b45309' }}>Short term list is not ready yet: run 24_client_category.sql and 25_short_term_paid.sql in Supabase.</div>
            ) : shortGroups.length === 0 ? (
              <div style={{ ...box, color: 'var(--text-muted)' }}>No unpaid Short term estimates.</div>
            ) : (
              <div style={{ ...box, padding: 0 }}>
                {shortGroups.map((g, i) => (
                  <div key={g.name} style={{ borderTop: i ? '1px solid #f1f5f9' : 'none' }}>
                    <div onClick={() => setOpen(o => ({ ...o, [g.name]: !o[g.name] }))}
                      style={{ display: 'flex', justifyContent: 'space-between', gap: 10, padding: '10px 12px', cursor: 'pointer' }}>
                      <div style={{ minWidth: 0 }}>
                        <div style={{ fontWeight: 600 }}>{open[g.name] ? '▾' : '▸'} {g.name}</div>
                        <div style={{ fontSize: 12, color: 'var(--text-muted)' }}>{g.bills.length} unpaid bill{g.bills.length > 1 ? 's' : ''} · oldest {showDate(g.bills[0].bill_date)}</div>
                      </div>
                      <div style={{ fontWeight: 700, whiteSpace: 'nowrap', color: '#b91c1c' }}>₹{money(g.total)}</div>
                    </div>
                    {open[g.name] && g.bills.map(b => (
                      <div key={b.id} style={{ display: 'flex', alignItems: 'center', gap: 8, padding: '6px 12px 6px 28px', background: '#f8fafc', borderTop: '1px solid #f1f5f9', fontSize: 13 }}>
                        <div style={{ flex: 1, minWidth: 0, cursor: 'pointer' }} onClick={() => navigate(`/${activePlatform}/estimate/view/${b.id}`)}>
                          <div>#{formatBillNumber(b.bill_number)} · {showDate(b.bill_date)}</div>
                          {b.site_name && <div style={{ fontSize: 12, color: 'var(--text-muted)' }}>{b.site_name}</div>}
                        </div>
                        <div style={{ whiteSpace: 'nowrap', fontWeight: 600 }}>₹{money(b.grand_total)}</div>
                        <button className="btn btn-sm btn-secondary" disabled={busyId === b.id} onClick={() => markPaid(b)}>
                          {busyId === b.id ? '…' : 'Mark paid'}
                        </button>
                      </div>
                    ))}
                  </div>
                ))}
              </div>
            )}
            </>)}
          </>
        )}
      </div>
      {ToastEl}
    </div>
  )
}
