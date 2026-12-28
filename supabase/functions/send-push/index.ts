import { serve } from "https://deno.land/std@0.177.0/http/server.ts"
import { createClient } from "https://esm.sh/@supabase/supabase-js@2.38.4"
import webpush from "npm:web-push@3.6.7"

const VAPID_PUBLIC = Deno.env.get('VAPID_PUBLIC_KEY')
const VAPID_PRIVATE = Deno.env.get('VAPID_PRIVATE_KEY')
const PUSH_WEBHOOK_SECRET = Deno.env.get('PUSH_WEBHOOK_SECRET')

if (VAPID_PUBLIC && VAPID_PRIVATE) {
  webpush.setVapidDetails('mailto:admin@ccai.in', VAPID_PUBLIC, VAPID_PRIVATE)
}

serve(async (req: Request) => {
  try {
    if (!PUSH_WEBHOOK_SECRET) {
      console.error('PUSH_WEBHOOK_SECRET is not configured')
      return new Response('Server configuration error', { status: 500 })
    }

    const authHeader = req.headers.get('authorization')
    if (authHeader !== `Bearer ${PUSH_WEBHOOK_SECRET}`) {
      return new Response('Unauthorized', { status: 401 })
    }

    if (!VAPID_PUBLIC || !VAPID_PRIVATE) {
      return new Response('VAPID keys not configured', { status: 500 })
    }

    const payload = await req.json()
    // Database webhook payload sends the new record in `record`
    const outboxId = payload.record?.id || payload.id
    if (!outboxId) return new Response('Missing outbox ID', { status: 400 })

    const supabaseUrl = Deno.env.get('SUPABASE_URL')!
    const serviceRoleKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!
    const supabase = createClient(supabaseUrl, serviceRoleKey)

    // Atomically claim the outbox row
    const { data: claim, error: claimErr } = await supabase
      .from('notification_outbox')
      .update({ processing_lease_until: new Date(Date.now() + 60000).toISOString() })
      .eq('id', outboxId)
      .is('processed_at', null)
      .or(`processing_lease_until.is.null,processing_lease_until.lt.${new Date().toISOString()}`)
      .select('*')
      .single()

    if (claimErr || !claim) {
      return new Response('Already processing or processed', { status: 200 })
    }

    let activeTargetIds = new Set<string>()

    if (claim.target_audience === 'USER' && claim.target_user_id) {
      // Send only to the specified user
      activeTargetIds.add(claim.target_user_id)
    } else if (claim.target_audience === 'STAFF') {
      // Broadcast to all active staff/admins
      const { data: activeStaff } = await supabase
        .from('user_roles')
        .select('id')
        .in('role', ['STAFF', 'ADMIN'])
        .eq('is_active', true)
        
      activeTargetIds = new Set((activeStaff || []).map(r => r.id))
    }

    const { data: allSubs, error: subsErr } = await supabase
      .from('push_subscriptions')
      .select('id, user_id, endpoint, keys_p256dh, keys_auth')

    const subs = (allSubs || []).filter(s => activeTargetIds.has(s.user_id))

    if (subsErr || subs.length === 0) {
      await supabase.from('notification_outbox').update({ processed_at: new Date().toISOString() }).eq('id', outboxId)
      return new Response('No subscriptions or no active targets', { status: 200 })
    }

    // Determine notification content based on event_type
    let title = 'Laminea Code Finder'
    let body = 'New activity in Customer Enquiries'
    let url = '/laminea/customer-enquiries'

    if (claim.event_type === 'NEW_ENQUIRY') {
      body = 'A customer submitted a new enquiry'
    } else if (claim.event_type === 'NEW_MESSAGE') {
      body = claim.target_audience === 'USER' ? 'You have a new message from Support' : 'A customer sent a new message'
      url = claim.target_audience === 'USER' ? '/app/chat' : '/laminea/customer-enquiries'
    } else if (claim.event_type === 'NEW_STAFF_MESSAGE') {
      body = 'You have a new message from Support'
      url = '/app/chat'
    } else if (claim.event_type === 'PROPOSAL_RESPONSE') {
      body = `Customer responded to a proposal: ${claim.event_payload.response}`
    } else if (claim.event_type === 'ORDER_PLACED') {
      const no = claim.event_payload?.enquiry_number
      body = `A customer placed an order${no ? ` (enquiry #${no})` : ''}`
    } else if (claim.event_type === 'ENQUIRY_CONFIRMED') {
      // To the customer: must open the customer portal, not a staff page.
      const no = claim.event_payload?.enquiry_number
      body = `Your enquiry${no ? ` #${no}` : ''} is confirmed. Tap to place your order.`
      url = '/app/enquiries'
    } else if (claim.event_type === 'PROPOSAL_SUBMITTED') {
      body = 'We have replied to your enquiry. Tap to see it.'
      url = '/app/enquiries'
    }

    // Staff: open the exact enquiry (or that customer's chat), not only the list.
    if (url === '/laminea/customer-enquiries') {
      const enquiryId = claim.event_payload?.enquiry_id
      let customerId = claim.event_payload?.user_id
      if (!customerId && enquiryId) {
        const { data: enq } = await supabase.from('code_finder_enquiries')
          .select('code_finder_user_id').eq('id', enquiryId).maybeSingle()
        customerId = enq?.code_finder_user_id
      }
      if (customerId) {
        url += `/${customerId}${enquiryId ? `?enquiry=${enquiryId}` : '?tab=chat'}`
      }
    }

    const pushPayload = JSON.stringify({
      title,
      body,
      url,
      tag: claim.notification_tag
    })

    // Fetch existing delivery logs to deduplicate per device
    const { data: logs } = await supabase
      .from('push_delivery_log')
      .select('subscription_id')
      .eq('outbox_id', outboxId)
      .eq('status', 'SUCCESS')
    
    const successfulSubs = new Set((logs || []).map(l => l.subscription_id))
    let hasFailures = false

    // All devices at the same time, so one slow device does not hold up the others.
    await Promise.all(subs.map(async (sub) => {
      if (successfulSubs.has(sub.id)) return; // Already succeeded

      const pushSub = {
        endpoint: sub.endpoint,
        keys: {
          p256dh: sub.keys_p256dh,
          auth: sub.keys_auth
        }
      }

      try {
        // High urgency: phones deliver it right away even when the screen is off.
        // The default ("normal") lets the phone hold it back to save battery.
        await webpush.sendNotification(pushSub, pushPayload, { urgency: 'high' })
        
        await supabase.from('push_delivery_log').upsert({
          outbox_id: outboxId,
          subscription_id: sub.id,
          status: 'SUCCESS',
          attempted_at: new Date().toISOString()
        }, { onConflict: 'outbox_id,subscription_id' })
        
        await supabase.from('push_subscriptions')
          .update({ last_success_at: new Date().toISOString(), failure_count: 0 })
          .eq('id', sub.id)

      } catch (err: any) {
        console.error(`Push failed for sub ${sub.id}:`, err)
        
        const isExpired = err.statusCode === 404 || err.statusCode === 410
        const errDetail = err.statusCode ? `FAILED-${err.statusCode}` : 'FAILED-UNKNOWN'
        
        await supabase.from('push_delivery_log').upsert({
          outbox_id: outboxId,
          subscription_id: sub.id,
          status: isExpired ? 'EXPIRED' : errDetail,
          attempted_at: new Date().toISOString()
        }, { onConflict: 'outbox_id,subscription_id' })

        if (isExpired) {
          await supabase.from('push_subscriptions').delete().eq('id', sub.id)
        } else {
          hasFailures = true
          // Increment failure count, could delete if > 3
          const { data: currentSub } = await supabase.from('push_subscriptions').select('failure_count').eq('id', sub.id).single()
          if (currentSub && currentSub.failure_count >= 3) {
             await supabase.from('push_subscriptions').delete().eq('id', sub.id)
          } else {
             await supabase.from('push_subscriptions').update({ failure_count: (currentSub?.failure_count || 0) + 1 }).eq('id', sub.id)
          }
        }
      }
    }))

    if (hasFailures && claim.retry_count < claim.max_retries) {
      const backoff = Math.pow(2, claim.retry_count) * 60000 // 1m, 2m, 4m
      await supabase.from('notification_outbox')
        .update({
          retry_count: claim.retry_count + 1,
          next_retry_at: new Date(Date.now() + backoff).toISOString(),
          processing_lease_until: null
        })
        .eq('id', outboxId)
    } else {
      await supabase.from('notification_outbox')
        .update({ processed_at: new Date().toISOString(), processing_lease_until: null })
        .eq('id', outboxId)
    }

    return new Response(JSON.stringify({ success: true }), { headers: { 'Content-Type': 'application/json' } })

  } catch (err: any) {
    console.error(err)
    return new Response(JSON.stringify({ error: err.message }), { status: 500 })
  }
})
