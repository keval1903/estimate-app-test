import test from 'node:test'
import assert from 'node:assert/strict'
import { itemIsGst, billGstAmount, gstBalance, splitBalance, paymentGstPart, paymentKind } from '../src/lib/gstSplit.js'
import { buildStatement } from '../src/lib/statementCalc.js'
import { computeBook, historyStartAnchor, rowGst } from '../src/lib/ledgerBook.js'

const item = (amount, gst) => ({ amount, gst_included: gst })
const near = (a, b) => Math.abs(a - b) < 0.005
const split = (d) => splitBalance(buildStatement(d).closingBalance, gstBalance(d).gst)

test('agreed sample: Normal 3,49,660 + GST 1,74,273 = 5,23,933', () => {
  const d = {
    client: { opening_balance: 605098, opening_balance_gst: 205098, created_at: '2026-12-01' },
    estimates: [{ id: 'b', bill_number: 1, bill_date: '2026-12-26', type: 'ESTIMATE', grand_total: 28835 }],
    itemsById: { b: [item(9360, null), item(19175, true), item(300, null)] },
    payments: [
      { id: 'p1', payment_date: '2026-12-26', amount: 50000, gst_amount: 50000 },
      { id: 'p2', payment_date: '2026-12-26', amount: 60000, gst_amount: 0 }
    ]
  }
  assert.equal(buildStatement(d).closingBalance, 523933)
  assert.deepEqual(split(d), { gst: 174273, normal: 349660 })
})

test('only a real tick counts as GST', () => {
  assert.deepEqual([true, false, null, undefined, 'true', 1].map(v => itemIsGst({ gst_included: v })), [true, false, false, false, false, false])
  assert.equal(billGstAmount([item('10.10', true), item(20.2, true), item(5, false)]), 30.3)
  assert.equal(billGstAmount(), 0)
})

test('client without GST: everything is Normal and hasGst is false', () => {
  const d = {
    client: { opening_balance: 100 }, estimates: [{ id: 'b', type: 'ESTIMATE', grand_total: 500 }],
    itemsById: { b: [item(500, null)] }, payments: [{ id: 'p', amount: 50 }]
  }
  assert.deepEqual(gstBalance(d), { gst: 0, hasGst: false })
  assert.deepEqual(split(d), { gst: 0, normal: 550 })
})

test('returns are taken off, deleted bills still count, quotations and archived rows do not', () => {
  const itemsById = { a: [item(1000, true)], r: [item(200, true)], d: [item(300, true)], x: [item(50, true)], q: [item(9999, true)], z: [item(7000, true)] }
  const estimates = [
    { id: 'a', type: 'ESTIMATE' }, { id: 'r', type: 'RETURN' }, { id: 'd', type: 'DELETED_ESTIMATE' },
    { id: 'x', type: 'DELETED_RETURN' }, { id: 'q', type: 'QUOTATION' }, { id: 'z', type: 'ESTIMATE', is_archived: true }
  ]
  const payments = [{ amount: 400, gst_amount: 400, is_archived: true }]
  assert.deepEqual(gstBalance({ estimates, itemsById, payments }), { gst: 1050, hasGst: true })
})

test('a quotation alone does not make a GST client', () => {
  assert.equal(gstBalance({ estimates: [{ id: 'q', type: 'QUOTATION' }], itemsById: { q: [item(10, true)] } }).hasGst, false)
})

test('removing the tick while editing moves the amount back to Normal', () => {
  const estimates = [{ id: 'b', type: 'ESTIMATE' }]
  assert.equal(gstBalance({ estimates, itemsById: { b: [item(100, true), item(40, true)] } }).gst, 140)
  assert.equal(gstBalance({ estimates, itemsById: { b: [item(100, true), item(40, null)] } }).gst, 100)
})

test('overpaid side shows as an advance and is not moved to the other side', () => {
  assert.deepEqual(splitBalance(80000, 100000), { gst: 100000, normal: -20000 })
  assert.deepEqual(splitBalance(0, 5000), { gst: 5000, normal: -5000 })
})

test('payment choice: Normal, GST, Split and mistakes', () => {
  assert.equal(paymentGstPart('NORMAL', 500).gstAmount, 0)
  assert.equal(paymentGstPart('GST', '500').gstAmount, 500)
  assert.equal(paymentGstPart('SPLIT', 50000, 30000).gstAmount, 30000)
  assert.equal(paymentGstPart('SPLIT', -500, 200).gstAmount, -200) // manual debit
  assert.equal(paymentGstPart('GST', -500).gstAmount, -500)
  for (const args of [[undefined, 500], ['', 500], ['GST', 0], ['GST', ''], ['SPLIT', 500, ''], ['SPLIT', 500, 0], ['SPLIT', 500, 500], ['SPLIT', 500, 600], ['SPLIT', 500, -5]]) {
    const r = paymentGstPart(...args)
    assert.equal(r.gstAmount, null)
    assert.ok(r.error, JSON.stringify(args))
  }
})

test('carry forward keeps both sides when the GST part is carried too', () => {
  const before = {
    client: { opening_balance: 1000, opening_balance_gst: 200 }, estimates: [{ id: 'b', type: 'ESTIMATE', grand_total: 900 }],
    itemsById: { b: [item(600, true), item(300, null)] }, payments: [{ amount: 500, gst_amount: 100 }]
  }
  const s = split(before)
  const after = {
    client: { opening_balance: s.gst + s.normal, opening_balance_gst: s.gst },
    estimates: before.estimates.map(e => ({ ...e, is_archived: true })), itemsById: before.itemsById,
    payments: before.payments.map(p => ({ ...p, is_archived: true }))
  }
  assert.deepEqual(split(after), s)
})

test('2,000 random clients: Normal and GST, each summed on its own, equal the ledger balance', () => {
  let seed = 7
  const r = () => (seed = (seed * 1664525 + 1013904223) % 4294967296) / 4294967296
  const pick = a => a[Math.floor(r() * a.length)]
  const paise = max => Math.round(r() * max * 100) / 100
  for (let n = 0; n < 2000; n++) {
    const openN = pick([0, paise(9000), -paise(500)]), openG = pick([0, paise(9000)])
    const d = { client: { opening_balance: openN + openG, opening_balance_gst: openG, created_at: '2026-01-01' }, estimates: [], itemsById: {}, payments: [] }
    let normal = openN
    for (let k = 0; k < Math.floor(r() * 7); k++) {
      const type = pick(['ESTIMATE', 'ESTIMATE', 'DELETED_ESTIMATE', 'RETURN', 'DELETED_RETURN', 'QUOTATION'])
      const items = Array.from({ length: 1 + Math.floor(r() * 5) }, () => item(paise(5000), pick([true, false, null])))
      const is_archived = r() < 0.15
      d.estimates.push({ id: 'e' + k, bill_number: k, bill_date: '2026-02-01', type, is_archived, grand_total: items.reduce((s, i) => s + i.amount, 0) })
      d.itemsById['e' + k] = items
      const sign = type === 'QUOTATION' || is_archived ? 0 : type.includes('RETURN') ? -1 : 1
      normal += sign * items.filter(i => i.gst_included !== true).reduce((s, i) => s + i.amount, 0)
    }
    for (let k = 0; k < Math.floor(r() * 6); k++) {
      const amount = pick([1, 1, 1, -1]) * (1 + paise(4000)), is_archived = r() < 0.15
      const { gstAmount } = paymentGstPart(pick(['NORMAL', 'GST', 'SPLIT']), amount, Math.abs(amount) / 2)
      d.payments.push({ id: 'p' + k, payment_date: '2026-02-02', amount, gst_amount: gstAmount, is_archived })
      if (!is_archived) normal -= amount - gstAmount
    }
    const s = split(d), total = buildStatement(d).closingBalance
    assert.ok(near(s.normal + s.gst, total), `adds up #${n}`)
    assert.ok(near(s.normal, normal), `normal #${n}: ${s.normal} vs ${normal}`)
  }
})

test('a saved payment opens with the choice that was made', () => {
  assert.equal(paymentKind({ amount: 500, gst_amount: null }), 'NORMAL')
  assert.equal(paymentKind({ amount: '500.00', gst_amount: '500.00' }), 'GST')
  assert.equal(paymentKind({ amount: 500, gst_amount: 200 }), 'SPLIT')
  assert.equal(paymentKind({ amount: -500, gst_amount: -500 }), 'GST')
})

test('statement sheets: running GST side matches the split at the end of every sheet', () => {
  let seed = 11
  const r = () => (seed = (seed * 1664525 + 1013904223) % 4294967296) / 4294967296
  const pick = a => a[Math.floor(r() * a.length)]
  for (let n = 0; n < 300; n++) {
    const opG = pick([0, 0, 500]), d = { client: { opening_balance: pick([0, 1000]), opening_balance_gst: opG, created_at: '2026-01-01' }, estimates: [], itemsById: {}, payments: [] }
    const anyGst = r() < 0.7
    for (let k = 0; k < 12; k++) {
      const type = pick(['ESTIMATE', 'ESTIMATE', 'ESTIMATE', 'DELETED_ESTIMATE', 'RETURN', 'DELETED_RETURN'])
      const items = Array.from({ length: 1 + Math.floor(r() * 9) }, (_, i) => ({ id: `${k}-${i}`, product_name_snapshot: 'X', quantity: 1, rate: 1, amount: 10 + Math.floor(r() * 900), gst_included: anyGst && r() < 0.4 }))
      d.itemsById['e' + k] = items
      d.estimates.push({ id: 'e' + k, bill_number: k + 1, bill_date: `2026-02-${String(1 + k).padStart(2, '0')}`, type, grand_total: items.reduce((s, i) => s + i.amount, 0) + pick([0, 0, 18]) })
      const amount = pick([1, 1, -1]) * (5 + Math.floor(r() * 500))
      d.payments.push({ id: 'p' + k, payment_date: `2026-02-${String(1 + k).padStart(2, '0')}`, amount, gst_amount: anyGst ? pick([null, amount, Math.sign(amount) * 2]) : null })
    }
    const st = buildStatement(d), sheets = computeBook({ rows: st.rows, itemsById: d.itemsById, anchor: historyStartAnchor(1) })
    const last = sheets[sheets.length - 1], g = gstBalance(d)
    assert.ok(near(last.closingBalance, st.closingBalance))
    assert.ok(near(last.closingGst, g.gst), `#${n} ${last.closingGst} vs ${g.gst}`)
    assert.ok(near(st.rows.reduce((s, x) => s + rowGst(x, d.itemsById), 0), g.gst))
    if (!g.hasGst) assert.ok(sheets.every(s => !s.hasGst && s.closingGst === 0))
    // Same lines on every sheet with and without the GST information.
    const plain = computeBook({ rows: buildStatement({ ...d, client: { ...d.client, opening_balance_gst: null }, payments: d.payments.map(p => ({ ...p, gst_amount: null })) }).rows, itemsById: Object.fromEntries(Object.entries(d.itemsById).map(([k, v]) => [k, v.map(i => ({ ...i, gst_included: null }))])), anchor: historyStartAnchor(1) })
    if (d.client.opening_balance || !opG) assert.deepEqual(sheets.map(s => s.lines.map(l => [l.type, l.balance])), plain.map(s => s.lines.map(l => [l.type, l.balance])))
    // Each sheet: GST side = everything up to its last line.
    let run = 0
    for (const s of sheets) { for (const l of s.lines) run += l.repeated ? 0 : (l.gst || 0); assert.ok(near(run, s.closingGst)) }
  }
})
