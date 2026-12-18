{{flutter_js}}
{{flutter_build_config}}

// Omit serviceWorkerSettings so Flutter never registers its self-unregistering
// flutter_service_worker.js (which would replace /push_sw.js and trigger an infinite reload loop).
_flutter.loader.load({
  config: {
    canvasKitBaseUrl: '/canvaskit/',
  },
});
