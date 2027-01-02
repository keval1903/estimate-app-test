// Notifications belong to the phone, not to one login: they stay on after signing out (staff are
// signed out every morning at 5) and stop only with the Disable button. The sender skips staff
// whose account is disabled, and the texts carry no client names or amounts.
import { supabase } from './supabase'

/** Save this phone's subscription under the staff member who is logged in now. */
export async function bindSubscription(subscription, userId) {
  const { endpoint, keys } = JSON.parse(JSON.stringify(subscription))
  const { error } = await supabase.rpc('bind_push_subscription', {
    p_endpoint: endpoint, p_keys_p256dh: keys.p256dh, p_keys_auth: keys.auth
  })
  if (!error) return
  if (error.code !== 'PGRST202' && error.code !== '42883') throw error
  // Function not in this database: the older way.
  const { error: upErr } = await supabase.from('push_subscriptions').upsert(
    { user_id: userId, endpoint, keys_p256dh: keys.p256dh, keys_auth: keys.auth }, { onConflict: 'user_id,endpoint' })
  if (upErr) throw upErr
}

/** After login: if notifications are on for this phone, keep them on for whoever logged in. */
export async function keepPushOn(userId) {
  try {
    if (!('serviceWorker' in navigator) || !('PushManager' in window)) return
    if (window.Notification?.permission !== 'granted') return
    const registration = await navigator.serviceWorker.getRegistration('/')
    const subscription = await registration?.pushManager.getSubscription()
    if (subscription) await bindSubscription(subscription, userId)
  } catch (err) {
    console.error('Could not keep notifications on:', err) // never blocks login
  }
}
