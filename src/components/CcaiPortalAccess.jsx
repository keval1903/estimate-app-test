// "Portal access" box on a CCAI client's page (admins only).
// Creates / resets / disables the client's login for the CCAI client portal through the
// edge function `ccai-portal-account`. Needs 29_ccai_portal_users.sql.
import { useState, useEffect } from 'react'
import { supabase } from '../lib/supabase'

const PORTAL_URL = 'https://ccai-portal.vercel.app'

// Readable temporary password: no 0/O/1/l/I.
function tempPassword() {
  const chars = 'abcdefghjkmnpqrstuvwxyzABCDEFGHJKLMNPQRSTUVWXYZ23456789'
  const buf = new Uint32Array(10)
  crypto.getRandomValues(buf)
  return Array.from(buf, n => chars[n % chars.length]).join('')
}

function suggestUsername(client) {
  const base = (client?.party_code || client?.name || '').toLowerCase().replace(/[^a-z0-9]+/g, '')
  return base.slice(0, 20)
}

async function callPortalFn(body) {
  const { data: { session } } = await supabase.auth.getSession()
  const res = await fetch(`${import.meta.env.VITE_SUPABASE_URL}/functions/v1/ccai-portal-account`, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${session?.access_token}` },
    body: JSON.stringify(body)
  })
  let out = {}
  try { out = await res.json() } catch { /* not JSON */ }
  if (res.status === 401) throw new Error('Your login session has ended. Please log out, log in again, and retry.')
  if (!res.ok || out.error) throw new Error(out.error || out.message || `Request failed (${res.status})`)
  return out
}

function fmt(ts) {
  if (!ts) return 'never'
  return new Date(ts).toLocaleString('en-IN', { day: '2-digit', month: 'short', year: 'numeric', hour: '2-digit', minute: '2-digit' })
}

export default function CcaiPortalAccess({ client }) {
  const [login, setLogin] = useState(null)
  const [loading, setLoading] = useState(true)
  const [notReady, setNotReady] = useState(false)
  const [username, setUsername] = useState(() => suggestUsername(client))
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState('')
  const [shown, setShown] = useState(null) // { username, password } shown once after create / reset
  const [sites, setSites] = useState(null)  // [{ id, site_name, site_code, bills }] or null (not loaded)
  const [linkMsg, setLinkMsg] = useState('')

  // The client's sites as the portal will show them, with how many bills each has.
  async function loadSites() {
    const [{ data: s1, error: e1 }, { data: bills, error: e2 }] = await Promise.all([
      supabase.from('client_sites').select('id, site_name, site_code').eq('client_id', client.id).order('site_name'),
      supabase.from('estimates').select('site_id').eq('client_id', client.id).not('site_id', 'is', null).limit(5000)
    ])
    if (e1 || e2) { setSites(null); return }
    const counts = new Map()
    for (const b of bills || []) counts.set(b.site_id, (counts.get(b.site_id) || 0) + 1)
    setSites((s1 || []).map(x => ({ ...x, bills: counts.get(x.id) || 0 })))
  }

  // Link every existing bill of this client to its site (30_estimate_site_id.sql).
  async function linkOldBills() {
    const { data, error: e } = await supabase.rpc('backfill_client_sites', { p_client_id: client.id })
    if (e) throw new Error(/function|schema cache/i.test(e.message || '') ? 'Run 30_estimate_site_id.sql in Supabase first.' : e.message)
    setLinkMsg(`Linked ${data?.linked ?? 0} bills to ${data?.sites ?? 0} sites${data?.no_site ? ` · ${data.no_site} bills have no site name (shown as "General")` : ''}.`)
    await loadSites()
  }

  async function load() {
    setLoading(true)
    const { data, error: e } = await supabase.from('ccai_portal_users')
      .select('id, username, is_active, must_change_password, created_at, last_login_at')
      .eq('client_id', client.id).maybeSingle()
    if (e) { setNotReady(true); setLogin(null) } else { setNotReady(false); setLogin(data || null) }
    setLoading(false)
  }
  useEffect(() => { load(); loadSites() }, [client.id]) // eslint-disable-line react-hooks/exhaustive-deps

  async function run(fn) {
    setBusy(true); setError('')
    try { await fn() } catch (e) { setError(e.message || String(e)) }
    setBusy(false)
  }

  const create = () => run(async () => {
    const password = tempPassword()
    const out = await callPortalFn({ action: 'CREATE', client_id: client.id, username: username.trim().toLowerCase(), password })
    setShown({ username: out.username, password })
    await load()
    try { await linkOldBills() } catch (e) { setLinkMsg('Login created, but old bills were not linked: ' + e.message) }
  })
  const relink = () => run(linkOldBills)
  const reset = () => run(async () => {
    if (!window.confirm(`Reset the portal password for ${login.username}? The old password stops working.`)) return
    const password = tempPassword()
    await callPortalFn({ action: 'RESET_PASSWORD', user_id: login.id, new_password: password })
    setShown({ username: login.username, password })
    await load()
  })
  const toggle = () => run(async () => {
    const next = !login.is_active
    if (!next && !window.confirm(`Disable the portal login ${login.username}? The client will not be able to sign in.`)) return
    await callPortalFn({ action: 'SET_ACTIVE', user_id: login.id, is_active: next })
    await load()
  })
  const remove = () => run(async () => {
    if (!window.confirm(`Delete the portal login ${login.username} permanently?`)) return
    await callPortalFn({ action: 'DELETE', user_id: login.id })
    setShown(null)
    await load()
  })

  const shareText = shown
    ? `Your CCAI material portal login:\n${PORTAL_URL}\nUsername: ${shown.username}\nPassword: ${shown.password}\nYou will be asked to set your own password on first login.`
    : ''

  return (
    <div className="card" style={{ padding: 16, marginBottom: 16 }}>
      <div style={{ fontWeight: 700, marginBottom: 8 }}>🌐 Client portal access</div>
      {loading ? (
        <div style={{ color: 'var(--text-muted)', fontSize: 13 }}>Loading…</div>
      ) : notReady ? (
        <div style={{ color: '#b45309', fontSize: 13 }}>Not set up yet: run 29_ccai_portal_users.sql in Supabase.</div>
      ) : !login ? (
        <div style={{ display: 'flex', gap: 8, flexWrap: 'wrap', alignItems: 'flex-end' }}>
          <label style={{ fontSize: 13, flex: 1, minWidth: 180 }}>Username
            <input value={username} onChange={e => setUsername(e.target.value.toLowerCase().replace(/\s+/g, ''))}
              style={{ display: 'block', width: '100%' }} placeholder="e.g. shahconstructions" />
          </label>
          <button className="btn btn-primary btn-sm" disabled={busy || username.trim().length < 3} onClick={create}>
            {busy ? 'Creating…' : 'Create login'}
          </button>
        </div>
      ) : (
        <div style={{ fontSize: 13 }}>
          <div>Username: <strong>{login.username}</strong> · {login.is_active
            ? <span style={{ color: '#166534' }}>Active</span>
            : <span style={{ color: '#b91c1c' }}>Disabled</span>}
            {login.must_change_password && login.is_active ? ' · waiting for first login' : ''}</div>
          <div style={{ color: 'var(--text-muted)' }}>Last login: {fmt(login.last_login_at)}</div>
          <div style={{ display: 'flex', gap: 8, flexWrap: 'wrap', marginTop: 8 }}>
            <button className="btn btn-secondary btn-sm" disabled={busy} onClick={reset}>Reset password</button>
            <button className="btn btn-secondary btn-sm" disabled={busy} onClick={toggle}>{login.is_active ? 'Disable' : 'Enable'}</button>
            <button className="btn btn-ghost btn-sm" disabled={busy} onClick={remove} style={{ color: '#b91c1c' }}>Delete login</button>
          </div>

          <div style={{ marginTop: 12, borderTop: '1px solid #f1f5f9', paddingTop: 10 }}>
            <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', gap: 8, flexWrap: 'wrap' }}>
              <strong>Sites the client will see</strong>
              <button className="btn btn-secondary btn-sm" disabled={busy} onClick={relink}>{busy ? 'Working…' : 'Link old bills'}</button>
            </div>
            {linkMsg && <div style={{ color: '#166534', marginTop: 4 }}>{linkMsg}</div>}
            {sites && sites.length > 0 ? (
              <div style={{ marginTop: 6 }}>
                {sites.map(x => (
                  <div key={x.id} style={{ display: 'flex', justifyContent: 'space-between', gap: 8, padding: '3px 0' }}>
                    <span>{x.site_name}{x.site_code ? <span style={{ color: 'var(--text-muted)' }}> · {x.site_code}</span> : ''}</span>
                    <span style={{ color: 'var(--text-muted)', whiteSpace: 'nowrap' }}>{x.bills} bill{x.bills === 1 ? '' : 's'}</span>
                  </div>
                ))}
              </div>
            ) : sites ? (
              <div style={{ color: 'var(--text-muted)', marginTop: 4 }}>No sites yet. Press "Link old bills".</div>
            ) : null}
          </div>
        </div>
      )}

      {shown && (
        <div style={{ marginTop: 10, padding: 10, background: '#f0fdf4', border: '1px solid #bbf7d0', borderRadius: 8, fontSize: 13 }}>
          <div><strong>Give these to the client</strong> (the password is shown only now):</div>
          <div style={{ fontFamily: 'monospace', marginTop: 4 }}>Username: {shown.username}<br />Password: {shown.password}</div>
          <div style={{ display: 'flex', gap: 8, marginTop: 8, flexWrap: 'wrap' }}>
            <button className="btn btn-secondary btn-sm" onClick={() => navigator.clipboard?.writeText(shareText)}>Copy</button>
            <a className="btn btn-sm" style={{ background: '#25D366', color: '#fff', textDecoration: 'none' }}
              href={`https://wa.me/${(client.mobile || '').replace(/\D/g, '').replace(/^(\d{10})$/, '91$1')}?text=${encodeURIComponent(shareText)}`}
              target="_blank" rel="noreferrer">WhatsApp</a>
            <button className="btn btn-ghost btn-sm" onClick={() => setShown(null)}>Done</button>
          </div>
        </div>
      )}
      {error && <div style={{ marginTop: 8, color: '#b91c1c', fontSize: 13 }}>{error}</div>}
    </div>
  )
}
