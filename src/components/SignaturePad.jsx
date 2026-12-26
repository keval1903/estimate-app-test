// Pop-up where the person taking delivery signs with a finger. Nothing is lost if saving fails:
// the drawing stays until it is saved, cleared or cancelled.
import { useEffect, useRef, useState } from 'react'
import { inkLength } from '../lib/signature'

const PEN = 2.4
const MAX_W = 400
const MAX_H = 150

function draw(ctx, strokes) {
  ctx.lineWidth = PEN
  ctx.lineCap = 'round'
  ctx.lineJoin = 'round'
  ctx.strokeStyle = '#000'
  for (const s of strokes) {
    ctx.beginPath()
    ctx.moveTo(s[0].x, s[0].y)
    for (const p of s.slice(1)) ctx.lineTo(p.x, p.y)
    if (s.length === 1) ctx.lineTo(s[0].x + 0.1, s[0].y)
    ctx.stroke()
  }
}

// Only the inked part, at most 400 x 150 px, as a small PNG with a clear background.
function toPng(strokes) {
  const pts = strokes.flat()
  const x0 = Math.min(...pts.map(p => p.x)) - PEN * 2
  const y0 = Math.min(...pts.map(p => p.y)) - PEN * 2
  const w = Math.max(...pts.map(p => p.x)) + PEN * 2 - x0
  const h = Math.max(...pts.map(p => p.y)) + PEN * 2 - y0
  const k = Math.min(MAX_W / w, MAX_H / h, 2)
  const c = document.createElement('canvas')
  c.width = Math.max(1, Math.round(w * k))
  c.height = Math.max(1, Math.round(h * k))
  const ctx = c.getContext('2d')
  ctx.scale(k, k)
  ctx.translate(-x0, -y0)
  draw(ctx, strokes)
  return c.toDataURL('image/png')
}

/** onSave(name, png) returns '' when saved, or the reason it was not. */
export default function SignaturePad({ title, summary, initialName = '', suggestions = [], onSave, onClose }) {
  const canvasRef = useRef(null)
  const strokes = useRef([])
  const active = useRef(null)     // pointer that is drawing (a second finger is ignored)
  const baseWidth = useRef(0)     // points are kept in the first width, so rotating only rescales them
  const [name, setName] = useState(initialName)
  const [error, setError] = useState('')
  const [saving, setSaving] = useState(false)

  const scaleOf = c => c.clientWidth / (baseWidth.current || c.clientWidth || 1)

  function redraw() {
    const c = canvasRef.current
    if (!c || !c.clientWidth) return
    if (!baseWidth.current) baseWidth.current = c.clientWidth
    const dpr = window.devicePixelRatio || 1
    c.width = Math.round(c.clientWidth * dpr)
    c.height = Math.round(c.clientHeight * dpr)
    const ctx = c.getContext('2d')
    ctx.scale(dpr * scaleOf(c), dpr * scaleOf(c))
    draw(ctx, strokes.current)
  }

  useEffect(() => {
    redraw()
    const ro = new ResizeObserver(redraw)
    ro.observe(canvasRef.current)
    return () => ro.disconnect()
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [])

  function point(e) {
    const c = canvasRef.current
    const r = c.getBoundingClientRect()
    const k = scaleOf(c)
    return { x: (e.clientX - r.left) / k, y: (e.clientY - r.top) / k }
  }
  function down(e) {
    if (saving || active.current !== null) return
    e.preventDefault()
    active.current = e.pointerId
    try { e.currentTarget.setPointerCapture(e.pointerId) } catch { /* drawing still works */ }
    strokes.current.push([point(e)])
    redraw()
  }
  function move(e) {
    if (e.pointerId !== active.current) return
    const s = strokes.current[strokes.current.length - 1]
    s.push(point(e))
    const ctx = canvasRef.current.getContext('2d')
    draw(ctx, [s.slice(-2)])
  }
  function up(e) {
    if (e.pointerId === active.current) active.current = null
  }

  async function save() {
    const clean = name.trim().toUpperCase().replace(/\s+/g, ' ')
    if (!clean) { setError('Enter the name of the person signing.'); return }
    if (inkLength(strokes.current) < 40) { setError('Please sign in the box first.'); return }
    setError('')
    setSaving(true)
    let problem
    try { problem = await onSave(clean, toPng(strokes.current)) } catch (e) { problem = e.message || String(e) }
    setSaving(false)
    if (problem) setError(problem)
  }

  return (
    <div className="modal-overlay no-print">
      <div className="modal-box" role="dialog" aria-label="Signature">
        <div className="modal-title" style={{ marginBottom: 2 }}>{title}</div>
        <div style={{ fontSize: 13, color: 'var(--text-muted)', marginBottom: 10 }}>{summary}</div>
        <label style={{ fontSize: 12, fontWeight: 600 }} htmlFor="signer-name">Name of person signing</label>
        <input id="signer-name" list="signer-names" value={name} maxLength={100} autoComplete="off" disabled={saving}
          onChange={e => setName(e.target.value.toUpperCase())}
          style={{ width: '100%', padding: 10, marginBottom: 10, border: '1px solid #ccc', borderRadius: 6 }} />
        <datalist id="signer-names">{suggestions.map(n => <option key={n} value={n} />)}</datalist>
        <canvas ref={canvasRef} onPointerDown={down} onPointerMove={move} onPointerUp={up} onPointerCancel={up}
          style={{ display: 'block', width: '100%', height: 'min(220px, 40vh)', border: '2px dashed #94a3b8', borderRadius: 8, background: '#fff', touchAction: 'none', userSelect: 'none', WebkitUserSelect: 'none' }} />
        <div style={{ fontSize: 12, color: 'var(--text-muted)', margin: '4px 0 10px' }}>Sign above with a finger</div>
        {error && <div role="alert" style={{ color: '#b91c1c', fontSize: 13, marginBottom: 10 }}>{error}</div>}
        <div style={{ display: 'flex', gap: 8 }}>
          <button type="button" className="btn btn-secondary" style={{ flex: 1 }} disabled={saving}
            onClick={() => { strokes.current = []; baseWidth.current = 0; setError(''); redraw() }}>Clear</button>
          <button type="button" className="btn btn-secondary" style={{ flex: 1 }} disabled={saving} onClick={onClose}>Cancel</button>
          <button type="button" className="btn btn-primary" style={{ flex: 1 }} disabled={saving} onClick={save}>{saving ? 'Saving...' : 'Save'}</button>
        </div>
      </div>
    </div>
  )
}
