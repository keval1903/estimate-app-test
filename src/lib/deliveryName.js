// "Delivered To" (estimates.received_by) helpers.
// The name is shown only on the client's ledger sheet (Statement), never on bills/quotations.
// It is always saved as a separate small update AFTER the bill itself is saved,
// so a failure here can never block or undo a bill.
import { supabase } from './supabase'

// Ask for the delivery person's name. Returns the name (uppercase), '' for none,
// or null if the user pressed Cancel (treat as "skip", not as cancelling the conversion).
export async function askDeliveryName(platform, clientId) {
  let recent = []
  if (clientId) {
    try {
      const { data } = await supabase.from('estimates').select('received_by')
        .eq('platform', platform).eq('client_id', clientId).not('received_by', 'is', null).limit(500)
      const counts = new Map()
      for (const r of data || []) counts.set(r.received_by, (counts.get(r.received_by) || 0) + 1)
      recent = [...counts.entries()].sort((a, b) => b[1] - a[1]).map(([n]) => n).slice(0, 5)
    } catch { recent = [] }
  }
  const hint = recent.length ? `\nEarlier names: ${recent.join(', ')}` : ''
  const answer = window.prompt(`Delivered To (person taking delivery) – optional.\nShown only on the ledger sheet.${hint}`, '')
  if (answer === null) return null
  return answer.trim().toUpperCase()
}

export async function saveDeliveryName(platform, estimateId, name) {
  if (!estimateId || !name) return
  try {
    const { error } = await supabase.from('estimates')
      .update({ received_by: name }).eq('id', estimateId).eq('platform', platform)
    if (error) throw error
  } catch (e) {
    console.error('Delivered To save failed:', e)
    window.alert('The estimate was saved, but the "Delivered To" name could not be saved.\nYou can add it later from the client\'s Statement.')
  }
}
