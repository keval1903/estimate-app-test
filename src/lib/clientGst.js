// Reads the GST side of a client's balance from the database (34_item_gst.sql). CCAI only.
import { supabase } from './supabase'

/** @returns {Promise<{ hasGst: boolean, gst: number }>} Throws when it could not be checked. */
export async function fetchClientGst(platform, clientId) {
  if (platform !== 'ccai' || !clientId) return { hasGst: false, gst: 0 }
  const { data, error } = await supabase.rpc('client_gst_balances', { p_platform: platform, p_client_id: clientId })
  if (error) {
    // Function not there yet (SQL not run): nobody has GST.
    if (error.code === 'PGRST202' || error.code === '42883') return { hasGst: false, gst: 0 }
    throw error
  }
  const row = (data || [])[0]
  return { hasGst: !!row, gst: Number(row?.gst_balance) || 0 }
}

/** Did this client ever have a GST item, archived bills included? Throws when it could not be checked. */
export async function clientEverHadGst(platform, client) {
  if (platform !== 'ccai' || !client || !('opening_balance_gst' in client)) return false
  if (Number(client.opening_balance_gst)) return true
  const { data, error } = await supabase.from('estimate_items')
    .select('id, estimates!inner(client_id)').eq('gst_included', true).eq('estimates.client_id', client.id).limit(1)
  if (error) throw error
  return (data || []).length > 0
}
