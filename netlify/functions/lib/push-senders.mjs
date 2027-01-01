import crypto from 'node:crypto';
import http2 from 'node:http2';

function base64UrlToBuffer(str) {
  return Buffer.from(str, 'base64url');
}

export function createVapidJwt({ endpoint, subject, vapidPublicKey, vapidPrivateKey, ttlSeconds = 43200 }) {
  const aud = new URL(endpoint).origin;
  const nowSec = Math.floor(Date.now() / 1000);
  const exp = nowSec + ttlSeconds;

  const headerB64 = Buffer.from(JSON.stringify({ typ: 'JWT', alg: 'ES256' })).toString('base64url');
  const payloadB64 = Buffer.from(JSON.stringify({ aud, exp, sub: subject })).toString('base64url');
  const unsigned = `${headerB64}.${payloadB64}`;

  const pubBuf = base64UrlToBuffer(vapidPublicKey);
  if (pubBuf.length !== 65 || pubBuf[0] !== 0x04) {
    throw new Error('Invalid VAPID_PUBLIC_KEY format (expected 65-byte uncompressed P-256 key)');
  }

  const privateKeyObj = crypto.createPrivateKey({
    key: {
      kty: 'EC',
      crv: 'P-256',
      x: pubBuf.subarray(1, 33).toString('base64url'),
      y: pubBuf.subarray(33, 65).toString('base64url'),
      d: vapidPrivateKey,
    },
    format: 'jwk',
  });

  const sig = crypto.sign('sha256', Buffer.from(unsigned, 'utf8'), {
    key: privateKeyObj,
    dsaEncoding: 'ieee-p1363',
  });

  return `${unsigned}.${sig.toString('base64url')}`;
}

export function encryptWebPushPayload({ p256dh, auth, payload }) {
  const uaPub = base64UrlToBuffer(p256dh);
  const authSecret = base64UrlToBuffer(auth);

  if (uaPub.length !== 65 || uaPub[0] !== 0x04) {
    throw new Error('Invalid subscriber p256dh key');
  }
  if (authSecret.length !== 16) {
    throw new Error('Invalid subscriber auth secret');
  }

  const ecdh = crypto.createECDH('prime256v1');
  ecdh.generateKeys();
  const asPub = ecdh.getPublicKey(null, 'uncompressed');
  const sharedSecret = ecdh.computeSecret(uaPub);

  const keyInfo = Buffer.concat([Buffer.from('WebPush: info\x00', 'utf8'), uaPub, asPub]);
  const ikm = Buffer.from(crypto.hkdfSync('sha256', sharedSecret, authSecret, keyInfo, 32));

  const salt = crypto.randomBytes(16);
  const cek = Buffer.from(
    crypto.hkdfSync('sha256', ikm, salt, Buffer.from('Content-Encoding: aes128gcm\x00', 'utf8'), 16),
  );
  const nonce = Buffer.from(
    crypto.hkdfSync('sha256', ikm, salt, Buffer.from('Content-Encoding: nonce\x00', 'utf8'), 12),
  );

  const plainBytes = Buffer.isBuffer(payload) ? payload : Buffer.from(payload, 'utf8');
  const padded = Buffer.concat([plainBytes, Buffer.from([0x02])]);

  const cipher = crypto.createCipheriv('aes-128-gcm', cek, nonce);
  const encrypted = Buffer.concat([cipher.update(padded), cipher.final(), cipher.getAuthTag()]);

  const header = Buffer.alloc(16 + 4 + 1 + asPub.length);
  salt.copy(header, 0);
  header.writeUInt32BE(4096, 16);
  header.writeUInt8(asPub.length, 20);
  asPub.copy(header, 21);

  return Buffer.concat([header, encrypted]);
}

export async function sendWebPush({ job, subject, vapidPublicKey, vapidPrivateKey }) {
  const payload = JSON.stringify({
    title: job.title,
    body: job.body,
    tag: `icdl-${job.reminder_type || 'alert'}-${job.timetable_entry_id || 'general'}`,
    url: job.url || '/',
  });

  const body = encryptWebPushPayload({
    p256dh: job.p256dh,
    auth: job.auth,
    payload,
  });

  const jwt = createVapidJwt({
    endpoint: job.endpoint,
    subject,
    vapidPublicKey,
    vapidPrivateKey,
  });

  const response = await fetch(job.endpoint, {
    method: 'POST',
    headers: {
      Authorization: `vapid t=${jwt}, k=${vapidPublicKey}`,
      'Content-Encoding': 'aes128gcm',
      'Content-Type': 'application/octet-stream',
      TTL: '1800',
      Urgency: 'high',
    },
    body,
  });

  return { status: response.status, ok: response.ok };
}

export function createFcmServiceJwt({ clientEmail, privateKey }) {
  const nowSec = Math.floor(Date.now() / 1000);
  const headerB64 = Buffer.from(JSON.stringify({ alg: 'RS256', typ: 'JWT' })).toString('base64url');
  const claimB64 = Buffer.from(
    JSON.stringify({
      iss: clientEmail,
      scope: 'https://www.googleapis.com/auth/firebase.messaging',
      aud: 'https://oauth2.googleapis.com/token',
      iat: nowSec,
      exp: nowSec + 3600,
    }),
  ).toString('base64url');
  const unsigned = `${headerB64}.${claimB64}`;
  const sig = crypto.sign('RSA-SHA256', Buffer.from(unsigned, 'utf8'), privateKey);
  return `${unsigned}.${sig.toString('base64url')}`;
}

export async function getFcmAccessToken(serviceAccount) {
  const assertion = createFcmServiceJwt({
    clientEmail: serviceAccount.client_email,
    privateKey: serviceAccount.private_key,
  });
  const res = await fetch('https://oauth2.googleapis.com/token', {
    method: 'POST',
    headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
    body: new URLSearchParams({
      grant_type: 'urn:ietf:params:oauth:grant-type:jwt-bearer',
      assertion,
    }),
  });
  if (!res.ok) return null;
  const data = await res.json();
  return data.access_token || null;
}

export async function sendFcmPush({ job, projectId, accessToken }) {
  const token = job.device_token || job.endpoint.replace(/^fcm:\/\//, '');
  const res = await fetch(`https://fcm.googleapis.com/v1/projects/${projectId}/messages:send`, {
    method: 'POST',
    headers: {
      Authorization: `Bearer ${accessToken}`,
      'Content-Type': 'application/json',
    },
    body: JSON.stringify({
      message: {
        token,
        notification: { title: job.title, body: job.body },
        data: {
          reminder_type: String(job.reminder_type || 'checkin'),
          timetable_entry_id: String(job.timetable_entry_id || ''),
        },
        android: {
          priority: 'HIGH',
          notification: {
            channel_id: 'icdl_class_reminders',
            visibility: 'PUBLIC',
          },
        },
      },
    }),
  });
  const unreg = res.status === 404 || res.status === 410;
  return { status: unreg ? 410 : res.status, ok: res.ok };
}

export async function getHmsAccessToken({ appId, appSecret }) {
  const res = await fetch('https://oauth-login.cloud.huawei.com/oauth2/v3/token', {
    method: 'POST',
    headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
    body: new URLSearchParams({
      grant_type: 'client_credentials',
      client_id: appId,
      client_secret: appSecret,
    }),
  });
  if (!res.ok) return null;
  const data = await res.json();
  return data.access_token || null;
}

export async function sendHmsPush({ job, appId, accessToken }) {
  const token = job.device_token || job.endpoint.replace(/^hms:\/\//, '');
  const res = await fetch(`https://push-api.cloud.huawei.com/v1/${appId}/messages:send`, {
    method: 'POST',
    headers: {
      Authorization: `Bearer ${accessToken}`,
      'Content-Type': 'application/json',
    },
    body: JSON.stringify({
      message: {
        token: [token],
        notification: { title: job.title, body: job.body },
        data: JSON.stringify({
          reminder_type: String(job.reminder_type || 'checkin'),
          timetable_entry_id: String(job.timetable_entry_id || ''),
        }),
        android: {
          urgency: 'HIGH',
          notification: {
            channel_id: 'icdl_class_reminders',
            click_action: { type: 3 },
          },
        },
      },
    }),
  });
  return { status: res.status === 404 || res.status === 410 ? 410 : res.status, ok: res.ok };
}

export function createApnsJwt({ keyId, teamId, privateKeyPem }) {
  const nowSec = Math.floor(Date.now() / 1000);
  const headerB64 = Buffer.from(JSON.stringify({ alg: 'ES256', kid: keyId })).toString('base64url');
  const claimB64 = Buffer.from(JSON.stringify({ iss: teamId, iat: nowSec })).toString('base64url');
  const unsigned = `${headerB64}.${claimB64}`;
  const sig = crypto.sign('sha256', Buffer.from(unsigned, 'utf8'), {
    key: privateKeyPem,
    dsaEncoding: 'ieee-p1363',
  });
  return `${unsigned}.${sig.toString('base64url')}`;
}

export async function sendApnsAlertPush({ job, jwt, bundleId, useSandbox }) {
  const token = job.device_token || job.endpoint.replace(/^apns:\/\//, '');
  const authority = useSandbox ? 'https://api.sandbox.push.apple.com' : 'https://api.push.apple.com';
  const payload = JSON.stringify({
    aps: {
      alert: { title: job.title, body: job.body },
      sound: 'default',
      'interruption-level': 'time-sensitive',
    },
    reminder_type: String(job.reminder_type || 'checkin'),
    timetable_entry_id: String(job.timetable_entry_id || ''),
  });

  return new Promise((resolve) => {
    const client = http2.connect(authority);
    client.on('error', () => {
      client.close();
      resolve({ status: 500, ok: false });
    });
    const req = client.request({
      ':method': 'POST',
      ':path': `/3/device/${token}`,
      authorization: `bearer ${jwt}`,
      'apns-topic': bundleId,
      'apns-push-type': 'alert',
      'apns-priority': '10',
      'content-type': 'application/json',
    });
    let status = 500;
    req.on('response', (headers) => {
      status = Number(headers[':status'] || 500);
    });
    req.on('end', () => {
      client.close();
      resolve({ status, ok: status >= 200 && status < 300 });
    });
    req.on('error', () => {
      client.close();
      resolve({ status: 500, ok: false });
    });
    req.end(payload);
  });
}

/**
 * Dispatches a heterogeneous batch of Web Push, FCM, HMS, and APNs jobs,
 * lazy-loading native provider tokens only when matching jobs exist.
 */
export async function dispatchPushBatch({
  jobs,
  env,
  logTag = 'push-dispatch',
  onDelivered,
}) {
  const vapidPublicKey = env.get('VAPID_PUBLIC_KEY') || '';
  const vapidPrivateKey = env.get('VAPID_PRIVATE_KEY') || '';
  const vapidSubject = env.get('VAPID_SUBJECT') || 'mailto:admin@icdl.org';

  const hasFcmJobs = jobs.some((j) => j.provider === 'fcm');
  const hasHmsJobs = jobs.some((j) => j.provider === 'hms');
  const hasApnsJobs = jobs.some((j) => j.provider === 'apns');

  let fcmCfg = null;
  if (hasFcmJobs && env.get('FCM_SERVICE_ACCOUNT_JSON')) {
    try {
      const sa = JSON.parse(env.get('FCM_SERVICE_ACCOUNT_JSON'));
      const accessToken = await getFcmAccessToken(sa);
      if (accessToken && sa.project_id) {
        fcmCfg = { projectId: sa.project_id, accessToken };
      }
    } catch (e) {
      console.warn(`[${logTag}] Invalid FCM_SERVICE_ACCOUNT_JSON:`, e?.message);
    }
  }

  let hmsCfg = null;
  if (hasHmsJobs && env.get('HMS_APP_ID') && env.get('HMS_APP_SECRET')) {
    const appId = env.get('HMS_APP_ID');
    const accessToken = await getHmsAccessToken({
      appId,
      appSecret: env.get('HMS_APP_SECRET'),
    });
    if (accessToken) hmsCfg = { appId, accessToken };
  }

  let apnsCfg = null;
  if (
    hasApnsJobs &&
    env.get('APNS_KEY_P8') &&
    env.get('APNS_KEY_ID') &&
    env.get('APNS_TEAM_ID') &&
    env.get('APNS_BUNDLE_ID')
  ) {
    try {
      const jwt = createApnsJwt({
        keyId: env.get('APNS_KEY_ID'),
        teamId: env.get('APNS_TEAM_ID'),
        privateKeyPem: env.get('APNS_KEY_P8').replace(/\\n/g, '\n'),
      });
      apnsCfg = {
        jwt,
        bundleId: env.get('APNS_BUNDLE_ID'),
        useSandbox: env.get('APNS_USE_SANDBOX') === 'true',
      };
    } catch (e) {
      console.warn(`[${logTag}] Invalid APNS config:`, e?.message);
    }
  }

  const goneEndpoints = new Set();
  const missingProviders = new Set();
  let deliveredCount = 0;

  await Promise.all(
    jobs.map(async (job) => {
      try {
        const provider = job.provider || 'webpush';
        let res = null;
        if (provider === 'fcm') {
          if (!fcmCfg) {
            missingProviders.add('fcm');
            return;
          }
          res = await sendFcmPush({ job, ...fcmCfg });
        } else if (provider === 'hms') {
          if (!hmsCfg) {
            missingProviders.add('hms');
            return;
          }
          res = await sendHmsPush({ job, ...hmsCfg });
        } else if (provider === 'apns') {
          if (!apnsCfg) {
            missingProviders.add('apns');
            return;
          }
          res = await sendApnsAlertPush({ job, ...apnsCfg });
        } else {
          if (!vapidPublicKey || !vapidPrivateKey) {
            missingProviders.add('webpush');
            return;
          }
          res = await sendWebPush({
            job,
            subject: vapidSubject,
            vapidPublicKey,
            vapidPrivateKey,
          });
        }

        if (res.ok || (res.status >= 200 && res.status < 300)) {
          deliveredCount += 1;
          if (typeof onDelivered === 'function') {
            onDelivered(job);
          }
        } else if (res.status === 404 || res.status === 410) {
          goneEndpoints.add(job.endpoint);
        } else {
          console.warn(`[${logTag}] ${provider} endpoint rejected:`, res.status, job.endpoint);
        }
      } catch (err) {
        console.error(`[${logTag}] Send error:`, err);
      }
    }),
  );

  return {
    deliveredCount,
    goneEndpoints: Array.from(goneEndpoints),
    missingProviders: Array.from(missingProviders),
  };
}
