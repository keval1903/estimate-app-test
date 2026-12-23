// CCAI client portal: create and manage portal logins. ADMINS ONLY.
// Separate from Laminea's staff-manage-account: logins are <username>@ccaiportal.local
// and marked app_metadata.account_type = 'ccai_portal', so handle_new_user() never
// makes them staff (29_ccai_portal_users.sql).
//
// Actions (POST JSON, Authorization: Bearer <admin access token>):
//   CREATE          { client_id, username, password }
//   RESET_PASSWORD  { user_id, new_password }      -> client must change it on next login
//   SET_ACTIVE      { user_id, is_active }         -> disabled logins cannot sign in at all
//   DELETE          { user_id }
import { serve } from "https://deno.land/std@0.177.0/http/server.ts"
import { createClient } from "https://esm.sh/@supabase/supabase-js@2.38.4"

// Only the estimate app may call this from a browser. Extra origins: env ALLOWED_ORIGINS
// (comma separated). Local development (localhost / LAN on port 5173) is allowed too.
const DEFAULT_ORIGINS = ['https://estimate-app-test.vercel.app']
function allowedOrigin(origin: string | null): string {
  if (!origin) return DEFAULT_ORIGINS[0]
  const extra = (Deno.env.get('ALLOWED_ORIGINS') || '').split(',').map(s => s.trim()).filter(Boolean)
  if ([...DEFAULT_ORIGINS, ...extra].includes(origin)) return origin
  if (/^http:\/\/(localhost|127\.0\.0\.1|192\.168\.\d{1,3}\.\d{1,3}):5173$/.test(origin)) return origin
  return DEFAULT_ORIGINS[0]
}

const EMAIL_DOMAIN = 'ccaiportal.local'
const BAN_FOREVER = '876000h' // ~100 years

serve(async (req: Request) => {
  const cors = {
    'Access-Control-Allow-Origin': allowedOrigin(req.headers.get('origin')),
    'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
    'Vary': 'Origin',
  }
  const json = (body: unknown, status = 200) =>
    new Response(JSON.stringify(body), { status, headers: { ...cors, 'Content-Type': 'application/json' } })

  if (req.method === 'OPTIONS') return new Response('ok', { headers: cors })
  if (req.method !== 'POST') return json({ error: 'Method not allowed' }, 405)

  try {
    const supabaseAdmin = createClient(Deno.env.get('SUPABASE_URL')!, Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!)

    // ---- Caller must be an active ADMIN with a live staff session ----
    const token = (req.headers.get('authorization') || '').replace('Bearer ', '')
    if (!token) return json({ error: 'Unauthorized' }, 401)
    const { data: { user }, error: authErr } = await supabaseAdmin.auth.getUser(token)
    if (authErr || !user) return json({ error: 'Unauthorized' }, 401)

    const { data: admin } = await supabaseAdmin
      .from('user_roles')
      .select('id, role, is_active, session_expires_at')
      .eq('id', user.id)
      .maybeSingle()
    const sessionOk = admin?.session_expires_at && new Date(admin.session_expires_at).getTime() > Date.now()
    if (!admin || admin.role !== 'ADMIN' || !admin.is_active || !sessionOk) {
      return json({ error: 'Only an admin can manage portal logins.' }, 403)
    }

    const payload = await req.json()
    const { action } = payload

    // Every action except CREATE works on an existing portal login only.
    async function portalUser(userId: unknown) {
      if (!userId || typeof userId !== 'string') throw new Error('Missing user_id')
      const { data, error } = await supabaseAdmin.from('ccai_portal_users').select('id, username').eq('id', userId).maybeSingle()
      if (error || !data) throw new Error('Portal login not found.')
      return data
    }

    if (action === 'CREATE') {
      const { client_id, username, password } = payload
      const uname = String(username || '').trim().toLowerCase()
      if (!/^[a-z0-9][a-z0-9._-]{2,29}$/.test(uname)) {
        throw new Error('Username: 3–30 letters or numbers (dots, dashes and underscores allowed).')
      }
      if (typeof password !== 'string' || password.length < 8) {
        throw new Error('Password must be at least 8 characters.')
      }

      const { data: client } = await supabaseAdmin
        .from('clients').select('id, name, platform').eq('id', client_id).maybeSingle()
      if (!client) throw new Error('Client not found.')
      if (client.platform !== 'ccai') throw new Error('Portal logins are for CCAI clients only.')

      const { data: existing } = await supabaseAdmin
        .from('ccai_portal_users').select('id').eq('client_id', client_id).maybeSingle()
      if (existing) throw new Error('This client already has a portal login.')

      const { data: taken } = await supabaseAdmin
        .from('ccai_portal_users').select('id').eq('username', uname).maybeSingle()
      if (taken) throw new Error(`Username "${uname}" is already in use.`)

      const { data: created, error: createErr } = await supabaseAdmin.auth.admin.createUser({
        email: `${uname}@${EMAIL_DOMAIN}`,
        password,
        email_confirm: true,
        app_metadata: { account_type: 'ccai_portal' },
      })
      if (createErr || !created?.user) {
        const msg = String(createErr?.message || '')
        if (/already|registered|exists/i.test(msg)) throw new Error(`Username "${uname}" is already in use.`)
        throw createErr || new Error('Could not create the login.')
      }
      const authId = created.user.id

      try {
        // Belt and braces: a portal login must never have a staff row.
        await supabaseAdmin.from('user_roles').delete().eq('id', authId)
        const { error: insErr } = await supabaseAdmin.from('ccai_portal_users').insert({
          id: authId,
          client_id,
          username: uname,
          is_active: true,
          must_change_password: true,
          created_by: admin.id,
        })
        if (insErr) throw insErr
      } catch (e) {
        await supabaseAdmin.auth.admin.deleteUser(authId)
        throw e
      }
      return json({ success: true, user_id: authId, username: uname })
    }

    if (action === 'RESET_PASSWORD') {
      const pu = await portalUser(payload.user_id)
      const { new_password } = payload
      if (typeof new_password !== 'string' || new_password.length < 8) {
        throw new Error('Password must be at least 8 characters.')
      }
      const { error } = await supabaseAdmin.auth.admin.updateUserById(pu.id, { password: new_password })
      if (error) throw error
      await supabaseAdmin.from('ccai_portal_users').update({ must_change_password: true }).eq('id', pu.id)
      return json({ success: true })
    }

    if (action === 'SET_ACTIVE') {
      const pu = await portalUser(payload.user_id)
      const active = payload.is_active === true
      const { error } = await supabaseAdmin.auth.admin.updateUserById(pu.id, { ban_duration: active ? 'none' : BAN_FOREVER })
      if (error) throw error
      const { error: upErr } = await supabaseAdmin.from('ccai_portal_users').update({ is_active: active }).eq('id', pu.id)
      if (upErr) throw upErr
      return json({ success: true, is_active: active })
    }

    if (action === 'DELETE') {
      const pu = await portalUser(payload.user_id)
      // Deleting the auth user removes the ccai_portal_users row too (ON DELETE CASCADE).
      const { error } = await supabaseAdmin.auth.admin.deleteUser(pu.id)
      if (error) throw error
      return json({ success: true })
    }

    return json({ error: 'Invalid action' }, 400)
  } catch (err: any) {
    return json({ error: err?.message || 'Failed' }, 400)
  }
})
