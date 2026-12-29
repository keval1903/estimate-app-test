import test from 'node:test'
import assert from 'node:assert/strict'
import { buildStatement } from '../src/lib/statementCalc.js'
import { computeBook, startAnchor, historyStartAnchor, sheetLabel, rowLines, LINES_PER_SHEET } from '../src/lib/ledgerBook.js'

const N = LINES_PER_SHEET
const round2 = n => Math.round((n + Number.EPSILON) * 100) / 100

// ---- tiny data builders ----
let seq = 0
const t = (date) => new Date(`${date}T10:00:00Z`).getTime() + (seq++) * 1000
function bill(date, n, items, { total, deleted = false } = {}) {
  const id = `e${n}`
  const its = items.map((amt, i) => ({ id: `${id}-i${i}`, estimate_id: id, product_name_snapshot: `ITEM ${i + 1}`, quantity: 1, unit_snapshot: 'Nos', rate: amt, amount: amt }))
  const sum = round2(its.reduce((s, x) => s + x.amount, 0))
  return { est: { id, bill_number: n, bill_date: date, type: deleted ? 'DELETED_ESTIMATE' : 'ESTIMATE', grand_total: total ?? sum, created_at: new Date(t(date)).toISOString() }, items: its }
}
function pay(date, id, amount) {
  return { id, payment_date: date, amount, payment_mode: 'Cash', created_at: new Date(t(date)).toISOString() }
}
function setup(bills, payments = [], receivedBy = {}, client = { opening_balance: 0, created_at: '2025-01-01' }) {
  const estimates = bills.map(b => b.est)
  const itemsById = Object.fromEntries(bills.map(b => [b.est.id, b.items]))
  const st = buildStatement({ client, estimates, payments })
  return { rows: st.rows, closing: st.closingBalance, itemsById, receivedBy }
}
const fromStart = (rows) => startAnchor(rows, '2000-01-01', 1)

function checkInvariants(sheets, closing) {
  sheets.forEach((s, k) => {
    assert.ok(s.lines.length <= N - 1, `sheet ${s.sheetNo} too long`)
    if (s.full) {
      const len = s.lines.length
      assert.ok(len === N - 1 || len === N - 3, `full sheet ${s.sheetNo} must have ${N} lines (or end early with 2 blank)`)
      if (len === N - 3) assert.equal(sheets[k + 1].lines[0].part, 0, 'early end only before a new entry')
      assert.equal(s.lines[len - 1].type, 'TOTAL', `last line of sheet ${s.sheetNo} must be a Total`)
      assert.equal(s.lines[len - 1].balance, s.closingBalance)
    } else {
      assert.equal(k, sheets.length - 1, 'only the last sheet may be partly filled')
    }
    if (k > 0) assert.equal(s.openingBalance, sheets[k - 1].closingBalance, 'chain broken')
    assert.equal(s.sheetNo, sheets[0].sheetNo + k)
  })
  assert.equal(sheets[sheets.length - 1].closingBalance, closing, 'book closing must equal ledger closing')
}

test('sheet label uses the party code', () => {
  assert.equal(sheetLabel('KT', 1), 'KT-01')
  assert.equal(sheetLabel('KT', 100), 'KT-100')
})

test('15-item bill with 5 lines left splits like paper', () => {
  // two 9-item bills (10 lines each) use slots 2..21, leaving 22..25
  const b1 = bill('2026-01-01', 1, Array(9).fill(100))
  const b2 = bill('2026-01-02', 2, Array(9).fill(100))
  const b3 = bill('2026-01-03', 3, Array(15).fill(10))
  const d = setup([b1, b2, b3])
  const sheets = computeBook({ ...d, anchor: fromStart(d.rows) })
  checkInvariants(sheets, d.closing)
  assert.equal(sheets.length, 2)
  const s1 = sheets[0].lines
  // slots 22..24 = items 1..3 of bill 3, slot 25 = running total
  assert.deepEqual(s1.slice(20, 23).map(l => l.label), ['ITEM 1', 'ITEM 2', 'ITEM 3'])
  assert.ok(s1[23].running)
  assert.equal(s1[23].balance, 1800 + 30)
  const s2 = sheets[1].lines
  assert.equal(sheets[1].openingBalance, 1830)
  assert.equal(s2[0].label, 'ITEM 4')
  assert.deepEqual(s1.slice(20, 23).map(l => l.srNo), [1, 2, 3])
  assert.equal(s2[0].srNo, 4)
  assert.equal(s2[11].srNo, 15)
  assert.equal(s2[12].srNo, undefined)
  assert.equal(s2[0].contd, true)
  assert.equal(s2.length, 13) // items 4..15 + Total
  assert.equal(s2[12].type, 'TOTAL')
  assert.equal(s2[12].balance, 1950)
})

test('delivery name takes a line', () => {
  const b = bill('2026-01-01', 1, [100, 200])
  const d = setup([b], [], { e1: 'RAMESH' })
  const [s] = computeBook({ ...d, anchor: fromStart(d.rows) })
  assert.deepEqual(s.lines.map(l => l.type), ['NAME', 'ITEM', 'ITEM', 'TOTAL'])
  assert.equal(s.lines[0].label, 'RAMESH')
})

test('a bill longer than two sheets', () => {
  const b = bill('2026-01-01', 1, Array(60).fill(5))
  const d = setup([b])
  const sheets = computeBook({ ...d, anchor: fromStart(d.rows) })
  checkInvariants(sheets, d.closing)
  assert.equal(sheets.length, 3)
  assert.equal(sheets[1].lines[0].contd, true)
  assert.equal(sheets[2].lines[0].contd, true)
})

test('a continued bill repeats its delivery name at the top of the next sheet', () => {
  const b = bill('2026-01-01', 1, Array(30).fill(10))
  const d = setup([b], [], { e1: 'SITE A' })
  const sheets = computeBook({ ...d, anchor: fromStart(d.rows) })
  checkInvariants(sheets, d.closing)
  const s2 = sheets[1].lines
  assert.equal(s2[0].type, 'NAME')
  assert.equal(s2[0].label, 'SITE A')
  assert.equal(s2[0].contd, true)
  assert.equal(s2[1].type, 'ITEM')
  assert.equal(s2[1].srNo, 23) // sheet 1: name + items 1..22 + running Total
  assert.equal(s2[1].contd, undefined)
  assert.equal(s2[s2.length - 1].balance, 300)
})

test('payment that would land on the last line gets a running Total instead', () => {
  // bill with 22 items: lines 2..24 (22 items + Total) -> next line is slot 25
  const b = bill('2026-01-01', 1, Array(22).fill(10))
  const d = setup([b], [pay('2026-01-02', 'p1', 50)])
  const sheets = computeBook({ ...d, anchor: fromStart(d.rows) })
  checkInvariants(sheets, d.closing)
  const s1 = sheets[0].lines
  assert.equal(s1[22].type, 'TOTAL')
  assert.equal(s1[23].type, 'TOTAL')
  assert.ok(s1[23].running)
  assert.equal(sheets[1].lines[0].type, 'PAYMENT')
  assert.equal(sheets[1].lines[0].contd, undefined)
  assert.equal(sheets[1].closingBalance, 170)
})

test('GST / round off line when items do not add up to the bill total', () => {
  const b = bill('2026-01-01', 1, [100, 100], { total: 236 })
  const d = setup([b])
  const [s] = computeBook({ ...d, anchor: fromStart(d.rows) })
  assert.deepEqual(s.lines.map(l => l.type), ['ITEM', 'ITEM', 'BILL_DIFF', 'TOTAL'])
  assert.equal(s.lines[2].amount, 36)
  assert.equal(s.closingBalance, 236)
})

test('deleted bills, returns, manual debits and quotes', () => {
  const b1 = bill('2026-01-01', 1, [100], { deleted: true })
  const ret = { id: 'r1', bill_number: 2, bill_date: '2026-01-02', type: 'RETURN', grand_total: 40, created_at: '2026-01-02T10:00:00Z' }
  const quote = { id: 'q1', bill_number: 3, bill_date: '2026-01-02', type: 'QUOTATION', grand_total: 999, created_at: '2026-01-02T11:00:00Z' }
  const client = { opening_balance: 0, created_at: '2025-01-01' }
  const estimates = [b1.est, ret, quote]
  const payments = [pay('2026-01-03', 'm1', -25)]
  const st = buildStatement({ client, estimates, payments })
  const [s] = computeBook({ rows: st.rows, itemsById: { e1: b1.items }, anchor: fromStart(st.rows) })
  assert.deepEqual(s.lines.filter(l => l.type !== 'TOTAL').map(l => l.type), ['DELETED_BILL', 'RETURN', 'MANUAL_DEBIT'])
  assert.equal(s.closingBalance, st.closingBalance)
  assert.equal(s.closingBalance, 85)
})

test('Vedaa Interia: 10-line + 14-line bills fill a sheet, next bill starts the next one', () => {
  const kohinoor = bill('2026-02-01', 1101, Array(9).fill(500))   // 9 items + Total = 10
  const b1103 = bill('2026-02-02', 1103, Array(13).fill(300))     // 13 items + Total = 14
  const b1303 = bill('2026-02-05', 1303, Array(4).fill(200))
  const d = setup([kohinoor, b1103, b1303])
  const sheets = computeBook({ ...d, anchor: fromStart(d.rows) })
  checkInvariants(sheets, d.closing)
  assert.equal(sheets[0].full, true)
  assert.equal(sheets[0].lines[23].type, 'TOTAL')
  assert.equal(sheets[0].lines[23].running, undefined) // the bill's own Total, not a running one
  assert.ok(sheets[1].lines.every(l => l.ref !== 'e1103'), '1103 must not repeat on the next sheet')
  assert.equal(sheets[1].lines[0].ref, 'e1303')
  assert.equal(sheets[1].openingBalance, 4500 + 3900)
})

test('starting from a date: old balance = ledger balance before that date', () => {
  const b1 = bill('2026-01-01', 1, [1000])
  const b2 = bill('2026-03-01', 2, [200])
  const d = setup([b1, b2], [pay('2026-02-01', 'p1', 300)])
  const anchor = startAnchor(d.rows, '2026-02-15', 1)
  assert.equal(anchor.closingBalance, 700)
  const sheets = computeBook({ ...d, anchor })
  assert.equal(sheets.length, 1)
  assert.equal(sheets[0].openingBalance, 700)
  assert.equal(sheets[0].sheetNo, 1)
  assert.equal(sheets[0].lines[0].ref, 'e2')
  assert.equal(sheets[0].closingBalance, d.closing)
})

test('empty current sheet after an exactly full sheet', () => {
  const b = bill('2026-01-01', 1, Array(23).fill(1)) // 23 items + Total = 24 lines
  const d = setup([b])
  const sheets = computeBook({ ...d, anchor: fromStart(d.rows) })
  assert.equal(sheets.length, 2)
  assert.equal(sheets[0].full, true)
  assert.equal(sheets[1].lines.length, 0)
  assert.equal(sheets[1].openingBalance, 23)
})

// ---- locking ----
function lockFirstFull(sheets) {
  const s = sheets.find(x => x.full)
  return { sheetNo: s.sheetNo, closingBalance: s.closingBalance, endCursor: JSON.parse(JSON.stringify(s.endCursor)), lines: JSON.parse(JSON.stringify(s.lines)) }
}

test('locked sheet: no change -> continuing gives the same later sheets and no correction', () => {
  const bills = [bill('2026-01-01', 1, Array(9).fill(100)), bill('2026-01-02', 2, Array(9).fill(100)), bill('2026-01-03', 3, Array(15).fill(10))]
  const d = setup(bills)
  const full = computeBook({ ...d, anchor: fromStart(d.rows) })
  const locked = lockFirstFull(full)
  const after = computeBook({ ...d, anchor: locked })
  assert.equal(after[0].sheetNo, 2)
  assert.deepEqual(after[0].lines, full[1].lines)
  assert.ok(!after[0].lines.some(l => l.type === 'CORRECTION'))
})

test('locked sheet: editing an old bill, a back-dated payment and a deletion become corrections', () => {
  const bills = [bill('2026-01-01', 1, Array(9).fill(100)), bill('2026-01-02', 2, Array(9).fill(100)), bill('2026-01-03', 3, Array(15).fill(10))]
  const d0 = setup(bills)
  const locked = lockFirstFull(computeBook({ ...d0, anchor: fromStart(d0.rows) }))
  const lockedCopy = JSON.stringify(locked)

  // 1) edit bill 1 (on the locked sheet): +50 on one item
  const b1 = bill('2026-01-01', 1, [...Array(8).fill(100), 150])
  b1.est.created_at = bills[0].est.created_at
  // 2) back-dated payment before the cursor
  const p = pay('2025-12-31', 'p1', 20)
  const d = setup([b1, bills[1], bills[2]], [p])
  const after = computeBook({ ...d, anchor: locked })
  assert.equal(after[0].lines[0].type, 'CORRECTION')
  assert.equal(after[0].lines[0].amount, 30)
  assert.equal(after[0].lines[1].type, 'TOTAL')
  assert.equal(after[after.length - 1].closingBalance, d.closing)
  assert.equal(JSON.stringify(locked), lockedCopy, 'locked sheet untouched')

  // 3) deleting bill 2 (type DELETED_ESTIMATE keeps its amount, like the ledger) -> no correction
  const b2del = { ...bills[1], est: { ...bills[1].est, type: 'DELETED_ESTIMATE' } }
  const d3 = setup([bills[0], b2del, bills[2]])
  const after3 = computeBook({ ...d3, anchor: locked })
  assert.equal(after3[after3.length - 1].closingBalance, d3.closing)
  // archiving bill 2 removes it from the ledger -> a correction of -700
  const b2arch = { ...bills[1], est: { ...bills[1].est, is_archived: true } }
  const d4 = setup([bills[0], b2arch, bills[2]])
  const after4 = computeBook({ ...d4, anchor: locked })
  assert.equal(after4[0].lines[0].type, 'CORRECTION')
  assert.equal(after4[0].lines[0].amount, -900)
  assert.equal(after4[after4.length - 1].closingBalance, d4.closing)
})

test('locked mid-bill: items added to or removed from the split bill', () => {
  const bills = [bill('2026-01-01', 1, Array(9).fill(100)), bill('2026-01-02', 2, Array(9).fill(100)), bill('2026-01-03', 3, Array(15).fill(10))]
  const d0 = setup(bills)
  const locked = lockFirstFull(computeBook({ ...d0, anchor: fromStart(d0.rows) }))
  assert.equal(locked.endCursor.done, false)
  assert.equal(locked.endCursor.part, 3)

  // items removed so that fewer than `part` remain: the bill's Total must still come
  const short = bill('2026-01-03', 3, [10, 10])
  short.est.created_at = bills[2].est.created_at
  const d = setup([bills[0], bills[1], short])
  const after = computeBook({ ...d, anchor: locked })
  assert.equal(after[0].lines[0].type, 'CORRECTION')
  assert.equal(after[0].lines[0].amount, -10)
  assert.equal(after[0].lines[2].type, 'TOTAL')
  assert.equal(after[after.length - 1].closingBalance, d.closing)

  // items added after the split point
  const long = bill('2026-01-03', 3, Array(20).fill(10))
  long.est.created_at = bills[2].est.created_at
  const dl = setup([bills[0], bills[1], long])
  const afterL = computeBook({ ...dl, anchor: locked })
  assert.ok(!afterL[0].lines.some(l => l.type === 'CORRECTION'))
  assert.equal(afterL[0].lines.filter(l => l.type === 'ITEM').length, 17)
  assert.equal(afterL[afterL.length - 1].closingBalance, dl.closing)
})

test('random accounts: invariants, chain, ledger parity, and locking sheet by sheet', () => {
  let rnd = 12345
  const r = (n) => { rnd = (rnd * 1103515245 + 12345) % 2147483648; return rnd % n }
  for (let run = 0; run < 150; run++) {
    const bills = []
    const pays = []
    const received = {}
    let n = 1
    const count = 1 + r(25)
    for (let k = 0; k < count; k++) {
      const day = `2026-${String(1 + r(12)).padStart(2, '0')}-${String(1 + r(28)).padStart(2, '0')}`
      const what = r(10)
      if (what < 6) {
        const items = Array.from({ length: r(40) }, () => 1 + r(5000) / 10)
        const b = bill(day, n++, items, r(3) === 0 ? { total: round2(items.reduce((s, x) => s + x, 0) + r(300)) } : {})
        if (r(4) === 0) b.est.type = 'DELETED_ESTIMATE'
        if (r(3) === 0) received[b.est.id] = 'P' + k
        bills.push(b)
      } else if (what < 9) pays.push(pay(day, `p${k}`, 1 + r(20000)))
      else pays.push(pay(day, `m${k}`, -(1 + r(500))))
    }
    const d = setup(bills, pays, received, { opening_balance: r(2) ? 0 : r(10000) - 5000, created_at: '2025-06-01' })
    const sheets = computeBook({ ...d, anchor: fromStart(d.rows) })
    checkInvariants(sheets, d.closing)
    sheets.forEach(s => s.lines.forEach(l => assert.ok(Number.isFinite(l.balance))))

    // lock sheets one at a time: the remaining book must stay identical
    let anchor = fromStart(d.rows)
    for (const s of sheets.filter(x => x.full)) {
      anchor = { sheetNo: s.sheetNo, closingBalance: s.closingBalance, endCursor: s.endCursor }
      const rest = computeBook({ ...d, anchor })
      assert.deepEqual(rest, sheets.filter(x => x.sheetNo > s.sheetNo))
    }
  }
})

test('rowLines: quotes give no lines', () => {
  assert.deepEqual(rowLines({ kind: 'QUOTE', ref: 'q', date: '2026-01-01' }), [])
})

test('whole history: rows without a date are still included', () => {
  const b = bill('2026-01-01', 1, [100])
  const d = setup([b], [{ id: 'p0', payment_date: null, amount: 30, payment_mode: 'Cash' }], {}, { opening_balance: 500, created_at: '2025-01-01' })
  const sheets = computeBook({ ...d, anchor: historyStartAnchor(1) })
  assert.equal(sheets[0].openingBalance, 0)
  assert.equal(sheets[0].lines[0].type, 'PAYMENT')
  assert.equal(sheets[sheets.length - 1].closingBalance, d.closing)
  assert.equal(d.closing, 570)
})

test('sales return lists its items with minus amounts', () => {
  const b = bill('2026-01-01', 1, [500, 300])
  const ret = { id: 'r1', bill_number: 2, bill_date: '2026-01-05', type: 'RETURN', grand_total: 210, created_at: '2026-01-05T10:00:00Z' }
  const retItems = [{ id: 'ri1', estimate_id: 'r1', product_name_snapshot: 'ITEM A', quantity: 2, unit_snapshot: 'Nos', rate: 50, amount: 100 },
                    { id: 'ri2', estimate_id: 'r1', product_name_snapshot: 'ITEM B', quantity: 1, unit_snapshot: 'Nos', rate: 100, amount: 100 }]
  const client = { opening_balance: 0, created_at: '2025-01-01' }
  const st = buildStatement({ client, estimates: [b.est, ret], payments: [] })
  const [s] = computeBook({ rows: st.rows, itemsById: { e1: b.items, r1: retItems }, anchor: historyStartAnchor(1) })
  const r = s.lines.filter(l => l.ref === 'r1')
  assert.deepEqual(r.map(l => l.type), ['RETURN_HEAD', 'ITEM', 'ITEM', 'BILL_DIFF', 'TOTAL'])
  assert.deepEqual(r.slice(1, 3).map(l => [l.srNo, l.amount]), [[1, -100], [2, -100]])
  assert.equal(r[3].amount, -10)
  assert.equal(s.closingBalance, 590)
  assert.equal(s.closingBalance, st.closingBalance)
  // a deleted return stays one line
  const del = { ...ret, type: 'DELETED_RETURN' }
  const st2 = buildStatement({ client, estimates: [b.est, del], payments: [] })
  const [s2] = computeBook({ rows: st2.rows, itemsById: { e1: b.items, r1: retItems }, anchor: historyStartAnchor(1) })
  assert.deepEqual(s2.lines.filter(l => l.ref === 'r1').map(l => l.type), ['RETURN', 'TOTAL'])
})

test('only the delivery name would fit: the bill starts on the next sheet', () => {
  // 21 items + Total = 22 lines (slots 2..23); next bill would get only slot 24 before the Total
  const b1 = bill('2026-01-01', 1, Array(21).fill(10))
  const b2 = bill('2026-01-02', 2, [100, 200])
  const d = setup([b1, b2], [], { e2: 'A 1806, KAIROS' })
  const sheets = computeBook({ ...d, anchor: historyStartAnchor(1) })
  checkInvariants(sheets, d.closing)
  assert.equal(sheets[0].lines.length, 22)
  assert.equal(sheets[0].full, true)
  assert.equal(sheets[0].lines[21].type, 'TOTAL')
  assert.equal(sheets[0].lines[21].running, undefined)
  assert.deepEqual(sheets[1].lines.map(l => l.type), ['NAME', 'ITEM', 'ITEM', 'TOTAL'])
  assert.equal(sheets[1].lines[0].contd, undefined)
  assert.equal(sheets[1].openingBalance, 210)
})

test('a payment at line 24 still fits with its Total on line 25', () => {
  const b1 = bill('2026-01-01', 1, Array(21).fill(10))
  const d = setup([b1], [pay('2026-01-02', 'p1', 50)])
  const sheets = computeBook({ ...d, anchor: historyStartAnchor(1) })
  assert.equal(sheets[0].lines.length, 24)
  assert.deepEqual(sheets[0].lines.slice(22).map(l => l.type), ['PAYMENT', 'TOTAL'])
})

test('item names print as saved: no size added, brackets in the name and remarks stay', () => {
  const item = (name, extra = {}) => ({ id: name, product_name_snapshot: name, calculation_type_snapshot: 'SQFT', nos: 1, quantity: 20.25, length_snapshot: 6.75, width_snapshot: 3, rate: 102, amount: 2066, ...extra })
  const row = { kind: 'BILL', ref: 'b1', date: '2026-12-28', debit: 6198, credit: 0 }
  const items = [item('30MM PINE DOOR (AB GRADE) 81 X 36'), item('MDF E3-HDMR 17MM (850)'), item('PLY (8 x 4)', { remark: 'cut' })]
  const lines = rowLines(row, { b1: items }).filter(l => l.type === 'ITEM')
  assert.deepEqual(lines.map(l => l.label), ['30MM PINE DOOR (AB GRADE) 81 X 36', 'MDF E3-HDMR 17MM (850)', 'PLY (8 x 4) - cut'])
  assert.deepEqual(lines.map(l => [l.qty, l.unit, l.rate, l.amount]), Array(3).fill(['1', 'Nos.', 102, 2066]))
})
