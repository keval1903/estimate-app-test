import test from 'node:test'
import assert from 'node:assert/strict'
import { buildVoiceIndex, bestVoiceQuery, closestMatches } from '../src/lib/voiceMatch.js'

const index = buildVoiceIndex(['1 MM ASA SHEET GLOSSY (S) 710', '1 MM ASA SHEET MATT 712', '0.8 MM MICA 1103 SF', 'CENTURY PLY 18 MM 8 X 4', 'CENTURY PLY 12 MM 8 X 4',
  'FEVICOL SH 5 KG', 'Fevikwik 463 125g', 'Short arm hinges', 'Butterfly hinges', 'PVC LIPING 22 X 0.5', 'LOUVERS 25', 'PLY 1/2 INCH', 'FOR LIFE BOARD'])
const q = (...heard) => bestVoiceQuery(heard, index)

test('names and codes the phone writes differently', () => {
  assert.equal(q('1 mm a s a sheet 7:10'), '1 mm asa sheet 710')
  assert.equal(q('one mm asa sheet seven ten'), '1 mm asa sheet 710')
  assert.equal(q('asa sheet seven hundred twelve'), 'asa sheet 712')
  assert.equal(q('mica 11 03'), 'mica 1103')
  assert.equal(q('1mm ASA sheet glossy 710'), '1 mm asa sheet glossy 710')
})
test('misheard words are corrected from the catalogue', () => {
  assert.equal(q('sentry fly 18 mm'), 'century ply 18 mm')
  assert.equal(q('century ply 18 mm 8 by 4'), 'century ply 18 mm 8 x 4')
  assert.equal(q('butter fly hinge'), 'butterfly hinge')
  assert.equal(q('fevicole 5 kg'), 'fevicol 5 kg')
  assert.equal(q('louver twenty five'), 'louver 25')
  assert.equal(q('half inch ply'), '1/2 inch ply')
})
test('extra words do not empty the list, and a better later guess wins', () => {
  assert.equal(q('please short arm hinges'), 'short arm hinges')
  assert.equal(q('shut down hinges', 'short arm hinges'), 'short arm hinges')
})
test('a real product word is never replaced', () => assert.equal(q('for life board'), 'for life board'))
test('unknown product stays as heard; nothing heard is empty', () => {
  assert.equal(q('Granite Slab Black'), 'granite slab black')
  assert.equal(q(), '')
})

test('sound-alike words, joined or split', () => {
  assert.equal(q('fevi call 5 kg'), 'fevicol 5 kg')
  assert.equal(q('fevi quick 463'), 'fevikwik 463')
  assert.equal(q('fever call 5 kg'), 'fevicol 5 kg')
  assert.equal(q('luvers 25'), 'louvers 25')
  assert.equal(q('senchuri ply 12 mm'), 'century ply 12 mm')
  assert.equal(q('shot aam hinjes'), 'short hinges') // very short misheard words are left out
})
test('nothing found: closest products, best first; nonsense gives nothing', () => {
  const all = ['CENTURY PLY 18 MM', 'BUTTERFLY HINGES', 'FEVICOL SH 5 KG', 'MICA 1103 SF', 'MICA 1108 SF']
  const c = s => closestMatches(all, s, x => x)
  assert.equal(c('buterflai hinj')[0], 'BUTTERFLY HINGES')
  assert.equal(c('phevikol ssh')[0], 'FEVICOL SH 5 KG')
  assert.ok(c('maika 1105').includes('MICA 1103 SF'))
  assert.deepEqual(c('zzz qqq www'), [])
  assert.deepEqual(c(''), [])
})
