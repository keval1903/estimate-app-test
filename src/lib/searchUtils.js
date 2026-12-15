export function isFuzzyMatch(search, target) {
  if (!search) return true;
  if (!target) return false;
  search = search.toLowerCase();
  target = target.toLowerCase();
  
  let i = 0;
  for (let j = 0; j < target.length && i < search.length; j++) {
    if (search[i] === target[j]) {
      i++;
    }
  }
  return i === search.length;
}

const tokenize = s => s.split(/[^a-z0-9.]+/).filter(Boolean)

// How well `text` matches `query`. Higher is better.
// exact > starts-with > whole phrase > whole-word terms > word-prefix terms > partial terms
export function matchScore(query, text) {
  const q = (query || '').trim().toLowerCase()
  const label = (text || '').toLowerCase()
  if (!q || !label) return 0
  const compactQ = q.replace(/\s+/g, '')
  const tokens = tokenize(label)
  let score = 0
  if (label === q || label.replace(/\s+/g, '') === compactQ) score += 10000
  else if (label.startsWith(q)) score += 2000
  const at = label.indexOf(q)
  if (at !== -1) {
    const after = label[at + q.length]
    score += (after === undefined || !/[a-z0-9]/.test(after)) ? 1000 : 300
  }
  for (const t of tokenize(q)) {
    if (tokens.includes(t)) score += 100
    else if (tokens.some(tok => tok.startsWith(t))) score += 30
    else if (label.includes(t)) score += 5
  }
  return score
}

// Sort already-filtered `items` so the best matches for `query` come first.
// `getText` returns the text (or array of texts) to rank on; the best one counts.
// Ties keep shorter text first, then original order. Returns items unchanged when query is empty.
export function rankByMatch(items, query, getText) {
  if (!query || !query.trim()) return items
  const textOf = item => {
    const t = getText(item)
    return Array.isArray(t) ? t.filter(Boolean).map(String) : [String(t ?? '')]
  }
  return items
    .map((item, i) => {
      const texts = textOf(item)
      const score = Math.max(0, ...texts.map(t => matchScore(query, t)))
      const len = Math.min(...texts.map(t => t.length), Infinity)
      return { item, i, score, len }
    })
    .sort((a, b) => b.score - a.score || a.len - b.len || a.i - b.i)
    .map(x => x.item)
}
