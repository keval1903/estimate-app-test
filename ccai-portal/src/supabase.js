import { createClient } from '@supabase/supabase-js'

export const supabase = createClient(import.meta.env.VITE_SUPABASE_URL, import.meta.env.VITE_SUPABASE_ANON_KEY, {
  auth: { storageKey: 'ccai-portal-auth' },
})

// Usernames become hidden e-mail addresses (same rule as the ccai-portal-account function).
export const emailFor = username => `${String(username || '').trim().toLowerCase()}@ccaiportal.local`

// Sign out only this device, so other phones of the same client stay signed in.
export const signOut = () => supabase.auth.signOut({ scope: 'local' })

export const friendlyAuthError = msg => {
  if (/invalid login credentials/i.test(msg)) return 'Wrong username or password.'
  if (/banned/i.test(msg)) return 'This login is switched off. Please contact us.'
  if (/rate limit|too many/i.test(msg)) return 'Too many tries. Please wait a few minutes and try again.'
  if (/fetch|network/i.test(msg)) return 'No internet connection. Please try again.'
  return msg
}

export const fmtDate = d => {
  if (!d) return ''
  const [y, m, day] = String(d).slice(0, 10).split('-')
  return y && m && day ? `${day}/${m}/${y}` : String(d)
}

export const fmtQty = n => {
  const v = Number(n) || 0
  return Number.isInteger(v) ? String(v) : v.toFixed(2).replace(/\.?0+$/, '')
}

// Same as formatBillNumber in the estimate app: 2612005 -> 05/1226.
export const fmtBill = num => {
  if (!num) return num
  const str = String(num)
  if (str.length < 7) return str
  const seq = parseInt(str.slice(4), 10)
  return `${seq < 10 ? `0${seq}` : seq}/${str.slice(2, 4)}${str.slice(0, 2)}`
}
