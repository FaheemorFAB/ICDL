// web_notification_web.dart — Browser Notification & RFC 8291 Web Push API bridge.

import 'dart:convert';
import 'dart:js_interop';
import 'dart:typed_data';

class WebPushKeys {
  final String endpoint;
  final String p256dh;
  final String auth;
  final String userAgent;

  const WebPushKeys({
    required this.endpoint,
    required this.p256dh,
    required this.auth,
    this.userAgent = '',
  });
}

@JS('Notification')
extension type _JSNotification._(JSObject _) implements JSObject {
  external factory _JSNotification(String title, _JSNotificationOptions options);
  external static String get permission;
  external static JSPromise<JSString> requestPermission();
}

extension type _JSNotificationOptions._(JSObject _) implements JSObject {
  external factory _JSNotificationOptions({String? body, String? icon, String? tag});
}

@JS('Notification')
external JSAny? get _notificationConstructor;

@JS('PushManager')
external JSAny? get _pushManagerConstructor;

@JS('window')
external _JSWindow get _window;

@JS('navigator')
external _JSNavigator get _navigator;

extension type _JSWindow._(JSObject _) implements JSObject {
  external _JSMediaQueryList matchMedia(String query);
}

extension type _JSMediaQueryList._(JSObject _) implements JSObject {
  external bool get matches;
}

extension type _JSNavigator._(JSObject _) implements JSObject {
  external bool? get standalone;
  external String? get userAgent;
  external _JSServiceWorkerContainer? get serviceWorker;
}

extension type _JSServiceWorkerContainer._(JSObject _) implements JSObject {
  external JSPromise<_JSServiceWorkerRegistration> register(
    String scriptURL,
    _JSSwRegisterOptions options,
  );
  external JSPromise<_JSServiceWorkerRegistration> get ready;
}

extension type _JSSwRegisterOptions._(JSObject _) implements JSObject {
  external factory _JSSwRegisterOptions({String? scope, String? updateViaCache});
}

extension type _JSServiceWorkerRegistration._(JSObject _) implements JSObject {
  external _JSPushManager? get pushManager;
}

extension type _JSPushManager._(JSObject _) implements JSObject {
  external JSPromise<_JSPushSubscription?> getSubscription();
  external JSPromise<_JSPushSubscription> subscribe(_JSPushSubscribeOptions options);
}

extension type _JSPushSubscribeOptions._(JSObject _) implements JSObject {
  external factory _JSPushSubscribeOptions({
    required bool userVisibleOnly,
    required JSAny applicationServerKey,
  });
}

extension type _JSPushSubscription._(JSObject _) implements JSObject {
  external String get endpoint;
  external JSArrayBuffer? getKey(String name);
  external JSPromise<JSBoolean> unsubscribe();
}

String _toBase64Url(JSArrayBuffer? buffer) {
  if (buffer == null) return '';
  final bytes = buffer.toDart.asUint8List();
  if (bytes.isEmpty) return '';
  return base64UrlEncode(bytes).replaceAll('=', '');
}

Uint8List _decodeVapidPublicKey(String key) {
  final normalized = base64Url.normalize(key.trim());
  return Uint8List.fromList(base64Url.decode(normalized));
}

bool checkWebStandalonePwa() {
  try {
    final mediaMatch = _window.matchMedia('(display-mode: standalone)').matches;
    final iosStandalone = _navigator.standalone == true;
    return mediaMatch || iosStandalone;
  } catch (_) {
    return false;
  }
}

bool isWebPushSupported() {
  try {
    return _notificationConstructor != null &&
        _pushManagerConstructor != null &&
        _navigator.serviceWorker != null;
  } catch (_) {
    return false;
  }
}

Future<bool> hasWebNotificationPermission() async {
  try {
    if (_notificationConstructor == null) return false;
    return _JSNotification.permission == 'granted';
  } catch (_) {
    return false;
  }
}

Future<bool> requestWebNotificationPermission() async {
  try {
    if (_notificationConstructor == null) return false;
    if (_JSNotification.permission == 'granted') return true;
    final res = await _JSNotification.requestPermission().toDart;
    return res.toDart == 'granted';
  } catch (_) {
    return false;
  }
}

bool showWebBrowserNotification(String title, String body) {
  try {
    if (_notificationConstructor == null) return false;
    if (_JSNotification.permission != 'granted') return false;
    _JSNotification(
      title,
      _JSNotificationOptions(
        body: body,
        icon: 'icons/Icon-192.png',
        tag: 'icdl-attendance-alert',
      ),
    );
    return true;
  } catch (_) {
    return false;
  }
}

Future<_JSServiceWorkerRegistration?> _ensurePushServiceWorker() async {
  final container = _navigator.serviceWorker;
  if (container == null) return null;
  try {
    await container
        .register(
          '/push_sw.js',
          _JSSwRegisterOptions(scope: '/', updateViaCache: 'none'),
        )
        .toDart
        .timeout(const Duration(seconds: 3));
  } catch (_) {}
  try {
    return await container.ready.toDart.timeout(const Duration(seconds: 3));
  } catch (_) {
    return null;
  }
}

WebPushKeys? _extractPushKeys(_JSPushSubscription? sub) {
  if (sub == null) return null;
  final endpoint = sub.endpoint.trim();
  final p256dh = _toBase64Url(sub.getKey('p256dh'));
  final auth = _toBase64Url(sub.getKey('auth'));
  if (endpoint.isEmpty || p256dh.isEmpty || auth.isEmpty) return null;
  return WebPushKeys(
    endpoint: endpoint,
    p256dh: p256dh,
    auth: auth,
    userAgent: (_navigator.userAgent ?? '').trim(),
  );
}

Future<WebPushKeys?> getExistingWebPushSubscription() async {
  try {
    if (!isWebPushSupported()) return null;
    final reg = await _ensurePushServiceWorker();
    final pushMgr = reg?.pushManager;
    if (pushMgr == null) return null;
    final sub = await pushMgr.getSubscription().toDart.timeout(const Duration(seconds: 2));
    return _extractPushKeys(sub);
  } catch (_) {
    return null;
  }
}

/// Call directly from a user tap gesture so iOS Safari 16.4-26.5 grants permission.
Future<WebPushKeys?> subscribeWebPush(String vapidPublicKey) async {
  try {
    if (_notificationConstructor == null) return null;

    // Request notification permission FIRST while the iOS user-activation token is active.
    if (_JSNotification.permission != 'granted') {
      final permRes = await _JSNotification.requestPermission().toDart;
      if (permRes.toDart != 'granted') {
        return null;
      }
    }

    if (!isWebPushSupported()) return null;
    final reg = await _ensurePushServiceWorker();
    final pushMgr = reg?.pushManager;
    if (pushMgr == null) return null;

    final existing = await pushMgr.getSubscription().toDart.timeout(const Duration(seconds: 2));
    final existingKeys = _extractPushKeys(existing);
    if (existingKeys != null) {
      return existingKeys;
    }

    final appServerKey = _decodeVapidPublicKey(vapidPublicKey).toJS;
    final created = await pushMgr
        .subscribe(
          _JSPushSubscribeOptions(
            userVisibleOnly: true,
            applicationServerKey: appServerKey,
          ),
        )
        .toDart
        .timeout(const Duration(seconds: 6));

    return _extractPushKeys(created);
  } catch (_) {
    return null;
  }
}

Future<String?> unsubscribeWebPush() async {
  try {
    if (!isWebPushSupported()) return null;
    final reg = await _ensurePushServiceWorker();
    final pushMgr = reg?.pushManager;
    if (pushMgr == null) return null;
    final sub = await pushMgr.getSubscription().toDart.timeout(const Duration(seconds: 2));
    if (sub == null) return null;
    final endpoint = sub.endpoint.trim();
    await sub.unsubscribe().toDart.timeout(const Duration(seconds: 2));
    return endpoint.isNotEmpty ? endpoint : null;
  } catch (_) {
    return null;
  }
}
