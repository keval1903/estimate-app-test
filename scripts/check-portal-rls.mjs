// Security check (read-only): what can a logged-in user who is NOT staff read?
//
// Signs in with a test login (not in user_roles) using the public anon key, then tries to
// read every table and the selection_images storage bucket. Changes nothing.
//
// Setup (once):
//   1. Supabase → Authentication → Users → Add user (e.g. portal-test@ccaiportal.local).
//      Do NOT add it in User Management.
//   2. Create scripts/.portal-test.env (ignored by git) with two lines:
//        PORTAL_TEST_EMAIL=portal-test@ccaiportal.local
//        PORTAL_TEST_PASSWORD=...
// Run:  node scripts/check-portal-rls.mjs
//
// Every table should show "blocked" or "0 rows". Anything with rows is readable by
// non-staff logins (Code Finder customers today, CCAI portal clients later).
import { readFileSync, existsSync } from 'node:fs'
import { fileURLToPath } from 'node:url'
import { dirname, join } from 'node:path'
import { createClient } from '@supabase/supabase-js'

const here = dirname(fileURLToPath(import.meta.url))
function readEnv(file) {
  if (!existsSync(file)) return {}
  const out = {}
  for (const line of readFileSync(file, 'utf8').split(/\r?\n/)) {
    const m = line.match(/^\s*([A-Z0-9_]+)\s*=\s*(.*?)\s*$/)
    if (m) out[m[1]] = m[2].replace(/^["']|["']$/g, '')
  }
  return out
}

const appEnv = readEnv(join(here, '..', '.env'))
const testEnv = readEnv(join(here, '.portal-test.env'))
const url = appEnv.VITE_SUPABASE_URL
const anonKey = appEnv.VITE_SUPABASE_ANON_KEY
const email = testEnv.PORTAL_TEST_EMAIL
const password = testEnv.PORTAL_TEST_PASSWORD

if (!url || !anonKey) { console.error('Missing VITE_SUPABASE_URL / VITE_SUPABASE_ANON_KEY in .env'); process.exit(1) }
if (!email || !password) { console.error('Missing PORTAL_TEST_EMAIL / PORTAL_TEST_PASSWORD in scripts/.portal-test.env'); process.exit(1) }

const TABLES = [
  'estimates', 'estimate_items', 'clients', 'payments', 'client_purchases', 'client_sites',
  'client_categories', 'ledger_book_sheets', 'stock_history', 'products', 'sites',
  'selection_sheets', 'catalogue', 'catalogue_items', 'user_roles',
  'laminea_product_codes', 'laminea_code_groups', 'laminea_code_audit', 'laminea_rate_limits',
  'code_finder_users', 'code_finder_enquiries', 'code_finder_enquiry_items', 'code_finder_enquiry_reads',
  'code_finder_messages', 'code_finder_message_reads', 'code_finder_proposals', 'code_finder_proposal_items',
  'code_finder_rate_limits', 'notification_outbox', 'push_subscriptions', 'push_delivery_log'
]

const supabase = createClient(url, anonKey, { auth: { persistSession: false, autoRefreshToken: false } })

const { data: login, error: loginErr } = await supabase.auth.signInWithPassword({ email, password })
if (loginErr) { console.error('Login failed:', loginErr.message); process.exit(1) }
console.log(`Signed in as ${login.user.email} (not staff)\n`)

const open = []
for (const t of TABLES) {
  const { count, error } = await supabase.from(t).select('*', { count: 'exact', head: true })
  let verdict
  if (error) verdict = `blocked (${error.code || ''} ${error.message})`.trim()
  else if (!count) verdict = '0 rows (ok)'
  else { verdict = `READABLE: ${count} rows`; open.push(t) }
  console.log(`${t.padEnd(28)} ${verdict}`)
}

const { data: files, error: stErr } = await supabase.storage.from('selection_images').list('', { limit: 5 })
const stVerdict = stErr ? `blocked (${stErr.message})` : files?.length ? `READABLE: lists files` : '0 files listed (ok)'
if (!stErr && files?.length) open.push('storage: selection_images')
console.log(`${'storage: selection_images'.padEnd(28)} ${stVerdict}`)

await supabase.auth.signOut()
console.log(open.length
  ? `\n${open.length} readable by non-staff: ${open.join(', ')}`
  : '\nNothing readable by non-staff logins.')
