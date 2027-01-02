// Stock movement report.
//   Stock is ONE figure per product, shared by all platforms. Two modes:
//     This platform: Added / Returned / Out from this platform's movements + current stock.
//     Combined:      Opening / Added / Returned / Out / Closing from every platform's movements
//                    (Opening + Added + Returned - Out = Closing).
//   Tabs: Register (by product group), Low stock (with a suggested order), Not moving
//   (in stock, not sold for 30/60/90 days), Log (every movement).
//   Graphs: monthly In vs Out (tap a month to filter the report to it) and top 10 sold.
import { Fragment, useState, useEffect, useMemo } from 'react'
import { useNavigate } from 'react-router-dom'
import { usePlatform, PLATFORM_NAMES } from '../context/PlatformContext'
import { supabase } from '../lib/supabase'
import { useToast } from '../hooks/useToast.jsx'
import { isFuzzyMatch, rankByMatch } from '../lib/searchUtils'
import { parseDate } from '../lib/statementCalc'
import { formatBillNumber } from '../lib/formatters'

const IN_COLOR = '#1f6fae'
const OUT_COLOR = '#8B6914'
const MONTHS = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec']
const DAY = 24 * 60 * 60 * 1000

const num = v => {
  const n = Math.round((Number(v) || 0) * 100) / 100
  return Number.isInteger(n) ? String(n) : n.toFixed(2).replace(/\.?0+$/, '')
}
const ymOf = t => { const d = new Date(t); return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}` }
const addMonths = (ym, k) => {
  const [y, m] = ym.split('-').map(Number)
  const d = new Date(y, m - 1 + k, 1)
  return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}`
}
const monthLabel = ym => { const [y, m] = ym.split('-'); return `${MONTHS[Number(m) - 1]} ${y.slice(2)}` }

// One stock_history row -> which column it belongs to, and by how much.
//   added: stock put in by hand; returned: sales returns; sold: sales (minus reversals);
//   adjOut: stock taken out by hand. Out = sold + adjOut.
function classify(h) {
  const q = Number(h.quantity_changed || 0)
  const a = Math.abs(q)
  switch (h.change_type) {
    case 'MANUAL_ADJUST': return q > 0 ? ['added', a] : ['adjOut', a]
    case 'ESTIMATE_DEDUCT':
    case 'QUOTATION_CONVERT': return ['sold', a]
    case 'ESTIMATE_DELETED_RESTORE':
    case 'REVERT_TO_QUOTATION': return ['sold', -a]
    case 'ESTIMATE_UPDATE': return ['sold', -q]
    case 'RETURN_ADD': return ['returned', a]
    case 'RETURN_UPDATE': return ['returned', q]
    default: return q >= 0 ? ['added', q] : ['adjOut', a]
  }
}

export default function StockReport() {
  const navigate = useNavigate()
  const { activePlatform } = usePlatform()
  const { showToast, ToastEl } = useToast()
  const [products, setProducts] = useState([])
  const [history, setHistory] = useState([])
  const [salesItems, setSalesItems] = useState([])
  const [loading, setLoading] = useState(true)
  const [search, setSearch] = useState('')
  const [selectedProductId, setSelectedProductId] = useState('ALL')
  const [datePreset, setDatePreset] = useState('ALL') // ALL, TODAY, 7DAYS, 15DAYS, 30DAYS, CUSTOM
  const [fromDate, setFromDate] = useState('')
  const [toDate, setToDate] = useState('')
  const [mode, setMode] = useState('platform') // 'platform' | 'combined'
  const [pickedMonth, setPickedMonth] = useState(null) // 'yyyy-mm' tapped on the graph
  const [openGroups, setOpenGroups] = useState(new Set())
  const [idleDays, setIdleDays] = useState(60)
  const [activeTab, setActiveTab] = useState(() => {
    const p = new URLSearchParams(window.location.search).get('tab')
    return ['reorder', 'history', 'idle'].includes(p) ? p : 'summary'
  })

  useEffect(() => {
    loadData()
    setPickedMonth(null)
  }, [activePlatform]) // eslint-disable-line react-hooks/exhaustive-deps

  async function loadData() {
    setLoading(true)
    try {
      async function fetchAll(table, select, applyModifiers = q => q) {
        let allData = []
        for (let from = 0; ; from += 1000) {
          const { data, error } = await applyModifiers(supabase.from(table).select(select)).range(from, from + 999)
          if (error) throw error
          if (data && data.length) allData = allData.concat(data)
          if (!data || data.length < 1000) break
        }
        return allData
      }
      // Movements and sales of EVERY platform (stock is shared); the mode picks what to count.
      const [prods, hist, sales] = await Promise.all([
        fetchAll('products', '*', q => q.order('product_name').order('id').eq(`in_${activePlatform}`, true)),
        fetchAll('stock_history', '*, products(product_name, unit, calculation_type), estimates(bill_number, site_name, type)', q => q.order('created_at', { ascending: false }).order('id')),
        fetchAll('estimate_items', 'product_id, quantity, nos, calculation_type_snapshot, estimates!inner(created_at, bill_date, type, platform)', q => q.eq('estimates.type', 'ESTIMATE').order('id')),
      ])
      setProducts(prods || [])
      setHistory(hist || [])
      setSalesItems(sales || [])
    } catch (e) {
      showToast('Failed to load report data: ' + e.message, 'error')
    } finally {
      setLoading(false)
    }
  }

  const getDisplayUnit = (p) => {
    if (!p) return ''
    const calc = p.calculation_type
    if (calc === 'SQFT' || calc === 'INCH' || calc === 'FEET') return 'Nos.'
    return p.unit || ''
  }

  // ---- Date range: a tapped month wins over the preset ----
  const { rangeStart, rangeEnd } = useMemo(() => {
    if (pickedMonth) {
      const [y, m] = pickedMonth.split('-').map(Number)
      return { rangeStart: new Date(y, m - 1, 1).getTime(), rangeEnd: new Date(y, m, 1).getTime() - 1 }
    }
    const now = new Date()
    if (datePreset === 'TODAY') return { rangeStart: new Date(now.getFullYear(), now.getMonth(), now.getDate()).getTime(), rangeEnd: null }
    if (datePreset === '7DAYS') return { rangeStart: now.getTime() - 7 * DAY, rangeEnd: null }
    if (datePreset === '15DAYS') return { rangeStart: now.getTime() - 15 * DAY, rangeEnd: null }
    if (datePreset === '30DAYS') return { rangeStart: now.getTime() - 30 * DAY, rangeEnd: null }
    if (datePreset === 'CUSTOM') return {
      rangeStart: fromDate ? new Date(`${fromDate}T00:00:00`).getTime() : null,
      rangeEnd: toDate ? new Date(`${toDate}T23:59:59`).getTime() : null,
    }
    return { rangeStart: null, rangeEnd: null }
  }, [pickedMonth, datePreset, fromDate, toDate])

  const inRange = t => (rangeStart == null || t >= rangeStart) && (rangeEnd == null || t <= rangeEnd)
  const isWithinDateRange = iso => !!iso && inRange(new Date(iso).getTime())

  function getDateRangeLabel() {
    if (pickedMonth) return monthLabel(pickedMonth)
    if (datePreset === 'TODAY') return 'Today'
    if (datePreset === '7DAYS') return 'Last 7 Days'
    if (datePreset === '15DAYS') return 'Last 15 Days'
    if (datePreset === '30DAYS') return 'Last 30 Days (Last Month)'
    if (datePreset === 'CUSTOM') return `${fromDate || 'Start'} to ${toDate || 'End'}`
    return 'All Time'
  }

  const modeHistory = useMemo(
    () => mode === 'combined' ? history : history.filter(h => h.platform === activePlatform),
    [history, mode, activePlatform])
  const saleTime = s => {
    const d = parseDate(s.estimates?.bill_date)
    return d.getTime() ? d.getTime() : new Date(s.estimates?.created_at).getTime()
  }
  const saleQty = s => (['SQFT', 'INCH', 'FEET'].includes(s.calculation_type_snapshot) ? Number(s.nos) : Number(s.quantity)) || 0
  const modeSales = useMemo(
    () => mode === 'combined' ? salesItems : salesItems.filter(s => s.estimates?.platform === activePlatform),
    [salesItems, mode, activePlatform])

  // ---- Per product: movements in the range, and stock at the end of the range ----
  const productStats = useMemo(() => {
    const byId = new Map(products.map(p => [p.id, p]))
    const stats = {}
    for (const p of products) stats[p.id] = { added: 0, returned: 0, sold: 0, adjOut: 0, netIn: 0, allAfter: 0 }
    for (const h of modeHistory) {
      const st = stats[h.product_id]
      const p = byId.get(h.product_id)
      if (!st || !p?.has_stock) continue
      const t = new Date(h.created_at).getTime()
      const q = Number(h.quantity_changed || 0)
      if (rangeEnd != null && t > rangeEnd) { st.allAfter += q; continue }
      if (!inRange(t)) continue
      const [col, v] = classify(h)
      st[col] += v
      st.netIn += q
    }
    // Products without stock tracking: sold = quantity on bills in the range.
    for (const s of modeSales) {
      const st = stats[s.product_id]
      const p = byId.get(s.product_id)
      if (!st || !p || p.has_stock) continue
      if (inRange(saleTime(s))) st.sold += saleQty(s)
    }
    for (const p of products) {
      const st = stats[p.id]
      st.out = st.sold + st.adjOut
      if (p.has_stock) {
        // Closing = stock now minus every movement after the range (all platforms: stock is shared).
        st.closing = Number(p.stock || 0) - st.allAfter
        st.opening = st.closing - st.netIn
      }
    }
    return stats
  }, [products, modeHistory, modeSales, rangeStart, rangeEnd]) // eslint-disable-line react-hooks/exhaustive-deps

  // ---- Status counts (shared stock, whatever the mode) ----
  let inStockCount = 0, outOfStockCount = 0
  const allLowStockProducts = products.filter(p => p.has_stock && Number(p.stock || 0) < Number(p.min_stock ?? 5))
  for (const p of products) {
    if (!p.has_stock) continue
    const stock = Number(p.stock || 0)
    if (stock <= 0) outOfStockCount++
    else if (stock >= Number(p.min_stock ?? 5)) inStockCount++
  }

  // ---- Search ----
  const s = search.trim().toLowerCase()
  const searchTerms = s.split(/\s+/)
  const smartTerms = s.match(/[a-z]+|[0-9]+/g) || []
  const matchesProduct = p => {
    const pName = p.product_name.toLowerCase()
    const sNoSpace = s.replace(/\s+/g, '')
    const matchesSearch = !s || pName.includes(s) || searchTerms.every(term => pName.includes(term))
      || (smartTerms.length > 0 && smartTerms.every(term => pName.includes(term)))
      || pName.replace(/\s+/g, '').includes(sNoSpace) || isFuzzyMatch(sNoSpace, pName)
    return matchesSearch && (selectedProductId === 'ALL' || p.id === selectedProductId)
  }
  const filteredProducts = rankByMatch(products.filter(matchesProduct), s, p => p.product_name)
  const filteredIds = new Set(filteredProducts.map(p => p.id))

  // ---- Register grouped by product group ----
  const registerGroups = useMemo(() => {
    const map = new Map()
    for (const p of filteredProducts) {
      const g = p.product_group || 'Uncategorized'
      if (!map.has(g)) map.set(g, [])
      map.get(g).push(p)
    }
    return [...map.entries()].sort((a, b) => a[0].localeCompare(b[0])).map(([name, items]) => ({
      name, items,
      low: items.filter(p => p.has_stock && Number(p.stock || 0) > 0 && Number(p.stock || 0) < Number(p.min_stock ?? 5)).length,
      out: items.filter(p => p.has_stock && Number(p.stock || 0) <= 0).length,
    }))
  }, [filteredProducts])
  const allOpen = !!s || selectedProductId !== 'ALL' || registerGroups.length === 1
  const isGroupOpen = g => allOpen || openGroups.has(g)
  const toggleGroup = g => { const n = new Set(openGroups); if (n.has(g)) n.delete(g); else n.add(g); setOpenGroups(n) }

  // ---- Low stock with a suggested order (last 30 days of sales, all platforms: stock is shared) ----
  const sold30 = useMemo(() => {
    const since = Date.now() - 30 * DAY
    const m = {}
    for (const x of salesItems) if (saleTime(x) >= since) m[x.product_id] = (m[x.product_id] || 0) + saleQty(x)
    return m
  }, [salesItems]) // eslint-disable-line react-hooks/exhaustive-deps
  const filteredLowStockProducts = rankByMatch(allLowStockProducts.filter(matchesProduct), s, p => p.product_name)
  const suggestedOrder = p => {
    const stock = Number(p.stock || 0), minReq = Number(p.min_stock ?? 5)
    return Math.max(Math.ceil(minReq + (sold30[p.id] || 0) - stock), Math.ceil(minReq - stock), 0)
  }

  // ---- Not moving: in stock, no sale for idleDays (in the mode's platforms) ----
  const lastSale = useMemo(() => {
    const m = {}
    for (const x of modeSales) { const t = saleTime(x); if (t && (!m[x.product_id] || t > m[x.product_id])) m[x.product_id] = t }
    return m
  }, [modeSales]) // eslint-disable-line react-hooks/exhaustive-deps
  const idleProducts = filteredProducts
    .filter(p => p.has_stock && Number(p.stock || 0) > 0 && (!lastSale[p.id] || lastSale[p.id] < Date.now() - idleDays * DAY))
    .map(p => ({ p, last: lastSale[p.id] || null, days: lastSale[p.id] ? Math.floor((Date.now() - lastSale[p.id]) / DAY) : null }))
    .sort((a, b) => (b.days ?? Infinity) - (a.days ?? Infinity))

  // ---- Log ----
  const filteredHistory = modeHistory.filter(h => {
    if (!isWithinDateRange(h.created_at)) return false
    if (selectedProductId !== 'ALL' && h.product_id !== selectedProductId) return false
    if (!s) return true
    const pName = (h.products?.product_name || '').toLowerCase()
    const bNum = h.bill_number || h.estimates?.bill_number?.toString() || ''
    const site = (h.site_name || h.estimates?.site_name || '').toLowerCase()
    const sNoSpace = s.replace(/\s+/g, '')
    return pName.includes(s) || bNum.includes(s) || site.includes(s)
      || searchTerms.every(term => pName.includes(term) || bNum.includes(term) || site.includes(term))
      || (smartTerms.length > 0 && smartTerms.every(term => pName.includes(term) || bNum.includes(term) || site.includes(term)))
      || pName.replace(/\s+/g, '').includes(sNoSpace) || isFuzzyMatch(sNoSpace, pName) || isFuzzyMatch(sNoSpace, site)
  })

  // ---- Graphs: monthly In / Out, top 10 sold (both follow mode, search and product filter) ----
  const monthly = useMemo(() => {
    let end = ymOf(Date.now())
    let start = addMonths(end, -11)
    if (datePreset === 'CUSTOM' && (fromDate || toDate)) {
      if (toDate) end = toDate.slice(0, 7)
      start = fromDate ? fromDate.slice(0, 7) : addMonths(end, -11)
    }
    const list = []
    for (let m = start; m <= end && list.length < 300; m = addMonths(m, 1)) list.push(m)
    const months = list.slice(-24)
    const sums = new Map(months.map(m => [m, { inQ: 0, outQ: 0 }]))
    const byId = new Map(products.map(p => [p.id, p]))
    for (const h of modeHistory) {
      const p = byId.get(h.product_id)
      if (!p?.has_stock || !filteredIds.has(p.id)) continue
      const slot = sums.get(ymOf(h.created_at))
      if (!slot) continue
      const [col, v] = classify(h)
      if (col === 'added' || col === 'returned') slot.inQ += v
      else slot.outQ += v
    }
    return months.map(m => ({ month: m, inQ: Math.max(sums.get(m).inQ, 0), outQ: Math.max(sums.get(m).outQ, 0) }))
  }, [modeHistory, products, filteredProducts, datePreset, fromDate, toDate]) // eslint-disable-line react-hooks/exhaustive-deps

  useEffect(() => {
    if (pickedMonth && !monthly.some(m => m.month === pickedMonth)) setPickedMonth(null)
  }, [monthly, pickedMonth])

  const topSold = filteredProducts
    .map(p => ({ p, sold: productStats[p.id]?.sold || 0 }))
    .filter(x => x.sold > 0)
    .sort((a, b) => b.sold - a.sold)
    .slice(0, 10)

  function formatDate(isoStr) {
    if (!isoStr) return ''
    return new Date(isoStr).toLocaleString('en-IN', { day: '2-digit', month: '2-digit', year: 'numeric', hour: '2-digit', minute: '2-digit', hour12: true })
  }
  const formatDay = t => t ? new Date(t).toLocaleDateString('en-IN', { day: '2-digit', month: 'short', year: 'numeric' }) : ''

  function getChangeLabel(h) {
    const type = h.change_type
    const raw = h.bill_number || h.estimates?.bill_number || ''
    const b = raw ? formatBillNumber(raw) : ''
    if (type === 'MANUAL_ADJUST') return h.quantity_changed > 0 ? 'Stock Added' : 'Manual Adjustment'
    if (type === 'ESTIMATE_DEDUCT') return `Estimate #${b}`
    if (type === 'QUOTATION_CONVERT') return `Quote Converted #${b}`
    if (type === 'ESTIMATE_UPDATE') return `Estimate Updated #${b}`
    if (type === 'RETURN_ADD') return `Sales Return #${b}`
    if (type === 'RETURN_UPDATE') return `Sales Return Updated #${b}`
    if (type === 'ESTIMATE_DELETED_RESTORE') return `Estimate Deleted - Stock Restored #${b}`
    if (type === 'REVERT_TO_QUOTATION') return `Reverted to Quote - Stock Restored #${b}`
    return type
  }

  const modeLabel = mode === 'combined' ? 'All platforms combined' : `${PLATFORM_NAMES[activePlatform]} only`

  // Excel (.xlsx) multi-sheet export
  async function handleExportExcel() {
    try {
      showToast('Generating Excel report...', 'info')
      const XLSX = await import('xlsx')
      const wb = XLSX.utils.book_new()
      const rangeText = getDateRangeLabel()
      const stamp = `Generated On: ${new Date().toLocaleString('en-IN')}`

      const summaryRows = [
        ['STOCK MOVEMENT REPORT - REGISTER'], [`Date Filter: ${rangeText}`], [`Movements: ${modeLabel}`], [stamp], [],
        mode === 'combined'
          ? ['Product Group', 'Product Name', 'Unit', 'Opening', 'Added', 'Returned', 'Out', 'Closing', 'Min. Required']
          : ['Product Group', 'Product Name', 'Unit', 'Added', 'Returned', 'Out', 'Current Stock (all platforms)', 'Min. Required'],
      ]
      for (const g of registerGroups) for (const p of g.items) {
        const st = productStats[p.id] || {}
        const tracked = !!p.has_stock
        summaryRows.push(mode === 'combined'
          ? [g.name, p.product_name, getDisplayUnit(p), tracked ? st.opening : '', tracked ? st.added : '', tracked ? st.returned : '', st.out || 0, tracked ? st.closing : '', tracked ? (p.min_stock ?? 5) : '']
          : [g.name, p.product_name, getDisplayUnit(p), tracked ? st.added : '', tracked ? st.returned : '', st.out || 0, tracked ? Number(p.stock || 0) : 'Not tracked', tracked ? (p.min_stock ?? 5) : ''])
      }
      const wsSummary = XLSX.utils.aoa_to_sheet(summaryRows)
      wsSummary['!cols'] = [{ wch: 20 }, { wch: 32 }, { wch: 8 }, { wch: 10 }, { wch: 10 }, { wch: 10 }, { wch: 10 }, { wch: 14 }, { wch: 14 }]
      XLSX.utils.book_append_sheet(wb, wsSummary, 'Register')

      const reorderRows = [
        ['LOW STOCK (Stock < Minimum Required)'], [stamp],
        ['Suggested order = enough to be back at the minimum after 30 days of sales like the last 30.'], [],
        ['Product Name', 'Unit', 'Current Stock', 'Min. Required', 'Sold Last 30 Days', 'Suggested Order'],
      ]
      for (const p of filteredLowStockProducts) {
        reorderRows.push([p.product_name, getDisplayUnit(p), Number(p.stock || 0), Number(p.min_stock ?? 5), sold30[p.id] || 0, suggestedOrder(p)])
      }
      const wsReorder = XLSX.utils.aoa_to_sheet(reorderRows)
      wsReorder['!cols'] = [{ wch: 32 }, { wch: 8 }, { wch: 14 }, { wch: 14 }, { wch: 18 }, { wch: 16 }]
      XLSX.utils.book_append_sheet(wb, wsReorder, 'Low Stock')

      const idleRows = [
        [`NOT MOVING (in stock, not sold for ${idleDays}+ days)`], [`Sales counted: ${modeLabel}`], [stamp], [],
        ['Product Name', 'Unit', 'Current Stock', 'Last Sold', 'Days Since'],
      ]
      for (const x of idleProducts) idleRows.push([x.p.product_name, getDisplayUnit(x.p), Number(x.p.stock || 0), x.last ? formatDay(x.last) : 'Never', x.days ?? ''])
      const wsIdle = XLSX.utils.aoa_to_sheet(idleRows)
      wsIdle['!cols'] = [{ wch: 32 }, { wch: 8 }, { wch: 14 }, { wch: 14 }, { wch: 12 }]
      XLSX.utils.book_append_sheet(wb, wsIdle, 'Not Moving')

      const historyRows = [
        ['STOCK MOVEMENT REPORT - LOG'], [`Date Filter: ${rangeText}`], [`Movements: ${modeLabel}`], [stamp], [],
        ['Date & Time', 'Platform', 'Product Name', 'Activity Type', 'Site Reference', 'Quantity Changed', 'Unit'],
      ]
      for (const h of filteredHistory) {
        const qty = Number(h.quantity_changed || 0)
        historyRows.push([formatDate(h.created_at), PLATFORM_NAMES[h.platform] || h.platform || '', h.products?.product_name || '', getChangeLabel(h),
          h.site_name || h.estimates?.site_name || '', qty > 0 ? `+${qty}` : qty, getDisplayUnit(h.products)])
      }
      const wsHistory = XLSX.utils.aoa_to_sheet(historyRows)
      wsHistory['!cols'] = [{ wch: 22 }, { wch: 10 }, { wch: 32 }, { wch: 28 }, { wch: 20 }, { wch: 18 }, { wch: 10 }]
      XLSX.utils.book_append_sheet(wb, wsHistory, 'Movement Log')

      const rangeName = pickedMonth || (datePreset === 'CUSTOM' ? `${fromDate || 'start'}_to_${toDate || 'end'}` : datePreset)
      XLSX.writeFile(wb, `Stock-Report-${mode === 'combined' ? 'ALL' : activePlatform}-${rangeName}.xlsx`)
      showToast('Excel report (.xlsx) downloaded ✓', 'success')
    } catch (e) {
      showToast('Excel export failed: ' + e.message, 'error')
    }
  }

  const setPreset = p => { setDatePreset(p); setPickedMonth(null) }
  const cell = { padding: '4px 6px', textAlign: 'center', fontWeight: 600 }
  const head = { padding: '6px', textAlign: 'center', fontSize: 11, color: 'var(--text-muted)', fontWeight: 600 }

  return (
    <div className="app-container">
      <div className="top-nav">
        <button className="nav-back" onClick={() => navigate(-1)} title="Back">←</button>
        <button className="nav-home" onClick={() => navigate(`/${activePlatform}`)} title="Home">🏠</button>
        <span className="nav-title">📊 Stock Movement Report - {PLATFORM_NAMES[activePlatform]}</span>
        <button className="btn btn-sm" style={{ background: 'rgba(255,255,255,0.2)', color: '#fff', border: '1px solid rgba(255,255,255,0.4)' }} onClick={handleExportExcel}>
          📊 Export Excel
        </button>
      </div>

      <div className="page">
        {/* Date range */}
        <div className="card" style={{ padding: 14, marginBottom: 12 }}>
          <div className="section-label" style={{ marginBottom: 8 }}>📅 Filter by Date Range</div>
          <div style={{ display: 'grid', gridTemplateColumns: '1fr 1fr', gap: 8 }}>
            {[['ALL', 'All Time'], ['TODAY', 'Today'], ['7DAYS', 'Last 7 Days'], ['15DAYS', 'Last 15 Days']].map(([id, label]) => (
              <button key={id} className={`btn btn-sm ${datePreset === id && !pickedMonth ? 'btn-primary' : 'btn-secondary'}`} onClick={() => setPreset(id)}>{label}</button>
            ))}
            <button className={`btn btn-sm ${datePreset === '30DAYS' && !pickedMonth ? 'btn-primary' : 'btn-secondary'}`} onClick={() => setPreset('30DAYS')} style={{ gridColumn: 'span 2' }}>Last 30 Days (Last Month)</button>
            <button className={`btn btn-sm ${datePreset === 'CUSTOM' && !pickedMonth ? 'btn-primary' : 'btn-secondary'}`} onClick={() => setPreset('CUSTOM')} style={{ gridColumn: 'span 2' }}>🗓️ Custom Date Range</button>
          </div>
          {datePreset === 'CUSTOM' && (
            <div className="field-row" style={{ marginTop: 12, marginBottom: 0 }}>
              <div className="field" style={{ margin: 0 }}>
                <label>From Date</label>
                <input type="date" value={fromDate} onChange={e => { setFromDate(e.target.value); setPickedMonth(null) }} />
              </div>
              <div className="field" style={{ margin: 0 }}>
                <label>To Date</label>
                <input type="date" value={toDate} onChange={e => { setToDate(e.target.value); setPickedMonth(null) }} />
              </div>
            </div>
          )}
        </div>

        {/* Mode */}
        <div style={{ display: 'flex', gap: 4, background: '#ebe8dc', padding: 4, borderRadius: 10, marginBottom: 6 }}>
          {[['platform', `${PLATFORM_NAMES[activePlatform]} only`], ['combined', 'All platforms combined']].map(([id, label]) => (
            <button key={id} onClick={() => setMode(id)} style={{ flex: 1, border: 'none', borderRadius: 8, padding: '9px 6px', cursor: 'pointer', fontWeight: 600, fontSize: 13,
              background: mode === id ? '#fff' : 'transparent', color: mode === id ? 'var(--accent)' : 'var(--text-muted)', boxShadow: mode === id ? '0 1px 3px rgba(0,0,0,.08)' : 'none' }}>
              {label}
            </button>
          ))}
        </div>
        <div style={{ fontSize: 12, color: 'var(--text-muted)', marginBottom: 12 }}>
          {mode === 'combined'
            ? 'Movements of every platform. Opening + Added + Returned − Out = Closing.'
            : `Movements on ${PLATFORM_NAMES[activePlatform]} only. Stock is shared by all platforms, so "Stock" is the total stock.`}
        </div>

        {/* Status cards (shared stock) */}
        <div style={{ display: 'grid', gridTemplateColumns: '1fr 1fr', gap: 10, marginBottom: 12 }}>
          <div className="card" style={{ padding: 12, background: '#eff6ff', border: '1px solid #93c5fd', marginBottom: 0 }}>
            <div style={{ fontSize: 11, fontWeight: 700, color: '#1e40af', textTransform: 'uppercase' }}>📦 Tracked Items</div>
            <div style={{ fontSize: 20, fontWeight: 700, color: '#1d4ed8', marginTop: 2 }}>{products.length}</div>
          </div>
          <div className="card" style={{ padding: 12, background: '#ecfdf5', border: '1px solid #6ee7b7', marginBottom: 0 }}>
            <div style={{ fontSize: 11, fontWeight: 700, color: '#065f46', textTransform: 'uppercase' }}>🟢 In Stock</div>
            <div style={{ fontSize: 20, fontWeight: 700, color: '#047857', marginTop: 2 }}>{inStockCount}</div>
          </div>
          <div className="card" style={{ padding: 12, background: '#fefce8', border: '1px solid #fde047', marginBottom: 0, cursor: 'pointer' }} onClick={() => setActiveTab('reorder')}>
            <div style={{ fontSize: 11, fontWeight: 700, color: '#854d0e', textTransform: 'uppercase' }}>⚠️ Low Stock Alert</div>
            <div style={{ fontSize: 20, fontWeight: 700, color: '#a16207', marginTop: 2 }}>{allLowStockProducts.length}</div>
          </div>
          <div className="card" style={{ padding: 12, background: '#fef2f2', border: '1px solid #fca5a5', marginBottom: 0, cursor: 'pointer' }} onClick={() => setActiveTab('reorder')}>
            <div style={{ fontSize: 11, fontWeight: 700, color: '#991b1b', textTransform: 'uppercase' }}>🔴 Out of Stock</div>
            <div style={{ fontSize: 20, fontWeight: 700, color: '#b91c1c', marginTop: 2 }}>{outOfStockCount}</div>
          </div>
        </div>

        {/* Product filter + search (also drive the graphs) */}
        <div style={{ marginBottom: 12, display: 'flex', flexDirection: 'column', gap: 10 }}>
          <select className="field select" style={{ margin: 0, padding: 10, fontSize: 14 }} value={selectedProductId} onChange={e => setSelectedProductId(e.target.value)}>
            <option value="ALL">All Products ({products.length})</option>
            {products.map(p => (
              <option key={p.id} value={p.id}>{p.product_name} (Stock: {p.stock} / Min: {p.min_stock ?? 5} {getDisplayUnit(p)})</option>
            ))}
          </select>
          <div className="search-bar" style={{ margin: 0 }}>
            <span>🔍</span>
            <input placeholder="Search product" value={search} onChange={e => setSearch(e.target.value)} />
            {search && <button className="btn btn-ghost btn-sm" onClick={() => setSearch('')}>✕</button>}
          </div>
        </div>

        {!loading && <InOutChart months={monthly} picked={pickedMonth} onPick={m => setPickedMonth(p => (p === m ? null : m))} />}
        {pickedMonth && (
          <div style={{ display: 'flex', alignItems: 'center', gap: 10, background: '#fdf6e3', border: '1px solid #e3d3a4', borderRadius: 8, padding: '8px 12px', marginBottom: 12, fontSize: 14 }}>
            <span style={{ flex: 1 }}>Showing <b>{monthLabel(pickedMonth)}</b> only</span>
            <button className="btn btn-sm" onClick={() => setPickedMonth(null)} style={{ background: '#fff', border: '1px solid var(--border-light)' }}>✕ Show all</button>
          </div>
        )}
        {!loading && topSold.length > 0 && (
          <div className="card" style={{ marginBottom: 12 }}>
            <div style={{ fontWeight: 700, marginBottom: 2 }}>Top 10 sold</div>
            <div style={{ fontSize: 12, color: 'var(--text-muted)', marginBottom: 10 }}>{getDateRangeLabel()} · by quantity</div>
            {topSold.map(({ p, sold }) => (
              <div key={p.id} style={{ marginBottom: 9 }}>
                <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'flex-start', gap: 10, fontSize: 13, marginBottom: 3 }}>
                  <span style={{ minWidth: 0, overflowWrap: 'anywhere', lineHeight: 1.3 }}>{p.product_name}</span>
                  <span style={{ fontWeight: 600, whiteSpace: 'nowrap' }}>{num(sold)} {getDisplayUnit(p)}</span>
                </div>
                <div style={{ height: 8, background: '#f1efe7', borderRadius: 4 }}>
                  <div style={{ width: `${Math.max((sold / topSold[0].sold) * 100, 1)}%`, height: '100%', background: OUT_COLOR, borderRadius: '0 4px 4px 0' }} />
                </div>
              </div>
            ))}
          </div>
        )}

        {/* Tabs */}
        <div style={{ display: 'grid', gridTemplateColumns: '1fr 1fr', gap: 6, marginBottom: 12 }}>
          <button className={`btn btn-sm ${activeTab === 'summary' ? 'btn-primary' : 'btn-secondary'}`} style={{ padding: '8px 4px', fontSize: 12 }} onClick={() => setActiveTab('summary')}>📦 Register</button>
          <button className={`btn btn-sm ${activeTab === 'reorder' ? 'btn-primary' : 'btn-secondary'}`}
            style={{ padding: '8px 4px', fontSize: 12, color: activeTab !== 'reorder' && allLowStockProducts.length > 0 ? '#b91c1c' : undefined, fontWeight: allLowStockProducts.length > 0 ? 700 : 400 }}
            onClick={() => setActiveTab('reorder')}>⚠️ Low Stock ({allLowStockProducts.length})</button>
          <button className={`btn btn-sm ${activeTab === 'idle' ? 'btn-primary' : 'btn-secondary'}`} style={{ padding: '8px 4px', fontSize: 12 }} onClick={() => setActiveTab('idle')}>💤 Not Moving ({idleProducts.length})</button>
          <button className={`btn btn-sm ${activeTab === 'history' ? 'btn-primary' : 'btn-secondary'}`} style={{ padding: '8px 4px', fontSize: 12 }} onClick={() => setActiveTab('history')}>📜 Log ({filteredHistory.length})</button>
        </div>

        {loading ? (
          <div className="spinner" />
        ) : activeTab === 'summary' ? (

          <div>
            <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', gap: 8, marginBottom: 8 }}>
              <span style={{ fontSize: 12, fontWeight: 700, color: 'var(--text-muted)' }}>PERIOD: {getDateRangeLabel()}</span>
              {!allOpen && registerGroups.length > 1 && (
                <button className="btn btn-ghost btn-sm" onClick={() => setOpenGroups(openGroups.size ? new Set() : new Set(registerGroups.map(g => g.name)))}>
                  {openGroups.size ? 'Close all' : 'Open all'}
                </button>
              )}
            </div>
            {registerGroups.length === 0 && <div className="card" style={{ padding: 24, textAlign: 'center', color: 'var(--text-muted)' }}>No matching products found.</div>}
            {registerGroups.map(g => {
              const open = isGroupOpen(g.name)
              return (
                <div key={g.name} className="card" style={{ padding: 0, overflow: 'hidden', marginBottom: 10 }}>
                  <button onClick={() => !allOpen && toggleGroup(g.name)} style={{ display: 'flex', alignItems: 'center', gap: 8, width: '100%', textAlign: 'left',
                    background: open ? '#fdf6e3' : '#fff', border: 'none', padding: '11px 12px', cursor: allOpen ? 'default' : 'pointer' }}>
                    <span style={{ color: 'var(--accent)', fontSize: 11, width: 12 }}>{allOpen ? '' : open ? '▼' : '▶'}</span>
                    <span style={{ flex: 1, fontWeight: 700 }}>{g.name}</span>
                    <span style={{ fontSize: 12, color: 'var(--text-muted)' }}>
                      {g.items.length} {g.items.length === 1 ? 'product' : 'products'}
                      {g.low ? <span style={{ color: '#d97706', fontWeight: 700 }}> · {g.low} low</span> : null}
                      {g.out ? <span style={{ color: '#dc2626', fontWeight: 700 }}> · {g.out} no stock</span> : null}
                    </span>
                  </button>
                  {open && (
                    <table style={{ width: '100%', borderCollapse: 'collapse', fontSize: 13 }}>
                      <thead>
                        <tr style={{ background: '#faf8f1', borderTop: '1px solid var(--border-light)' }}>
                          {mode === 'combined' && <th style={head}>Opening</th>}
                          <th style={{ ...head, color: IN_COLOR }}>Added</th>
                          <th style={{ ...head, color: IN_COLOR }}>Returned</th>
                          <th style={{ ...head, color: OUT_COLOR }}>Out</th>
                          <th style={head}>{mode === 'combined' ? 'Closing' : 'Stock'}</th>
                        </tr>
                      </thead>
                      <tbody>
                        {g.items.map(p => {
                          const st = productStats[p.id] || {}
                          const stock = Number(p.stock || 0)
                          const minReq = Number(p.min_stock ?? 5)
                          const endStock = mode === 'combined' ? st.closing : stock
                          const color = stock <= 0 ? '#dc2626' : stock < minReq ? '#d97706' : '#166534'
                          const cols = mode === 'combined' ? 5 : 4
                          return (
                            <Fragment key={p.id}>
                              <tr style={{ borderTop: '1px solid #eee' }}>
                                <td colSpan={cols} style={{ padding: '8px 10px 2px' }}>
                                  <span style={{ fontWeight: 700 }}>{p.product_name}</span>
                                  <span style={{ fontSize: 11, color: 'var(--text-muted)' }}> · {getDisplayUnit(p)}{p.has_stock ? ` · Min ${num(minReq)}` : ''}</span>
                                  {p.has_stock && stock <= 0 && <span className="badge" style={{ background: '#fee2e2', color: '#dc2626', fontSize: 10, marginLeft: 6 }}>NO STOCK</span>}
                                  {p.has_stock && stock > 0 && stock < minReq && <span className="badge" style={{ background: '#fef3c7', color: '#d97706', fontSize: 10, marginLeft: 6 }}>LOW</span>}
                                </td>
                              </tr>
                              <tr>
                                {!p.has_stock ? (
                                  <>
                                    {mode === 'combined' && <td style={{ ...cell, color: '#bbb' }}>—</td>}
                                    <td style={{ ...cell, color: '#bbb' }}>—</td>
                                    <td style={{ ...cell, color: '#bbb' }}>—</td>
                                    <td style={{ ...cell, color: OUT_COLOR }}>{num(st.out)}</td>
                                    <td style={{ ...cell, color: 'var(--text-muted)', fontWeight: 400, fontSize: 11, fontStyle: 'italic' }}>Not tracked</td>
                                  </>
                                ) : (
                                  <>
                                    {mode === 'combined' && <td style={cell}>{num(st.opening)}</td>}
                                    <td style={{ ...cell, color: IN_COLOR }}>{st.added ? `+${num(st.added)}` : '0'}</td>
                                    <td style={{ ...cell, color: IN_COLOR }}>{st.returned ? `+${num(st.returned)}` : '0'}</td>
                                    <td style={{ ...cell, color: OUT_COLOR }}>{st.out ? `−${num(st.out)}` : '0'}</td>
                                    <td style={{ ...cell, color, fontWeight: 700 }}>{num(endStock)}</td>
                                  </>
                                )}
                              </tr>
                            </Fragment>
                          )
                        })}
                      </tbody>
                    </table>
                  )}
                </div>
              )
            })}
          </div>

        ) : activeTab === 'reorder' ? (

          <div className="card" style={{ padding: 0, overflow: 'hidden' }}>
            <div style={{ padding: '10px 12px', background: '#fef2f2', fontSize: 12, fontWeight: 700, borderBottom: '1px solid #fca5a5', color: '#991b1b', display: 'flex', justifyContent: 'space-between', alignItems: 'center' }}>
              <span>⚠️ REORDER LIST (Stock &lt; Minimum)</span>
              <span className="badge" style={{ background: '#dc2626', color: '#fff' }}>{filteredLowStockProducts.length} Items</span>
            </div>
            <div style={{ padding: '8px 12px', fontSize: 12, color: 'var(--text-muted)', borderBottom: '1px solid #fee2e2' }}>
              Suggested order: enough to still be at the minimum after another 30 days of sales like the last 30 (all platforms).
            </div>
            {filteredLowStockProducts.length === 0 ? (
              <div style={{ padding: 24, textAlign: 'center', color: '#047857', fontWeight: 600 }}>🎉 All products are above their minimum stock.</div>
            ) : (
              <table style={{ width: '100%', borderCollapse: 'collapse', fontSize: 13 }}>
                <thead>
                  <tr style={{ background: '#fff5f5', borderBottom: '2px solid #fca5a5' }}>
                    <th style={{ padding: '10px 12px', textAlign: 'left' }}>Product</th>
                    <th style={{ padding: '10px 6px', textAlign: 'center' }}>Stock / Min</th>
                    <th style={{ padding: '10px 6px', textAlign: 'center' }}>Sold 30d</th>
                    <th style={{ padding: '10px 12px', textAlign: 'right', color: '#991b1b' }}>Order</th>
                  </tr>
                </thead>
                <tbody>
                  {filteredLowStockProducts.map(p => {
                    const stock = Number(p.stock || 0)
                    const minReq = Number(p.min_stock ?? 5)
                    const isOut = stock <= 0
                    return (
                      <tr key={p.id} style={{ borderBottom: '1px solid #fee2e2', background: isOut ? '#fff5f5' : '#fff' }}>
                        <td style={{ padding: '10px 12px' }}>
                          <div style={{ fontWeight: 700, color: isOut ? '#dc2626' : '#111827' }}>{p.product_name}</div>
                          <button className="btn btn-primary btn-sm" style={{ padding: '3px 8px', fontSize: 11, marginTop: 4 }}
                            onClick={() => navigate(`/${activePlatform}/products?editId=${p.id}`)}>➕ Add Stock</button>
                        </td>
                        <td style={{ padding: '10px 6px', textAlign: 'center', fontWeight: 700, color: isOut ? '#dc2626' : '#d97706', whiteSpace: 'nowrap' }}>
                          {num(stock)} <span style={{ color: 'var(--text-muted)', fontWeight: 500 }}>/ {num(minReq)}</span>
                        </td>
                        <td style={{ padding: '10px 6px', textAlign: 'center' }}>{num(sold30[p.id] || 0)}</td>
                        <td style={{ padding: '10px 12px', textAlign: 'right', fontWeight: 700, color: '#991b1b', whiteSpace: 'nowrap' }}>
                          {num(suggestedOrder(p))} {getDisplayUnit(p)}
                        </td>
                      </tr>
                    )
                  })}
                </tbody>
              </table>
            )}
          </div>

        ) : activeTab === 'idle' ? (

          <div className="card" style={{ padding: 0, overflow: 'hidden' }}>
            <div style={{ padding: '10px 12px', background: '#f5f5f0', borderBottom: '1px solid var(--border-light)', display: 'flex', alignItems: 'center', gap: 8, flexWrap: 'wrap' }}>
              <span style={{ fontSize: 12, fontWeight: 700, color: 'var(--text-muted)', flex: 1 }}>IN STOCK, NOT SOLD FOR</span>
              {[30, 60, 90].map(d => (
                <button key={d} className={`btn btn-sm ${idleDays === d ? 'btn-primary' : 'btn-secondary'}`} style={{ padding: '4px 10px' }} onClick={() => setIdleDays(d)}>{d}+ days</button>
              ))}
            </div>
            <div style={{ padding: '8px 12px', fontSize: 12, color: 'var(--text-muted)', borderBottom: '1px solid #eee' }}>
              Sales counted: {modeLabel}. Oldest first.
            </div>
            {idleProducts.length === 0 ? (
              <div style={{ padding: 24, textAlign: 'center', color: '#047857', fontWeight: 600 }}>Every item in stock has sold in the last {idleDays} days.</div>
            ) : (
              <table style={{ width: '100%', borderCollapse: 'collapse', fontSize: 13 }}>
                <thead>
                  <tr style={{ background: '#fafafa', borderBottom: '2px solid var(--border-light)' }}>
                    <th style={{ padding: '10px 12px', textAlign: 'left' }}>Product</th>
                    <th style={{ padding: '10px 6px', textAlign: 'center' }}>Stock</th>
                    <th style={{ padding: '10px 12px', textAlign: 'right' }}>Last sold</th>
                  </tr>
                </thead>
                <tbody>
                  {idleProducts.map(({ p, last, days }) => (
                    <tr key={p.id} style={{ borderBottom: '1px solid #f0f0f0' }}>
                      <td style={{ padding: '10px 12px', fontWeight: 600 }}>{p.product_name}</td>
                      <td style={{ padding: '10px 6px', textAlign: 'center', whiteSpace: 'nowrap' }}>{num(p.stock)} {getDisplayUnit(p)}</td>
                      <td style={{ padding: '10px 12px', textAlign: 'right', whiteSpace: 'nowrap' }}>
                        {last ? <>{formatDay(last)}<div style={{ fontSize: 11, color: '#b45309', fontWeight: 700 }}>{days} days ago</div></> : <span style={{ color: '#b91c1c', fontWeight: 700 }}>Never</span>}
                      </td>
                    </tr>
                  ))}
                </tbody>
              </table>
            )}
          </div>

        ) : (

          <div>
            <div style={{ fontSize: 12, fontWeight: 700, color: 'var(--text-muted)', marginBottom: 8 }}>
              SHOWING MOVEMENTS FOR: {getDateRangeLabel()} · {modeLabel}
            </div>
            {filteredHistory.length === 0 ? (
              <div className="card" style={{ padding: 24, textAlign: 'center', color: 'var(--text-muted)' }}>No stock movement recorded for this period.</div>
            ) : (
              filteredHistory.map(h => {
                const qty = Number(h.quantity_changed || 0)
                const isPositive = qty > 0
                return (
                  <div key={h.id} className="card" style={{ padding: 12, marginBottom: 8, display: 'flex', justifyContent: 'space-between', alignItems: 'center' }}>
                    <div>
                      <div style={{ fontWeight: 700, fontSize: 14 }}>
                        {h.products?.product_name || 'Product'}
                        {mode === 'combined' && h.platform && (
                          <span className="badge" style={{ background: '#ebe8dc', color: 'var(--text)', fontSize: 10, marginLeft: 6 }}>{PLATFORM_NAMES[h.platform] || h.platform}</span>
                        )}
                      </div>
                      <div style={{ fontSize: 12, color: 'var(--text-muted)', marginTop: 2 }}>
                        {getChangeLabel(h)} {h.site_name || h.estimates?.site_name ? `(${h.site_name || h.estimates.site_name})` : ''}
                      </div>
                      <div style={{ fontSize: 11, color: '#888', marginTop: 2 }}>{formatDate(h.created_at)}</div>
                    </div>
                    <div style={{ textAlign: 'right' }}>
                      <div style={{ fontSize: 16, fontWeight: 700, color: isPositive ? '#047857' : '#b91c1c' }}>
                        {isPositive ? `+${qty}` : qty} {getDisplayUnit(h.products)}
                      </div>
                      {h.estimate_id && (
                        <button className="btn btn-ghost btn-sm" style={{ padding: '2px 6px', fontSize: 11, marginTop: 4 }}
                          onClick={() => navigate(`/${h.platform || activePlatform}/estimate/view/${h.estimate_id}`)}>View Bill →</button>
                      )}
                    </div>
                  </div>
                )
              })
            )}
          </div>
        )}
      </div>
      {ToastEl}
    </div>
  )
}

// Monthly In (added + returned) vs Out (sold + taken out) for stock-tracked products.
// Two bars per month, one scale. Tap a month to filter the whole report to it.
function InOutChart({ months, picked, onPick }) {
  const [hover, setHover] = useState(null)
  const max = Math.max(...months.map(m => Math.max(m.inQ, m.outQ)), 0)
  const pickedIdx = months.findIndex(m => m.month === picked)
  const active = hover != null ? hover : (pickedIdx >= 0 ? pickedIdx : null)
  const sel = active != null ? months[active] : null
  const every = months.length > 12 ? 2 : 1
  const totIn = months.reduce((s, m) => s + m.inQ, 0), totOut = months.reduce((s, m) => s + m.outQ, 0)
  if (!months.length) return null

  return (
    <div className="card" style={{ marginBottom: 12 }}>
      <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'baseline', gap: 8, flexWrap: 'wrap', marginBottom: 4 }}>
        <div style={{ fontWeight: 700 }}>Monthly stock in / out</div>
        <div style={{ fontSize: 12, color: 'var(--text-muted)', display: 'flex', gap: 12 }}>
          <span><span style={{ display: 'inline-block', width: 10, height: 10, borderRadius: 2, background: IN_COLOR, marginRight: 4, verticalAlign: -1 }} />In</span>
          <span><span style={{ display: 'inline-block', width: 10, height: 10, borderRadius: 2, background: OUT_COLOR, marginRight: 4, verticalAlign: -1 }} />Out</span>
        </div>
      </div>
      <div style={{ fontSize: 13, color: 'var(--text-muted)', marginBottom: 10 }} aria-live="polite">
        {sel
          ? <><b style={{ color: 'var(--text)' }}>{monthLabel(sel.month)}</b> · In <b style={{ color: 'var(--text)' }}>{num(sel.inQ)}</b> · Out <b style={{ color: 'var(--text)' }}>{num(sel.outQ)}</b></>
          : <>In <b style={{ color: 'var(--text)' }}>{num(totIn)}</b> · Out <b style={{ color: 'var(--text)' }}>{num(totOut)}</b> · {months.length} months · tap a month to filter</>}
      </div>
      <div style={{ position: 'relative', height: 140, display: 'flex', alignItems: 'flex-end', gap: 2, borderBottom: '1px solid var(--border-light)' }}
        onMouseLeave={() => setHover(null)}>
        {max > 0 && (
          <div style={{ position: 'absolute', left: 0, right: 0, top: 0, borderTop: '1px dashed #e6e3d8', pointerEvents: 'none' }}>
            <span style={{ position: 'absolute', top: -1, left: 0, transform: 'translateY(-100%)', fontSize: 11, color: 'var(--text-muted)' }}>{num(max)}</span>
          </div>
        )}
        {months.map((m, i) => {
          const dim = active != null && active !== i ? 0.4 : 1
          return (
            <button key={m.month} type="button" aria-pressed={pickedIdx === i} aria-label={`${monthLabel(m.month)}: in ${num(m.inQ)}, out ${num(m.outQ)}`}
              onMouseEnter={() => setHover(i)} onFocus={() => setHover(i)} onBlur={() => setHover(null)}
              onClick={() => { setHover(null); onPick(m.month) }}
              style={{ flex: 1, height: '100%', display: 'flex', alignItems: 'flex-end', justifyContent: 'center', gap: 2, background: 'none', border: 'none', padding: 0, cursor: 'pointer' }}>
              <span style={{ width: '35%', maxWidth: 12, height: max ? `${(m.inQ / max) * 100}%` : 0, minHeight: m.inQ > 0 ? 2 : 0, background: IN_COLOR, opacity: dim, borderRadius: '4px 4px 0 0' }} />
              <span style={{ width: '35%', maxWidth: 12, height: max ? `${(m.outQ / max) * 100}%` : 0, minHeight: m.outQ > 0 ? 2 : 0, background: OUT_COLOR, opacity: dim, borderRadius: '4px 4px 0 0' }} />
            </button>
          )
        })}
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
