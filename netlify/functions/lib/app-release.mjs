export const DEFAULT_APP_RELEASE = {
  latest_version: '1.1.0',
  latest_build: 2,
  min_required_build: 1,
  announcement_key: 'app_update_v1_1_0_b2',
  title: 'ICDL Update Ready (v1.1.0)',
  message:
    'Sleek mobile UI and 7 punchy themes are live. Open ICDL or visit icdl-attendance-portal.netlify.app to update.',
  apk_url: 'https://github.com/FaheemorFAB/ICDL/releases/latest/download/ICDL.apk',
  broadcast_active: true,
};

export async function fetchActiveAppRelease() {
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), 1400);
  try {
    const res = await fetch(
      `https://icdl-attendance-portal.netlify.app/app-version.json?t=${Math.floor(Date.now() / 60000)}`,
      { method: 'GET', signal: controller.signal },
    );
    if (!res.ok) return DEFAULT_APP_RELEASE;
    const data = await res.json();
    const latestBuild = Number(data?.latest_build);
    if (!Number.isFinite(latestBuild) || latestBuild < 1) {
      return DEFAULT_APP_RELEASE;
    }
    return {
      latest_version: String(data?.latest_version || DEFAULT_APP_RELEASE.latest_version),
      latest_build: Math.floor(latestBuild),
      min_required_build: Number.isFinite(Number(data?.min_required_build))
        ? Math.floor(Number(data.min_required_build))
        : DEFAULT_APP_RELEASE.min_required_build,
      announcement_key: String(data?.announcement_key || `app_update_b${Math.floor(latestBuild)}`).trim(),
      title: String(data?.title || DEFAULT_APP_RELEASE.title).trim(),
      message: String(data?.message || DEFAULT_APP_RELEASE.message).trim(),
      apk_url: String(data?.apk_url || DEFAULT_APP_RELEASE.apk_url).trim(),
      broadcast_active: data?.broadcast_active !== false,
    };
  } catch {
    return DEFAULT_APP_RELEASE;
  } finally {
    clearTimeout(timer);
  }
}

export function injectLegacyAppUpdateEvent(payload, appBuild, release) {
  if (!payload || payload.success !== true) return payload;
  if (!release || release.broadcast_active !== true) return payload;
  const currentBuild = Number.isFinite(Number(appBuild)) && Number(appBuild) > 0
    ? Math.floor(Number(appBuild))
    : 1;
  if (currentBuild >= release.latest_build) return payload;

  const events = Array.isArray(payload.events) ? [...payload.events] : [];
  if (!events.some((ev) => ev && ev.event_key === release.announcement_key)) {
    events.push({
      event_key: release.announcement_key,
      title: release.title,
      body: release.message,
      channel: 'icdl_class_assignments',
    });
  }
  return { ...payload, events };
}
