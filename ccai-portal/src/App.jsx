import { useCallback, useEffect, useState } from 'react'
import { supabase, signOut } from './supabase'
import Login from './pages/Login'
import ChangePassword from './pages/ChangePassword'
import Sites from './pages/Sites'
import SiteView from './pages/SiteView'

export default function App() {
  const [session, setSession] = useState(undefined) // undefined = still checking
  const [me, setMe] = useState(undefined)           // undefined = loading, null = not a portal login
  const [meError, setMeError] = useState('')
  const [site, setSite] = useState(null)
  const [changingPassword, setChangingPassword] = useState(false)

  useEffect(() => {
    supabase.auth.getSession().then(({ data }) => setSession(data.session))
    const { data: sub } = supabase.auth.onAuthStateChange((_e, s) => setSession(s))
    return () => sub.subscription.unsubscribe()
  }, [])

  const userId = session?.user?.id
  const loadMe = useCallback(async () => {
    setMeError('')
    const { data, error } = await supabase.rpc('ccai_portal_me')
    if (error) { setMeError('Could not load your account. Please check your internet and try again.'); return }
    setMe(data ?? null)
  }, [])

  useEffect(() => {
    setMe(undefined); setSite(null); setChangingPassword(false)
    if (userId) loadMe()
  }, [userId, loadMe])

  // Phone back button closes the open site instead of leaving the portal.
  const openSite = s => { setSite(s); window.history.pushState({ site: true }, '') }
  const closeSite = () => window.history.back()
  useEffect(() => {
    const onPop = () => setSite(null)
    window.addEventListener('popstate', onPop)
    return () => window.removeEventListener('popstate', onPop)
  }, [])

  if (session === undefined) return <div className="center-screen"><div className="spinner" /></div>
  if (!session) return <Login />

  if (meError) return (
    <div className="center-screen"><div className="card narrow">
      <p className="error">{meError}</p>
      <button className="btn primary" onClick={loadMe}>Try again</button>
      <button className="btn link" onClick={signOut}>Sign out</button>
    </div></div>
  )
  if (me === undefined) return <div className="center-screen"><div className="spinner" /></div>
  if (me === null) return (
    <div className="center-screen"><div className="card narrow">
      <h2>No access</h2>
      <p className="muted">This login does not have access to the client portal, or it has been switched off. Please contact us.</p>
      <button className="btn primary" onClick={signOut}>Sign out</button>
    </div></div>
  )

  if (me.must_change_password || changingPassword) {
    return <ChangePassword forced={me.must_change_password} me={me}
      onDone={async () => { setChangingPassword(false); await loadMe() }}
      onCancel={me.must_change_password ? null : () => setChangingPassword(false)} />
  }

  return (
    <div className="app">
      <header className="topbar">
        <div className="brand">
          {site
            ? <button className="back" onClick={closeSite} aria-label="Back">‹</button>
            : null}
          <div className="who">
            <div className="who-name">{site ? site.site_name : me.client_name}</div>
            <div className="who-sub">{site ? (site.site_id ? 'Site' : 'Bills without a site name') : 'Your material deliveries'}</div>
          </div>
        </div>
        {!site && <AccountMenu onChangePassword={() => setChangingPassword(true)} />}
      </header>
      <main className="content">
        {site ? <SiteView site={site} /> : <Sites onOpen={openSite} />}
      </main>
    </div>
  )
}

function AccountMenu({ onChangePassword }) {
  const [open, setOpen] = useState(false)
  return (
    <div className="menu-wrap">
      <button className="menu-btn" onClick={() => setOpen(o => !o)} aria-label="Account">⋮</button>
      {open && (
        <>
          <div className="menu-backdrop" onClick={() => setOpen(false)} />
          <div className="menu">
            <button onClick={() => { setOpen(false); onChangePassword() }}>Change password</button>
            <button onClick={() => { setOpen(false); signOut() }}>Sign out</button>
          </div>
        </>
      )}
    </div>
  )
}
