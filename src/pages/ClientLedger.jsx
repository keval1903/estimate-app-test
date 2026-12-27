import { useState, useEffect, useMemo, Fragment } from 'react'
import { useNavigate, useParams } from 'react-router-dom'
import { usePlatform } from '../context/PlatformContext'
import { supabase } from '../lib/supabase'
import { fetchAll, chunks } from '../lib/fetchAll.js'
import { useAuth } from '../context/AuthContext'
import { restoreStockForEstimates } from '../lib/stockUtils.js'
import { formatBillNumber } from '../lib/formatters'
import PaymentGstField, { usePaymentGst } from '../components/PaymentGstField.jsx'
import { fetchClientGst, clientEverHadGst } from '../lib/clientGst'

function formatLedgerDate(dateStr) {
  if (!dateStr) return '';
  const s = String(dateStr);
  const parts = s.split(/[-/]/);
  if (parts.length === 3) {
    if (parts[2].length === 4) {
      return `${parts[0].padStart(2, '0')}/${parts[1].padStart(2, '0')}/${parts[2]}`;
    }
    if (parts[0].length === 4) {
      return `${parts[2].padStart(2, '0')}/${parts[1].padStart(2, '0')}/${parts[0]}`;
    }
  }
  const d = new Date(s);
  if (!isNaN(d.getTime())) {
    const dd = String(d.getDate()).padStart(2, '0');
    const mm = String(d.getMonth() + 1).padStart(2, '0');
    const yyyy = d.getFullYear();
    return `${dd}/${mm}/${yyyy}`;
  }
  return s;
}

export default function ClientLedger() {
  const { id } = useParams()
  const navigate = useNavigate()
  const { activePlatform } = usePlatform()
  const { role } = useAuth()

  const [client, setClient] = useState(null)
  const [ledger, setLedger] = useState([])
  const [loading, setLoading] = useState(true)
  const [search, setSearch] = useState('')
  const [exporting, setExporting] = useState(false)
  const [profile, setProfile] = useState(null)
  const [fromDate, setFromDate] = useState('')
  const [toDate, setToDate] = useState('')
  const [selectedRefs, setSelectedRefs] = useState(new Set())
  const [activeTab, setActiveTab] = useState('ledger')
  const [purchases, setPurchases] = useState([])
  const [expandedProducts, setExpandedProducts] = useState(new Set())
  const [paperSize, setPaperSize] = useState('a4')

  const groupedPurchases = useMemo(() => {
    const map = new Map();
    const query = search.toLowerCase().trim();
    const fd = fromDate || null;
    const td = toDate || null;
    purchases.forEach(p => {
      const pDateStr = getNormalizedDateString(p.bill_date || p.created_at);
      if (fd && pDateStr < fd) return;
      if (td && pDateStr > td) return;
      const name = p.product_name || 'Manual Item';
      if (query && !name.toLowerCase().includes(query)) return;
      if (!map.has(name)) {
        map.set(name, { name, totalQty: 0, unit: p.unit || '', items: [], totalAmount: 0 });
      }
      const group = map.get(name);
      group.totalQty += Number(p.quantity) || 0;
      group.totalAmount += Number(p.amount) || 0;
      if (!group.unit && p.unit) group.unit = p.unit;
      group.items.push(p);
    });
    return Array.from(map.values()).sort((a, b) => b.totalAmount - a.totalAmount);
  }, [purchases, search, fromDate, toDate]);

  const toggleExpand = (name) => {
    const next = new Set(expandedProducts);
    if (next.has(name)) next.delete(name);
    else next.add(name);
    setExpandedProducts(next);
  }

  // Payment Modal
  const [showModal, setShowModal] = useState(false)
  const [editPaymentId, setEditPaymentId] = useState(null)
  const [payDate, setPayDate] = useState(new Date().toISOString().split('T')[0])
  const [payAmount, setPayAmount] = useState('')
  const [payMode, setPayMode] = useState('Cash')
  const [payRef, setPayRef] = useState('')
  const [payDesc, setPayDesc] = useState('Payment Received')
  const payGst = usePaymentGst(activePlatform, id) // Normal / GST / Split, only for clients with GST
  const activeBalance = useMemo(() => {
    const active = ledger.filter(l => !l.isArchived)
    return active.length ? Number(active[active.length - 1].balance) || 0 : 0
  }, [ledger])

  async function loadData() {
    setLoading(true)
    try {
      const { data: pData } = await supabase.from('profile').select('*').single()
      if (pData) setProfile(pData)

      const { data: cData, error: cErr } = await supabase.from('clients').select('*').eq('platform', activePlatform).eq('id', id).single()
      if (cErr && cErr.code !== 'PGRST116') throw cErr;
      if (!cData) {
        setLoading(false)
        return
      }
      setClient(cData)

      // Fetch all estimates AND quotations for this client
      const estData = await fetchAll(() => supabase.from('estimates').select('*').eq('client_id', id).eq('platform', activePlatform).order('id'))

      const payData = await fetchAll(() => supabase.from('payments').select('*').eq('client_id', id).eq('platform', activePlatform).order('id'))

      try {
        setPurchases(await fetchAll(() => supabase.from('client_purchases').select('*').eq('client_id', id).eq('platform', activePlatform).order('created_at', { ascending: false }).order('id')))
      } catch (purErr) {
        console.error('Could not load purchases:', purErr)
      }

      const activeEntries = []
      const archivedEntries = []

      // Opening Balance
      // Opening Balance (only for active ledger)
      if (Number(cData.opening_balance)) {
        activeEntries.push({
          date: cData.created_at,
          description: 'Opening Balance',
          debit: cData.opening_balance > 0 ? cData.opening_balance : 0,
          credit: cData.opening_balance < 0 ? Math.abs(cData.opening_balance) : 0,
          type: 'OPENING'
        });
      }

      for (const e of (estData || [])) {
        const targetArray = e.is_archived ? archivedEntries : activeEntries;
        
        if (e.type === 'QUOTATION') {
          targetArray.push({
            date: e.bill_date,
            description: `Quotation #${formatBillNumber(e.bill_number)} (₹${Number(e.grand_total).toFixed(2)})`,
            debit: 0,
            credit: 0,
            type: 'QUOTE',
            ref: e.id,
            billNumber: e.bill_number,
            isArchived: e.is_archived
          });
        } else if (e.type === 'RETURN') {
          targetArray.push({
            date: e.bill_date,
            description: `Sales Return #${formatBillNumber(e.bill_number)}`,
            debit: 0,
            credit: e.grand_total,
            type: 'RETURN',
            ref: e.id,
            billNumber: e.bill_number,
            isArchived: e.is_archived
          });
        } else if (e.type === 'DELETED_RETURN') {
          targetArray.push({
            date: e.bill_date,
            description: `Sales Return #${formatBillNumber(e.bill_number)}`,
            debit: 0,
            credit: e.grand_total,
            type: 'RETURN',
            ref: e.id,
            billNumber: e.bill_number,
            isDeleted: true,
            isArchived: e.is_archived
          });
        } else if (e.type === 'DELETED_ESTIMATE') {
          targetArray.push({
            date: e.bill_date,
            description: `Bill #${formatBillNumber(e.bill_number)}`,
            debit: e.grand_total,
            credit: 0,
            type: 'BILL',
            ref: e.id,
            billNumber: e.bill_number,
            isDeleted: true,
            isArchived: e.is_archived
          });
        } else {
          targetArray.push({
            date: e.bill_date,
            description: `Bill #${formatBillNumber(e.bill_number)}`,
            debit: e.grand_total,
            credit: 0,
            type: 'BILL',
            ref: e.id,
            billNumber: e.bill_number,
            isArchived: e.is_archived
          });
        }
      }

      for (const p of (payData || [])) {
        const targetArray = p.is_archived ? archivedEntries : activeEntries;
        
        if (Number(p.amount) < 0) {
          targetArray.push({
            date: p.payment_date,
            description: p.description,
            debit: Math.abs(Number(p.amount)),
            credit: 0,
            type: 'MANUAL_DEBIT',
            ref: p.id,
            isArchived: p.is_archived
          });
        } else {
          targetArray.push({
            date: p.payment_date,
            description: p.description + (p.payment_mode ? ` (${p.payment_mode})` : ''),
            debit: 0,
            credit: p.amount,
            type: 'PAYMENT',
            ref: p.id,
            isArchived: p.is_archived
          });
        }
      }

      const sortFn = (a, b) => {
        const dateDiff = parseDate(a.date) - parseDate(b.date);
        if (dateDiff !== 0) return dateDiff;
        if (a.billNumber && b.billNumber) {
          return a.billNumber - b.billNumber;
        }
        return 0;
      };

      activeEntries.sort(sortFn);
      archivedEntries.sort(sortFn);

      // Calculate running balance for active entries
      let activeBal = 0
      const finalActive = activeEntries.map(e => {
        activeBal = activeBal + Number(e.debit) - Number(e.credit)
        return { ...e, balance: activeBal, isArchived: false }
      })

      // We don't necessarily need a strict mathematical running balance for archived entries, 
      // but we calculate a simple zero-started running balance so the table doesn't look empty.
      let archivedBal = 0
      const finalArchived = archivedEntries.map(e => {
        archivedBal = archivedBal + Number(e.debit) - Number(e.credit)
        return { ...e, balance: archivedBal, isArchived: true }
      })

      setLedger([...finalActive, ...finalArchived])
    } catch (e) {
      console.error("Load Data Error:", e)
      alert("Error loading data: " + (e.message || e.toString()))
    } finally {
      setLoading(false)
    }
  }

  function parseDate(dateStr) {
    if (!dateStr) return new Date(0)
    const s = String(dateStr).split('T')[0]
    const parts = s.replace(/\//g, '-').split('-')
    if (parts.length === 3 && parts[2].length === 4) {
      return new Date(`${parts[2]}-${parts[1]}-${parts[0]}T00:00:00`)
    }
    if (parts.length === 3 && parts[0].length === 4) {
      return new Date(`${parts[0]}-${parts[1]}-${parts[2]}T00:00:00`)
    }
    const d = new Date(dateStr)
    if (!isNaN(d.getTime())) return d
    return new Date(0)
  }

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

  const filteredLedger = useMemo(() => {
    let result = []
    let ob = null
    const fd = fromDate || null
    const td = toDate || null

    const baseLedger = ledger.filter(l => {
      if (activeTab === 'archived') return l.isArchived;
      if (activeTab === 'ledger') return !l.isArchived;
      return true;
    });

    if (fd) {
      const prior = baseLedger.filter(l => getNormalizedDateString(l.date) < fd)
      if (prior.length > 0) ob = prior[prior.length - 1].balance
      else ob = activeTab === 'archived' ? 0 : Number(client?.opening_balance || 0)
    }

    const currentRows = baseLedger.filter(l => {
      const dStr = getNormalizedDateString(l.date)
      if (fd && dStr < fd) return false
      if (td && dStr > td) return false

      if (search.trim()) {
        const terms = search.toLowerCase().trim().split(/\s+/)
        const target = `${l.description || ''} ${l.date || ''}`.toLowerCase()
        if (!terms.every(t => target.includes(t))) return false
      }
      return true
    })

    if (fd && ob !== null && activeTab === 'ledger') {
      result.push({
        date: fromDate,
        description: 'Opening Balance (Brought Forward)',
        debit: ob > 0 ? ob : 0,
        credit: ob < 0 ? Math.abs(ob) : 0,
        balance: ob,
        type: 'OPENING'
      })
    }

    result = [...result, ...currentRows]
    return result
  }, [ledger, fromDate, toDate, search, client, activeTab])

  useEffect(() => { loadData() }, [id, activePlatform])

  async function handleDeletePayment(paymentId) {
    if (!window.confirm('Are you sure you want to delete this payment record? This action cannot be undone.')) return
    try {
      const { error } = await supabase.from('payments').delete().eq('id', paymentId).eq('platform', activePlatform)
      if (error) throw error
      loadData()
    } catch (e) {
      alert("Failed to delete payment: " + e.message)
    }
  }

  async function handleDeleteSelected() {
    if (selectedRefs.size === 0) return
    if (!window.confirm(`Are you sure you want to delete ${selectedRefs.size} selected entries?\n\nWARNING: Deleting Bills from the ledger will permanently delete them from the entire system.`)) return

    const paymentIds = []
    const billIds = []
    const billNumbersToDelete = []

    for (const l of filteredLedger) {
      if (selectedRefs.has(l.ref)) {
        if (l.type === 'BILL' || l.type === 'QUOTE' || l.type === 'RETURN') {
          billIds.push(l.ref)
          if (l.billNumber) {
            billNumbersToDelete.push(l.billNumber)
          }
        } else if (l.type === 'PAYMENT' || l.type === 'MANUAL_DEBIT') {
          paymentIds.push(l.ref)
        }
      }
    }

    let hasError = false
    try {
      for (const ids of chunks(paymentIds)) {
        const { error } = await supabase.from('payments').delete().in('id', ids).eq('platform', activePlatform)
        if (error) throw error
      }
      if (billIds.length > 0) {
        for (const numbers of chunks(billNumbersToDelete)) {
          await supabase.from('client_purchases').delete().in('bill_number', numbers).eq('platform', activePlatform);
        }
        // Stock and delete go together per group, so trying again after a failure never adds stock twice.
        for (const ids of chunks(billIds)) {
          await restoreStockForEstimates(ids);
          const { error } = await supabase.from('estimates').delete().in('id', ids).eq('platform', activePlatform)
          if (error) throw error
        }
      }
    } catch (e) {
      alert("Error deleting: " + e.message)
      hasError = true
    }

    if (!hasError) {
      setSelectedRefs(new Set())
      loadData()
    }
  }

  function handleSelectAll(e) {
    if (e.target.checked) {
      const allRefs = filteredLedger.filter(l => l.type !== 'OPENING').map(l => l.ref)
      setSelectedRefs(new Set([...selectedRefs, ...allRefs]))
    } else {
      const visibleRefs = new Set(filteredLedger.map(l => l.ref))
      const newSet = new Set([...selectedRefs].filter(ref => !visibleRefs.has(ref)))
      setSelectedRefs(newSet)
    }
  }

  async function handleAddPayment(e) {
    e.preventDefault()
    if (!payAmount) return
    const gstPart = payGst.resolve(payAmount)
    if (gstPart.error) return // shown in the form
    const payload = {
      platform: activePlatform,
      client_id: id,
      payment_date: payDate,
      amount: payAmount,
      payment_mode: payMode,
      reference_number: payRef,
      description: payDesc,
      ...gstPart.fields
    }

    let error;
    if (editPaymentId) {
      const { error: err } = await supabase.from('payments').update(payload).eq('id', editPaymentId).eq('platform', activePlatform)
      error = err;
    } else {
      const { error: err } = await supabase.from('payments').insert([payload])
      error = err;
    }

    if (!error) {
      setShowModal(false)
      setPayAmount('')
      setPayRef('')
      setPayDesc('Payment Received')
      setEditPaymentId(null)
      loadData()
    } else {
      alert(error.message)
    }
  }

  async function handleEditClick(paymentId) {
    const { data } = await supabase.from('payments').select('*').eq('id', paymentId).eq('platform', activePlatform).single()
    if (data) {
      setEditPaymentId(data.id)
      setPayDate(data.payment_date)
      setPayAmount(data.amount)
      setPayMode(data.payment_mode || 'Cash')
      setPayRef(data.reference_number || '')
      setPayDesc(data.description || '')
      payGst.start(data)
      setShowModal(true)
    }
  }

  async function generatePDF() {
    const { default: jsPDF } = await import('jspdf')
    const { default: autoTable } = await import('jspdf-autotable')

    const isA5 = paperSize === 'a5'
    const doc = new jsPDF({ format: paperSize })
    const pageWidth = doc.internal.pageSize.getWidth()
    const rightX = pageWidth - 14

    // ---- HEADER ----
    doc.setFontSize(isA5 ? 16 : 20)
    doc.setFont('helvetica', 'bold')
    doc.setTextColor(140, 120, 90) // Professional Dark Beige
    const startY = isA5 ? 16 : 20
    doc.text('LEDGER', 14, startY)

    if (fromDate || toDate) {
      doc.setFontSize(isA5 ? 8 : 9)
      doc.setFont('helvetica', 'normal')
      const pF = fromDate ? new Date(fromDate).toLocaleDateString('en-GB') : 'Start'
      const pT = toDate ? new Date(toDate).toLocaleDateString('en-GB') : 'Today'
      doc.text(`Period: ${pF} to ${pT}`, 14, startY + (isA5 ? 4 : 5))
    }

    let yPos = (fromDate || toDate) ? startY + (isA5 ? 8 : 9) : startY + (isA5 ? 4 : 4)

    // Divider
    doc.setDrawColor(220, 220, 220)
    doc.setLineWidth(0.5)
    doc.line(14, yPos, rightX, yPos)

    // ---- CLIENT & SUMMARY DETAILS ----
    yPos += (isA5 ? 5 : 7)
    doc.setFontSize(isA5 ? 9 : 10)
    doc.setFont('helvetica', 'bold')
    doc.text('Client:', 14, yPos)

    const clientLabelWidth = doc.getTextWidth('Client: ')
    
    doc.setFont('helvetica', 'normal')
    doc.text(client?.name || '', 14 + clientLabelWidth, yPos)
    if (client?.mobile) doc.text(`Mobile: ${client.mobile}`, 14, yPos + (isA5 ? 5 : 6))

    doc.setFont('helvetica', 'bold')
    doc.text('STATEMENT DATE:', rightX, yPos, { align: 'right' })
    doc.setFont('helvetica', 'normal')
    doc.text(new Date().toLocaleDateString('en-GB'), rightX, yPos + (isA5 ? 5 : 6), { align: 'right' })

    const finalBalance = filteredLedger.length > 0 ? filteredLedger[filteredLedger.length - 1].balance : 0
    doc.setFont('helvetica', 'bold')
    doc.text('AMOUNT DUE:', rightX, yPos + (isA5 ? 11 : 13), { align: 'right' })
    doc.setFontSize(isA5 ? 10 : 11)
    doc.setTextColor(220, 38, 38) // Red if due
    if (finalBalance < 0) doc.setTextColor(16, 185, 129) // Green if credit
    if (finalBalance === 0) doc.setTextColor(0, 0, 0)

    doc.text(`Rs. ${Math.abs(finalBalance).toLocaleString('en-IN', { minimumFractionDigits: 2, maximumFractionDigits: 2 })} ${finalBalance > 0 ? 'Dr' : (finalBalance < 0 ? 'Cr' : '')}`, rightX, yPos + (isA5 ? 16 : 19), { align: 'right' })

    doc.setTextColor(0, 0, 0) // reset

    // ---- TABLE ----
    const tableData = filteredLedger.map(l => {
      return [
        formatLedgerDate(l.date),
        String(l.description).replace(/₹/g, 'Rs. '),
        l.debit > 0 ? l.debit.toLocaleString('en-IN', { minimumFractionDigits: 2, maximumFractionDigits: 2 }) : '-',
        l.credit > 0 ? l.credit.toLocaleString('en-IN', { minimumFractionDigits: 2, maximumFractionDigits: 2 }) : '-',
        `${Math.abs(l.balance).toLocaleString('en-IN', { minimumFractionDigits: 2, maximumFractionDigits: 2 })} ${l.balance > 0 ? 'Dr' : (l.balance < 0 ? 'Cr' : '')}`
      ]
    })

    autoTable(doc, {
      startY: yPos + (isA5 ? 22 : 27),
      head: [
        isA5 
          ? ['Date', 'Description', 'Debit', 'Credit', 'Balance'] 
          : ['Date', 'Description', 'Debit (Material Delivered)', 'Credit (Payment Received)', 'Balance']
      ],
      body: tableData,
      theme: 'grid',
      headStyles: {
        fillColor: [215, 205, 185], // Elegant Beige
        textColor: 0, // Black text for contrast
        fontStyle: 'bold',
        fontSize: isA5 ? 7 : 9
      },
      styles: {
        fontSize: isA5 ? 7 : 9,
        cellPadding: isA5 ? 2 : 4,
        lineColor: [220, 220, 220]
      },
      alternateRowStyles: {
        fillColor: [248, 250, 252]
      },
      columnStyles: {
        0: { cellWidth: isA5 ? 18 : 25 },
        1: { cellWidth: 'auto' },
        2: { halign: 'right', cellWidth: isA5 ? 22 : 35 },
        3: { halign: 'right', cellWidth: isA5 ? 22 : 35 },
        4: { halign: 'right', fontStyle: 'bold', cellWidth: isA5 ? 24 : 35 }
      }
    })

    return doc
  }

  function getLedgerFilename() {
    const rawName = client?.name || 'Client'
    const cleanName = rawName.replace(/[^a-zA-Z0-9_-]/g, '_').replace(/_+/g, '_').replace(/^_+|_+$/g, '') || 'Client'
    return `Ledger-${cleanName}.pdf`
  }

  async function handleDownloadPDF() {
    setExporting(true)
    try {
      const doc = await generatePDF()
      doc.save(getLedgerFilename())
    } catch (e) {
      alert("Failed to generate PDF: " + e.message)
    } finally {
      setExporting(false)
    }
  }

  async function handlePrintPDF() {
    setExporting(true)
    try {
      const doc = await generatePDF()
      doc.autoPrint()
      const blobUrl = doc.output('bloburl')
      window.open(blobUrl, '_blank')
    } catch (e) {
      alert("Failed to print: " + e.message)
    } finally {
      setExporting(false)
    }
  }

  async function handleShareWhatsApp() {
    const text = `Hello ${client?.name || ''}, please find your Statement of Account attached.`
    let phone = client?.mobile ? String(client.mobile).replace(/\D/g, '') : ''
    if (phone && phone.length === 10) phone = '91' + phone
    const waUrl = `https://wa.me/${phone}?text=${encodeURIComponent(text)}`

    let canShareFiles = false
    if (navigator.share && navigator.canShare) {
      try {
        canShareFiles = navigator.canShare({ files: [new File([''], 'test.pdf', { type: 'application/pdf' })] })
      } catch (e) {}
    }

    let fallbackWindow = null;
    if (!canShareFiles) {
      fallbackWindow = window.open(waUrl, '_blank');
      if (!fallbackWindow) {
        alert('Please allow popups to open WhatsApp')
      }
    }

    setExporting(true)
    try {
      const doc = await generatePDF()
      
      if (canShareFiles) {
        const blob = doc.output('blob')
        const filename = getLedgerFilename()
        const file = new File([blob], filename, { type: 'application/pdf' })
        
        if (navigator.canShare && !navigator.canShare({ files: [file] })) {
          throw new Error("File sharing not supported on this device.")
        }

        try {
          await navigator.share({
            files: [file],
            title: 'Statement of Account',
            text: text
          })
        } catch (error) {
          if (error.name !== 'AbortError') {
            alert('Native share failed: ' + error.message)
          }
        }
      } else {
        // Desktop Fallback
        doc.save(getLedgerFilename())
        alert("Your PDF has been downloaded. We will now open WhatsApp where you can manually attach the file.")
      }
    } catch (e) {
      alert("Failed to share: " + e.message)
    } finally {
      setExporting(false)
    }
  }

  // Asks for the GST part of an opening balance. Returns null when cancelled or not a number.
  function askGstPart(message, suggested) {
    const input = window.prompt(message, suggested)
    if (input === null) return null
    const value = Number(input)
    if (input.trim() === '' || !Number.isFinite(value)) {
      alert("Invalid GST amount. Cancelled, nothing was changed.")
      return null
    }
    return Math.round(value * 100) / 100
  }

  async function handleCarryForward() {
    if (!filteredLedger || filteredLedger.length === 0) {
      alert("No active entries to carry forward.")
      return;
    }
    const defaultBalance = filteredLedger[filteredLedger.length - 1].balance;
    const userInput = window.prompt(
      `All current entries will be moved to the Archived tab.\n\nEnter the new Opening Balance to carry forward (default is ₹${defaultBalance}):`,
      defaultBalance
    );

    if (userInput === null) {
      return; // user clicked cancel
    }

    const finalBalance = Number(userInput);
    if (isNaN(finalBalance)) {
      alert("Invalid amount entered. Carry forward cancelled.");
      return;
    }

    // Client with GST: carry the GST part too, otherwise all of it would become Normal.
    let gstFields = {}
    try {
      const { hasGst, gst } = await fetchClientGst(activePlatform, id)
      if (hasGst) {
        const gstPart = askGstPart(`How much of ₹${finalBalance} is GST?\n\nThe current GST outstanding is already filled in. The rest stays Normal.`, gst)
        if (gstPart === null) return
        gstFields = { opening_balance_gst: gstPart }
      }
    } catch (e) {
      console.error(e)
      alert("Could not check the GST outstanding. Carry forward cancelled, nothing was changed. Please try again.")
      return
    }

    setLoading(true)
    try {
      const { error: cErr } = await supabase.from('clients').update({ opening_balance: finalBalance, ...gstFields }).eq('id', id).eq('platform', activePlatform);
      if (cErr) throw cErr;

      const { error: estErr } = await supabase.from('estimates').update({ is_archived: true }).eq('client_id', id).eq('platform', activePlatform).neq('is_archived', true);
      if (estErr) throw estErr;

      const { error: payErr } = await supabase.from('payments').update({ is_archived: true }).eq('client_id', id).eq('platform', activePlatform).neq('is_archived', true);
      if (payErr) throw payErr;

      const { error: purErr } = await supabase.from('client_purchases').update({ is_archived: true }).eq('client_id', id).eq('platform', activePlatform).neq('is_archived', true);
      if (purErr) throw purErr;

      await loadData();
      alert("Ledger successfully carried forward!");
    } catch (e) {
      console.error(e)
      alert("Failed to carry forward: " + e.message)
    } finally {
      setLoading(false)
    }
  }

  async function handleUnarchive() {
    const userInput = window.prompt(
      "This will bring back ALL historical estimates and payments into the active running ledger.\n\nPlease enter the original Opening Balance for this client from before you ever used Carry Forward (enter 0 if they had no prior balance):",
      "0"
    );

    if (userInput === null) {
      return;
    }

    const originalBalance = Number(userInput);
    if (isNaN(originalBalance)) {
      alert("Invalid amount entered. Unarchive cancelled.");
      return;
    }

    // The old GST bills come back too, so the carried GST part must be replaced or it would count twice.
    let gstFields = {}
    try {
      if (await clientEverHadGst(activePlatform, client)) {
        const gstPart = askGstPart(`How much of that original opening balance (₹${originalBalance}) was GST?\n\nEnter 0 if none.`, 0)
        if (gstPart === null) return
        gstFields = { opening_balance_gst: gstPart }
      }
    } catch (e) {
      console.error(e)
      alert("Could not check GST for this client. Nothing was changed. Please try again.")
      return
    }

    setLoading(true)
    try {
      const { error: cErr } = await supabase.from('clients').update({ opening_balance: originalBalance, ...gstFields }).eq('id', id).eq('platform', activePlatform);
      if (cErr) throw cErr;

      const { error: estErr } = await supabase.from('estimates').update({ is_archived: false }).eq('client_id', id).eq('platform', activePlatform).eq('is_archived', true);
      if (estErr) throw estErr;

      const { error: payErr } = await supabase.from('payments').update({ is_archived: false }).eq('client_id', id).eq('platform', activePlatform).eq('is_archived', true);
      if (payErr) throw payErr;

      const { error: purErr } = await supabase.from('client_purchases').update({ is_archived: false }).eq('client_id', id).eq('platform', activePlatform).eq('is_archived', true);
      if (purErr) throw purErr;

      await loadData();
      alert("Successfully unarchived all records!");
    } catch (e) {
      console.error(e)
      alert("Failed to unarchive: " + e.message)
    } finally {
      setLoading(false)
    }
  }

  async function handleToggleArchive(refId, type, currentArchiveState) {
    if (!refId) return;
    if (!window.confirm(`Are you sure you want to ${currentArchiveState ? 'unarchive' : 'archive'} this entry?\n\nNote: This will change the running balance. You may need to manually adjust the Opening Balance to compensate.`)) {
      return;
    }
    setLoading(true)
    try {
      const isEst = ['BILL', 'QUOTE', 'RETURN'].includes(type)
      const table = isEst ? 'estimates' : 'payments'
      const { error } = await supabase.from(table).update({ is_archived: !currentArchiveState }).eq('id', refId)
      if (error) throw error;
      await loadData();
    } catch (e) {
      alert("Failed to toggle archive: " + e.message)
    } finally {
      setLoading(false)
    }
  }

  return (
    <div className="app-container">
      <div className="header">
        <div style={{ display: 'flex', gap: 6 }}>
          <button className="back-btn" onClick={() => navigate(-1)}>← Back</button>
          <button className="back-btn" onClick={() => navigate(`/${activePlatform}`)} title="Home">🏠 Home</button>
        </div>
        <h1>Statement of Account</h1>
        <div style={{ width: 60 }} />
      </div>

      <div className="page" style={{ padding: 16 }}>
        {loading ? (
          <div style={{ textAlign: 'center', padding: 20 }}>Loading...</div>
        ) : !client ? (
          <div style={{ textAlign: 'center', padding: 20 }}>Client not found.</div>
        ) : (
          <>
            <div className="card" style={{ padding: 16, marginBottom: 16 }}>
              <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', flexWrap: 'wrap', gap: 12 }}>
                <div>
                  <div style={{ fontSize: 20, fontWeight: 700 }}>{client.name}</div>
                  <div style={{ color: 'var(--text-muted)' }}>{client.mobile}</div>
                </div>
                <div style={{ display: 'flex', gap: 8, flexWrap: 'wrap', alignItems: 'center' }}>
                  <select
                    value={paperSize}
                    onChange={(e) => setPaperSize(e.target.value)}
                    style={{ padding: '4px 8px', borderRadius: 4, border: '1px solid var(--border-light)', fontSize: 13, background: 'var(--surface-color)' }}
                  >
                    <option value="a4">Size: A4</option>
                    <option value="a5">Size: A5</option>
                  </select>
                  <button className="btn btn-secondary btn-sm" onClick={handlePrintPDF} disabled={exporting}>
                    🖨️ {exporting ? 'Wait...' : 'Print'}
                  </button>
                  <button className="btn btn-secondary btn-sm" onClick={handleDownloadPDF} disabled={exporting}>
                    📥 {exporting ? 'Wait...' : 'PDF'}
                  </button>
                  <button className="btn btn-secondary btn-sm" onClick={handleShareWhatsApp} disabled={exporting} style={{ background: '#25D366', color: 'white', border: 'none' }}>
                    💬 WhatsApp
                  </button>
                  <button className="primary-btn" style={{ padding: '6px 12px', margin: 0, background: '#f59e0b', color: '#fff', border: 'none' }} onClick={handleCarryForward}>
                    ⏩ Carry Forward
                  </button>
                  <button className="btn btn-secondary btn-sm" style={{ padding: '6px 12px', margin: 0, background: '#e2e8f0', color: '#334155', border: 'none' }} onClick={handleUnarchive}>
                    ⏪ Undo Carry Forward
                  </button>
                  <button className="primary-btn" style={{ padding: '6px 12px', margin: 0 }} onClick={() => {
                    setEditPaymentId(null)
                    setPayAmount('')
                    setPayDesc('Payment Received')
                    setPayDate(new Date().toISOString().split('T')[0])
                    payGst.start()
                    setShowModal(true)
                  }}>
                    + Add Payment
                  </button>
                  {(role === 'ADMIN' || (role === 'STAFF' && client?.ledger_sheet_enabled)) && (
                    <button className="btn btn-sm" style={{ padding: '6px 12px', margin: 0 }} onClick={() => navigate(`/${activePlatform}/clients/${id}/statement`)}>
                      📄 Statement
                    </button>
                  )}
                </div>
              </div>
            </div>

            {/* Tabs */}
            <div style={{ display: 'flex', gap: 16, marginBottom: 16, borderBottom: '1px solid var(--border-light)' }}>
              <button
                onClick={() => setActiveTab('ledger')}
                style={{
                  background: 'none', border: 'none', padding: '8px 16px', fontSize: 16, cursor: 'pointer',
                  borderBottom: activeTab === 'ledger' ? '2px solid var(--primary-color)' : '2px solid transparent',
                  color: activeTab === 'ledger' ? 'var(--primary-color)' : 'var(--text-muted)',
                  fontWeight: activeTab === 'ledger' ? 700 : 400
                }}>
                Active Ledger
              </button>
              <button
                onClick={() => setActiveTab('archived')}
                style={{
                  background: 'none', border: 'none', padding: '8px 16px', fontSize: 16, cursor: 'pointer',
                  borderBottom: activeTab === 'archived' ? '2px solid var(--primary-color)' : '2px solid transparent',
                  color: activeTab === 'archived' ? 'var(--primary-color)' : 'var(--text-muted)',
                  fontWeight: activeTab === 'archived' ? 700 : 400
                }}>
                Archived
              </button>
              <button
                onClick={() => setActiveTab('history')}
                style={{
                  background: 'none', border: 'none', padding: '8px 16px', fontSize: 16, cursor: 'pointer',
                  borderBottom: activeTab === 'history' ? '2px solid var(--primary-color)' : '2px solid transparent',
                  color: activeTab === 'history' ? 'var(--primary-color)' : 'var(--text-muted)',
                  fontWeight: activeTab === 'history' ? 700 : 400
                }}>
                Item History
              </button>
            </div>

            {/* Global Filters */}
            <div style={{ display: 'flex', gap: 12, marginBottom: 16, flexWrap: 'wrap' }}>
              <div className="search-bar" style={{ flex: 1, margin: 0, minWidth: 200 }}>
                <span>🔍</span>
                <input
                  placeholder={activeTab === 'ledger' ? "Search transactions..." : "Search products..."}
                  value={search}
                  onChange={e => setSearch(e.target.value)}
                />
                {search && <button className="btn btn-ghost btn-sm" onClick={() => setSearch('')}>✕</button>}
              </div>
              <div style={{ display: 'flex', gap: 8, alignItems: 'center', background: 'var(--surface-color)', padding: '0 12px', borderRadius: 8, border: '1px solid var(--border-light)' }}>
                <span style={{ fontSize: 13, color: 'var(--text-muted)' }}>From:</span>
                <input type="date" value={fromDate} onChange={e => setFromDate(e.target.value)} style={{ border: 'none', background: 'transparent', outline: 'none', padding: '8px 0' }} />
              </div>
              <div style={{ display: 'flex', gap: 8, alignItems: 'center', background: 'var(--surface-color)', padding: '0 12px', borderRadius: 8, border: '1px solid var(--border-light)' }}>
                <span style={{ fontSize: 13, color: 'var(--text-muted)' }}>To:</span>
                <input type="date" value={toDate} onChange={e => setToDate(e.target.value)} style={{ border: 'none', background: 'transparent', outline: 'none', padding: '8px 0' }} />
              </div>
            </div>
            
            <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', marginBottom: 16 }}>
              {(fromDate || toDate) ? (
                <button className="btn btn-ghost btn-sm" style={{ padding: 0, color: 'var(--primary-color)' }} onClick={() => { setFromDate(''); setToDate('') }}>Clear Date Filter</button>
              ) : <div />}
              {(activeTab === 'ledger' || activeTab === 'archived') && selectedRefs.size > 0 && (
                <div style={{ display: 'flex', alignItems: 'center', background: '#fee2e2', padding: '4px 12px', borderRadius: 8, gap: 12 }}>
                  <span style={{ fontSize: 13, color: '#dc2626', fontWeight: 600 }}>{selectedRefs.size} selected</span>
                  <button className="btn btn-sm" style={{ background: '#dc2626', color: 'white', border: 'none', margin: 0 }} onClick={handleDeleteSelected}>
                    Delete Selected
                  </button>
                </div>
              )}
            </div>

            {(activeTab === 'ledger' || activeTab === 'archived') ? (
              <>
                <div className="card" style={{ overflowX: 'auto', padding: 0 }}>
                  <table style={{ width: '100%', borderCollapse: 'collapse', fontSize: 12, minWidth: 550 }}>
                    <thead>
                      <tr style={{ background: '#f8fafc', borderBottom: '2px solid #e2e8f0' }}>
                        <th style={{ padding: '8px 4px', width: 30, textAlign: 'center' }}>
                          <input
                            type="checkbox"
                            checked={filteredLedger.filter(l => l.type !== 'OPENING').length > 0 && filteredLedger.filter(l => l.type !== 'OPENING').every(l => selectedRefs.has(l.ref))}
                            onChange={handleSelectAll}
                          />
                        </th>
                        <th style={{ padding: '8px 4px', textAlign: 'left', whiteSpace: 'nowrap' }}>Date</th>
                        <th style={{ padding: '8px 4px', textAlign: 'left', minWidth: 120 }}>Description</th>
                        <th style={{ padding: '8px 4px', textAlign: 'right', whiteSpace: 'nowrap' }}>
                          Debit<br /><span style={{ fontSize: 10, color: '#64748b', fontWeight: 'normal' }}>(Material)</span>
                        </th>
                        <th style={{ padding: '8px 4px', textAlign: 'right', whiteSpace: 'nowrap' }}>
                          Credit<br /><span style={{ fontSize: 10, color: '#64748b', fontWeight: 'normal' }}>(Payment)</span>
                        </th>
                        <th style={{ padding: '8px 4px', textAlign: 'right', whiteSpace: 'nowrap' }}>Balance</th>
                      </tr>
                    </thead>
                    <tbody>
                      {filteredLedger.map((l, i) => (
                        <tr key={i} style={{ borderBottom: '1px solid #f1f5f9', background: l.type === 'OPENING' ? '#fffbeb' : (selectedRefs.has(l.ref) ? '#f0f9ff' : (l.type === 'QUOTE' ? '#f8fafc' : 'transparent')) }}>
                          <td style={{ padding: '8px 4px', textAlign: 'center' }}>
                            {l.type !== 'OPENING' && (
                              <input
                                type="checkbox"
                                checked={selectedRefs.has(l.ref)}
                                onChange={() => {
                                  const newSet = new Set(selectedRefs)
                                  if (newSet.has(l.ref)) newSet.delete(l.ref)
                                  else newSet.add(l.ref)
                                  setSelectedRefs(newSet)
                                }}
                              />
                            )}
                          </td>
                          <td style={{ padding: '8px 4px', textAlign: 'left', whiteSpace: 'nowrap' }}>
                            {formatLedgerDate(l.date)}
                          </td>
                          <td style={{ padding: '8px 4px', textAlign: 'left', fontWeight: l.type === 'BILL' ? 600 : (l.type === 'QUOTE' ? 500 : 400), color: l.type === 'QUOTE' ? '#64748b' : '#000' }}>
                            <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', gap: 4 }}>
                              {['BILL', 'QUOTE', 'RETURN'].includes(l.type) && l.ref && !l.isDeleted ? (
                                <span 
                                  style={{ wordBreak: 'break-word', cursor: 'pointer', color: '#2563eb', textDecoration: 'underline' }}
                                  onClick={() => navigate(`/${activePlatform}/estimate/view/${l.ref}`)}
                                  title="View Document"
                                >
                                  {l.description}
                                </span>
                              ) : (
                                <span style={{ wordBreak: 'break-word' }}>{l.description}</span>
                              )}
                              <div style={{ display: 'flex' }}>
                                {(l.type === 'PAYMENT' || l.type === 'MANUAL_DEBIT') && (
                                  <button
                                    className="btn btn-ghost btn-sm"
                                    style={{ padding: '2px 4px', margin: 0, color: 'var(--text-muted)' }}
                                    onClick={() => handleEditClick(l.ref)}
                                    title="Edit Payment"
                                  >
                                    ✏️
                                  </button>
                                )}
                                {l.ref && (
                                  <button
                                    className="btn btn-ghost btn-sm"
                                    style={{ padding: '2px 4px', margin: 0, color: 'var(--text-muted)' }}
                                    onClick={() => handleToggleArchive(l.ref, l.type, l.isArchived)}
                                    title={l.isArchived ? "Unarchive Entry" : "Archive Entry"}
                                  >
                                    {l.isArchived ? "⏪" : "📁"}
                                  </button>
                                )}
                                {(l.type === 'PAYMENT' || l.type === 'MANUAL_DEBIT') && role === 'ADMIN' && (
                                  <button
                                    className="btn btn-ghost btn-sm"
                                    style={{ padding: '2px 4px', margin: 0, color: '#dc2626' }}
                                    onClick={() => handleDeletePayment(l.ref)}
                                    title="Delete Payment"
                                  >
                                    🗑️
                                  </button>
                                )}
                              </div>
                            </div>
                          </td>
                          <td style={{ padding: '8px 4px', textAlign: 'right', color: '#ef4444', whiteSpace: 'nowrap' }}>{l.debit > 0 ? l.debit.toLocaleString('en-IN', { minimumFractionDigits: 2, maximumFractionDigits: 2 }) : '-'}</td>
                          <td style={{ padding: '8px 4px', textAlign: 'right', color: '#10b981', whiteSpace: 'nowrap' }}>{l.credit > 0 ? l.credit.toLocaleString('en-IN', { minimumFractionDigits: 2, maximumFractionDigits: 2 }) : '-'}</td>
                          <td style={{ padding: '8px 4px', textAlign: 'right', fontWeight: l.type === 'QUOTE' ? 400 : 600, color: l.type === 'QUOTE' ? '#94a3b8' : '#000', whiteSpace: 'nowrap' }}>
                            {Math.abs(l.balance).toLocaleString('en-IN', { minimumFractionDigits: 2, maximumFractionDigits: 2 })} {l.balance > 0 ? 'Dr' : (l.balance < 0 ? 'Cr' : '')}
                          </td>
                        </tr>
                      ))}
                      {filteredLedger.length === 0 && (
                        <tr><td colSpan={6} style={{ textAlign: 'center', padding: 20 }}>No transactions found.</td></tr>
                      )}
                    </tbody>
                  </table>
                </div>
              </>
            ) : (
              <>
                <div className="table-container" style={{ overflowX: 'auto', background: 'var(--surface-color)', borderRadius: 12, boxShadow: '0 4px 12px rgba(0,0,0,0.05)' }}>
                  <table style={{ width: '100%', borderCollapse: 'collapse', fontSize: 13 }}>
                  <thead>
                    <tr style={{ background: '#f8fafc', borderBottom: '2px solid #e2e8f0' }}>
                      <th style={{ padding: '10px 12px', textAlign: 'left' }}>Date</th>
                      <th style={{ padding: '10px 12px', textAlign: 'left' }}>Bill No.</th>
                      <th style={{ padding: '10px 12px', textAlign: 'left' }}>Item</th>
                      <th style={{ padding: '10px 12px', textAlign: 'right' }}>Quantity</th>
                      <th style={{ padding: '10px 12px', textAlign: 'right' }}>Rate</th>
                      <th style={{ padding: '10px 12px', textAlign: 'right' }}>Amount</th>
                    </tr>
                  </thead>
                  <tbody>
                    {groupedPurchases.length === 0 ? (
                      <tr>
                        <td colSpan={6} style={{ textAlign: 'center', padding: '32px 16px', color: 'var(--text-muted)' }}>
                          No items purchased yet.
                        </td>
                      </tr>
                    ) : (
                      groupedPurchases.map(g => (
                        <Fragment key={g.name}>
                          <tr onClick={() => toggleExpand(g.name)} style={{ borderBottom: '1px solid #f1f5f9', background: expandedProducts.has(g.name) ? '#f8fafc' : 'transparent', cursor: 'pointer' }}>
                            <td style={{ padding: '10px 12px', color: 'var(--primary-color)', width: '40px', textAlign: 'center' }}>
                              {expandedProducts.has(g.name) ? '▼' : '▶'}
                            </td>
                            <td style={{ padding: '10px 12px' }}></td>
                            <td style={{ padding: '10px 12px', fontWeight: 600 }}>{g.name}</td>
                            <td style={{ padding: '10px 12px', textAlign: 'right', fontWeight: 600 }}>{Number(g.totalQty).toFixed(2)} {g.unit}</td>
                            <td style={{ padding: '10px 12px', textAlign: 'right' }}></td>
                            <td style={{ padding: '10px 12px', textAlign: 'right', fontWeight: 600 }}>{Number(g.totalAmount).toFixed(2)}</td>
                          </tr>
                          {expandedProducts.has(g.name) && g.items.map(p => (
                            <tr key={p.id} style={{ borderBottom: '1px solid #f1f5f9', background: '#fcfcfc' }}>
                              <td style={{ padding: '8px 12px', color: '#64748b', textAlign: 'center' }}>{new Date(p.bill_date || p.created_at).toLocaleDateString('en-GB')}</td>
                              <td style={{ padding: '8px 12px', color: '#64748b' }}>{p.bill_number}</td>
                              <td style={{ padding: '8px 12px' }}></td>
                              <td style={{ padding: '8px 12px', textAlign: 'right', color: '#64748b' }}>{Number(p.quantity)} {p.unit}</td>
                              <td style={{ padding: '8px 12px', textAlign: 'right', color: '#64748b' }}>{Number(p.rate).toFixed(2)}</td>
                              <td style={{ padding: '8px 12px', textAlign: 'right', color: '#64748b' }}>{Number(p.amount).toFixed(2)}</td>
                            </tr>
                          ))}
                        </Fragment>
                      ))
                    )}
                  </tbody>
                </table>
              </div>
              </>
            )}
            {showModal && (
              <div className="modal-overlay">
                <div className="modal-content">
                  <h3 style={{ marginTop: 0 }}>{editPaymentId ? 'Edit Payment' : 'Add Payment'}</h3>
                  <form onSubmit={handleAddPayment} style={{ display: 'flex', flexDirection: 'column', gap: 12 }}>
                    <div>
                      <label style={{ fontSize: 12, fontWeight: 600 }}>Date</label>
                      <input type="date" value={payDate} max={new Date().toISOString().split('T')[0]} onChange={e => setPayDate(e.target.value)} required style={{ width: '100%', padding: '8px', border: '1px solid #ccc', borderRadius: 4 }} />
                    </div>
                    <div>
                      <label style={{ fontSize: 12, fontWeight: 600 }}>Amount (₹)</label>
                      <input type="number" step="0.01" value={payAmount} onChange={e => setPayAmount(e.target.value)} required style={{ width: '100%', padding: '8px', border: '1px solid #ccc', borderRadius: 4 }} />
                    </div>
                    <PaymentGstField {...payGst.props} amount={payAmount} balance={activeBalance} />
                    <div>
                      <label style={{ fontSize: 12, fontWeight: 600 }}>Payment Mode</label>
                      <select value={payMode} onChange={e => setPayMode(e.target.value)} style={{ width: '100%', padding: '8px', border: '1px solid #ccc', borderRadius: 4 }}>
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
                      <button type="submit" className="primary-btn" style={{ flex: 1, margin: 0 }}>Save Payment</button>
                      <button type="button" className="home-btn" style={{ flex: 1, margin: 0, background: '#f1f5f9' }} onClick={() => setShowModal(false)}>Cancel</button>
                    </div>
                  </form>
                </div>
              </div>
            )}
          </>
        )}
      </div>
    </div>
  )
}
