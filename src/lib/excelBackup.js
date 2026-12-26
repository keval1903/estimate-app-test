import { gstBalance, splitBalance } from './gstSplit.js'

// All rows of a query. One request returns at most 1000 rows, so a bigger table has to be read in
// parts. An error stops the backup instead of quietly leaving rows out.
async function fetchAll(build) {
  const out = []
  for (let from = 0; ; from += 1000) {
    const { data, error } = await build().range(from, from + 999)
    if (error) throw error
    out.push(...(data || []))
    if (!data || data.length < 1000) return out
  }
}

export async function generateExcelWorkbook(supabase, activePlatform) {
  try {
    const XLSX = await import('xlsx')
    const wb = XLSX.utils.book_new()

    const platformsToBackup = activePlatform ? [activePlatform] : ['ccai', 'dc', 'laminea', 'phs']

    for (const plat of platformsToBackup) {
      const platPrefix = activePlatform ? '' : `${plat.toUpperCase()} `

      // 1. Fetch Clients
      const clients = await fetchAll(() => supabase
        .from('clients')
        .select('*')
        .eq('platform', plat)
        .order('name', { ascending: true }).order('id'))

      // 2. Fetch Payments (table: 'payments')
      const payments = await fetchAll(() => supabase
        .from('payments')
        .select('*')
        .eq('platform', plat)
        .order('payment_date', { ascending: false }).order('id'))

      // 3. Fetch Estimates & Returns
      const estimates = await fetchAll(() => supabase
        .from('estimates')
        .select('*')
        .eq('platform', plat)
        .order('bill_number', { ascending: false }).order('id'))

      // GST items, only for the Normal / GST split (CCAI). Without 34_item_gst.sql: no split columns.
      let gstItemsById = null
      if (plat === 'ccai') {
        try {
          const gstItems = await fetchAll(() => supabase
            .from('estimate_items').select('id, estimate_id, amount, gst_included').eq('gst_included', true).order('id'))
          gstItemsById = {}
          for (const it of gstItems) (gstItemsById[it.estimate_id] = gstItemsById[it.estimate_id] || []).push(it)
        } catch (e) {
          if (e?.code !== '42703' && !/gst_included/.test(e?.message || '')) throw e
        }
      }

      const clientMap = new Map((clients || []).map(c => [c.id, c.name]))

      // Build Sheet 1: Client Ledger Balances
      const clientRows = (clients || []).map(c => {
        const openingBal = Number(c.opening_balance || 0)
        const openingDebit = openingBal > 0 ? openingBal : 0
        const openingCredit = openingBal < 0 ? Math.abs(openingBal) : 0

        const clientEsts = (estimates || []).filter(e => String(e.client_id) === String(c.id) && !e.is_archived)
        const estTotal = clientEsts
          .filter(e => e.type === 'ESTIMATE' || e.type === 'DELETED_ESTIMATE')
          .reduce((sum, e) => sum + (Number(e.grand_total) || 0), 0)

        const returnTotal = clientEsts
          .filter(e => e.type === 'RETURN' || e.type === 'DELETED_RETURN')
          .reduce((sum, e) => sum + (Number(e.grand_total) || 0), 0)

        const clientPayments = (payments || []).filter(p => String(p.client_id) === String(c.id) && !p.is_archived)
        const payTotal = clientPayments.reduce((sum, p) => sum + (Number(p.amount) || 0), 0)

        const totalDebit = openingDebit + estTotal
        const totalCredit = openingCredit + returnTotal + payTotal
        const netBalance = totalDebit - totalCredit

        let status = 'Clear'
        if (netBalance > 0) status = 'Dr (Due)'
        if (netBalance < 0) status = 'Cr (Advance)'

        // Minus = advance on that side.
        const split = gstItemsById && splitBalance(netBalance, gstBalance({ client: c, estimates: clientEsts, itemsById: gstItemsById, payments: clientPayments }).gst)

        return {
          'Client Name': c.name || 'Unnamed',
          'Mobile': c.mobile || '-',
          'Opening Balance': openingBal.toLocaleString('en-IN', { minimumFractionDigits: 2, maximumFractionDigits: 2 }),
          'Total Bills / Debit (₹)': totalDebit.toLocaleString('en-IN', { minimumFractionDigits: 2, maximumFractionDigits: 2 }),
          'Total Paid / Credit (₹)': totalCredit.toLocaleString('en-IN', { minimumFractionDigits: 2, maximumFractionDigits: 2 }),
          'Net Outstanding Balance (₹)': Math.abs(netBalance).toLocaleString('en-IN', { minimumFractionDigits: 2, maximumFractionDigits: 2 }),
          'Status': status,
          ...(split ? {
            'Normal Outstanding (₹)': split.normal.toLocaleString('en-IN', { minimumFractionDigits: 2, maximumFractionDigits: 2 }),
            'GST Outstanding (₹)': split.gst.toLocaleString('en-IN', { minimumFractionDigits: 2, maximumFractionDigits: 2 })
          } : {})
        }
      })

      // Build Sheet 2: Estimates, Quotations & Returns
      const estimateRows = (estimates || [])
        .filter(e => e.type !== 'DELETED_ESTIMATE' && e.type !== 'DELETED_RETURN')
        .map(e => ({
        'Bill No': e.bill_number,
        'Type': e.type || 'ESTIMATE',
        'Date': e.bill_date || '-',
        'Client': e.client_name || e.transport || clientMap.get(e.client_id) || 'Cash',
        'Site': e.site_name || '-',
        'Sub Total (₹)': Number(e.sub_total || 0).toLocaleString('en-IN', { minimumFractionDigits: 2, maximumFractionDigits: 2 }),
        'GST Amount (₹)': Number(e.gst_amount || 0).toLocaleString('en-IN', { minimumFractionDigits: 2, maximumFractionDigits: 2 }),
        'Grand Total (₹)': Number(e.grand_total || 0).toLocaleString('en-IN', { minimumFractionDigits: 2, maximumFractionDigits: 2 }),
        'Prep By': e.prepared_by || '-'
      }))

      // Build Sheet 3: Payments Log
      const paymentRows = (payments || []).map(p => ({
        'Date': p.payment_date || '-',
        'Client Name': clientMap.get(p.client_id) || 'Unknown Client',
        'Amount (₹)': Number(p.amount || 0).toLocaleString('en-IN', { minimumFractionDigits: 2, maximumFractionDigits: 2 }),
        'Payment Mode': p.payment_mode || 'CASH',
        'Description / Ref': p.description || '-',
        ...(gstItemsById ? { 'GST Part (₹)': Number(p.gst_amount || 0).toLocaleString('en-IN', { minimumFractionDigits: 2, maximumFractionDigits: 2 }) } : {})
      }))

      const wsClients = XLSX.utils.json_to_sheet(clientRows.length > 0 ? clientRows : [{ 'Info': 'No clients found' }])
      const wsEstimates = XLSX.utils.json_to_sheet(estimateRows.length > 0 ? estimateRows : [{ 'Info': 'No estimates found' }])
      const wsPayments = XLSX.utils.json_to_sheet(paymentRows.length > 0 ? paymentRows : [{ 'Info': 'No payments found' }])

      XLSX.utils.book_append_sheet(wb, wsClients, `${platPrefix}Client Balances`.substring(0, 31))
      XLSX.utils.book_append_sheet(wb, wsEstimates, `${platPrefix}Estimates & Quotes`.substring(0, 31))
      XLSX.utils.book_append_sheet(wb, wsPayments, `${platPrefix}Payment History`.substring(0, 31))
    }

    return wb
  } catch (err) {
    console.error('Failed to generate Excel workbook:', err)
    throw err
  }
}

export async function downloadExcelBackup(supabase, activePlatform) {
  const XLSX = await import('xlsx')
  const wb = await generateExcelWorkbook(supabase, activePlatform)
  const dateStr = new Date().toISOString().split('T')[0]
  XLSX.writeFile(wb, `Ledger_Backup_${activePlatform.toUpperCase()}_${dateStr}.xlsx`)
}
