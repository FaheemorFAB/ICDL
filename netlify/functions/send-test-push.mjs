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
  const supabaseKey =
    Netlify.env.get('SUPABASE_PUBLISHABLE_KEY') ||
    Netlify.env.get('SUPABASE_SERVICE_ROLE_KEY') ||
    '';

  if (!supabaseUrl || !supabaseKey) {
    return jsonWithCors({ ok: false, code: 'server_unconfigured' }, 500);
  }

  const authHeader = request.headers.get('authorization') || '';
  const match = authHeader.match(/^Bearer\s+(.+)$/i);
  const userJwt = match ? match[1].trim() : '';
  if (!userJwt) {
    return jsonWithCors({ ok: false, code: 'unauthorized' }, 401);
  }

  let body = {};
  try {
    body = await request.json();
  } catch {
    body = {};
  }
  const targetEndpoint = typeof body?.endpoint === 'string' ? body.endpoint.trim() : '';

  const userHeaders = {
    apikey: supabaseKey,
    Authorization: `Bearer ${userJwt}`,
    'Content-Type': 'application/json',
  };

  let userId = '';
  try {
    const userRes = await fetch(`${supabaseUrl}/auth/v1/user`, {
      method: 'GET',
      headers: userHeaders,
    });
    if (!userRes.ok) {
      return jsonWithCors({ ok: false, code: 'unauthorized' }, 401);
    }
    const userData = await userRes.json();
    userId = String(userData?.id || '').trim();
  } catch {
    return jsonWithCors({ ok: false, code: 'auth_check_failed' }, 502);
  }

  if (!userId) {
    return jsonWithCors({ ok: false, code: 'unauthorized' }, 401);
  }

  const clientSub = body?.subscription && typeof body.subscription === 'object'
    ? {
        id: 'client-direct',
        provider: 'webpush',
        endpoint: String(body.subscription.endpoint || '').trim(),
        device_token: null,
        p256dh: String(body.subscription.p256dh || '').trim(),
        auth: String(body.subscription.auth || '').trim(),
        platform: String(body.subscription.platform || 'web_browser').trim(),
      }
    : null;
  const hasValidClientSub = Boolean(
    clientSub &&
      clientSub.endpoint.startsWith('https://') &&
      clientSub.p256dh &&
      clientSub.auth,
  );

  let subs = [];
  let subsQueryErrorStatus = 0;
  try {
    let subsRes = await fetch(
      `${supabaseUrl}/rest/v1/push_subscriptions?user_id=eq.${encodeURIComponent(userId)}&enabled=eq.true&select=id,provider,endpoint,device_token,p256dh,auth,platform`,
      { method: 'GET', headers: userHeaders },
    );
    if (!subsRes.ok) {
      subsRes = await fetch(
        `${supabaseUrl}/rest/v1/push_subscriptions?user_id=eq.${encodeURIComponent(userId)}&enabled=eq.true&select=id,endpoint,p256dh,auth,platform`,
        { method: 'GET', headers: userHeaders },
      );
    }
    if (!subsRes.ok) {
      subsQueryErrorStatus = subsRes.status;
    } else {
      const rawSubs = await subsRes.json();
      subs = Array.isArray(rawSubs) ? rawSubs : [];
    }
  } catch {
    subsQueryErrorStatus = 502;
  }

  if (targetEndpoint && subs.length > 0) {
    const matching = subs.filter((s) => s.endpoint === targetEndpoint);
    if (matching.length > 0) {
      subs = matching;
    }
  }

  if (subs.length === 0 && hasValidClientSub) {
    // Fallback to the authenticated caller's live Web Push browser subscription,
    // and best-effort persist it if the table exists.
    subs = [clientSub];
    fetch(`${supabaseUrl}/rest/v1/rpc/upsert_push_subscription`, {
      method: 'POST',
      headers: userHeaders,
      body: JSON.stringify({
        p_endpoint: clientSub.endpoint,
        p_p256dh: clientSub.p256dh,
        p_auth: clientSub.auth,
        p_platform: clientSub.platform,
        p_timezone: 'Asia/Kolkata',
      }),
    }).catch(() => {});
  }

  if (subs.length === 0) {
    if (subsQueryErrorStatus > 0) {
      return jsonWithCors(
        { ok: false, code: 'subs_query_failed', status: subsQueryErrorStatus },
        502,
      );
    }
    return jsonWithCors({
      ok: false,
      code: 'no_subscriptions',
      subscriptions: 0,
      sent: 0,
    });
  }

  const jobs = subs.map((sub) => ({
    subscription_id: sub.id,
    provider: sub.provider || 'webpush',
    endpoint: sub.endpoint,
    device_token: sub.device_token,
    p256dh: sub.p256dh,
    auth: sub.auth,
    user_id: userId,
    timetable_entry_id: 'self-test',
    reminder_type: 'test',
    title: 'ICDL Closed-App Alerts Ready',
    body: 'Live server push verified. You will receive -15m check-in & check-out reminders even when ICDL is closed.',
  }));

  const { deliveredCount, goneEndpoints, missingProviders } = await dispatchPushBatch({
    jobs,
    env: Netlify.env,
    logTag: 'send-test-push',
  });

  if (goneEndpoints.length > 0) {
    await Promise.all(
      goneEndpoints.map((ep) =>
        fetch(`${supabaseUrl}/rest/v1/rpc/disable_push_subscription`, {
          method: 'POST',
          headers: userHeaders,
          body: JSON.stringify({ p_endpoint: ep }),
        }).catch(() => {}),
      ),
    );
  }

  const code =
    deliveredCount > 0
      ? 'delivered'
      : missingProviders.length > 0
        ? `missing_provider_${missingProviders.join('_')}`
        : goneEndpoints.length > 0
          ? 'subscription_expired'
          : 'delivery_rejected';

  return jsonWithCors({
    ok: deliveredCount > 0,
    code,
    subscriptions: subs.length,
    sent: deliveredCount,
    cleaned: goneEndpoints.length,
    missing_providers: missingProviders,
  });
}
