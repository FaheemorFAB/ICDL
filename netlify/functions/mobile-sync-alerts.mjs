import crypto from 'node:crypto';
import { fetchActiveAppRelease, injectLegacyAppUpdateEvent } from './lib/app-release.mjs';

export default async function handler(request) {
  if (request.method !== 'POST') {
    return Response.json({ success: false, code: 'method_not_allowed' }, { status: 405 });
  }

  const supabaseUrl = (Netlify.env.get('SUPABASE_URL') || '').replace(/\/+$/, '');
  const serviceRoleKey = Netlify.env.get('SUPABASE_SERVICE_ROLE_KEY') || '';
  const supabaseKey =
    serviceRoleKey || Netlify.env.get('SUPABASE_PUBLISHABLE_KEY') || '';
  const cronSecret = Netlify.env.get('PUSH_CRON_SECRET') || '';

  if (!supabaseUrl || !supabaseKey) {
    return Response.json({ success: false, code: 'server_unconfigured' }, { status: 500 });
  }

  let body;
  try {
    body = await request.json();
  } catch {
    return Response.json({ success: false, code: 'invalid_json' }, { status: 400 });
  }

  const userId = String(body?.user_id || '').trim();
  const deviceToken = String(body?.device_token || '').trim();
  const sinceMs = Number(body?.since_ms || 0);
  const appBuildRaw = Number(body?.app_build);
  const appBuild =
    Number.isFinite(appBuildRaw) && appBuildRaw > 0 ? Math.floor(appBuildRaw) : 1;

  if (!userId || !deviceToken) {
    return Response.json({ success: false, code: 'missing_fields' }, { status: 400 });
  }

  const releasePromise = fetchActiveAppRelease();

  const tokenHash = crypto.createHash('sha256').update(deviceToken, 'utf8').digest('hex');
  const headers = {
    apikey: supabaseKey,
    Authorization: `Bearer ${supabaseKey}`,
    'Content-Type': 'application/json',
  };

  // Prefer single transactional security-definer RPC when migration is present.
  if (cronSecret) {
    try {
      const rpcRes = await fetch(`${supabaseUrl}/rest/v1/rpc/sync_device_background_events`, {
        method: 'POST',
        headers,
        body: JSON.stringify({
          p_user_id: userId,
          p_token_hash: tokenHash,
          p_since_ms: Number.isFinite(sinceMs) && sinceMs > 0 ? Math.floor(sinceMs) : 0,
          p_cron_secret: cronSecret,
        }),
      });
      if (rpcRes.ok) {
        const payload = await rpcRes.json();
        const release = await releasePromise;
        return Response.json(injectLegacyAppUpdateEvent(payload, appBuild, release), { status: 200 });
      }
      if (rpcRes.status !== 404 && !serviceRoleKey) {
        const errText = await rpcRes.text();
        return Response.json(
          { success: false, code: 'rpc_rejected', status: rpcRes.status, detail: errText },
          { status: 502 },
        );
      }
    } catch (err) {
      if (!serviceRoleKey) {
        console.error('[mobile-sync-alerts] RPC error:', err?.message);
        return Response.json({ success: false, code: 'network_error' }, { status: 502 });
      }
    }
  }

  // Fallback when SUPABASE_SERVICE_ROLE_KEY is present and sync RPC isn't installed yet.
  if (!serviceRoleKey) {
    return Response.json({ success: false, code: 'sync_rpc_missing' }, { status: 501 });
  }

  try {
    const tokenCheck = await fetch(
      `${supabaseUrl}/rest/v1/device_checkout_tokens?user_id=eq.${encodeURIComponent(userId)}&token_hash=eq.${encodeURIComponent(tokenHash)}&select=id&limit=1`,
      { method: 'GET', headers },
    );
    const tokenRows = tokenCheck.ok ? await tokenCheck.json() : [];
    if (!Array.isArray(tokenRows) || tokenRows.length === 0) {
      return Response.json({ success: false, code: 'unauthorized' }, { status: 401 });
    }

    const profRes = await fetch(
      `${supabaseUrl}/rest/v1/profiles?id=eq.${encodeURIComponent(userId)}&is_active=eq.true&select=role&limit=1`,
      { method: 'GET', headers },
    );
    const profRows = profRes.ok ? await profRes.json() : [];
    const role = Array.isArray(profRows) && profRows[0]?.role ? String(profRows[0].role) : '';
    if (!role) {
      return Response.json({ success: false, code: 'inactive' }, { status: 403 });
    }

    const istFormatter = new Intl.DateTimeFormat('en-CA', {
      timeZone: 'Asia/Kolkata',
      year: 'numeric',
      month: '2-digit',
      day: '2-digit',
    });
    const todayStr = istFormatter.format(new Date());
    const sinceIso = new Date(
      Number.isFinite(sinceMs) && sinceMs > 0 ? sinceMs : Date.now() - 2 * 3600 * 1000,
    ).toISOString();

    if (role === 'teacher' || role === 'manager') {
      const [ttRes, caRes, taRes] = await Promise.all([
        fetch(
          `${supabaseUrl}/rest/v1/timetable_schedules?teacher_id=eq.${encodeURIComponent(userId)}&select=id,subject_name,start_time,end_time,room,day_of_week,created_at`,
          { method: 'GET', headers },
        ),
        fetch(
          `${supabaseUrl}/rest/v1/class_attendance?teacher_id=eq.${encodeURIComponent(userId)}&select=id,timetable_entry_id,subject_name,scheduled_start,scheduled_end,status,leave_status,leave_reviewed_at,date,check_in_time,updated_at&date=gte.${todayStr}`,
          { method: 'GET', headers },
        ),
        fetch(
          `${supabaseUrl}/rest/v1/teacher_attendance?teacher_id=eq.${encodeURIComponent(userId)}&date=eq.${todayStr}&select=id,status,leave_status,leave_reviewed_at,date`,
          { method: 'GET', headers },
        ),
      ]);

      const ttRows = ttRes.ok ? await ttRes.json() : [];
      const caRowsAll = caRes.ok ? await caRes.json() : [];
      const caRows = (Array.isArray(caRowsAll) ? caRowsAll : []).filter((r) => r.date === todayStr);
      const taRows = taRes.ok ? await taRes.json() : [];

      const attBySlot = new Map();
      for (const r of caRows) {
        attBySlot.set(r.timetable_entry_id, r);
      }

      const onLeaveToday = Array.isArray(taRows)
        ? taRows.some((r) => r.status === 'L' || r.leave_status === 'pending' || r.leave_status === 'approved')
        : false;
      const leaveEntryIds = caRows
        .filter((r) => r.status === 'L' || r.leave_status === 'pending' || r.leave_status === 'approved')
        .map((r) => r.timetable_entry_id)
        .filter(Boolean);

      const timetable = (Array.isArray(ttRows) ? ttRows : []).map((t) => {
        const rec = attBySlot.get(t.id);
        const marked = Boolean(rec && (rec.status === 'P' || rec.status === 'checked_in'));
        const onLeave = Boolean(rec && (rec.status === 'L' || rec.leave_status === 'pending' || rec.leave_status === 'approved'));
        return {
          id: t.id,
          subject: t.subject_name,
          startTime: t.start_time,
          endTime: t.end_time,
          room: (t.room || '').trim() || 'Campus',
          dayOfWeek: t.day_of_week,
          checkedIn: marked,
          checkedOut: marked,
          onLeave,
        };
      });

      const events = [];
      for (const t of Array.isArray(ttRows) ? ttRows : []) {
        if (t.created_at && t.created_at > sinceIso) {
          events.push({
            event_key: `shift_new_${t.id}_${Date.parse(t.created_at)}`,
            title: `Shift Assigned — ${t.subject_name}`,
            body: `${t.start_time} - ${t.end_time} · ${(t.room || '').trim() || 'Campus'} (${t.day_of_week})`,
            channel: 'icdl_class_assignments',
          });
        }
      }
      for (const ta of Array.isArray(taRows) ? taRows : []) {
        if ((ta.leave_status === 'approved' || ta.leave_status === 'declined') && ta.leave_reviewed_at && ta.leave_reviewed_at > sinceIso) {
          events.push({
            event_key: `leave_${ta.id}_${ta.leave_status}`,
            title: ta.leave_status === 'approved' ? 'Leave Approved' : 'Leave Declined',
            body: `Your leave for ${ta.date} was ${ta.leave_status}.`,
            channel: 'icdl_class_assignments',
          });
        }
      }
      for (const ca of Array.isArray(caRowsAll) ? caRowsAll : []) {
        if ((ca.leave_status === 'approved' || ca.leave_status === 'declined') && ca.leave_reviewed_at && ca.leave_reviewed_at > sinceIso) {
          events.push({
            event_key: `shift_leave_${ca.id}_${ca.leave_status}`,
            title: ca.leave_status === 'approved' ? `Shift Leave Approved — ${ca.subject_name}` : `Shift Leave Declined — ${ca.subject_name}`,
            body: `${ca.scheduled_start} - ${ca.scheduled_end} on ${ca.date} was ${ca.leave_status}.`,
            channel: 'icdl_class_assignments',
          });
        }
      }

      const release = await releasePromise;
      return Response.json(
        injectLegacyAppUpdateEvent(
          {
            success: true,
            role,
            today: todayStr,
            server_ms: Date.now(),
            on_leave_today: onLeaveToday,
            leave_entry_ids: leaveEntryIds,
            timetable,
            events,
          },
          appBuild,
          release,
        ),
      );
    }

    // super_admin fallback
    const [caRes, taRes, profsRes] = await Promise.all([
      fetch(
        `${supabaseUrl}/rest/v1/class_attendance?date=eq.${todayStr}&select=id,teacher_id,subject_name,scheduled_start,scheduled_end,status,leave_status,leave_reason,check_in_time,updated_at,created_at`,
        { method: 'GET', headers },
      ),
      fetch(
        `${supabaseUrl}/rest/v1/teacher_attendance?date=eq.${todayStr}&select=id,teacher_id,status,leave_status,leave_reason,check_in_time,created_at`,
        { method: 'GET', headers },
      ),
      fetch(
        `${supabaseUrl}/rest/v1/profiles?role=in.(teacher,manager)&select=id,full_name`,
        { method: 'GET', headers },
      ),
    ]);
    const nameMap = new Map();
    for (const p of (profsRes.ok ? await profsRes.json() : []) || []) {
      nameMap.set(p.id, p.full_name || 'Staff');
    }
    const events = [];
    for (const ca of (caRes.ok ? await caRes.json() : []) || []) {
      const ts = ca.check_in_time || ca.updated_at || ca.created_at;
      if (ts && ts > sinceIso && (ca.status === 'checked_in' || ca.status === 'P')) {
        const name = nameMap.get(ca.teacher_id) || 'Staff';
        events.push({
          event_key: `adm_cls_${ca.id}_${ca.status}`,
          title: `Shift Check-In — ${name}`,
          body: `${ca.subject_name} · ${ca.scheduled_start} - ${ca.scheduled_end}`,
          channel: 'icdl_admin_attendance',
        });
      }
      const lTs = ca.updated_at || ca.created_at;
      if (lTs && lTs > sinceIso && ca.leave_status === 'pending') {
        const name = nameMap.get(ca.teacher_id) || 'Staff';
        events.push({
          event_key: `adm_shift_leave_${ca.id}_${ca.leave_status}`,
          title: `Shift Leave Request — ${name}`,
          body: `${ca.subject_name} (${ca.scheduled_start} - ${ca.scheduled_end}) · ${ca.leave_reason || 'No reason'}`,
          channel: 'icdl_admin_attendance',
        });
      }
    }
    for (const ta of (taRes.ok ? await taRes.json() : []) || []) {
      const ts = ta.check_in_time || ta.created_at;
      if (ts && ts > sinceIso && (ta.leave_status === 'pending' || ta.status === 'P')) {
        const name = nameMap.get(ta.teacher_id) || 'Faculty';
        events.push({
          event_key: `adm_daily_${ta.id}_${ta.status}_${ta.leave_status}`,
          title: ta.leave_status === 'pending' ? `Leave Request — ${name}` : `Attendance Marked — ${name}`,
          body: ta.leave_status === 'pending' ? `Requested leave (${ta.leave_reason || 'No reason'}).` : 'Marked Present at campus.',
          channel: 'icdl_admin_attendance',
        });
      }
    }

    const release = await releasePromise;
    return Response.json(
      injectLegacyAppUpdateEvent(
        {
          success: true,
          role,
          today: todayStr,
          server_ms: Date.now(),
          on_leave_today: false,
          timetable: [],
          events,
        },
        appBuild,
        release,
      ),
    );
  } catch (err) {
    console.error('[mobile-sync-alerts] Fallback error:', err?.message);
    return Response.json({ success: false, code: 'network_error' }, { status: 502 });
  }
}
