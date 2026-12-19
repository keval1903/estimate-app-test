// Ledger sheet (statement) view.
// Laid out like the paper ESTIMATE FORM: old balance, then date-wise bills (expanded into
// their items) and payments, each followed by a "Total" line with the running balance.
// Balance rules live in src/lib/statementCalc.js (must match ClientLedger).
//
// Access: admins for every client; staff only for clients with ledger_sheet_enabled.
// Writes (all small, separate updates; nothing else on the bill changes):
//   - estimates.received_by       (delivery person name; staff + admin)
//   - clients.ledger_sheet_enabled (admin only)
//   - clients.party_code           (admin only, set once then locked by the database)
//   - payments (Add / Edit Payment, same fields as ClientLedger's payment form)
//   - clients.ledger_book_enabled  (admin only) book mode: fixed numbered sheets (ledgerBook.js)
import { useState, useEffect, useMemo, useRef } from 'react'
import { flushSync } from 'react-dom'
import { useNavigate, useParams } from 'react-router-dom'
import { usePlatform } from '../context/PlatformContext'
import { useAuth } from '../context/AuthContext'
import { useToast } from '../hooks/useToast.jsx'
import { supabase } from '../lib/supabase'
import { formatBillNumber } from '../lib/formatters'
import { buildStatement } from '../lib/statementCalc'
import { computeBook, historyStartAnchor, sheetLabel, rowNeedsItems } from '../lib/ledgerBook'
import BookSheet from '../components/BookSheet.jsx'

const PAGE_LINES = 25
const PIECE_TYPES = ['SQFT', 'INCH', 'FEET']
const EST_COLUMNS = 'id, bill_number, bill_date, type, grand_total, is_archived, created_at, site_name'
const ITEM_COLUMNS = 'id, estimate_id, serial_number, product_name_snapshot, alternative_code_snapshot, nos, quantity, unit_snapshot, rate, amount, calculation_type_snapshot, length_snapshot, width_snapshot, remark'

const money = n => {
  const v = Number(n) || 0
  return v.toLocaleString('en-IN', { minimumFractionDigits: v % 1 === 0 ? 0 : 2, maximumFractionDigits: 2 })
}

function formatSheetDate(dateStr) {
  if (!dateStr) return ''
  const parts = String(dateStr).split('T')[0].split(/[-/]/)
  if (parts.length === 3) {
    if (parts[2].length === 4) return `${parts[0].padStart(2, '0')}/${parts[1].padStart(2, '0')}/${parts[2].slice(2)}`
    if (parts[0].length === 4) return `${parts[2].padStart(2, '0')}/${parts[1].padStart(2, '0')}/${parts[0].slice(2)}`
  }
  const d = new Date(dateStr)
  if (isNaN(d.getTime())) return String(dateStr)
  return `${String(d.getDate()).padStart(2, '0')}/${String(d.getMonth() + 1).padStart(2, '0')}/${String(d.getFullYear()).slice(2)}`
}

// Supabase returns at most 1000 rows per request; read every page.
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

function suggestPartyCode(name) {
  const words = String(name || '').toUpperCase().replace(/[^A-Z0-9 ]/g, ' ').split(/\s+/).filter(Boolean)
  if (words.length === 0) return ''
  if (words.length === 1) return words[0].slice(0, 3)
  return words.map(w => w[0]).join('').slice(0, 4)
}

const isExpandableBill = r => r.kind === 'BILL' && !r.isDeleted

// How many printed lines a statement row takes (delivery name + its lines + the "Total" line).
function linesFor(row, itemsById, receivedBy) {
  const nameLine = row.kind === 'BILL' && receivedBy[row.ref] ? 1 : 0
  if (isExpandableBill(row)) return nameLine + Math.max(1, itemsById[row.ref]?.length || 0) + 1
  return nameLine + 2
}

const todayLocal = () => {
  const d = new Date()
  return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`
}

const oldBalanceBefore = row => Math.round((row.balance - Number(row.debit) + Number(row.credit)) * 100) / 100

export default function ClientStatement() {
  const { id } = useParams()
  const navigate = useNavigate()
  const { activePlatform } = usePlatform()
  const { role } = useAuth()
  const { showToast, ToastEl } = useToast()

  const [client, setClient] = useState(null)
  const [estimates, setEstimates] = useState([])
  const [payments, setPayments] = useState([])
  const [hasReceivedBy, setHasReceivedBy] = useState(true)
  const [loading, setLoading] = useState(true)
  const [error, setError] = useState('')

  const [fromDate, setFromDate] = useState('')
  const [toDate, setToDate] = useState('')
  const [showAll, setShowAll] = useState(false)

  const [itemsById, setItemsById] = useState({})
  const itemsRef = useRef({})
  const [pageEnd, setPageEnd] = useState(null)       // exclusive index into rows; null = latest
  const [newerStack, setNewerStack] = useState([])   // previous pageEnd values for "Newer"
  const [page, setPage] = useState(null)             // { start, end }
  const [pageLoading, setPageLoading] = useState(false)

  const [exporting, setExporting] = useState('')
  const [codeInput, setCodeInput] = useState('')
  const [codeTakenBy, setCodeTakenBy] = useState(null)   // name of the party already using codeInput
  const [codeChecking, setCodeChecking] = useState(false)
  const [savingSetting, setSavingSetting] = useState(false)
  const sheetRef = useRef(null)

  // Add Payment (same fields and table as ClientLedger)
  const [showPay, setShowPay] = useState(false)
  const [editPaymentId, setEditPaymentId] = useState(null)
  const [payDate, setPayDate] = useState(todayLocal())
  const [payAmount, setPayAmount] = useState('')
  const [payMode, setPayMode] = useState('Cash')
  const [payDesc, setPayDesc] = useState('Payment Received')
  const [paySaving, setPaySaving] = useState(false)

  const isAdmin = role === 'ADMIN'
  const isStaff = role === 'ADMIN' || role === 'STAFF'

  // ── Load client, bills and payments ──
  useEffect(() => {
    if (!isStaff || !activePlatform) return
    let cancelled = false
    async function load() {
      setLoading(true)
      setError('')
      try {
        const { data: c, error: cErr } = await supabase
          .from('clients').select('*').eq('platform', activePlatform).eq('id', id).maybeSingle()
        if (cErr) throw cErr
        if (!c) { if (!cancelled) { setClient(null); setLoading(false) } return }

        const loadEstimates = cols => fetchAll(() => supabase.from('estimates')
          .select(cols).eq('client_id', id).eq('platform', activePlatform).order('id'))
        let est
        let withReceivedBy = true
        try {
          est = await loadEstimates(`${EST_COLUMNS}, received_by`)
        } catch (e) {
          // Column not created yet (22_ledger_sheet.sql not run): carry on without names.
          if (e?.code !== '42703' && !/received_by/.test(e?.message || '')) throw e
          withReceivedBy = false
          est = await loadEstimates(EST_COLUMNS)
        }
        const pay = await fetchAll(() => supabase.from('payments')
          .select('*').eq('client_id', id).eq('platform', activePlatform).order('id'))
        if (cancelled) return
        setClient(c)
        setCodeInput(c.party_code || suggestPartyCode(c.company_name || c.name))
        setEstimates(est)
        setPayments(pay)
        setHasReceivedBy(withReceivedBy)
      } catch (e) {
        console.error('Statement load error:', e)
        if (!cancelled) setError(e.message || String(e))
      } finally {
        if (!cancelled) setLoading(false)
      }
    }
    load()
    return () => { cancelled = true }
  }, [id, activePlatform, isStaff])

  const allowed = isAdmin || (isStaff && client?.ledger_sheet_enabled === true)
  const dateFiltered = !!(fromDate || toDate)
  // Book mode with a date filter: every entry of those dates on one sheet.
  const wholePeriod = showAll || (client?.ledger_book_enabled === true && dateFiltered)

  const statement = useMemo(() => {
    if (!client) return null
    return buildStatement({ client, estimates, payments, fromDate: fromDate || null, toDate: toDate || null })
  }, [client, estimates, payments, fromDate, toDate])

  const rows = useMemo(() => statement?.rows || [], [statement])

  const receivedBy = useMemo(() => {
    const m = {}
    for (const e of estimates) if (e.received_by) m[e.id] = e.received_by
    return m
  }, [estimates])

  // Earlier names for this party, most used first (keeps spelling consistent).
  const nameSuggestions = useMemo(() => {
    const counts = new Map()
    for (const e of estimates) if (e.received_by) counts.set(e.received_by, (counts.get(e.received_by) || 0) + 1)
    return [...counts.entries()].sort((a, b) => b[1] - a[1]).map(([n]) => n)
  }, [estimates])

  // Reset paging when the period or filter changes (not when a delivery name is edited).
  const periodKey = `${client?.id}|${fromDate}|${toDate}|${wholePeriod}|${rows.length}`
  useEffect(() => { setPageEnd(null); setNewerStack([]) }, [periodKey])

  async function ensureItems(ids) {
    const missing = ids.filter(mid => !(mid in itemsRef.current))
    if (!missing.length) return
    const next = { ...itemsRef.current }
    for (let i = 0; i < missing.length; i += 100) {
      const chunk = missing.slice(i, i + 100)
      const data = await fetchAll(() => supabase.from('estimate_items')
        .select(ITEM_COLUMNS).in('estimate_id', chunk)
        .order('estimate_id').order('serial_number').order('id'))
      for (const mid of chunk) next[mid] = []
      for (const it of data) next[it.estimate_id].push(it)
    }
    itemsRef.current = next
    setItemsById(next)
  }

  // ── Work out which whole rows fit on the current page (~25 lines), loading items as needed ──
  useEffect(() => {
    if (!statement || !allowed) return
    let cancelled = false
    async function computePage() {
      const end = wholePeriod ? rows.length : (pageEnd ?? rows.length)
      if (end <= 0) { setPage({ start: 0, end: 0 }); return }

      // A row needs at least 2 lines, so at most PAGE_LINES/2 + 1 rows can be on a page.
      const windowStart = wholePeriod ? 0 : Math.max(0, end - (Math.ceil(PAGE_LINES / 2) + 1))
      const ids = rows.slice(windowStart, end).filter(isExpandableBill).map(r => r.ref)

      setPageLoading(true)
      try {
        await ensureItems(ids)
      } catch (e) {
        console.error('Statement items error:', e)
        if (!cancelled) setError('Could not load bill items: ' + (e.message || e))
      } finally {
        if (!cancelled) setPageLoading(false)
      }
      if (cancelled) return

      if (wholePeriod) { setPage({ start: 0, end }); return }
      let lines = 0
      let start = end
      while (start > 0 && lines < PAGE_LINES) {
        start -= 1
        lines += linesFor(rows[start], itemsRef.current, receivedBy)
      }
      setPage({ start, end })
    }
    computePage()
    return () => { cancelled = true }
    // receivedBy deliberately left out: editing a name must not reshuffle the page.
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [statement, pageEnd, rows, wholePeriod, allowed])

  // ── Book mode: fixed numbered sheets from the very first entry ──
  const bookMode = client?.ledger_book_enabled === true
  const [bookIdx, setBookIdx] = useState(null)      // index into sheets; null = current (last) sheet
  const [bookLoading, setBookLoading] = useState(false)
  const [bookItemsReady, setBookItemsReady] = useState(false)

  const fullRows = useMemo(() => {
    if (!bookMode || !client) return []
    return buildStatement({ client, estimates, payments }).rows
  }, [bookMode, client, estimates, payments])

  useEffect(() => { setBookIdx(null) }, [client?.id, bookMode])

  useEffect(() => {
    if (!bookMode || !allowed) return
    let cancelled = false
    async function loadBookItems() {
      const ids = fullRows.filter(rowNeedsItems).map(r => r.ref)
      if (ids.some(mid => !(mid in itemsRef.current))) setBookLoading(true)
      try {
        await ensureItems(ids)
        if (!cancelled) setBookItemsReady(true)
      } catch (e) {
        console.error('Book items error:', e)
        if (!cancelled) setError('Could not load bill items: ' + (e.message || e))
      } finally {
        if (!cancelled) setBookLoading(false)
      }
    }
    loadBookItems()
    return () => { cancelled = true }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [bookMode, allowed, fullRows])

  const sheets = useMemo(() => {
    if (!bookMode || !bookItemsReady) return []
    return computeBook({ rows: fullRows, itemsById, receivedBy, anchor: historyStartAnchor(1) })
  }, [bookMode, bookItemsReady, fullRows, itemsById, receivedBy])

  const sheetIdx = sheets.length ? Math.min(bookIdx ?? sheets.length - 1, sheets.length - 1) : -1
  const bookSheet = sheetIdx >= 0 ? sheets[sheetIdx] : null

  // ── Writes ──
  async function saveReceivedBy(estimateId, rawName) {
    const name = String(rawName || '').trim().toUpperCase() || null
    const { error: uErr } = await supabase.from('estimates')
      .update({ received_by: name }).eq('id', estimateId).eq('platform', activePlatform)
    if (uErr) { showToast('Could not save name: ' + uErr.message, 'error', 4000); return false }
    setEstimates(prev => prev.map(e => e.id === estimateId ? { ...e, received_by: name } : e))
    showToast(name ? 'Delivery name saved ✓' : 'Delivery name removed')
    return true
  }

  async function toggleEnabled() {
    if (!isAdmin || !client) return
    const next = !client.ledger_sheet_enabled
    setSavingSetting(true)
    const { error: uErr } = await supabase.from('clients')
      .update({ ledger_sheet_enabled: next }).eq('id', client.id).eq('platform', activePlatform)
    setSavingSetting(false)
    if (uErr) { showToast('Could not change setting: ' + uErr.message, 'error', 4000); return }
    setClient(c => ({ ...c, ledger_sheet_enabled: next }))
    showToast(next ? 'Statement turned ON for this client' : 'Statement turned OFF for this client')
  }

  async function toggleBookMode() {
    if (!isAdmin || !client) return
    const next = !client.ledger_book_enabled
    if (next && !client.party_code) { showToast('Save the party code first (sheet numbers use it, e.g. KT-01)', 'error', 4000); return }
    if (next && !window.confirm(`Show ${client.name}'s statement as fixed book sheets (${sheetLabel(client.party_code, 1)}, ${sheetLabel(client.party_code, 2)} …) starting from the very first entry?`)) return
    setSavingSetting(true)
    const { error: uErr } = await supabase.from('clients')
      .update({ ledger_book_enabled: next }).eq('id', client.id).eq('platform', activePlatform)
    setSavingSetting(false)
    if (uErr) { showToast('Could not change setting: ' + uErr.message, 'error', 4000); return }
    setClient(c => ({ ...c, ledger_book_enabled: next }))
    showToast(next ? 'Book sheets turned ON for this client' : 'Book sheets turned OFF for this client')
  }

  // Which other party (same platform) already uses this code, if any.
  async function findPartyWithCode(code) {
    const { data, error: qErr } = await supabase.from('clients').select('name')
      .eq('platform', activePlatform).eq('party_code', code).neq('id', client.id).limit(1)
    if (qErr) throw qErr
    return data && data.length ? data[0].name : null
  }

  // Check for a duplicate while the admin types (short delay so it doesn't query on every key).
  useEffect(() => {
    if (!isAdmin || !client || client.party_code || !('party_code' in client)) return
    const code = codeInput.trim().toUpperCase()
    setCodeTakenBy(null)
    if (!/^[A-Z0-9]{1,10}$/.test(code)) { setCodeChecking(false); return }
    let cancelled = false
    setCodeChecking(true)
    const t = setTimeout(async () => {
      try {
        const name = await findPartyWithCode(code)
        if (!cancelled) setCodeTakenBy(name)
      } catch (e) {
        console.error('Party code check failed:', e)
      } finally {
        if (!cancelled) setCodeChecking(false)
      }
    }, 300)
    return () => { cancelled = true; clearTimeout(t) }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [codeInput, client?.id, client?.party_code, isAdmin, activePlatform])

  async function savePartyCode() {
    if (!isAdmin || !client || client.party_code) return
    const code = codeInput.trim().toUpperCase()
    if (!/^[A-Z0-9]{1,10}$/.test(code)) { showToast('Code must be 1–10 letters or digits', 'error'); return }
    // Fresh check right before saving (another admin may have just used it).
    try {
      const takenBy = await findPartyWithCode(code)
      if (takenBy) {
        setCodeTakenBy(takenBy)
        showToast(`Code ${code} is already used by ${takenBy}. Choose another code.`, 'error', 4000)
        return
      }
    } catch (e) {
      showToast('Could not check the code: ' + (e.message || e), 'error', 4000)
      return
    }
    if (!window.confirm(`Set party code "${code}" for ${client.name}?\n\nIt cannot be changed later.`)) return
    setSavingSetting(true)
    const { error: uErr } = await supabase.from('clients')
      .update({ party_code: code }).eq('id', client.id).eq('platform', activePlatform)
    setSavingSetting(false)
    if (uErr) {
      const msg = uErr.code === '23505' ? `Code ${code} is already used by another party` : uErr.message
      showToast('Could not save code: ' + msg, 'error', 4000)
      return
    }
    setClient(c => ({ ...c, party_code: code }))
    showToast('Party code saved ✓')
  }

  async function handleAddPayment(e) {
    e.preventDefault()
    if (!payAmount || paySaving) return
    setPaySaving(true)
    const fields = {
      payment_date: payDate,
      amount: payAmount,
      payment_mode: payMode,
      description: payDesc
    }
    const { error: pErr } = editPaymentId
      // Edit: only the form's fields change; reference number etc. are kept.
      ? await supabase.from('payments').update(fields).eq('id', editPaymentId).eq('platform', activePlatform).eq('client_id', id)
      : await supabase.from('payments').insert([{ platform: activePlatform, client_id: id, reference_number: '', ...fields }])
    if (pErr) { setPaySaving(false); showToast('Could not save payment: ' + pErr.message, 'error', 4000); return }
    try {
      const pay = await fetchAll(() => supabase.from('payments')
        .select('*').eq('client_id', id).eq('platform', activePlatform).order('id'))
      setPayments(pay)
    } catch {
      showToast('Payment saved, but reload failed – refresh the page', 'error', 4000)
    }
    setPaySaving(false)
    setShowPay(false)
    setPayAmount('')
    setPayDesc('Payment Received')
    showToast(editPaymentId ? 'Payment updated ✓' : 'Payment saved ✓')
    setEditPaymentId(null)
  }

  function openAddPayment() {
    setEditPaymentId(null)
    setPayDate(todayLocal())
    setPayAmount('')
    setPayMode('Cash')
    setPayDesc('Payment Received')
    setShowPay(true)
  }

  function openEditPayment(paymentId) {
    const p = payments.find(x => x.id === paymentId)
    if (!p) return
    setEditPaymentId(p.id)
    setPayDate(String(p.payment_date || '').split('T')[0] || todayLocal())
    setPayAmount(p.amount ?? '')
    setPayMode(p.payment_mode || 'Cash')
    setPayDesc(p.description || '')
    setShowPay(true)
  }

  // ── Export (sheet only: no summary boxes, filters, buttons or edit controls) ──
  function fileBase() {
    const who = (client?.party_code || client?.name || 'Client').replace(/[^A-Za-z0-9]+/g, '_')
    if (bookMode && bookSheet) return `Statement-${sheetLabel(client?.party_code, bookSheet.sheetNo).replace(/[^A-Za-z0-9-]+/g, '_')}${client?.party_code ? '' : '-' + who}`
    const d = new Date()
    return `Statement-${who}-${String(d.getDate()).padStart(2, '0')}${String(d.getMonth() + 1).padStart(2, '0')}${d.getFullYear()}`
  }

  async function renderSheetCanvas(scale) {
    const { default: html2canvas } = await import('html2canvas')
    const el = sheetRef.current
    const oldScroll = window.scrollY
    window.scrollTo(0, 0)
    try {
      return await html2canvas(el, {
        scale,
        useCORS: true,
        backgroundColor: '#fff',
        scrollX: 0,
        scrollY: 0,
        windowWidth: Math.max(el.scrollWidth, 720),
        ignoreElements: node => node.classList?.contains('no-export')
      })
    } finally {
      window.scrollTo(0, oldScroll)
    }
  }

  // Row bottoms (in canvas px) so PDF pages break between rows, never through one.
  function rowBreaks(scale) {
    const el = sheetRef.current
    const top = el.getBoundingClientRect().top
    return [...el.querySelectorAll('tr:not(.no-export)')]
      .map(tr => (tr.getBoundingClientRect().bottom - top) * scale)
  }

  async function withExport(kind, fn) {
    flushSync(() => setExporting(kind))
    try { await fn() } catch (e) {
      if (e?.name !== 'AbortError') showToast(`${kind.toUpperCase()} failed: ` + (e.message || e), 'error', 4000)
    } finally { setExporting('') }
  }

  const handlePDF = () => withExport('pdf', async () => {
    const scale = 2
    const breaks = rowBreaks(scale)
    const canvas = await renderSheetCanvas(scale)
    const { default: jsPDF } = await import('jspdf')
    const pdf = new jsPDF({ orientation: 'portrait', unit: 'mm', format: 'a4' })
    const margin = 8
    const drawW = pdf.internal.pageSize.getWidth() - margin * 2
    const drawH = pdf.internal.pageSize.getHeight() - margin * 2
    const pagePx = Math.floor(canvas.width * (drawH / drawW))

    let y = 0
    let first = true
    while (y < canvas.height - 1) {
      let cut = Math.min(y + pagePx, canvas.height)
      if (cut < canvas.height) {
        const fit = breaks.filter(b => b > y + 20 && b <= cut)
        if (fit.length) cut = Math.floor(fit[fit.length - 1])
      }
      const slice = document.createElement('canvas')
      slice.width = canvas.width
      slice.height = cut - y
      const ctx = slice.getContext('2d')
      ctx.fillStyle = '#fff'
      ctx.fillRect(0, 0, slice.width, slice.height)
      ctx.drawImage(canvas, 0, y, canvas.width, slice.height, 0, 0, canvas.width, slice.height)
      if (!first) pdf.addPage()
      pdf.addImage(slice.toDataURL('image/jpeg', 0.95), 'JPEG', margin, margin, drawW, drawW * (slice.height / slice.width))
      first = false
      y = cut
    }
    pdf.save(`${fileBase()}.pdf`)
    showToast('PDF saved ✓')
  })

  const handleImage = () => withExport('img', async () => {
    const canvas = await renderSheetCanvas(3)
    const link = document.createElement('a')
    link.download = `${fileBase()}.png`
    link.href = canvas.toDataURL('image/png')
    link.click()
    showToast('Image saved ✓')
  })

  const handleWhatsApp = () => {
    const text = `${client?.name || ''}\nTotal: ₹${money(sheetClosing)}`
    let phone = client?.mobile ? String(client.mobile).replace(/\D/g, '') : ''
    if (phone.length === 10) phone = '91' + phone
    const waUrl = phone ? `https://wa.me/${phone}?text=${encodeURIComponent(text)}` : `https://wa.me/?text=${encodeURIComponent(text)}`

    let canShareFiles = false
    try {
      canShareFiles = !!(navigator.share && navigator.canShare &&
        navigator.canShare({ files: [new File([''], 't.png', { type: 'image/png' })] }))
    } catch { canShareFiles = false }

    // Open the window synchronously (before any await) so popup blockers allow it.
    if (!canShareFiles && !window.open(waUrl, '_blank')) {
      showToast('Please allow popups to open WhatsApp', 'error')
    }

    return withExport('whatsapp', async () => {
      const isMobile = /Android|iPhone|iPad|iPod/i.test(navigator.userAgent)
      const canvas = await renderSheetCanvas(isMobile ? 1.5 : 2)
      const blob = await new Promise(res => canvas.toBlob(res, 'image/png'))
      const file = new File([blob], `${fileBase()}.png`, { type: 'image/png' })
      if (canShareFiles) {
        await navigator.share({ files: [file], title: 'Statement', text })
      } else {
        const link = document.createElement('a')
        link.download = file.name
        link.href = URL.createObjectURL(file)
        link.click()
        setTimeout(() => URL.revokeObjectURL(link.href), 1000)
        showToast('Image downloaded – attach it in WhatsApp', 'success', 5000)
      }
    })
  }

  // ── Render ──
  const header = (
    <div className="header">
      <div style={{ display: 'flex', gap: 6 }}>
        <button className="back-btn" onClick={() => navigate(-1)}>← Back</button>
        <button className="back-btn" onClick={() => navigate(`/${activePlatform}`)} title="Home">🏠 Home</button>
      </div>
      <h1>Statement</h1>
      <div style={{ width: 60 }} />
    </div>
  )

  if (role && !isStaff) {
    return <div className="app-container">{header}<div className="page" style={{ padding: 24, textAlign: 'center' }}>Not available.</div></div>
  }

  const bookView = bookMode && !dateFiltered
  const pageRows = page ? rows.slice(page.start, page.end) : []
  const pageOldBalance = pageRows.length ? oldBalanceBefore(pageRows[0]) : (statement?.broughtForward ?? 0)
  // Closing of the sheet being shared (WhatsApp text).
  const sheetClosing = bookView
    ? (bookSheet?.closingBalance ?? 0)
    : (pageRows.length ? pageRows[pageRows.length - 1].balance : pageOldBalance)

  // Summary boxes: the whole account, or the chosen dates when a filter is applied.
  const oldBalance = statement?.broughtForward ?? 0
  const closing = statement?.closingBalance ?? 0
  const billed = rows.reduce((s, r) => s + Number(r.debit || 0), 0)
  const received = rows.reduce((s, r) => s + Number(r.credit || 0), 0)
  const adjustments = rows.reduce((s, r) => s + (r.isAdjustment ? Number(r.credit || 0) - Number(r.debit || 0) : 0), 0)

  const sheetReady = bookView ? !!bookSheet && !bookLoading : !!page && !pageLoading

  const canOlder = !wholePeriod && page && page.start > 0
  const canNewer = !wholePeriod && newerStack.length > 0

  function goOlder() {
    if (!canOlder) return
    setNewerStack(s => [...s, pageEnd])
    setPageEnd(page.start)
  }
  function goNewer() {
    if (!canNewer) return
    const prev = newerStack[newerStack.length - 1]
    setNewerStack(s => s.slice(0, -1))
    setPageEnd(prev)
  }
  function goLatest() { setNewerStack([]); setPageEnd(null) }

  let body
  if (loading || !role) {
    body = <div style={{ textAlign: 'center', padding: 20 }}>Loading...</div>
  } else if (error && !statement) {
    body = <div style={{ textAlign: 'center', padding: 20, color: 'var(--danger-color)' }}>{error}</div>
  } else if (!client) {
    body = <div style={{ textAlign: 'center', padding: 20, color: 'var(--text-muted)' }}>Client not found.</div>
  } else if (!allowed) {
    body = <div style={{ textAlign: 'center', padding: 20, color: 'var(--text-muted)' }}>The statement is not turned on for this client. Ask an admin to turn it on.</div>
  } else {
    body = (
      <>
        {/* Admin settings for this client */}
        {isAdmin && (
          <div className="card" style={{ padding: 12, display: 'flex', flexWrap: 'wrap', gap: 12, alignItems: 'center', marginBottom: 12 }}>
            <label style={{ display: 'flex', alignItems: 'center', gap: 8, fontWeight: 600, fontSize: 13, cursor: 'pointer' }}>
              <input type="checkbox" checked={!!client.ledger_sheet_enabled} disabled={savingSetting || !('ledger_sheet_enabled' in client)}
                onChange={toggleEnabled} style={{ width: 18, height: 18 }} />
              Statement ON for this client (staff can open it)
            </label>
            {'ledger_book_enabled' in client && (
              <label style={{ display: 'flex', alignItems: 'center', gap: 8, fontWeight: 600, fontSize: 13, cursor: 'pointer' }}
                title={client.party_code ? '' : 'Save the party code first'}>
                <input type="checkbox" checked={!!client.ledger_book_enabled} disabled={savingSetting}
                  onChange={toggleBookMode} style={{ width: 18, height: 18 }} />
                Book sheets (fixed pages {sheetLabel(client.party_code || 'XX', 1)}, {sheetLabel(client.party_code || 'XX', 2)} …)
              </label>
            )}
            <div style={{ flex: 1 }} />
            {!('party_code' in client) ? (
              <span style={{ fontSize: 12, color: 'var(--text-muted)' }}>Run 22_ledger_sheet.sql to enable party codes and settings.</span>
            ) : client.party_code ? (
              <span style={{ fontSize: 13 }}>Party code: <strong>{client.party_code}</strong> 🔒</span>
            ) : (
              <span style={{ display: 'flex', gap: 6, alignItems: 'center', fontSize: 13 }}>
                Party code
                <input value={codeInput} maxLength={10} onChange={e => setCodeInput(e.target.value.toUpperCase().replace(/[^A-Z0-9]/g, ''))}
                  style={{ width: 80, padding: '4px 6px', textTransform: 'uppercase' }} />
                <button className="btn btn-sm btn-primary" disabled={savingSetting || !codeInput || codeChecking || !!codeTakenBy} onClick={savePartyCode} style={{ margin: 0 }}>Save</button>
                {codeTakenBy && (
                  <span style={{ color: 'var(--danger-color, #dc2626)', fontSize: 12, fontWeight: 600 }}>
                    ⚠️ Already used by {codeTakenBy}
                  </span>
                )}
              </span>
            )}
          </div>
        )}

        {/* Staff-only: summary, filters, paging, export. Not part of the shared sheet. */}
        <div style={{ fontSize: 12, color: 'var(--text-muted)', marginBottom: 4 }}>
          {dateFiltered ? 'For the chosen dates' : 'Whole account'}
        </div>
        <div style={{ display: 'grid', gridTemplateColumns: 'repeat(auto-fit, minmax(140px, 1fr))', gap: 10, marginBottom: 12 }}>
          <SummaryBox label="Old balance" value={oldBalance} />
          <SummaryBox label="Billed" value={billed} />
          <SummaryBox label="Received" value={received} note={adjustments ? `incl. adjustments ₹${money(adjustments)}` : ''} />
          <SummaryBox label="Closing balance" value={closing} strong />
        </div>

        {bookMode ? (
          <div className="card" style={{ padding: 12, display: 'flex', flexWrap: 'wrap', gap: 10, alignItems: 'flex-end', marginBottom: 12 }}>
            <label style={{ fontSize: 12, fontWeight: 600 }}>
              From<br />
              <input type="date" value={fromDate} onChange={e => setFromDate(e.target.value)} />
            </label>
            <label style={{ fontSize: 12, fontWeight: 600 }}>
              To<br />
              <input type="date" value={toDate} onChange={e => setToDate(e.target.value)} />
            </label>
            {dateFiltered && (
              <button className="btn btn-ghost btn-sm" onClick={() => { setFromDate(''); setToDate('') }}>Clear dates (back to sheets)</button>
            )}
            <div style={{ flex: 1 }} />
            {bookView && (<>
            <strong style={{ fontSize: 14, alignSelf: 'center' }}>{bookSheet ? `Sheet No. ${sheetLabel(client.party_code, bookSheet.sheetNo)}` : ''}</strong>
            <span style={{ fontSize: 12, color: 'var(--text-muted)', alignSelf: 'center' }}>{sheets.length ? `${sheetIdx + 1} of ${sheets.length}` : ''}</span>
            <button className="btn btn-sm" disabled={sheetIdx <= 0 || bookLoading} onClick={() => setBookIdx(sheetIdx - 1)}>◀ Older</button>
            <button className="btn btn-sm" disabled={sheetIdx < 0 || sheetIdx >= sheets.length - 1 || bookLoading}
              onClick={() => setBookIdx(sheetIdx + 1 >= sheets.length - 1 ? null : sheetIdx + 1)}>Newer ▶</button>
            {sheetIdx >= 0 && sheetIdx < sheets.length - 1 && <button className="btn btn-ghost btn-sm" onClick={() => setBookIdx(null)}>Latest</button>}
            </>)}
          </div>
        ) : (
        <div className="card" style={{ padding: 12, display: 'flex', flexWrap: 'wrap', gap: 10, alignItems: 'flex-end', marginBottom: 12 }}>
          <label style={{ fontSize: 12, fontWeight: 600 }}>
            From<br />
            <input type="date" value={fromDate} onChange={e => setFromDate(e.target.value)} />
          </label>
          <label style={{ fontSize: 12, fontWeight: 600 }}>
            To<br />
            <input type="date" value={toDate} onChange={e => setToDate(e.target.value)} />
          </label>
          {(fromDate || toDate) && (
            <button className="btn btn-ghost btn-sm" onClick={() => { setFromDate(''); setToDate(''); setShowAll(false) }}>Clear dates</button>
          )}
          <label style={{ fontSize: 12, display: 'flex', alignItems: 'center', gap: 6, opacity: fromDate ? 1 : 0.5 }}
            title={fromDate ? '' : 'Pick a From date to show a whole period on one sheet'}>
            <input type="checkbox" checked={showAll} disabled={!fromDate} onChange={e => setShowAll(e.target.checked)} />
            Whole period on one sheet
          </label>
          <div style={{ flex: 1 }} />
          <button className="btn btn-sm" disabled={!canOlder || pageLoading} onClick={goOlder}>◀ Older</button>
          <button className="btn btn-sm" disabled={!canNewer || pageLoading} onClick={goNewer}>Newer ▶</button>
          {canNewer && <button className="btn btn-ghost btn-sm" onClick={goLatest}>Latest</button>}
        </div>
        )}

        <div style={{ display: 'flex', flexWrap: 'wrap', gap: 8, marginBottom: 12 }}>
          <button className="btn btn-sm" disabled={!!exporting || !sheetReady} onClick={handlePDF}>{exporting === 'pdf' ? '...' : '📄 PDF'}</button>
          <button className="btn btn-sm" disabled={!!exporting || !sheetReady} onClick={handleImage}>{exporting === 'img' ? '...' : '🖼️ Image'}</button>
          <button className="btn btn-whatsapp btn-sm" disabled={!!exporting || !sheetReady} onClick={handleWhatsApp}>{exporting === 'whatsapp' ? '...' : '💬 WhatsApp'}</button>
          <button className="btn btn-sm btn-primary" style={{ margin: 0 }} onClick={openAddPayment}>+ Add Payment</button>
          <span style={{ fontSize: 12, color: 'var(--text-muted)', alignSelf: 'center' }}>Shares the sheet below exactly as shown.</span>
        </div>

        {error && <div style={{ color: 'var(--danger-color)', marginBottom: 8 }}>{error}</div>}

        {bookView ? (
          !sheetReady ? (
            <div style={{ textAlign: 'center', padding: 20 }}>Loading...</div>
          ) : (
            <div ref={sheetRef}>
              <BookSheet
                client={client}
                sheet={bookSheet}
                locked={false}
                receivedBy={receivedBy}
                nameSuggestions={nameSuggestions}
                onOpenBill={ref => navigate(`/${activePlatform}/estimate/view/${ref}`)}
                onSaveReceivedBy={hasReceivedBy ? saveReceivedBy : null}
                onEditPayment={openEditPayment}
              />
            </div>
          )
        ) : !page || pageLoading ? (
          <div style={{ textAlign: 'center', padding: 20 }}>Loading...</div>
        ) : (
          <div ref={sheetRef}>
            <StatementSheet
              client={client}
              rows={pageRows}
              oldBalance={pageOldBalance}
              itemsById={itemsById}
              receivedBy={receivedBy}
              nameSuggestions={nameSuggestions}
              onOpenBill={ref => navigate(`/${activePlatform}/estimate/view/${ref}`)}
              onSaveReceivedBy={hasReceivedBy ? saveReceivedBy : null}
              onEditPayment={openEditPayment}
            />
          </div>
        )}
      </>
    )
  }

  return (
    <div className="app-container">
      {header}
      <div className="page" style={{ padding: 16 }}>{body}</div>
      {showPay && (
        <div className="modal-overlay">
          <div className="modal-box" style={{ padding: '24px', borderRadius: '12px' }}>
            <h3 style={{ marginTop: 0 }}>{editPaymentId ? 'Edit Payment' : 'Add Payment'}</h3>
            <form onSubmit={handleAddPayment} style={{ display: 'flex', flexDirection: 'column', gap: 12 }}>
              <div>
                <label style={{ fontSize: 12, fontWeight: 600 }}>Date</label>
                <input type="date" value={payDate} max={todayLocal()} onChange={e => setPayDate(e.target.value)} required style={{ width: '100%', padding: '8px', border: '1px solid #ccc', borderRadius: 4 }} />
              </div>
              <div>
                <label style={{ fontSize: 12, fontWeight: 600 }}>Amount (₹)</label>
                <input type="number" step="0.01" value={payAmount} onChange={e => setPayAmount(e.target.value)} required autoFocus style={{ width: '100%', padding: '8px', border: '1px solid #ccc', borderRadius: 4 }} />
              </div>
              <div>
                <label style={{ fontSize: 12, fontWeight: 600 }}>Payment Mode</label>
                <select value={payMode} onChange={e => setPayMode(e.target.value)} style={{ width: '100%', padding: '8px', border: '1px solid #ccc', borderRadius: 4 }}>
                  {!['Cash', 'UPI / GPay', 'Bank Transfer / NEFT', 'Cheque'].includes(payMode) && <option>{payMode}</option>}
                  <option>Cash</option>
                  <option>UPI / GPay</option>
                  <option>Bank Transfer / NEFT</option>
                  <option>Cheque</option>
                </select>
              </div>
              <div>
                <label style={{ fontSize: 12, fontWeight: 600 }}>Description</label>
                <input type="text" value={payDesc} onChange={e => setPayDesc(e.target.value)} style={{ width: '100%', padding: '8px', border: '1px solid #ccc', borderRadius: 4 }} />
              </div>
              <div style={{ display: 'flex', gap: 8, marginTop: 12 }}>
                <button type="submit" className="btn btn-primary" style={{ flex: 1, margin: 0 }} disabled={paySaving}>{paySaving ? 'Saving...' : 'Save Payment'}</button>
                <button type="button" className="btn btn-secondary" style={{ flex: 1, margin: 0 }} onClick={() => { setShowPay(false); setEditPaymentId(null) }} disabled={paySaving}>Cancel</button>
              </div>
            </form>
          </div>
        </div>
      )}
      {ToastEl}
    </div>
  )
}

function SummaryBox({ label, value, note, strong }) {
  return (
    <div className="card" style={{ padding: 12, margin: 0 }}>
      <div style={{ fontSize: 11, fontWeight: 700, color: 'var(--text-muted)', textTransform: 'uppercase' }}>{label}</div>
      <div style={{ fontSize: strong ? 20 : 18, fontWeight: 700, marginTop: 2 }}>₹ {money(value)}</div>
      {note && <div style={{ fontSize: 11, color: 'var(--text-muted)' }}>{note}</div>}
    </div>
  )
}

// Inline editor for the delivery person's name. Marked no-export so it never appears in shares.
function ReceivedByEditor({ initial, suggestions, onSave, onCancel }) {
  const [value, setValue] = useState(initial || '')
  const [saving, setSaving] = useState(false)
  const save = async () => {
    setSaving(true)
    const ok = await onSave(value)
    setSaving(false)
    if (ok) onCancel()
  }
  return (
    <span className="no-export" style={{ display: 'inline-flex', gap: 6, alignItems: 'center' }} onClick={e => e.stopPropagation()}>
      <input autoFocus list="received-by-suggestions" value={value} placeholder="Delivered to (name)"
        onChange={e => setValue(e.target.value.toUpperCase())}
        onKeyDown={e => { if (e.key === 'Enter') save(); if (e.key === 'Escape') onCancel() }}
        style={{ padding: '3px 6px', width: 180, textTransform: 'uppercase' }} />
      <datalist id="received-by-suggestions">
        {suggestions.map(n => <option key={n} value={n} />)}
      </datalist>
      <button className="btn btn-sm btn-primary" disabled={saving} onClick={save} style={{ margin: 0 }}>✓</button>
      <button className="btn btn-sm btn-ghost" disabled={saving} onClick={onCancel} style={{ margin: 0 }}>✕</button>
    </span>
  )
}

// The sheet itself: what the party sees. No summary boxes, filters or buttons.
// Edit controls carry the `no-export` class and are skipped when exporting.
// `onOpenBill` / `onSaveReceivedBy` are optional.
export function StatementSheet({ client, rows, oldBalance, itemsById, receivedBy = {}, nameSuggestions = [], onOpenBill, onSaveReceivedBy, onEditPayment }) {
  const [editingName, setEditingName] = useState(null)
  const cell = { border: '1px solid #000', padding: '3px 6px', fontSize: 13, verticalAlign: 'top' }
  const num = { ...cell, textAlign: 'right', whiteSpace: 'nowrap' }
  const totalRow = { background: '#f8fafc', fontWeight: 700 }
  const firstDate = rows[0]?.date
  const lastDate = rows[rows.length - 1]?.date

  const out = []
  rows.forEach((r, idx) => {
    const key = `${r.kind}-${r.ref || 'opening'}-${idx}`
    const date = formatSheetDate(r.date)
    const clickable = onOpenBill && r.ref && (r.kind === 'BILL' || r.kind === 'RETURN')
    const rowProps = clickable
      ? { onClick: () => onOpenBill(r.ref), style: { cursor: 'pointer' }, title: 'Open bill' }
      : {}
    let dateShown = false
    const dateCell = () => { if (dateShown) return ''; dateShown = true; return date }

    // Delivery person name: its own line above the bill's items.
    if (r.kind === 'BILL') {
      const name = receivedBy[r.ref]
      if (editingName === r.ref) {
        out.push(
          <tr key={`${key}-name`} className="no-export">
            <td style={cell} />
            <td style={cell} colSpan={4}>
              <ReceivedByEditor initial={name} suggestions={nameSuggestions}
                onSave={v => onSaveReceivedBy(r.ref, v)} onCancel={() => setEditingName(null)} />
            </td>
          </tr>
        )
      } else if (name) {
        out.push(
          <tr key={`${key}-name`}>
            <td style={cell}>{dateCell()}</td>
            <td style={{ ...cell, color: '#be185d', fontWeight: 700 }} colSpan={4}>
              {name}
              {onSaveReceivedBy && (
                <button className="no-export btn btn-ghost btn-sm" style={{ marginLeft: 8, padding: '0 6px' }}
                  title="Edit delivery name" onClick={() => setEditingName(r.ref)}>✎</button>
              )}
            </td>
          </tr>
        )
      } else if (onSaveReceivedBy) {
        out.push(
          <tr key={`${key}-name`} className="no-export">
            <td style={cell} />
            <td style={{ ...cell, padding: '1px 6px' }} colSpan={4}>
              <button className="btn btn-ghost btn-sm" style={{ padding: '0 4px', fontSize: 11, color: '#94a3b8' }}
                onClick={() => setEditingName(r.ref)}>+ delivery name</button>
            </td>
          </tr>
        )
      }
    }

    if (isExpandableBill(r)) {
      const items = itemsById[r.ref] || []
      if (items.length === 0) {
        out.push(
          <tr key={key} {...rowProps}>
            <td style={cell}>{dateCell()}</td>
            <td style={cell}>Bill</td>
            <td style={num} /><td style={num} />
            <td style={num}>{money(r.debit)}</td>
          </tr>
        )
      }
      items.forEach(it => {
        const pieces = PIECE_TYPES.includes(it.calculation_type_snapshot)
        const qtyVal = pieces ? it.nos : it.quantity
        const qty = qtyVal == null ? '' : (Number(qtyVal) % 1 === 0 ? Number(qtyVal) : Number(qtyVal).toFixed(2))
        const size = pieces && it.length_snapshot && it.width_snapshot ? ` (${it.length_snapshot} x ${it.width_snapshot})` : ''
        const name = (it.alternative_code_snapshot || it.product_name_snapshot || '') + size + (it.remark ? ` - ${it.remark}` : '')
        out.push(
          <tr key={`${key}-${it.id}`} {...rowProps}>
            <td style={cell}>{dateCell()}</td>
            <td style={cell}>{name}</td>
            <td style={num}>{qty} {pieces ? 'Nos.' : (it.unit_snapshot || '')}</td>
            <td style={num}>{money(it.rate)}</td>
            <td style={num}>{money(it.amount)}</td>
          </tr>
        )
      })
    } else {
      let label
      let amount
      if (r.kind === 'BILL') {
        label = `Bill #${formatBillNumber(r.billNumber)} (deleted)`
        amount = money(r.debit)
      } else if (r.kind === 'RETURN') {
        label = `Sales Return #${formatBillNumber(r.billNumber)}${r.isDeleted ? ' (deleted)' : ''}`
        amount = `-${money(r.credit)}`
      } else if (r.kind === 'PAYMENT') {
        label = [r.paymentMode || r.description || 'Payment', r.reference].filter(Boolean).join(' · ')
        amount = `-${money(r.credit)}`
      } else if (r.kind === 'MANUAL_DEBIT') {
        label = [r.description || 'Debit', r.paymentMode].filter(Boolean).join(' · ')
        amount = money(r.debit)
      } else {
        label = 'Opening Balance'
        amount = money(Number(r.debit) - Number(r.credit))
      }
      out.push(
        <tr key={key} {...rowProps}>
          <td style={cell}>{dateCell()}</td>
          <td style={{ ...cell, ...(r.isDeleted ? { color: '#991b1b' } : {}) }}>
            {label}
            {onEditPayment && (r.kind === 'PAYMENT' || r.kind === 'MANUAL_DEBIT') && (
              <button className="no-export btn btn-ghost btn-sm" style={{ marginLeft: 8, padding: '0 6px' }}
                title="Edit payment" onClick={e => { e.stopPropagation(); onEditPayment(r.ref) }}>✎</button>
            )}
          </td>
          <td style={num} /><td style={num} />
          <td style={num}>{amount}</td>
        </tr>
      )
    }

    out.push(
      <tr key={`${key}-total`} style={{ ...totalRow, ...(clickable ? { cursor: 'pointer' } : {}) }}
        {...(clickable ? { onClick: () => onOpenBill(r.ref), title: 'Open bill' } : {})}>
        <td style={cell} />
        <td style={cell}>Total</td>
        <td style={num} /><td style={num} />
        <td style={num}>{money(r.balance)}</td>
      </tr>
    )
  })

  return (
    <div style={{ background: 'white', border: '1px solid #000', padding: 12, overflowX: 'auto' }}>
      <div style={{ display: 'flex', justifyContent: 'space-between', flexWrap: 'wrap', gap: 8, marginBottom: 8 }}>
        <div style={{ fontWeight: 700, fontSize: 16 }}>
          {client.name}{client.party_code ? ` (${client.party_code})` : ''}
        </div>
        {rows.length > 0 && (
          <div style={{ fontSize: 13 }}>
            {formatSheetDate(firstDate)}{firstDate !== lastDate ? ` – ${formatSheetDate(lastDate)}` : ''}
          </div>
        )}
      </div>
      <table style={{ width: '100%', borderCollapse: 'collapse', minWidth: 520 }}>
        <thead>
          <tr style={{ background: '#f1f5f9' }}>
            <th style={{ ...cell, width: 70, textAlign: 'left' }}>Date</th>
            <th style={{ ...cell, textAlign: 'left' }}>Particulars</th>
            <th style={{ ...num, width: 80 }}>Qty</th>
            <th style={{ ...num, width: 80 }}>Rate</th>
            <th style={{ ...num, width: 100 }}>Amount</th>
          </tr>
        </thead>
        <tbody>
          <tr style={totalRow}>
            <td style={cell} />
            <td style={cell}>Old Balance</td>
            <td style={num} /><td style={num} />
            <td style={num}>{money(oldBalance)}</td>
          </tr>
          {out}
          {rows.length === 0 && (
            <tr><td style={{ ...cell, textAlign: 'center', color: '#64748b' }} colSpan={5}>No entries in this period.</td></tr>
          )}
        </tbody>
      </table>
    </div>
  )
}
