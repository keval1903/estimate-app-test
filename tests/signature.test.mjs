import test from 'node:test'
import assert from 'node:assert/strict'
import { itemsSnapshot, changedSinceSigned, signedNameText, inkLength, signatureTableMissing } from '../src/lib/signature.js'

const items = [
  { id: 1, product_name_snapshot: 'Lam 1', quantity: '32.00', nos: 1, unit_snapshot: 'Sq.ft', rate: 50 },
  { id: 2, alternative_code_snapshot: 'np-7', product_name_snapshot: 'Ply', quantity: 2, nos: null, unit_snapshot: 'Nos.', rate: 900 }
]
const snap = JSON.parse(JSON.stringify(itemsSnapshot(items)))

test('changed after signing: only products and quantities count', () => {
  assert.equal(changedSinceSigned(snap, items), false)
  assert.equal(changedSinceSigned(snap, [...items].reverse().map(i => ({ ...i, id: i.id + 9, rate: 1 }))), false)
  assert.equal(changedSinceSigned(snap, [{ ...items[0], quantity: 33 }, items[1]]), true)
  assert.equal(changedSinceSigned(snap, [items[0]]), true)
  assert.equal(changedSinceSigned(snap, [...items, items[0]]), true)
})

test('name line shows one name when both are the same', () => {
  assert.equal(signedNameText('LEGACY AQUA 1103', 'MAHAVEER'), 'LEGACY AQUA 1103 · MAHAVEER')
  assert.equal(signedNameText('MAHAVEER', 'Mahaveer '), 'MAHAVEER')
  assert.equal(signedNameText('MAHAVEER', undefined), 'MAHAVEER')
})

test('empty box and a dot are not a signature', () => {
  assert.equal(inkLength([]), 0)
  assert.equal(inkLength([[{ x: 5, y: 5 }]]), 0)
  assert.equal(inkLength([[{ x: 0, y: 0 }, { x: 30, y: 40 }]]), 50)
})

test('missing table is recognised, other errors are not', () => {
  assert.equal(signatureTableMissing({ code: 'PGRST205' }), true)
  assert.equal(signatureTableMissing({ code: '42501', message: 'permission denied for table estimate_signatures' }), false)
})
