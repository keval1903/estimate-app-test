import { useState } from 'react'
import { supabase, signOut, friendlyAuthError } from '../supabase'

export default function ChangePassword({ forced, me, onDone, onCancel }) {
  const [pw, setPw] = useState('')
  const [pw2, setPw2] = useState('')
  const [show, setShow] = useState(false)
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState('')

  const submit = async e => {
    e.preventDefault()
    setError('')
    if (pw.length < 8) { setError('Use at least 8 characters.'); return }
    if (pw.toLowerCase().includes(me.username)) { setError('Do not use your username in the password.'); return }
    if (pw !== pw2) { setError('The two passwords do not match.'); return }
    setBusy(true)
    const { error: err } = await supabase.auth.updateUser({ password: pw })
    if (err) {
      setBusy(false)
      setError(/same|different/i.test(err.message) ? 'Choose a new password, not the one you were given.' : friendlyAuthError(err.message))
      return
    }
    await supabase.rpc('ccai_portal_mark_password_changed')
    setBusy(false)
    onDone()
  }

  return (
    <div className="center-screen">
      <form className="card narrow" onSubmit={submit}>
        <h2>{forced ? 'Set your own password' : 'Change password'}</h2>
        {forced && <p className="muted">Welcome, {me.client_name}. Please choose a new password to continue.</p>}

        <label>New password
          <input type={show ? 'text' : 'password'} value={pw} onChange={e => setPw(e.target.value)} autoComplete="new-password" />
        </label>
        <label>Type it again
          <input type={show ? 'text' : 'password'} value={pw2} onChange={e => setPw2(e.target.value)} autoComplete="new-password" />
        </label>
        <label className="check"><input type="checkbox" checked={show} onChange={e => setShow(e.target.checked)} /> Show passwords</label>

        {error && <p className="error">{error}</p>}
        <button className="btn primary" disabled={busy}>{busy ? 'Saving…' : 'Save password'}</button>
        {onCancel
          ? <button type="button" className="btn link" onClick={onCancel}>Cancel</button>
          : <button type="button" className="btn link" onClick={signOut}>Sign out</button>}
      </form>
    </div>
  )
}
