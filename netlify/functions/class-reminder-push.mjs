import { fetchActiveAppRelease } from './lib/app-release.mjs';
import { dispatchPushBatch } from './lib/push-senders.mjs';

export default async function handler() {
  const supabaseUrl = (Netlify.env.get('SUPABASE_URL') || '').replace(/\/+$/, '');
  const supabaseKey =
    Netlify.env.get('SUPABASE_SERVICE_ROLE_KEY') ||
    Netlify.env.get('SUPABASE_PUBLISHABLE_KEY') ||
    '';
  const cronSecret = Netlify.env.get('PUSH_CRON_SECRET') || '';
  const vapidPublicKey = Netlify.env.get('VAPID_PUBLIC_KEY') || '';
  const vapidPrivateKey = Netlify.env.get('VAPID_PRIVATE_KEY') || '';

  if (!supabaseUrl || !supabaseKey || !cronSecret || !vapidPublicKey || !vapidPrivateKey) {
    console.warn('[class-reminder-push] Missing required environment variables');
    return Response.json({ ok: false, reason: 'missing_env' }, { status: 200 });
  }

  const rpcHeaders = {
    apikey: supabaseKey,
    Authorization: `Bearer ${supabaseKey}`,
    'Content-Type': 'application/json',
  };

  // Check-in-only mode: do not run overdue check-out flagging sweep.
  const sweptCount = 0;

  // Step B: Query due pre-class / check-out reminder jobs.
  let dueRes;
  try {
    dueRes = await fetch(`${supabaseUrl}/rest/v1/rpc/get_due_class_push_jobs`, {
      method: 'POST',
      headers: rpcHeaders,
      body: JSON.stringify({ p_cron_secret: cronSecret }),
    });
  } catch (err) {
    console.error('[class-reminder-push] RPC fetch failed:', err);
    return Response.json({ ok: false, reason: 'network_error' }, { status: 500 });
  }

  if (!dueRes.ok) {
    const errText = await dueRes.text();
    console.warn('[class-reminder-push] RPC error:', dueRes.status, errText);
    return Response.json({ ok: false, status: dueRes.status }, { status: 200 });
  }

  const rawDueJobs = await dueRes.json();
  const reminderJobs = Array.isArray(rawDueJobs) ? rawDueJobs : [];

  // Step C: Fetch unnotified flagged shift alerts for Super Admin & affected Teacher.
  let flaggedJobs = [];
  try {
    const flagRes = await fetch(`${supabaseUrl}/rest/v1/rpc/get_unnotified_flagged_class_jobs`, {
      method: 'POST',
      headers: rpcHeaders,
      body: JSON.stringify({ p_cron_secret: cronSecret }),
    });
    if (flagRes.ok) {
      const rawFlagged = await flagRes.json();
      if (Array.isArray(rawFlagged)) {
        flaggedJobs = rawFlagged.map((f) => ({
          ...f,
          user_id: f.recipient_user_id,
          reminder_date: f.rem_date,
          reminder_type: 'checkout_flagged',
          is_flagged_alert: true,
        }));
      }
    }
  } catch (err) {
    console.warn('[class-reminder-push] Flagged jobs query error:', err?.message);
  }

  // Step D: Fetch server-committed event alerts (new shifts, leave decisions, check-ins).
  let serverEventJobs = [];
  try {
    const evRes = await fetch(`${supabaseUrl}/rest/v1/rpc/get_due_server_event_push_jobs`, {
      method: 'POST',
      headers: rpcHeaders,
      body: JSON.stringify({ p_cron_secret: cronSecret }),
    });
    if (evRes.ok) {
      const rawEvents = await evRes.json();
      if (Array.isArray(rawEvents)) {
        serverEventJobs = rawEvents.map((ev) => ({
          ...ev,
          timetable_entry_id: ev.event_key || 'event',
          reminder_type: 'server_event',
          is_server_event: true,
        }));
      }
    }
  } catch (err) {
    console.warn('[class-reminder-push] Server event jobs query skipped:', err?.message);
  }

  // Step E: Auto-dispatch active global app update alert via SECURITY DEFINER RPC (or service key if present).
  let updateBroadcastJobs = [];
  const serviceRoleKey = Netlify.env.get('SUPABASE_SERVICE_ROLE_KEY') || '';
  try {
    const release = await fetchActiveAppRelease();
    if (release?.broadcast_active && release.announcement_key) {
      const rpcAnnRes = await fetch(
        `${supabaseUrl}/rest/v1/rpc/get_global_announcement_push_jobs`,
        {
          method: 'POST',
          headers: rpcHeaders,
          body: JSON.stringify({
            p_cron_secret: cronSecret,
            p_event_key: release.announcement_key,
            p_title: release.title,
            p_body: release.message,
          }),
        },
      ).catch(() => null);

      if (rpcAnnRes && rpcAnnRes.ok) {
        const rows = await rpcAnnRes.json().catch(() => []);
        if (Array.isArray(rows)) {
          updateBroadcastJobs = rows.map((row) => ({
            ...row,
            timetable_entry_id: release.announcement_key,
            event_key: release.announcement_key,
            reminder_type: 'server_event',
            is_server_event: true,
            url: '/downloads/ICDL.apk',
          }));
        }
      } else if (serviceRoleKey) {
        const srvHeaders = {
          apikey: serviceRoleKey,
          Authorization: `Bearer ${serviceRoleKey}`,
          'Content-Type': 'application/json',
        };
        const [subsRes, logRes] = await Promise.all([
          fetch(
            `${supabaseUrl}/rest/v1/push_subscriptions?enabled=eq.true&select=id,provider,endpoint,device_token,p256dh,auth,user_id,platform`,
            { method: 'GET', headers: srvHeaders },
          ),
          fetch(
            `${supabaseUrl}/rest/v1/push_event_dispatch_log?event_key=eq.${encodeURIComponent(release.announcement_key)}&select=user_id`,
            { method: 'GET', headers: srvHeaders },
          ),
        ]);
        if (subsRes.ok && logRes.ok) {
          const subs = (await subsRes.json().catch(() => [])) || [];
          const sentLogs = (await logRes.json().catch(() => [])) || [];
          const notifiedUsers = new Set(
            (Array.isArray(sentLogs) ? sentLogs : [])
              .map((r) => String(r.user_id || '').trim())
              .filter(Boolean),
          );
          updateBroadcastJobs = (Array.isArray(subs) ? subs : [])
            .filter((s) => !notifiedUsers.has(String(s.user_id || '').trim()))
            .map((sub) => ({
              subscription_id: sub.id,
              provider: sub.provider || 'webpush',
              endpoint: sub.endpoint,
              device_token: sub.device_token,
              p256dh: sub.p256dh,
              auth: sub.auth,
              user_id: sub.user_id,
              timetable_entry_id: release.announcement_key,
              event_key: release.announcement_key,
              reminder_type: 'server_event',
              is_server_event: true,
              title: release.title,
              body: release.message,
              url: '/downloads/ICDL.apk',
            }));
        }
      }
    }
  } catch (err) {
    console.warn('[class-reminder-push] App update check skipped:', err?.message);
  }

  const jobs = [...reminderJobs, ...flaggedJobs, ...serverEventJobs, ...updateBroadcastJobs];
  if (jobs.length === 0) {
    return Response.json({ ok: true, swept: sweptCount, checked: 0, sent: 0 });
  }

  const sentMap = new Map();
  const notifiedFlagIds = new Set();
  const serverEventSentMap = new Map();

  const { deliveredCount, goneEndpoints } = await dispatchPushBatch({
    jobs,
    env: Netlify.env,
    logTag: 'class-reminder-push',
    onDelivered: (job) => {
      if (job.is_flagged_alert && job.class_attendance_id) {
        notifiedFlagIds.add(job.class_attendance_id);
      } else if (job.is_server_event && job.event_key) {
        const evDedupKey = `${job.user_id}:${job.event_key}`;
        serverEventSentMap.set(evDedupKey, {
          user_id: job.user_id,
          event_key: job.event_key,
        });
      } else {
        const dedupKey = `${job.user_id}:${job.timetable_entry_id}:${job.reminder_date}:${job.reminder_type}`;
        sentMap.set(dedupKey, {
          user_id: job.user_id,
          timetable_entry_id: job.timetable_entry_id,
          reminder_date: job.reminder_date,
          reminder_type: job.reminder_type,
        });
      }
    },
  });

  const sentList = Array.from(sentMap.values());
  const flagIds = Array.from(notifiedFlagIds);
  const serverEventSentList = Array.from(serverEventSentMap.values());

  if (sentList.length > 0 || goneEndpoints.length > 0) {
    await fetch(`${supabaseUrl}/rest/v1/rpc/record_class_push_results`, {
      method: 'POST',
      headers: rpcHeaders,
      body: JSON.stringify({
        p_cron_secret: cronSecret,
        p_sent: sentList,
        p_gone_endpoints: goneEndpoints,
      }),
    }).catch((err) => console.error('[class-reminder-push] Failed to record results:', err));
  }

  if (serverEventSentList.length > 0) {
    await fetch(`${supabaseUrl}/rest/v1/rpc/record_server_event_push_results`, {
      method: 'POST',
      headers: rpcHeaders,
      body: JSON.stringify({
        p_cron_secret: cronSecret,
        p_sent: serverEventSentList,
      }),
    }).catch((err) => console.error('[class-reminder-push] Failed to record server events:', err));
  }

  if (flagIds.length > 0) {
    await fetch(`${supabaseUrl}/rest/v1/rpc/mark_flagged_class_notified`, {
      method: 'POST',
      headers: rpcHeaders,
      body: JSON.stringify({
        p_attendance_ids: flagIds,
        p_cron_secret: cronSecret,
      }),
    }).catch((err) => console.error('[class-reminder-push] Failed to mark flagged notified:', err));
  }

  return Response.json({
    ok: true,
    swept: sweptCount,
    jobs: jobs.length,
    delivered: deliveredCount,
    recorded: sentList.length,
    flagged_notified: flagIds.length,
    cleaned: goneEndpoints.length,
  });
}
