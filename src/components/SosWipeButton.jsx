// SDAD (admins only, Home screen): one press permanently deletes all business data on
// ALL platforms, with no confirmation. Runs public.admin_wipe_business_data
// (26_admin_wipe.sql). Keeps products, logins, alternative codes, catalogue and
// selection sheets. Network failures are retried automatically.
import { useState } from 'react'
import { supabase } from '../lib/supabase'

const sleep = ms => new Promise(r => setTimeout(r, ms))

// Switched off for now: the button shows but does nothing. Set to true to turn it on.
const SDAD_ENABLED = false

export default function SosWipeButton() {
  const [status, setStatus] = useState('') // '', 'running', 'done', 'error'
  const [message, setMessage] = useState('')

  async function run() {
    if (!SDAD_ENABLED || status === 'running') return
    setStatus('running')
    setMessage('')
    let lastErr = null
    for (let attempt = 1; attempt <= 5; attempt++) {
      const { data, error } = await supabase.rpc('admin_wipe_business_data', { p_confirm: 'DELETE EVERYTHING' })
      if (!error) {
        const left = Object.keys(data?.not_deleted || {})
        if (left.length === 0) {
          setStatus('done')
          setMessage('All data deleted.')
        } else {
          setStatus('error')
          setMessage(`Deleted, except: ${left.join(', ')}. Press SDAD again.`)
        }
        return
      }
      lastErr = error
      // Not allowed / function missing: retrying won't help.
      if (/admin|does not match|function|schema cache/i.test(error.message || '')) break
      await sleep(1500 * attempt)
    }
    setStatus('error')
    setMessage(lastErr?.message || 'Failed')
  }

  return (
    <button className="home-btn" onClick={run} disabled={!SDAD_ENABLED || status === 'running'}
      style={{ border: '2px solid #dc2626', background: status === 'running' ? '#fee2e2' : undefined, ...(SDAD_ENABLED ? {} : { opacity: 0.4, cursor: 'not-allowed' }) }}>
      <div className="home-btn-icon" style={{ background: '#dc2626', color: '#fff', fontWeight: 800, fontSize: 12 }}>SDAD</div>
      <div>
        <div className="home-btn-text" style={{ color: '#b91c1c' }}>
          {status === 'running' ? 'SDAD…' : 'SDAD'}
        </div>
        {message && (
          <div className="home-btn-sub" style={status === 'error' ? { color: '#b91c1c' } : { color: '#166534' }}>
            {message}
          </div>
        )}
      </div>
    </button>
  )
}
