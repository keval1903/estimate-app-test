// Checks the CCAI portal functions (31_ccai_portal_api.sql). Read-only, except that it marks
// the test portal login's password as changed (so the data functions answer); reset that
// login's password from the Client Portal page afterwards to bring the forced change back.
//
// scripts/.portal-test.env (ignored by git):
//   PORTAL_TEST_EMAIL=portal-test@ccaiportal.local      a login that is NOT a portal client
//   PORTAL_TEST_PASSWORD=...
//   PORTAL_CLIENT_USERNAME=keval                         a real portal login (username only)
//   PORTAL_CLIENT_PASSWORD=...                           its current password
// Run: node scripts/check-portal-api.mjs
import { readFileSync, existsSync } from 'node:fs'
import { fileURLToPath } from 'node:url'
import { dirname, join } from 'node:path'
import { createClient } from '@supabase/supabase-js'

const here = dirname(fileURLToPath(import.meta.url))
const readEnv = f => existsSync(f) ? Object.fromEntries(readFileSync(f, 'utf8').split(/\r?\n/)
  .map(l => l.match(/^\s*([A-Z0-9_]+)\s*=\s*(.*?)\s*$/)).filter(Boolean).map(m => [m[1], m[2].replace(/^["']|["']$/g, '')])) : {}
const app = readEnv(join(here, '..', '.env'))
const t = readEnv(join(here, '.portal-test.env'))
// A bare username in PORTAL_TEST_EMAIL means a portal login was put there: use it for part B.
if (t.PORTAL_TEST_EMAIL && !t.PORTAL_TEST_EMAIL.includes('@') && !t.PORTAL_CLIENT_USERNAME) {
  t.PORTAL_CLIENT_USERNAME = t.PORTAL_TEST_EMAIL; t.PORTAL_CLIENT_PASSWORD = t.PORTAL_TEST_PASSWORD
  delete t.PORTAL_TEST_EMAIL
}
const mk = () => createClient(app.VITE_SUPABASE_URL, app.VITE_SUPABASE_ANON_KEY, { auth: { persistSession: false, autoRefreshToken: false } })

let failures = 0
const ok = (cond, msg) => { console.log(`${cond ? 'PASS' : 'FAIL'}  ${msg}`); if (!cond) failures++ }
const FORBIDDEN = ['rate', 'amount', 'grand_total', 'price', 'discount', 'prepared_by', 'payment', 'balance']
const RANDOM_SITE = '00000000-0000-4000-8000-000000000000'

// ---- A. A login that is not a portal client gets nothing ----
if (!t.PORTAL_TEST_EMAIL) console.log('(skip A: no non-portal test login in scripts/.portal-test.env)')
else {
  const s = mk()
  const { error } = await s.auth.signInWithPassword({ email: t.PORTAL_TEST_EMAIL, password: t.PORTAL_TEST_PASSWORD })
  if (error) { console.error('Test login failed:', error.message); process.exit(1) }
  const me = await s.rpc('ccai_portal_me')
  ok(!me.error && me.data === null, 'non-portal login: ccai_portal_me() is empty')
  const sites = await s.rpc('ccai_portal_sites')
  ok(!sites.error && Array.isArray(sites.data) && sites.data.length === 0, 'non-portal login: no sites')
  const lines = await s.rpc('ccai_portal_site_lines', { p_site_id: null })
  ok(!lines.error && lines.data.length === 0, 'non-portal login: no material lines')
  await s.auth.signOut()
}

// ---- B. A real portal client sees only their own material data ----
if (!t.PORTAL_CLIENT_USERNAME || !t.PORTAL_CLIENT_PASSWORD) {
  console.log('\n(skip B: add PORTAL_CLIENT_USERNAME / PORTAL_CLIENT_PASSWORD to scripts/.portal-test.env)')
} else {
  const s = mk()
  const { error } = await s.auth.signInWithPassword({ email: `${t.PORTAL_CLIENT_USERNAME}@ccaiportal.local`, password: t.PORTAL_CLIENT_PASSWORD })
  if (error) { console.error('Portal login failed:', error.message); process.exit(1) }

  const me = await s.rpc('ccai_portal_me')
  ok(!me.error && me.data?.username === t.PORTAL_CLIENT_USERNAME, `portal login: me() = ${me.data?.client_name} (${me.data?.party_code || '-'})`)
  ok(me.data && !Object.keys(me.data).some(k => FORBIDDEN.includes(k)), 'portal login: me() has no money fields')

  if (me.data?.must_change_password) {
    const blocked = await s.rpc('ccai_portal_sites')
    ok(!blocked.error && blocked.data.length === 0, 'before password change: no data')
    await s.rpc('ccai_portal_mark_password_changed')
    console.log('      (marked password as changed for this test)')
  }

  for (const tbl of ['estimates', 'estimate_items', 'clients', 'payments', 'client_sites', 'ccai_portal_users']) {
    const { count, error: e } = await s.from(tbl).select('*', { count: 'exact', head: true })
    ok(e || !count, `portal login: cannot read table ${tbl} directly`)
  }

  const sites = await s.rpc('ccai_portal_sites')
  ok(!sites.error && Array.isArray(sites.data), `portal login: ${sites.data?.length ?? 0} sites`)
  for (const site of sites.data || []) {
    const lines = await s.rpc('ccai_portal_site_lines', { p_site_id: site.site_id })
    const keys = new Set((lines.data || []).flatMap(l => Object.keys(l)))
    ok(!lines.error && ![...keys].some(k => FORBIDDEN.includes(k)),
      `site "${site.site_name}" (${site.site_code || 'no code'}): ${lines.data?.length ?? 0} lines, fields: ${[...keys].join(', ')}`)
    if (site.site_id) {
      const sel = await s.rpc('ccai_portal_site_selection', { p_site_id: site.site_id })
      ok(!sel.error, `site "${site.site_name}": ${sel.data?.length ?? 0} selection sheet rows`)
    }
  }
  const other = await s.rpc('ccai_portal_site_lines', { p_site_id: RANDOM_SITE })
  ok(!other.error && other.data.length === 0, 'portal login: a site id that is not theirs returns nothing')
  const otherSel = await s.rpc('ccai_portal_site_selection', { p_site_id: RANDOM_SITE })
  ok(!otherSel.error && otherSel.data.length === 0, 'portal login: selection sheet of a foreign site returns nothing')

  // Admin functions (32): a client gets nothing, whatever client id they pass in.
  const ov = await s.rpc('ccai_portal_admin_overview')
  if (ov.error && /function|does not exist/i.test(ov.error.message)) console.log('(skip admin checks: 32_ccai_portal_admin_view.sql not run yet)')
  else {
    ok(!ov.error && ov.data.length === 0, 'portal login: admin overview returns nothing')
    const firstSite = (sites.data || []).find(x => x.site_id)?.site_id || null
    for (const cid of [RANDOM_SITE, me.data?.client_id].filter(Boolean)) {
      const a = await s.rpc('ccai_portal_admin_sites', { p_client_id: cid })
      ok(!a.error && a.data.length === 0, `portal login: admin sites for client ${cid.slice(0, 8)}… returns nothing`)
      const b = await s.rpc('ccai_portal_admin_site_lines', { p_client_id: cid, p_site_id: firstSite })
      ok(!b.error && b.data.length === 0, 'portal login: admin site lines returns nothing')
      const c = await s.rpc('ccai_portal_admin_site_selection', { p_client_id: cid, p_site_id: firstSite })
      ok(!c.error && c.data.length === 0, 'portal login: admin selection returns nothing')
    }
  }
  await s.auth.signOut()
}

console.log(failures ? `\n${failures} check(s) FAILED` : '\nAll checks passed.')
process.exit(failures ? 1 : 0)
