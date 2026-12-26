// Ledger book: fixed, numbered sheets like the paper book (pure, no Supabase calls).
//
// Rules (see tests/PLAN-ledger-book-sheets.md):
//  - Every sheet has LINES_PER_SHEET lines. Line 1 is "Old balance" (not stored in `lines`),
//    so a sheet holds at most LINES_PER_SHEET - 1 lines.
//  - A full sheet always ends with a TOTAL line. If the line due at the last slot is not a
//    TOTAL, a running TOTAL is put there instead and the entry continues on the next sheet.
//  - A bill is split across sheets; its first line on the next sheet is marked `contd`.
//    If only one line of a new bill would fit (line N-1), the sheet ends early instead
//    (its last two lines stay blank) and the bill starts on the next sheet.
//  - Next sheet's opening balance = previous sheet's closing balance.
//  - Locked sheets never change: work continues after a sheet's `endCursor`. If today's data
//    gives a different balance at that point (old bill edited, back-dated entry, deletion),
//    one CORRECTION line + TOTAL is added at the start of the live lines.
//
// Input `rows` are statement rows from buildStatement() (statementCalc.js), normally the whole
// history: buildStatement({ client, estimates, payments }).rows

import { normalizeDateString } from './statementCalc.js'
import { itemIsGst, billGstAmount } from './gstSplit.js'

export const LINES_PER_SHEET = 25

const PIECE_TYPES = ['SQFT', 'INCH', 'FEET']
const round2 = (n) => Math.round((Number(n) + Number.EPSILON) * 100) / 100
const num = (v) => Number(v) || 0

/** Sheet label like "KT-01". */
export function sheetLabel(partyCode, sheetNo) {
  const n = String(sheetNo).padStart(2, '0')
  return partyCode ? `${partyCode}-${n}` : n
}

/** Total order key of a statement row: date, then entry time, then bill number, then id. */
export function rowKey(row) {
  const d = normalizeDateString(row.date) || '0000-00-00'
  const t = String(Math.max(0, Math.floor(num(row.createdAt)))).padStart(15, '0')
  const b = String(Math.max(0, Math.floor(num(row.billNumber)))).padStart(10, '0')
  return `${d}|${t}|${b}|${row.ref || ''}`
}

/** Rows whose items are printed (bills and sales returns that are not deleted). */
export const rowNeedsItems = (row) => (row.kind === 'BILL' || row.kind === 'RETURN') && !row.isDeleted

const cmp = (a, b) => (a < b ? -1 : a > b ? 1 : 0)

function itemLine(it) {
  const pieces = PIECE_TYPES.includes(it.calculation_type_snapshot)
  const qtyVal = pieces ? it.nos : it.quantity
  const qty = qtyVal == null || qtyVal === '' ? '' : (Number(qtyVal) % 1 === 0 ? String(Number(qtyVal)) : Number(qtyVal).toFixed(2))
  const size = pieces && it.length_snapshot && it.width_snapshot ? ` (${it.length_snapshot} x ${it.width_snapshot})` : ''
  const label = (it.alternative_code_snapshot || it.product_name_snapshot || '') + size + (it.remark ? ` - ${it.remark}` : '')
  return { label, qty, unit: pieces ? 'Nos.' : (it.unit_snapshot || ''), rate: num(it.rate), amount: round2(num(it.amount)) }
}

/**
 * The printable lines of one statement row (without balances).
 * Every row ends with its own TOTAL line. A line on the GST side also carries `gst`: how much
 * it changes the GST balance (same sign as `amount`).
 */
export function rowLines(row, itemsById = {}, receivedBy = {}) {
  const lines = plainRowLines(row, itemsById, receivedBy)
  const items = itemsById[row.ref] || []
  return lines.map(l => {
    let gst = 0
    if (l.type === 'ITEM') gst = itemIsGst(items[l.srNo - 1]) ? l.amount : 0
    else if (l.type === 'DELETED_BILL') gst = billGstAmount(items)
    else if (l.type === 'RETURN') gst = -billGstAmount(items)
    else if (l.type === 'OPENING') gst = num(row.gstAmount)
    else if (l.type === 'PAYMENT' || l.type === 'MANUAL_DEBIT') gst = -num(row.gstAmount)
    return gst ? { ...l, gst: round2(gst) } : l
  })
}

/** How much one statement row changes the GST balance. */
export const rowGst = (row, itemsById = {}) =>
  round2(rowLines(row, itemsById).reduce((s, l) => s + (l.gst || 0), 0))

function plainRowLines(row, itemsById = {}, receivedBy = {}) {
  const key = rowKey(row)
  const base = { rowKey: key, ref: row.ref || null, date: normalizeDateString(row.date), kind: row.kind }
  if (row.kind === 'BILL' && receivedBy[row.ref]) base.deliveryName = receivedBy[row.ref]
  const out = []
  const debit = num(row.debit)
  const credit = num(row.credit)

  if (row.kind === 'BILL') {
    const name = receivedBy[row.ref]
    if (name) out.push({ ...base, type: 'NAME', label: name, amount: 0 })
    if (row.isDeleted) {
      out.push({ ...base, type: 'DELETED_BILL', billNumber: row.billNumber, amount: round2(debit) })
    } else {
      const items = itemsById[row.ref] || []
      if (items.length === 0) {
        out.push({ ...base, type: 'BILL_ONLY', billNumber: row.billNumber, amount: round2(debit) })
      } else {
        let sum = 0
        items.forEach((it, idx) => {
          const l = itemLine(it)
          sum = round2(sum + l.amount)
          out.push({ ...base, type: 'ITEM', itemId: it.id, srNo: idx + 1, ...l })
        })
        const diff = round2(debit - sum)
        if (diff !== 0) out.push({ ...base, type: 'BILL_DIFF', label: 'GST / Round off', amount: diff })
      }
    }
  } else if (row.kind === 'RETURN') {
    const items = row.isDeleted ? [] : (itemsById[row.ref] || [])
    if (items.length === 0) {
      out.push({ ...base, type: 'RETURN', billNumber: row.billNumber, isDeleted: !!row.isDeleted, amount: round2(-credit) })
    } else {
      // Heading line, then every returned item with a minus amount (like a bill, but taken off).
      out.push({ ...base, type: 'RETURN_HEAD', billNumber: row.billNumber, amount: 0 })
      let sum = 0
      items.forEach((it, idx) => {
        const l = itemLine(it)
        l.amount = round2(-l.amount)
        sum = round2(sum + l.amount)
        out.push({ ...base, type: 'ITEM', itemId: it.id, srNo: idx + 1, ...l })
      })
      const diff = round2(-credit - sum)
      if (diff !== 0) out.push({ ...base, type: 'BILL_DIFF', label: 'GST / Round off', amount: diff })
    }
  } else if (row.kind === 'PAYMENT') {
    out.push({ ...base, type: 'PAYMENT', paymentMode: row.paymentMode || '', reference: row.reference || '', description: row.description || '', amount: round2(-credit) })
  } else if (row.kind === 'MANUAL_DEBIT') {
    out.push({ ...base, type: 'MANUAL_DEBIT', paymentMode: row.paymentMode || '', description: row.description || '', amount: round2(debit) })
  } else if (row.kind === 'OPENING') {
    out.push({ ...base, type: 'OPENING', label: 'Opening Balance', amount: round2(debit - credit) })
  } else {
    return [] // QUOTE and anything else: no effect on the book
  }
  out.push({ ...base, type: 'TOTAL', amount: 0 })
  return out.map((l, i) => ({ ...l, part: i }))
}

function sortedRows(rows) {
  return rows
    .filter(r => r.kind !== 'QUOTE')
    .map((r, i) => ({ r, k: rowKey(r), i }))
    .sort((a, b) => cmp(a.k, b.k) || a.i - b.i)
}

/**
 * Balance of the account at a cursor position, from today's data.
 * cursor = { rowKey, part, done }: everything before rowKey is counted; for the row at rowKey,
 * all of it when done, otherwise its first `part` lines.
 */
export function balanceAtCursor(rows, cursor, itemsById = {}, receivedBy = {}) {
  return totalsAtCursor(rows, cursor, itemsById, receivedBy).bal
}

function totalsAtCursor(rows, cursor, itemsById, receivedBy) {
  let bal = 0
  let gst = 0
  for (const { r, k } of sortedRows(rows)) {
    const c = cmp(k, cursor.rowKey)
    if (c < 0 || (c === 0 && cursor.done)) {
      bal = round2(bal + num(r.debit) - num(r.credit))
      gst = round2(gst + rowGst(r, itemsById))
    } else if (c === 0) {
      const ls = rowLines(r, itemsById, receivedBy)
      for (const l of ls.slice(0, cursor.part)) {
        bal = round2(bal + l.amount)
        gst = round2(gst + (l.gst || 0))
      }
    }
  }
  return { bal, gst }
}

/** The starting point of a book that covers the whole history (sheet 1 = first entry). */
export function historyStartAnchor(firstSheetNo = 1) {
  return { sheetNo: firstSheetNo - 1, closingBalance: 0, endCursor: { rowKey: '', part: 0, done: true } }
}

/** The starting point of a new book: old balance = ledger balance before startDate. */
export function startAnchor(rows, startDate, firstSheetNo = 1) {
  const endCursor = { rowKey: `${normalizeDateString(startDate)}|`, part: 0, done: true }
  return { sheetNo: firstSheetNo - 1, closingBalance: balanceAtCursor(rows, endCursor), endCursor }
}

/**
 * Lines after the anchor's cursor (with a CORRECTION first when the data before it changed),
 * each with its running balance.
 */
export function liveLines(rows, anchor, itemsById = {}, receivedBy = {}) {
  const cursor = anchor.endCursor
  const out = []
  let bal = round2(num(anchor.closingBalance))

  const { bal: actual, gst: gstBefore } = totalsAtCursor(rows, cursor, itemsById, receivedBy)
  let gst = gstBefore
  const diff = round2(actual - bal)
  if (diff !== 0) {
    const base = { rowKey: '~correction', ref: null, date: '', kind: 'CORRECTION', synthetic: true }
    bal = round2(bal + diff)
    out.push({ ...base, type: 'CORRECTION', label: 'Correction to earlier sheets', amount: diff, part: 0, balance: bal, gstBalance: gst })
    out.push({ ...base, type: 'TOTAL', amount: 0, part: 1, balance: bal, gstBalance: gst })
  }

  for (const { r, k } of sortedRows(rows)) {
    const c = cmp(k, cursor.rowKey)
    if (c < 0 || (c === 0 && cursor.done)) continue
    let ls = rowLines(r, itemsById, receivedBy)
    if (c === 0) ls = ls.slice(Math.min(cursor.part, ls.length - 1)) // clamp: the TOTAL always remains
    for (const l of ls) {
      bal = round2(bal + l.amount)
      gst = round2(gst + (l.gst || 0))
      out.push({ ...l, rowLineCount: ls[ls.length - 1].part + 1, balance: bal, gstBalance: gst })
    }
  }
  return out
}

/**
 * Split lines into sheets.
 * Returns [{ sheetNo, openingBalance, lines, closingBalance, full, endCursor }].
 * The last sheet is the current (not full) one; it may be empty.
 * closingGst = GST part of closingBalance; hasGst = the account has had GST up to this sheet.
 */
export function paginate(lines, { openingBalance, firstSheetNo, startCursor, linesPerSheet = LINES_PER_SHEET }) {
  const slots = linesPerSheet - 1
  const sheets = []
  let sheet = null
  let cursor = startCursor
  let bal = round2(num(openingBalance))
  let lastRowOnSheet = null
  let gst = lines.length ? round2(lines[0].gstBalance - (lines[0].gst || 0)) : 0
  let hasGst = gst !== 0

  const open = () => {
    sheet = { sheetNo: firstSheetNo + sheets.length, openingBalance: bal, lines: [], closingBalance: bal, full: false, endCursor: cursor }
    lastRowOnSheet = null
  }
  const close = (full) => {
    sheet.full = full
    sheet.closingBalance = bal
    sheet.closingGst = gst
    sheet.hasGst = hasGst
    sheet.endCursor = cursor
    sheets.push(sheet)
    sheet = null
  }

  open()
  let i = 0
  while (i < lines.length) {
    if (!sheet) open()
    const l = lines[i]
    // Only one line of a new entry would fit before the closing Total (e.g. just the delivery
    // name): leave the last lines blank and start the entry on the next sheet, like paper.
    if (sheet.lines.length === slots - 2 && l.part === 0 && !l.synthetic && l.rowLineCount > 2) {
      close(true)
      continue
    }
    const atLastSlot = sheet.lines.length === slots - 1
    if (atLastSlot && l.type !== 'TOTAL') {
      // Running total at the last slot; this line moves to the next sheet.
      sheet.lines.push({ rowKey: l.rowKey, ref: l.ref, date: '', kind: l.kind, type: 'TOTAL', running: true, synthetic: true, amount: 0, balance: bal })
      close(true)
      continue
    }
    // A bill continued at the top of a new sheet: repeat its delivery / site name first.
    if (sheet.lines.length === 0 && l.part > 0 && !l.synthetic && l.deliveryName) {
      sheet.lines.push({ rowKey: l.rowKey, ref: l.ref, date: l.date, kind: l.kind, type: 'NAME', label: l.deliveryName, amount: 0, part: 0, synthetic: true, repeated: true, contd: true, balance: bal })
      lastRowOnSheet = l.rowKey
    }
    const placed = { ...l }
    delete placed.rowLineCount
    if (l.rowKey !== lastRowOnSheet && l.part > 0 && !l.synthetic) placed.contd = true
    lastRowOnSheet = l.rowKey
    sheet.lines.push(placed)
    bal = l.balance
    gst = l.gstBalance
    if (l.gst) hasGst = true
    if (!l.synthetic) cursor = { rowKey: l.rowKey, part: l.part + 1, done: l.part + 1 >= l.rowLineCount }
    i++
    if (sheet.lines.length === slots) close(true)
  }
  if (sheet) close(false)
  else { open(); close(false) }
  return sheets
}

/**
 * Whole book after an anchor (a locked sheet or the start marker).
 * anchor = { sheetNo, closingBalance, endCursor }
 */
export function computeBook({ rows, itemsById = {}, receivedBy = {}, anchor, linesPerSheet = LINES_PER_SHEET }) {
  const lines = liveLines(rows, anchor, itemsById, receivedBy)
  return paginate(lines, {
    openingBalance: anchor.closingBalance,
    firstSheetNo: anchor.sheetNo + 1,
    startCursor: anchor.endCursor,
    linesPerSheet
  })
}
