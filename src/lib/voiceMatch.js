// Turns what the phone heard into a search that finds a product. The phone knows English, not our
// catalogue, so every guess it offers is compared with the real product names:
//   "1 mm a s a sheet 7:10" → "1 mm asa sheet 710",  "sentry fly 18 mm" → "century ply 18 mm"
import { VOICE_PHONETIC_MAP, normalizeSearchQuery } from './synonyms.js'

const NUMBER_WORDS = {
  zero: 0, one: 1, won: 1, two: 2, to: 2, too: 2, three: 3, four: 4, for: 4, five: 5, six: 6, seven: 7, eight: 8, ate: 8, nine: 9,
  ten: 10, eleven: 11, twelve: 12, thirteen: 13, fourteen: 14, fifteen: 15, sixteen: 16, seventeen: 17, eighteen: 18, nineteen: 19,
  twenty: 20, thirty: 30, forty: 40, fifty: 50, sixty: 60, seventy: 70, eighty: 80, ninety: 90
}
const isNumber = t => /^\d/.test(t)
const tokenize = s => String(s || '').toLowerCase().match(/[a-z]+|\d+(?:[./]\d+)?/g) || []

function distance(a, b, max) {
  if (Math.abs(a.length - b.length) > max) return max + 1
  let row = Array.from({ length: b.length + 1 }, (_, i) => i)
  for (let i = 1; i <= a.length; i++) {
    const next = [i]
    for (let j = 1; j <= b.length; j++) {
      next[j] = Math.min(row[j] + 1, next[j - 1] + 1, row[j - 1] + (a[i - 1] === b[j - 1] ? 0 : 1))
    }
    row = next
  }
  return row[b.length]
}

/** Product names prepared once, so each spoken phrase is compared quickly. */
export function buildVoiceIndex(labels) {
  const vocab = new Set()
  const entries = [...new Set(labels.filter(Boolean))].map(label => {
    const tokens = new Set(tokenize(label))
    tokens.forEach(t => vocab.add(t))
    return { tokens, length: label.length }
  })
  return { entries, vocab, words: [...vocab].filter(t => !isNumber(t) && t.length > 2) }
}

// "seven ten" → 7 10, "twenty five" → 25, "7 hundred 10" → 710
function wordsToNumbers(tokens, vocab) {
  const out = []
  for (const t of tokens) {
    const prev = out[out.length - 1]
    if (t in NUMBER_WORDS && !vocab.has(t)) {
      const n = NUMBER_WORDS[t]
      if (n > 0 && n < 10 && prev?.open) prev.n += n, prev.open = false
      else if (prev?.hundred && n < 100) { prev.n += n; prev.hundred = false; prev.open = n >= 20 }
      else out.push({ n, open: n >= 20 })
    } else if (t === 'hundred' && prev && 'n' in prev && !vocab.has(t)) {
      prev.n *= 100; prev.open = false; prev.hundred = true
    } else if (/^\d+$/.test(t)) {
      if (prev?.hundred && Number(t) < 100) { prev.n += Number(t); prev.hundred = false }
      else out.push({ n: Number(t), text: t })
    } else out.push({ word: t })
  }
  return out.map(x => 'word' in x ? x.word : (x.text !== undefined && Number(x.text) === x.n ? x.text : String(x.n)))
}

// Joins pieces that are one word in the catalogue: "a s a" → asa, "7 10" → 710.
function joinPieces(tokens, vocab) {
  const out = []
  for (let i = 0; i < tokens.length;) {
    let used = 1
    for (let n = Math.min(4, tokens.length - i); n > 1; n--) {
      const part = tokens.slice(i, i + n)
      const numbers = part.every(t => /^\d+$/.test(t))
      const letters = part.every(t => /^[a-z]+$/.test(t))
      if ((numbers || letters) && vocab.has(part.join(''))) { used = n; break }
    }
    out.push(tokens.slice(i, i + used).join(''))
    i += used
  }
  return out
}

function correctWord(word, index) {
  if (index.vocab.has(word) || isNumber(word)) return word
  const known = VOICE_PHONETIC_MAP[word]
  if (known && index.vocab.has(known)) return known
  if (word.length < 4 || index.words.some(w => w.startsWith(word))) return word
  const max = word.length > 6 ? 2 : 1
  let best = word
  let bestD = max + 1
  for (const w of index.words) {
    const d = distance(word, w, max)
    if (d < bestD) { best = w; bestD = d }
  }
  return best
}

function readings(text, index) {
  let s = String(text || '').toLowerCase().replace(/(\d)[:,](?=\d)/g, '$1')
  s = normalizeSearchQuery(s)
  // two-word mishearings first ("my car" → mica)
  for (const [heard, right] of Object.entries(VOICE_PHONETIC_MAP)) {
    if (heard.includes(' ')) s = s.replace(new RegExp(`\\b${heard}\\b`, 'g'), right)
  }
  const plain = wordsToNumbers(tokenize(s), index.vocab)
  const fix = list => list.map(t => correctWord(t, index))
  return [fix(joinPieces(plain, index.vocab)), fix(plain)]
}

const weight = t => isNumber(t) ? 3 : t.length > 2 ? 2 : 1

function bestEntry(tokens, index) {
  let best = { score: 0, matched: [], length: Infinity }
  for (const e of index.entries) {
    let score = 0
    const matched = []
    for (const t of tokens) {
      if (e.tokens.has(t)) { score += weight(t); matched.push(t) }
      else if (!isNumber(t) && t.length > 2 && [...e.tokens].some(x => x.startsWith(t))) { score += weight(t) * 0.8; matched.push(t) }
    }
    if (score > best.score || (score === best.score && score > 0 && e.length < best.length)) best = { score, matched, length: e.length }
  }
  return best
}

/**
 * The search text to use for what was heard. `alternatives`: the phone's guesses, best first.
 * Words that fit no product are left out, so one wrong word does not empty the list.
 * When less than half of it fits any product, the first guess is returned as heard.
 */
export function bestVoiceQuery(alternatives, index) {
  const heard = (alternatives || []).map(a => String(a || '').trim()).filter(Boolean)
  if (!heard.length) return ''
  let best = null
  for (const text of heard) {
    for (const tokens of readings(text, index)) {
      const total = tokens.reduce((s, t) => s + weight(t), 0)
      if (!total) continue
      const m = bestEntry(tokens, index)
      const ratio = m.score / total
      if (!best || ratio > best.ratio + 1e-9) best = { ratio, matched: m.matched }
    }
  }
  return best && best.ratio >= 0.5 ? best.matched.join(' ') : heard[0].toLowerCase()
}
