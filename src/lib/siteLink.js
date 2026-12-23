// Link a saved bill to its client's site (estimates.site_id), for the CCAI client portal.
// Runs AFTER the bill is saved, like Delivered To: a failure never blocks or undoes a bill.
// The database function only acts for clients with a portal login (30_estimate_site_id.sql).
import { supabase } from './supabase'

export async function linkEstimateSite(estimateId) {
  if (!estimateId) return
  try {
    const { error } = await supabase.rpc('link_estimate_site', { p_estimate_id: estimateId })
    if (error && !/function|schema cache/i.test(error.message || '')) {
      console.error('Site link failed:', error)
    }
  } catch (e) {
    console.error('Site link failed:', e)
  }
}
