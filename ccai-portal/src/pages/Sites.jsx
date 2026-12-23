import { useEffect, useState } from 'react'
import { supabase, fmtDate } from '../supabase'

export default function Sites({ onOpen }) {
  const [sites, setSites] = useState(null)
  const [error, setError] = useState('')

  const load = async () => {
    setError('')
    const { data, error: err } = await supabase.rpc('ccai_portal_sites')
    if (err) { setError('Could not load your sites. Please try again.'); return }
    setSites(data || [])
  }
  useEffect(() => { load() }, [])

  if (error) return <div className="card"><p className="error">{error}</p><button className="btn primary" onClick={load}>Try again</button></div>
  if (!sites) return <div className="center"><div className="spinner" /></div>
  if (!sites.length) return <div className="card empty">No deliveries yet.</div>

  return (
    <>
      <h3 className="section-title">Your sites</h3>
      <div className="list">
        {sites.map(s => (
          <button key={s.site_id || 'general'} className="site-card" onClick={() => onOpen(s)}>
            <div className="site-main">
              <div className="site-name">{s.site_name}</div>
              <div className="site-meta">
                <span>{s.bills} {s.bills === 1 ? 'delivery' : 'deliveries'}</span>
                {s.returns > 0 && <span>· {s.returns} {s.returns === 1 ? 'return' : 'returns'}</span>}
              </div>
              {s.last_date && <div className="site-date">Last delivery {fmtDate(s.last_date)}</div>}
            </div>
            <span className="chev">›</span>
          </button>
        ))}
      </div>
    </>
  )
}
