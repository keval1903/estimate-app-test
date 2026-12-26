// One ledger-book sheet, like a page of the paper book (lines from src/lib/ledgerBook.js).
// What the party sees: no buttons in exports (edit controls carry the `no-export` class).
import { useState } from 'react'
import { formatBillNumber } from '../lib/formatters'
import { sheetLabel } from '../lib/ledgerBook'
import { GstTag, GstOutstanding } from './GstSplit.jsx'
import { SignatureOnLine } from './DeliverySignature.jsx'
import { signedNameText } from '../lib/signature'
import { paymentLabel, paymentRemark } from '../lib/paymentLabel'
import PaymentLabel, { lastTotalColor } from './PaymentLabel.jsx'

const money = n => {
  const v = Number(n) || 0
  return v.toLocaleString('en-IN', { minimumFractionDigits: v % 1 === 0 ? 0 : 2, maximumFractionDigits: 2 })
}

function formatSheetDate(dateStr) {
  if (!dateStr) return ''
  const p = String(dateStr).split('T')[0].split('-')
  if (p.length === 3 && p[0].length === 4) return `${p[2]}/${p[1]}/${p[0].slice(2)}`
  return String(dateStr)
}

function lineLabel(l) {
  switch (l.type) {
    case 'ITEM':
    case 'NAME':
    case 'BILL_DIFF':
    case 'OPENING':
    case 'CORRECTION':
      return l.label
    case 'BILL_ONLY': return `Bill #${formatBillNumber(l.billNumber)}`
    case 'DELETED_BILL': return `Bill #${formatBillNumber(l.billNumber)} (deleted)`
    case 'RETURN_HEAD': return `Sales Return #${formatBillNumber(l.billNumber)}`
    case 'RETURN': return `Sales Return #${formatBillNumber(l.billNumber)}${l.isDeleted ? ' (deleted)' : ''}`
    case 'PAYMENT': return paymentLabel(l)
    case 'MANUAL_DEBIT': return [l.description || 'Debit', l.paymentMode].filter(Boolean).join(' · ')
    case 'TOTAL': return 'Total'
    default: return ''
  }
}

/**
 * Props:
 *  client, sheet ({ sheetNo, openingBalance, lines, closingBalance }), prevSheetNo (for the old balance line),
 *  locked (bool), receivedBy, nameSuggestions,
 *  signatures ({ estimate id: signature }), itemsById (to mark bills changed after signing),
 *  onOpenBill(ref), onSaveReceivedBy(ref, name) (live sheets only), onEditPayment(ref)
 */
export default function BookSheet({ client, sheet, locked, receivedBy = {}, nameSuggestions = [], signatures = {}, itemsById = {}, onOpenBill, onSaveReceivedBy, onEditPayment }) {
  const [editingName, setEditingName] = useState(null)
  // Small text, one line per row, so a whole 25-line sheet fits on a phone screen (scroll sideways for long names).
  const cell = { border: '1px solid #000', padding: '2px 5px', fontSize: 11, lineHeight: 1.3, verticalAlign: 'top', whiteSpace: 'nowrap' }
  const num = { ...cell, textAlign: 'right' }
  const totalRow = { background: '#f8fafc', fontWeight: 700 }
  const code = client.party_code || ''
  const dated = sheet.lines.filter(l => l.date)
  const firstDate = dated[0]?.date
  const lastDate = dated[dated.length - 1]?.date
  const canEditName = !locked && onSaveReceivedBy

  const finalTotal = sheet.lines.map(l => l.type).lastIndexOf('TOTAL')
  const out = []
  let prevRow = null
  sheet.lines.forEach((l, idx) => {
    const key = `${l.rowKey}-${l.part}-${idx}`
    const newRow = l.rowKey !== prevRow && l.type !== 'TOTAL'
    prevRow = l.rowKey
    const date = newRow && l.date ? `${formatSheetDate(l.date)}${l.contd ? ' (contd.)' : ''}` : ''
    const clickable = onOpenBill && l.ref && (l.kind === 'BILL' || l.kind === 'RETURN')
    const rowProps = clickable ? { onClick: () => onOpenBill(l.ref), style: { cursor: 'pointer' }, title: 'Open bill' } : {}

    if (l.type === 'TOTAL') {
      out.push(
        <tr key={key} style={{ ...totalRow, ...(clickable ? { cursor: 'pointer' } : {}) }}
          {...(clickable ? { onClick: () => onOpenBill(l.ref), title: 'Open bill' } : {})}>
          <td style={cell} /><td style={cell} />
          <td style={cell}>Total</td>
          <td style={num} /><td style={num} />
          <td style={idx === finalTotal ? { ...num, background: lastTotalColor(sheet.hasGst) } : num}>{money(l.balance)}</td>
        </tr>
      )
      return
    }

    if (l.type === 'NAME') {
      out.push(
        <tr key={key}>
          <td style={cell} />
          <td style={cell}>{date}</td>
          <td style={{ ...cell, color: '#be185d', fontWeight: 700 }} colSpan={4}>
            {editingName === l.ref ? (
              <NameEditor initial={receivedBy[l.ref] || l.label} suggestions={nameSuggestions}
                onSave={v => onSaveReceivedBy(l.ref, v)} onCancel={() => setEditingName(null)} />
            ) : (
              <>
                {signedNameText(l.label, signatures[l.ref]?.signer_name)}
                {!l.repeated && <SignatureOnLine sig={signatures[l.ref]} items={itemsById[l.ref]} />}
                {canEditName && (
                  <button className="no-export btn btn-ghost btn-sm" style={{ marginLeft: 6, padding: '0 4px', fontSize: 11, lineHeight: 1.2, minHeight: 0 }}
                    title="Edit delivery name" onClick={() => setEditingName(l.ref)}>✎</button>
                )}
              </>
            )}
          </td>
        </tr>
      )
      return
    }

    // "+ delivery name" on the first line of a bill that has none (screen only).
    const addName = canEditName && l.kind === 'BILL' && l.part === 0 && !receivedBy[l.ref]
    const isItem = l.type === 'ITEM'
    out.push(
      <tr key={key} {...rowProps}>
        <td style={{ ...cell, textAlign: 'center' }}>{isItem ? l.srNo : ''}</td>
        <td style={cell}>{date}</td>
        <td style={{ ...cell, ...(l.type === 'DELETED_BILL' || l.isDeleted ? { color: '#991b1b' } : {}), ...(l.type === 'CORRECTION' ? { fontStyle: 'italic' } : {}), ...(l.type === 'PAYMENT' && paymentRemark(l) ? { whiteSpace: 'normal', overflowWrap: 'break-word' } : {}) }}>
          {l.type === 'PAYMENT' ? <PaymentLabel payment={l} /> : lineLabel(l)}
          <GstTag amount={l.amount} gst={l.gst} />
          {onEditPayment && !locked && (l.type === 'PAYMENT' || l.type === 'MANUAL_DEBIT') && (
            <button className="no-export btn btn-ghost btn-sm" style={{ marginLeft: 6, padding: '0 4px', fontSize: 11, lineHeight: 1.2, minHeight: 0 }}
              title="Edit payment" onClick={e => { e.stopPropagation(); onEditPayment(l.ref) }}>✎</button>
          )}
          {addName && (
            editingName === l.ref ? (
              <div className="no-export" style={{ marginTop: 4, whiteSpace: 'normal' }}>
                <NameEditor initial="" suggestions={nameSuggestions}
                  onSave={v => onSaveReceivedBy(l.ref, v)} onCancel={() => setEditingName(null)} />
              </div>
            ) : (
              <button className="no-export btn btn-ghost btn-sm" style={{ marginLeft: 6, padding: '0 4px', fontSize: 10, lineHeight: 1.2, minHeight: 0, color: '#94a3b8' }}
                onClick={e => { e.stopPropagation(); setEditingName(l.ref) }}>+ delivery name</button>
            )
          )}
        </td>
        <td style={num}>{isItem ? `${l.qty} ${l.unit}`.trim() : ''}</td>
        <td style={num}>{isItem ? money(l.rate) : ''}</td>
        <td style={num}>{money(l.amount)}</td>
      </tr>
    )
  })

  return (
    <div style={{ background: 'white', border: '1px solid #000', padding: 8, overflowX: 'auto' }}>
      <div style={{ display: 'flex', justifyContent: 'space-between', flexWrap: 'wrap', gap: 8, marginBottom: 8 }}>
        <div style={{ fontWeight: 700, fontSize: 14 }}>
          {client.name}{code ? ` (${code})` : ''}
        </div>
        <div style={{ fontSize: 12, textAlign: 'right' }}>
          <strong>Sheet No. {sheetLabel(code, sheet.sheetNo)}</strong>
          {locked && <span className="no-export" style={{ marginLeft: 6, fontSize: 11, color: '#64748b' }}>🔒 Locked</span>}
          {firstDate && (
            <div>{formatSheetDate(firstDate)}{firstDate !== lastDate ? ` – ${formatSheetDate(lastDate)}` : ''}</div>
          )}
        </div>
      </div>
      <table style={{ width: '100%', borderCollapse: 'collapse', minWidth: 560 }}>
        <thead>
          <tr style={{ background: '#f1f5f9' }}>
            <th style={{ ...cell, width: 34 }}>Sr.</th>
            <th style={{ ...cell, width: 92, textAlign: 'left' }}>Date</th>
            <th style={{ ...cell, textAlign: 'left' }}>Particulars</th>
            <th style={{ ...cell, width: 80, textAlign: 'right' }}>Qty</th>
            <th style={{ ...cell, width: 70, textAlign: 'right' }}>Rate</th>
            <th style={{ ...cell, width: 100, textAlign: 'right' }}>Amount</th>
          </tr>
        </thead>
        <tbody>
          <tr style={totalRow}>
            <td style={cell} /><td style={cell} />
            <td style={cell}>Old balance{sheet.sheetNo > 1 ? ` (Sheet No. ${sheetLabel(code, sheet.sheetNo - 1)})` : ''}</td>
            <td style={num} /><td style={num} />
            <td style={num}>{money(sheet.openingBalance)}</td>
          </tr>
          {out}
        </tbody>
      </table>
      {sheet.hasGst && <GstOutstanding total={sheet.closingBalance} gst={sheet.closingGst} />}
    </div>
  )
}

function NameEditor({ initial, suggestions, onSave, onCancel }) {
  const [value, setValue] = useState(initial || '')
  const [saving, setSaving] = useState(false)
  const save = async () => {
    setSaving(true)
    const ok = await onSave(value)
    setSaving(false)
    if (ok) onCancel()
  }
  return (
    <span className="no-export" style={{ display: 'inline-flex', gap: 6, alignItems: 'center' }} onClick={e => e.stopPropagation()}>
      <input autoFocus list="book-name-suggestions" value={value} placeholder="Delivered to (name)"
        onChange={e => setValue(e.target.value.toUpperCase())}
        onKeyDown={e => { if (e.key === 'Enter') save(); if (e.key === 'Escape') onCancel() }}
        style={{ padding: '3px 6px', width: 180, textTransform: 'uppercase' }} />
      <datalist id="book-name-suggestions">
        {suggestions.map(n => <option key={n} value={n} />)}
      </datalist>
      <button className="btn btn-sm btn-primary" disabled={saving} onClick={save} style={{ margin: 0 }}>✓</button>
      <button className="btn btn-sm btn-ghost" disabled={saving} onClick={onCancel} style={{ margin: 0 }}>✕</button>
    </span>
  )
}
