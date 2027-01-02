import { test } from 'node:test'
import assert from 'node:assert/strict'
import { describeChanges, actionLabel, itemQty } from '../src/lib/estimateHistory.js'

const item = (o = {}) => ({ product_name_snapshot: 'PLY 18MM 8X4', calculation_type_snapshot: 'QUANTITY', quantity: 10, unit_snapshot: 'Nos.', rate: 85, amount: 850, discount_percent: 0, remark: null, ...o })
const bill = (o = {}) => ({ type: 'ESTIMATE', bill_number: 2612005, bill_date: '02-01-2027', client_name: 'KEVAL', site_name: 'HOME', grand_total: 850, items: [item()], ...o })

test('no change gives no lines', () => {
  assert.deepEqual(describeChanges(bill(), bill()), [])
})

test('header change, with formatted values', () => {
  assert.deepEqual(describeChanges(bill(), bill({ site_name: 'BUNGALOW' })), ['Site: HOME → BUNGALOW'])
  assert.deepEqual(describeChanges(bill({ type: 'QUOTATION' }), bill()), ['Type: Quotation → Estimate'])
})

test('item qty and rate change, total last', () => {
  const lines = describeChanges(bill(), bill({ grand_total: 1080, items: [item({ quantity: 12, rate: 90, amount: 1080 })] }))
  assert.deepEqual(lines, ['PLY 18MM 8X4: qty 10 → 12, rate ₹85.00 → ₹90.00', 'Total: ₹850.00 → ₹1,080.00'])
})

test('added and removed items', () => {
  const ch = item({ product_name_snapshot: 'DRAWER CHANNEL 18', quantity: 4, rate: 120, amount: 480 })
  assert.deepEqual(describeChanges(bill(), bill({ items: [item(), ch] })), ['Added: DRAWER CHANNEL 18 — 4 Nos. @ ₹120.00'])
  assert.deepEqual(describeChanges(bill({ items: [item(), ch] }), bill()), ['Removed: DRAWER CHANNEL 18 — 4 Nos. @ ₹120.00'])
})

test('piece items use nos and size', () => {
  const sheet = item({ product_name_snapshot: 'ACRYLIC', calculation_type_snapshot: 'SQFT', nos: 2, quantity: 64, length_snapshot: 8, width_snapshot: 4 })
  assert.equal(itemQty(sheet), '2 Nos. (8×4)')
  assert.deepEqual(describeChanges(bill({ items: [sheet] }), bill({ items: [{ ...sheet, nos: 3, quantity: 96 }] })), ['ACRYLIC: qty 2 → 3'])
})

test('same product twice is paired in order', () => {
  const a = [item(), item({ quantity: 5, amount: 425 })]
  const b = [item(), item({ quantity: 6, amount: 510 })]
  assert.deepEqual(describeChanges(bill({ items: a }), bill({ items: b })), ['PLY 18MM 8X4: qty 5 → 6'])
})

test('action labels', () => {
  assert.equal(actionLabel({ action: 'CREATED', snapshot: { type: 'QUOTATION' } }), 'Created as quotation')
  assert.equal(actionLabel({ action: 'SIGNED', note: 'RAMESH' }), 'Signed by RAMESH')
})
