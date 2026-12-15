import test from 'node:test'
import assert from 'node:assert/strict'
import { buildStatement, parseDate, normalizeDateString } from '../src/lib/statementCalc.js'

// ---- Reference: logic copied from src/pages/ClientLedger.jsx (loadData + filteredLedger, 'ledger' tab) ----
function referenceLedger(cData, estData, payData, fromDate, toDate) {
  const activeEntries = []
  if (Number(cData.opening_balance)) {
    activeEntries.push({
      date: cData.created_at, type: 'OPENING',
      debit: cData.opening_balance > 0 ? cData.opening_balance : 0,
      credit: cData.opening_balance < 0 ? Math.abs(cData.opening_balance) : 0
    })
  }
  for (const e of estData) {
    if (e.is_archived) continue
    const t = activeEntries
    if (e.type === 'QUOTATION') t.push({ date: e.bill_date, debit: 0, credit: 0, type: 'QUOTE', billNumber: e.bill_number })
    else if (e.type === 'RETURN') t.push({ date: e.bill_date, debit: 0, credit: e.grand_total, type: 'RETURN', billNumber: e.bill_number })
    else if (e.type === 'DELETED_RETURN') t.push({ date: e.bill_date, debit: 0, credit: e.grand_total, type: 'RETURN', billNumber: e.bill_number })
    else if (e.type === 'DELETED_ESTIMATE') t.push({ date: e.bill_date, debit: e.grand_total, credit: 0, type: 'BILL', billNumber: e.bill_number })
    else t.push({ date: e.bill_date, debit: e.grand_total, credit: 0, type: 'BILL', billNumber: e.bill_number })
  }
  for (const p of payData) {
    if (p.is_archived) continue
    if (Number(p.amount) < 0) activeEntries.push({ date: p.payment_date, debit: Math.abs(Number(p.amount)), credit: 0, type: 'MANUAL_DEBIT' })
    else activeEntries.push({ date: p.payment_date, debit: 0, credit: p.amount, type: 'PAYMENT' })
  }
  activeEntries.sort((a, b) => {
    const dd = parseDate(a.date) - parseDate(b.date)
    if (dd !== 0) return dd
    if (a.billNumber && b.billNumber) return a.billNumber - b.billNumber
    return 0
  })
  let bal = 0
  const ledger = activeEntries.map(e => { bal = bal + Number(e.debit) - Number(e.credit); return { ...e, balance: bal } })
  const fd = fromDate || null, td = toDate || null
  let ob = null
  if (fd) {
    const prior = ledger.filter(l => normalizeDateString(l.date) < fd)
    if (prior.length > 0) ob = prior[prior.length - 1].balance
  }
  const rows = ledger.filter(l => {
    const d = normalizeDateString(l.date)
    if (fd && d < fd) return false
    if (td && d > td) return false
    return true
  })
  return { ob, rows, closing: rows.length ? rows[rows.length - 1].balance : (ob ?? 0) }
}

const near = (a, b) => Math.abs(a - b) < 0.005

// ---- Fixed scenarios ----
test('sample Rahul Gupta style statement', () => {
  const client = { opening_balance: 40000, created_at: '2025-06-01T00:00:00Z' }
  const estimates = [
    { id: 'b1', bill_number: 2506001, bill_date: '11-6-2025', grand_total: 138000, type: 'ESTIMATE' },
    { id: 'b2', bill_number: 2506002, bill_date: '2025-06-24', grand_total: 30920, type: 'ESTIMATE' }
  ]
  const payments = [
    { id: 'p0', payment_date: '2025-06-11', amount: 1920, payment_mode: 'Adjustment', description: '12mm B2 to B1 difference' },
    { id: 'p1', payment_date: '2025-06-12', amount: 13000, payment_mode: 'GPay', description: 'Payment Received' },
    { id: 'p2', payment_date: '2025-06-20', amount: 50000, payment_mode: 'Cash', description: 'Payment Received' },
    { id: 'p3', payment_date: '2025-06-28', amount: 20000, payment_mode: 'UPI', description: 'Payment Received' }
  ]
  const s = buildStatement({ client, estimates, payments })
  assert.equal(s.closingBalance, 124000)
  assert.equal(s.totals.billed, 168920)
  assert.equal(s.totals.received, 83000)
  assert.equal(s.totals.adjustmentsNet, 1920)
  assert.equal(s.rows.find(r => r.ref === 'p1').balance, 163080)
})

test('deleted bills still count and are flagged', () => {
  const client = { opening_balance: 0, created_at: '2025-01-01' }
  const estimates = [
    { id: 'a', bill_number: 1, bill_date: '2025-02-01', grand_total: 1000, type: 'ESTIMATE' },
    { id: 'b', bill_number: 2, bill_date: '2025-02-02', grand_total: 500, type: 'DELETED_ESTIMATE' }
  ]
  const s = buildStatement({ client, estimates, payments: [] })
  assert.equal(s.closingBalance, 1500)
  assert.equal(s.totals.deletedBilled, 500)
  assert.equal(s.rows.find(r => r.ref === 'b').isDeleted, true)
})

test('archived rows and quotations do not affect balance', () => {
  const client = { opening_balance: 0, created_at: '2025-01-01' }
  const estimates = [
    { id: 'a', bill_number: 1, bill_date: '2025-02-01', grand_total: 1000, type: 'ESTIMATE' },
    { id: 'q', bill_number: 2, bill_date: '2025-02-02', grand_total: 9999, type: 'QUOTATION' },
    { id: 'x', bill_number: 3, bill_date: '2025-02-03', grand_total: 7000, type: 'ESTIMATE', is_archived: true }
  ]
  const s = buildStatement({ client, estimates, payments: [] })
  assert.equal(s.closingBalance, 1000)
  assert.equal(s.rows.length, 1)
})

test('period: brought forward equals balance before from-date', () => {
  const client = { opening_balance: 100, created_at: '2025-01-01' }
  const estimates = [{ id: 'a', bill_number: 1, bill_date: '10-1-2025', grand_total: 400, type: 'ESTIMATE' }]
  const payments = [{ id: 'p', payment_date: '2025-02-05', amount: 150, payment_mode: 'Cash', description: 'x' }]
  const s = buildStatement({ client, estimates, payments, fromDate: '2025-02-01', toDate: '2025-02-28' })
  assert.equal(s.broughtForward, 500)
  assert.equal(s.closingBalance, 350)
})

test('negative payment is a manual debit', () => {
  const client = { opening_balance: 0, created_at: '2025-01-01' }
  const s = buildStatement({ client, estimates: [], payments: [{ id: 'm', payment_date: '2025-03-01', amount: -250, description: 'Charge' }] })
  assert.equal(s.closingBalance, 250)
  assert.equal(s.totals.manualDebits, 250)
})

// ---- Randomized parity against the ledger's own logic ----
function rnd(seed) { let s = seed; return () => (s = (s * 1664525 + 1013904223) % 4294967296) / 4294967296 }

test('parity with ClientLedger logic on 2000 random clients', () => {
  const r = rnd(42)
  const pick = a => a[Math.floor(r() * a.length)]
  const fmt = (y, m, d) => pick([
    `${y}-${String(m).padStart(2, '0')}-${String(d).padStart(2, '0')}`,
    `${d}-${m}-${y}`,
    `${String(d).padStart(2, '0')}/${String(m).padStart(2, '0')}/${y}`
  ])
  const types = ['ESTIMATE', 'ESTIMATE', 'ESTIMATE', 'DELETED_ESTIMATE', 'RETURN', 'DELETED_RETURN', 'QUOTATION']
  for (let i = 0; i < 2000; i++) {
    const client = { opening_balance: pick([0, 0, 5000, -3000]), created_at: '2025-01-01T00:00:00Z' }
    const estimates = [], payments = []
    const nE = Math.floor(r() * 8), nP = Math.floor(r() * 8)
    for (let k = 0; k < nE; k++) estimates.push({ id: 'e' + k, bill_number: 2500000 + Math.floor(r() * 50), bill_date: fmt(2025, 1 + Math.floor(r() * 12), 1 + Math.floor(r() * 28)), grand_total: Math.round(r() * 100000) / 100, type: pick(types), is_archived: r() < 0.1 })
    for (let k = 0; k < nP; k++) payments.push({ id: 'p' + k, payment_date: fmt(2025, 1 + Math.floor(r() * 12), 1 + Math.floor(r() * 28)), amount: pick([1, 1, 1, -1]) * Math.round(r() * 50000) / 100, payment_mode: pick(['Cash', 'GPay', 'Adjustment']), is_archived: r() < 0.1 })
    const fromDate = r() < 0.5 ? `2025-${String(1 + Math.floor(r() * 12)).padStart(2, '0')}-01` : null
    const toDate = r() < 0.5 ? `2025-${String(1 + Math.floor(r() * 12)).padStart(2, '0')}-28` : null

    const ref = referenceLedger(client, estimates, payments, fromDate, toDate)
    const mine = buildStatement({ client, estimates, payments, fromDate, toDate, includeQuotes: true })

    assert.ok(near(ref.closing, mine.closingBalance), `closing mismatch #${i}: ${ref.closing} vs ${mine.closingBalance}`)
    assert.equal(ref.rows.length, mine.rows.length, `row count #${i}`)
    // Same-day order may differ from the ledger (statement uses entry time), so compare the balance at the end of each date
    const endOfDay = rows => { const m = new Map(); rows.forEach(r => m.set(normalizeDateString(r.date), r.balance)); return m }
    const a = endOfDay(ref.rows), b = endOfDay(mine.rows)
    assert.equal(a.size, b.size, `dates #${i}`)
    for (const [d, bal] of a) assert.ok(near(bal, b.get(d)), `end-of-day balance #${i} ${d}`)
    if (fromDate && ref.ob !== null) assert.ok(near(ref.ob, mine.broughtForward), `brought forward #${i}`)

    if (!fromDate && !toDate) {
      const t = mine.totals
      const identity = t.openingEntry + t.billed + t.manualDebits - t.returns - t.received - t.adjustmentsNet
      assert.ok(near(identity, mine.closingBalance), `identity #${i}`)
    }
  }
})

test('same-day bill and payment follow the time they were entered', () => {
  const client = { opening_balance: 0, created_at: '2025-01-01' }
  const estimates = [{ id: 'b', bill_number: 5, bill_date: '2025-06-12', grand_total: 1000, type: 'ESTIMATE', created_at: '2025-06-12T15:00:00Z' }]
  const payments = [
    { id: 'early', payment_date: '2025-06-12', amount: 300, payment_mode: 'Cash', created_at: '2025-06-12T09:00:00Z' },
    { id: 'late', payment_date: '2025-06-12', amount: 200, payment_mode: 'GPay', created_at: '2025-06-12T18:00:00Z' }
  ]
  const s = buildStatement({ client, estimates, payments })
  assert.deepEqual(s.rows.map(r => r.ref), ['early', 'b', 'late'])
  assert.deepEqual(s.rows.map(r => r.balance), [-300, 700, 500])
  assert.equal(s.closingBalance, 500)
})

test('without created_at, same-day order is unchanged (bills first)', () => {
  const client = { opening_balance: 0, created_at: '2025-01-01' }
  const estimates = [{ id: 'b', bill_number: 5, bill_date: '2025-06-12', grand_total: 1000, type: 'ESTIMATE' }]
  const payments = [{ id: 'p', payment_date: '2025-06-12', amount: 300, payment_mode: 'Cash' }]
  const s = buildStatement({ client, estimates, payments })
  assert.deepEqual(s.rows.map(r => r.ref), ['b', 'p'])
})

test('back-dated entry stays on its own date regardless of entry time', () => {
  const client = { opening_balance: 0, created_at: '2025-01-01' }
  const payments = [{ id: 'old', payment_date: '2025-06-10', amount: 100, payment_mode: 'Cash', created_at: '2025-06-15T10:00:00Z' }]
  const estimates = [{ id: 'b', bill_number: 7, bill_date: '2025-06-12', grand_total: 500, type: 'ESTIMATE', created_at: '2025-06-12T10:00:00Z' }]
  const s = buildStatement({ client, estimates, payments })
  assert.deepEqual(s.rows.map(r => r.ref), ['old', 'b'])
})
