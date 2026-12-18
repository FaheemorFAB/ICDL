// web_notification_stub.dart — Non-web stub for browser notifications & Web Push.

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

Future<bool> hasWebNotificationPermission() async => false;

Future<bool> requestWebNotificationPermission() async => false;

bool showWebBrowserNotification(String title, String body) => false;

bool checkWebStandalonePwa() => false;

bool isWebPushSupported() => false;

Future<WebPushKeys?> getExistingWebPushSubscription() async => null;

Future<WebPushKeys?> subscribeWebPush(String vapidPublicKey) async => null;

Future<String?> unsubscribeWebPush() async => null;
