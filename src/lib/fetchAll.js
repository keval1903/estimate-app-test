// Supabase returns at most 1000 rows per request and gives no error when there are more.

/**
 * Every row of a query, read 1000 at a time. An error is thrown, never a partial list.
 * `build` must return a fresh query each time, ordered by something unique (end with `id`),
 * otherwise rows can be skipped or repeated between parts.
 */
export async function fetchAll(build) {
  const out = []
  for (let from = 0; ; from += 1000) {
    const { data, error } = await build().range(from, from + 999)
    if (error) throw error
    out.push(...(data || []))
    if (!data || data.length < 1000) return out
  }
}

/** A list in pieces, for `.in(...)` filters: a very long list makes the request too big. */
export function chunks(list, size = 100) {
  const out = []
  for (let i = 0; i < list.length; i += size) out.push(list.slice(i, i + size))
  return out
}
