import { fetchActiveAppRelease } from './lib/app-release.mjs';
import { dispatchPushBatch } from './lib/push-senders.mjs';

const CORS_HEADERS = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'Authorization, Content-Type',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
};

function jsonWithCors(payload, status = 200) {
  return new Response(JSON.stringify(payload), {
    status,
    headers: {
      'Content-Type': 'application/json',
      ...CORS_HEADERS,
    },
  });
}

export default async function handler(request) {
  if (request.method === 'OPTIONS') {
    return new Response(null, { status: 204, headers: CORS_HEADERS });
  }
  if (request.method !== 'POST') {
    return jsonWithCors({ ok: false, code: 'method_not_allowed' }, 405);
  }

  const supabaseUrl = (Netlify.env.get('SUPABASE_URL') || '').replace(/\/+$/, '');
  const serviceRoleKey = Netlify.env.get('SUPABASE_SERVICE_ROLE_KEY') || '';
  const anonKey = Netlify.env.get('SUPABASE_PUBLISHABLE_KEY') || '';
  const supabaseKey = anonKey || serviceRoleKey;
  const cronSecret = Netlify.env.get('PUSH_CRON_SECRET') || '';

  if (!supabaseUrl || !supabaseKey) {
    return jsonWithCors({ ok: false, code: 'server_unconfigured' }, 500);
  }

  const authHeader = request.headers.get('authorization') || '';
  const match = authHeader.match(/^Bearer\s+(.+)$/i);
  const userJwt = match ? match[1].trim() : '';
  if (!userJwt) {
    return jsonWithCors({ ok: false, code: 'unauthorized' }, 401);
  }

  const userHeaders = {
    apikey: supabaseKey,
    Authorization: `Bearer ${userJwt}`,
    'Content-Type': 'application/json',
  };

  let callerId = '';
  try {
    const userRes = await fetch(`${supabaseUrl}/auth/v1/user`, {
      method: 'GET',
      headers: userHeaders,
    });
    if (!userRes.ok) {
      return jsonWithCors({ ok: false, code: 'unauthorized' }, 401);
    }
    const userData = await userRes.json();
    callerId = String(userData?.id || '').trim();
  } catch {
    return jsonWithCors({ ok: false, code: 'auth_check_failed' }, 502);
  }
  if (!callerId) {
    return jsonWithCors({ ok: false, code: 'unauthorized' }, 401);
  }

  const readHeaders = serviceRoleKey
    ? {
        apikey: serviceRoleKey,
        Authorization: `Bearer ${serviceRoleKey}`,
        'Content-Type': 'application/json',
      }
    : userHeaders;

  const profRes = await fetch(
    `${supabaseUrl}/rest/v1/profiles?id=eq.${encodeURIComponent(callerId)}&is_active=eq.true&select=role&limit=1`,
    { method: 'GET', headers: readHeaders },
  ).catch(() => null);
  const profRows = profRes && profRes.ok ? await profRes.json().catch(() => []) : [];
  const role = Array.isArray(profRows) && profRows[0]?.role ? String(profRows[0].role) : '';
  if (role !== 'super_admin') {
    return jsonWithCors({ ok: false, code: 'forbidden', message: 'Super Admin access required.' }, 403);
  }

  let body = {};
  try {
    body = await request.json();
  } catch {
    body = {};
  }

  const release = await fetchActiveAppRelease();
  const title = String(body?.title || release.title).trim();
  const message = String(body?.body || release.message).trim();
  const force = body?.force === true;
  const baseKey = String(body?.event_key || release.announcement_key).trim();
  const eventKey = force ? `${baseKey}_${Date.now()}` : baseKey;

  if (!title || !message) {
    return jsonWithCors({ ok: false, code: 'invalid_payload', message: 'Title and message are required.' }, 400);
  }

  let subsRes = await fetch(
    `${supabaseUrl}/rest/v1/push_subscriptions?enabled=eq.true&select=id,provider,endpoint,device_token,p256dh,auth,user_id,platform`,
    { method: 'GET', headers: readHeaders },
  );
  if (!subsRes.ok) {
    subsRes = await fetch(
      `${supabaseUrl}/rest/v1/push_subscriptions?enabled=eq.true&select=id,endpoint,p256dh,auth,user_id,platform`,
      { method: 'GET', headers: readHeaders },
    );
  }
  if (!subsRes.ok) {
    return jsonWithCors({ ok: false, code: 'subs_query_failed', status: subsRes.status }, 502);
  }
  const subs = (await subsRes.json().catch(() => [])) || [];

  let alreadyNotifiedUsers = new Set();
  if (!force && eventKey && serviceRoleKey) {
    const sentRes = await fetch(
      `${supabaseUrl}/rest/v1/push_event_dispatch_log?event_key=eq.${encodeURIComponent(eventKey)}&select=user_id`,
      { method: 'GET', headers: readHeaders },
    ).catch(() => null);
    if (sentRes && sentRes.ok) {
      const sentRows = await sentRes.json().catch(() => []);
      alreadyNotifiedUsers = new Set(
        (Array.isArray(sentRows) ? sentRows : []).map((r) => String(r.user_id || '').trim()).filter(Boolean),
      );
    }
  }

  const targetSubs = Array.isArray(subs)
    ? subs.filter((s) => !alreadyNotifiedUsers.has(String(s.user_id || '').trim()))
    : [];

  if (targetSubs.length === 0) {
    return jsonWithCors({
      ok: true,
      sent: 0,
      total_subscriptions: Array.isArray(subs) ? subs.length : 0,
      message: 'All enabled subscribers have already received this update notice.',
    });
  }

  const jobs = targetSubs.map((sub) => ({
    subscription_id: sub.id,
    provider: sub.provider || 'webpush',
    endpoint: sub.endpoint,
    device_token: sub.device_token,
    p256dh: sub.p256dh,
    auth: sub.auth,
    user_id: sub.user_id,
    timetable_entry_id: eventKey,
    reminder_type: 'server_event',
    title,
    body: message,
    url: '/downloads/ICDL.apk',
  }));

  const deliveredUsers = new Set();
  const { deliveredCount, goneEndpoints } = await dispatchPushBatch({
    jobs,
    env: Netlify.env,
    logTag: 'broadcast-app-update',
    onDelivered: (job) => {
      if (job.user_id) deliveredUsers.add(job.user_id);
    },
  });

  if (deliveredUsers.size > 0 && cronSecret) {
    const rpcHeaders = {
      apikey: supabaseKey,
      Authorization: `Bearer ${supabaseKey}`,
      'Content-Type': 'application/json',
    };
    await fetch(`${supabaseUrl}/rest/v1/rpc/record_server_event_push_results`, {
      method: 'POST',
      headers: rpcHeaders,
      body: JSON.stringify({
        p_cron_secret: cronSecret,
        p_sent: Array.from(deliveredUsers).map((uid) => ({
          user_id: uid,
          event_key: eventKey,
        })),
      }),
    }).catch(() => {});
  }

  if (goneEndpoints.length > 0 && serviceRoleKey) {
    await Promise.all(
      goneEndpoints.map((ep) =>
        fetch(
          `${supabaseUrl}/rest/v1/push_subscriptions?endpoint=eq.${encodeURIComponent(ep)}`,
          {
            method: 'PATCH',
            headers: readHeaders,
            body: JSON.stringify({ enabled: false, updated_at: new Date().toISOString() }),
          },
        ).catch(() => {}),
      ),
    );
  }

  return jsonWithCors({
    ok: true,
    sent: deliveredCount,
    total_subscriptions: subs.length,
    gone_cleaned: goneEndpoints.length,
    event_key: eventKey,
  });
}
