import { useState } from 'react'
import { supabase, emailFor, friendlyAuthError } from '../supabase'

export default function Login() {
  const [username, setUsername] = useState('')
  const [password, setPassword] = useState('')
  const [show, setShow] = useState(false)
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState('')

  const submit = async e => {
    e.preventDefault()
    if (!username.trim() || !password) { setError('Enter your username and password.'); return }
    setBusy(true); setError('')
    const { error: err } = await supabase.auth.signInWithPassword({ email: emailFor(username), password })
    setBusy(false)
    if (err) setError(friendlyAuthError(err.message))
  }

  return (
    <div className="center-screen">
      <form className="card narrow" onSubmit={submit}>
        <h1>Client Portal</h1>
        <p className="muted">See the materials delivered to your sites.</p>

        <label>Username
          <input value={username} onChange={e => setUsername(e.target.value)}
            autoCapitalize="none" autoCorrect="off" autoComplete="username" spellCheck={false} />
        </label>
        <label>Password
          <div className="pw-row">
            <input type={show ? 'text' : 'password'} value={password} onChange={e => setPassword(e.target.value)}
              autoComplete="current-password" />
            <button type="button" className="btn small" onClick={() => setShow(s => !s)}>{show ? 'Hide' : 'Show'}</button>
          </div>
        </label>

        {error && <p className="error">{error}</p>}
        <button className="btn primary" disabled={busy}>{busy ? 'Signing in…' : 'Sign in'}</button>
        <p className="muted small">Forgot your password? Please contact us and we will reset it.</p>
      </form>
    </div>
  )
}
