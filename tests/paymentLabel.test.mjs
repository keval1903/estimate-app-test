import test from 'node:test'
import assert from 'node:assert/strict'
import { paymentLabel, paymentLabelParts } from '../src/lib/paymentLabel.js'

test('payment remark shows after the mode and reference', () => {
  assert.equal(paymentLabel({ paymentMode: 'Cash', reference: '', description: '2nd floor advance' }), 'Cash · 2nd floor advance')
  assert.equal(paymentLabel({ paymentMode: 'UPI', reference: '4471', description: ' By  Ramesh ' }), 'UPI · 4471 · By Ramesh')
})

test('no remark, or only the default text: same label as before', () => {
  for (const description of ['', null, 'Payment Received', 'payment received ', 'CASH']) {
    assert.equal(paymentLabel({ paymentMode: 'Cash', reference: '', description }), 'Cash')
  }
  assert.equal(paymentLabel({ paymentMode: '', reference: '', description: '' }), 'Payment')
  assert.equal(paymentLabel({ paymentMode: '', reference: '9', description: 'Payment Received' }), 'Payment Received · 9')
})

test('only the payment method is separated for colour, the text stays the same', () => {
  const p = { paymentMode: 'UPI', reference: '4471', description: 'By Ramesh' }
  assert.deepEqual(paymentLabelParts(p), { method: 'UPI', rest: ' · 4471 · By Ramesh' })
  assert.deepEqual(paymentLabelParts({ paymentMode: 'Adjustment', description: 'Rate' }), { method: '', rest: 'Adjustment · Rate' })
  assert.deepEqual(paymentLabelParts({ paymentMode: '', description: 'Payment Received' }), { method: '', rest: 'Payment Received' })
})
