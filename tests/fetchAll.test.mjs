import test from 'node:test'
import assert from 'node:assert/strict'
import { fetchAll, chunks } from '../src/lib/fetchAll.js'

const table = n => () => ({ range: async (a, b) => ({ data: Array.from({ length: n }, (_, i) => i).slice(a, Math.min(b + 1, a + 1000)), error: null }) })

test('every row is read, also at exact multiples of 1000', async () => {
  for (const n of [0, 1, 999, 1000, 1001, 2000, 3456]) assert.equal((await fetchAll(table(n))).length, n)
})
test('an error in a later part is thrown, never a partial list', async () => {
  const build = () => ({ range: async a => a ? { data: null, error: new Error('offline') } : { data: Array(1000).fill(1), error: null } })
  await assert.rejects(fetchAll(build), /offline/)
})
test('chunks keep every id once', () => {
  const ids = Array.from({ length: 250 }, (_, i) => i)
  assert.deepEqual(chunks(ids).map(c => c.length), [100, 100, 50])
  assert.deepEqual(chunks(ids).flat(), ids)
  assert.deepEqual(chunks([]), [])
})
