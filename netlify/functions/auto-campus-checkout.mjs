import crypto from 'node:crypto';

export default async function handler(request) {
  if (request.method !== 'POST') {
    return Response.json({ success: false, code: 'method_not_allowed' }, { status: 405 });
  }

  const supabaseUrl = (Netlify.env.get('SUPABASE_URL') || '').replace(/\/+$/, '');
  const supabaseKey =
    Netlify.env.get('SUPABASE_SERVICE_ROLE_KEY') ||
    Netlify.env.get('SUPABASE_PUBLISHABLE_KEY') ||
    '';
  const cronSecret = Netlify.env.get('PUSH_CRON_SECRET') || '';

  if (!supabaseUrl || !supabaseKey || !cronSecret) {
    return Response.json({ success: false, code: 'server_unconfigured' }, { status: 500 });
  }

  let body;
  try {
    body = await request.json();
  } catch {
    return Response.json({ success: false, code: 'invalid_json' }, { status: 400 });
  }

  const teacherId = String(body?.teacher_id || '').trim();
  const timetableEntryId = String(body?.timetable_entry_id || '').trim();
  const deviceToken = String(body?.device_token || '').trim();
  const lat = Number(body?.lat);
  const lng = Number(body?.lng);
  const accuracyMeters =
    body?.accuracy_meters === null || body?.accuracy_meters === undefined
      ? null
      : Number(body.accuracy_meters);
  const isMocked = body?.is_mocked === true;

  if (!teacherId || !timetableEntryId || !deviceToken) {
    return Response.json({ success: false, code: 'missing_fields' }, { status: 400 });
  }
  if (!Number.isFinite(lat) || !Number.isFinite(lng)) {
    return Response.json({ success: false, code: 'invalid_coordinates' }, { status: 400 });
  }

  const tokenHash = crypto.createHash('sha256').update(deviceToken, 'utf8').digest('hex');

  try {
    const rpcRes = await fetch(`${supabaseUrl}/rest/v1/rpc/auto_campus_checkout_device`, {
      method: 'POST',
      headers: {
        apikey: supabaseKey,
        Authorization: `Bearer ${supabaseKey}`,
        'Content-Type': 'application/json',
      },
      body: JSON.stringify({
        p_teacher_id: teacherId,
        p_timetable_entry_id: timetableEntryId,
        p_token_hash: tokenHash,
        p_lat: lat,
        p_lng: lng,
        p_accuracy_meters: Number.isFinite(accuracyMeters) ? accuracyMeters : null,
        p_is_mocked: isMocked,
        p_cron_secret: cronSecret,
      }),
    });

    const text = await rpcRes.text();
    let parsed;
    try {
      parsed = JSON.parse(text);
    } catch {
      parsed = { success: false, code: 'rpc_error' };
    }

    if (!rpcRes.ok) {
      return Response.json(
        { success: false, code: 'rpc_rejected', status: rpcRes.status, detail: parsed },
        { status: rpcRes.status >= 400 && rpcRes.status < 500 ? rpcRes.status : 502 },
      );
    }

    return Response.json(parsed, { status: 200 });
  } catch (err) {
    console.error('[auto-campus-checkout] Forward error:', err?.message);
    return Response.json({ success: false, code: 'network_error' }, { status: 502 });
  }
}
