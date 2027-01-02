// Client Portal (CCAI only): every client portal login in one place.
// Admin and staff see the list and each client's sites; only an admin manages logins
// (staff get no "Give access" button and no login box; the edge function is admin-only).
//   /ccai/client-portal            list of logins + give a new client access
//   /ccai/client-portal/:clientId  that client's login box and site-wise view (what they see)
// Needs 29–32. Each client has at most one login and sees only their own data.
import { useEffect, useMemo, useState } from 'react'
import { useNavigate, useParams } from 'react-router-dom'
import { usePlatform } from '../context/PlatformContext'
import { useAuth } from '../context/AuthContext'
import { supabase } from '../lib/supabase'
import CcaiPortalAccess from '../components/CcaiPortalAccess.jsx'
import PortalSiteView from '../components/PortalSiteView.jsx'

const when = ts => ts
  ? new Date(ts).toLocaleString('en-IN', { day: '2-digit', month: 'short', year: 'numeric', hour: '2-digit', minute: '2-digit' })
  : 'never'

async function fetchAll(build) {
  const out = []
  for (let from = 0; ; from += 1000) {
    const { data, error } = await build().range(from, from + 999)
    if (error) throw error
    out.push(...(data || []))
    if (!data || data.length < 1000) break
  }
  return out
}

function status(l) {
  if (!l.is_active) return { text: 'Disabled', bg: '#fde2e1', fg: '#c0392b' }
  if (l.must_change_password) return { text: 'Not logged in yet', bg: '#fdf6e3', fg: '#8B6914' }
  return { text: 'Active', bg: '#e8f5ec', fg: '#1e7b3c' }
}

export default function ClientPortal() {
  const navigate = useNavigate()
  const { clientId } = useParams()
  const { activePlatform } = usePlatform()
  const { role } = useAuth()

  const header = (
    <div className="top-nav">
      <button className="nav-back" onClick={() => navigate(-1)} title="Back">←</button>
      <button className="nav-home" onClick={() => navigate(`/${activePlatform}`)} title="Home">🏠</button>
      <span className="nav-title">🔑 Client Portal</span>
    </div>
  )

  const isAdmin = role === 'ADMIN'
  if ((role !== 'ADMIN' && role !== 'STAFF') || activePlatform !== 'ccai') {
    return <div className="app-container">{header}<div className="page"><div className="card">The client portal page is for CCAI only.</div></div></div>
  }
  return (
    <div className="app-container">
      {header}
      <div className="page">
        {clientId ? <ClientDetail clientId={clientId} isAdmin={isAdmin} /> : <PortalList isAdmin={isAdmin} />}
      </div>
    </div>
  )
}

function PortalList({ isAdmin }) {
  const navigate = useNavigate()
  const { activePlatform } = usePlatform()
  const [logins, setLogins] = useState(null)
  const [clients, setClients] = useState([])
  const [error, setError] = useState('')
  const [q, setQ] = useState('')
  const [adding, setAdding] = useState(false)
  const [q2, setQ2] = useState('')

  useEffect(() => {
    (async () => {
      try {
        const [ov, cl] = await Promise.all([
          supabase.rpc('ccai_portal_admin_overview'),
          fetchAll(() => supabase.from('clients').select('id, name, party_code').eq('platform', 'ccai').eq('maintain_ledger', true).order('id')),
        ])
        if (ov.error) throw ov.error
        setLogins(ov.data || [])
        setClients(cl)
      } catch (e) {
        setError(/function|does not exist/i.test(e.message || '') ? 'Run 32 and 36 (ccai portal SQL) in Supabase first.' : (e.message || 'Could not load.'))
      }
    })()
  }, [])

  const withLogin = useMemo(() => new Set((logins || []).map(l => l.client_id)), [logins])
  const match = (text, query) => (text || '').toLowerCase().includes(query.trim().toLowerCase())
  const shown = (logins || []).filter(l => !q.trim() || match(l.client_name, q) || match(l.party_code, q) || match(l.username, q))
  const candidates = clients
    .filter(c => !withLogin.has(c.id) && (!q2.trim() || match(c.name, q2) || match(c.party_code, q2)))
    .sort((a, b) => (a.name || '').localeCompare(b.name || ''))
    .slice(0, 30)

  if (error) return <div className="card" style={{ color: 'var(--danger)' }}>{error}</div>
  if (!logins) return <div className="card">Loading…</div>
  const open = id => navigate(`/${activePlatform}/client-portal/${id}`)

  return (
    <>
      <div className="card" style={{ fontSize: 13, color: 'var(--text-muted)' }}>
        Clients log in at <b>ccai-portal.vercel.app</b> and see only their own sites and materials (no rates or amounts).
        One login per client.
      </div>

      {!isAdmin ? null : !adding
        ? <button className="btn btn-primary" style={{ width: '100%', marginBottom: 14 }} onClick={() => setAdding(true)}>+ Give a client portal access</button>
        : (
          <div className="card">
            <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', marginBottom: 8 }}>
              <b>Choose a ledger client</b>
              <button className="btn btn-sm" onClick={() => { setAdding(false); setQ2('') }}>Cancel</button>
            </div>
            <div className="search-bar"><span>🔍</span><input autoFocus placeholder="Client name or party code" value={q2} onChange={e => setQ2(e.target.value)} /></div>
            {candidates.map(c => (
              <button key={c.id} onClick={() => open(c.id)} style={{ display: 'block', width: '100%', textAlign: 'left', background: 'none', border: 'none',
                borderBottom: '1px solid #eee', padding: '10px 4px', cursor: 'pointer', fontSize: 15 }}>
                {c.name} {c.party_code && <span style={{ color: 'var(--text-muted)', fontSize: 13 }}>· {c.party_code}</span>}
              </button>
            ))}
            {!candidates.length && <div style={{ color: 'var(--text-muted)', padding: 6 }}>No ledger client found without a login.</div>}
          </div>
        )}

      <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'baseline', margin: '4px 2px 8px' }}>
        <b>Clients with a login ({logins.length})</b>
      </div>
      {logins.length > 5 && <div className="search-bar"><span>🔍</span><input placeholder="Search" value={q} onChange={e => setQ(e.target.value)} /></div>}
      {!logins.length && <div className="card" style={{ color: 'var(--text-muted)' }}>No client has a portal login yet.</div>}
      {shown.map(l => {
        const s = status(l)
        return (
          <button key={l.user_id} className="card" disabled={!l.client_id} onClick={() => l.client_id && open(l.client_id)}
            style={{ display: 'block', width: '100%', textAlign: 'left', border: 'none', cursor: l.client_id ? 'pointer' : 'default' }}>
            <div style={{ display: 'flex', justifyContent: 'space-between', gap: 8, alignItems: 'center' }}>
              <span style={{ fontWeight: 700, fontSize: 16 }}>{l.client_name || '(client deleted)'}</span>
              <span style={{ background: s.bg, color: s.fg, fontSize: 11, fontWeight: 700, padding: '2px 8px', borderRadius: 20, whiteSpace: 'nowrap' }}>{s.text}</span>
            </div>
            <div style={{ fontSize: 13, color: 'var(--text-muted)', marginTop: 4 }}>
              Username <b>{l.username}</b>{l.party_code ? ` · ${l.party_code}` : ''} · {l.sites} {l.sites === 1 ? 'site' : 'sites'}
            </div>
            <div style={{ fontSize: 12, color: 'var(--text-muted)', marginTop: 2 }}>Last login: {when(l.last_login_at)}</div>
          </button>
        )
      })}
    </>
  )
}

function ClientDetail({ clientId, isAdmin }) {
  const [client, setClient] = useState(undefined)

  useEffect(() => {
    supabase.from('clients').select('id, name, party_code, mobile, platform').eq('id', clientId).maybeSingle()
      .then(({ data }) => setClient(data && data.platform === 'ccai' ? data : null))
  }, [clientId])

  if (client === undefined) return <div className="card">Loading…</div>
  if (client === null) return <div className="card">Client not found on CCAI.</div>
  return (
    <>
      <div style={{ fontSize: 20, fontWeight: 700, marginBottom: 10 }}>
        {client.name} {client.party_code && <span style={{ fontSize: 14, color: 'var(--text-muted)', fontWeight: 500 }}>· {client.party_code}</span>}
      </div>
      {isAdmin && <CcaiPortalAccess client={client} />}
      <PortalSiteView clientId={client.id} />
    </>
  )
}
