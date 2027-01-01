// notification_service.dart — Native Android & Web Event-Driven Notification Bridge & Realtime Monitors.

import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../models/attendance_record.dart';
import '../../models/campus.dart';
import '../../models/timetable_entry.dart';
import '../../models/user_profile.dart';
import '../constants/campus_time.dart';
import 'supabase_service.dart';
import 'web_notification_stub.dart'
    if (dart.library.js_interop) 'web_notification_web.dart';

enum NotificationKind { proximity, classAssigned, attendance, leave }

class WebPushActivationResult {
  final bool permissionGranted;
  final bool pushSubscribed;
  final bool serverSaved;

  const WebPushActivationResult({
    required this.permissionGranted,
    required this.pushSubscribed,
    required this.serverSaved,
  });

  bool get isReady => permissionGranted && pushSubscribed && serverSaved;
}

class ClosedAppPushTestResult {
  final bool ok;
  final String code;
  final String message;

  const ClosedAppPushTestResult({
    required this.ok,
    required this.code,
    required this.message,
  });
}

class DevicePushEnvironment {
  final String manufacturer;
  final bool isHuaweiOrHonor;
  final bool hasGms;
  final bool canScheduleExactAlarms;
  final bool ignoringBatteryOptimizations;
  final bool canDrawOverlays;

  const DevicePushEnvironment({
    required this.manufacturer,
    required this.isHuaweiOrHonor,
    required this.hasGms,
    required this.canScheduleExactAlarms,
    required this.ignoringBatteryOptimizations,
    this.canDrawOverlays = true,
  });

  const DevicePushEnvironment.fallback()
      : manufacturer = '',
        isHuaweiOrHonor = false,
        hasGms = true,
        canScheduleExactAlarms = true,
        ignoringBatteryOptimizations = true,
        canDrawOverlays = true;

  factory DevicePushEnvironment.fromMap(Map<dynamic, dynamic> map) {
    return DevicePushEnvironment(
      manufacturer: (map['manufacturer'] ?? '').toString(),
      isHuaweiOrHonor: map['isHuaweiOrHonor'] == true,
      hasGms: map['hasGms'] != false,
      canScheduleExactAlarms: map['canScheduleExactAlarms'] != false,
      ignoringBatteryOptimizations:
          map['ignoringBatteryOptimizations'] != false,
      canDrawOverlays: map['canDrawOverlays'] != false,
    );
  }

  String get preferredAndroidPushProvider =>
      (isHuaweiOrHonor && !hasGms) ? 'hms' : 'fcm';
}

class TeacherAssignmentDiff {
  final List<TimetableEntry> addedClasses;
  final List<TimetableEntry> updatedClasses;
  final List<String> addedSubjects;
  final List<String> currentClassSignatures;
  final List<String> currentSubjects;

  const TeacherAssignmentDiff({
    this.addedClasses = const [],
    this.updatedClasses = const [],
    this.addedSubjects = const [],
    this.currentClassSignatures = const [],
    this.currentSubjects = const [],
  });

  bool get hasChanges =>
      addedClasses.isNotEmpty || updatedClasses.isNotEmpty || addedSubjects.isNotEmpty;
}

class AppNotificationItem {
  final String id;
  final NotificationKind kind;
  final String title;
  final String body;
  final DateTime timestamp;
  final bool isRead;
  final String? teacherId;

  const AppNotificationItem({
    required this.id,
    required this.kind,
    required this.title,
    required this.body,
    required this.timestamp,
    this.isRead = false,
    this.teacherId,
  });

  AppNotificationItem copyWith({bool? isRead}) {
    return AppNotificationItem(
      id: id,
      kind: kind,
      title: title,
      body: body,
      timestamp: timestamp,
      isRead: isRead ?? this.isRead,
      teacherId: teacherId,
    );
  }
}

class NotificationService {
  static final NotificationService _instance = NotificationService._internal();
  factory NotificationService() => _instance;
  NotificationService._internal();

  static const MethodChannel _channel = MethodChannel('org.icdl.portal/notifications');
  static const String webPushVapidPublicKey =
      'BCpxdwpkjJkgJwphwrfSK8pFgWEPm6pPePjBwIpys5lRPvF6jgsQpDwwk2MNuuqs2XywGu6v-wg_LoWqZ9MINS8';
  static const double minProximityAlertMeters = 150.0;

  final ValueNotifier<List<AppNotificationItem>> inbox =
      ValueNotifier<List<AppNotificationItem>>(const []);
  final ValueNotifier<int> unreadCount = ValueNotifier<int>(0);

  UserRole? _activeRole;
  String? _activeUserId;

  RealtimeChannel? _teacherTimetableChannel;
  RealtimeChannel? _teacherProfileChannel;
  Timer? _teacherAssignmentPollTimer;
  Timer? _classReminderTimer;
  List<TimetableEntry> _activeClassSchedule = const [];
  bool Function()? _isOnLeaveTodayProvider;
  Set<String> Function()? _onLeaveEntryIdsProvider;
  Set<String> Function()? _checkedInEntryIdsProvider;
  Set<String> Function()? _checkedOutEntryIdsProvider;
  final Set<String> _classRemindedTodayKeys = <String>{};
  final Set<String> _classCheckoutRemindedTodayKeys = <String>{};
  final Map<String, List<String>> _knownClassSignaturesByTeacher = <String, List<String>>{};
  final Map<String, List<String>> _knownSubjectsByTeacher = <String, List<String>>{};
  bool _isCheckingAssignments = false;
  bool _isCheckingClassReminders = false;

  RealtimeChannel? _attendanceRealtimeChannel;
  RealtimeChannel? _classAttendanceRealtimeChannel;
  Timer? _adminPollTimer;
  final Set<String> _seenAttendanceKeys = <String>{};

  static bool get _isAndroidNative =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  UserRole? get activeRole => _activeRole;
  String? get activeUserId => _activeUserId;

  static bool _isStaffRole(UserRole? role) =>
      role == UserRole.teacher || role == UserRole.manager;

  /// Strict role whitelist:
  /// - Teachers & Managers ONLY receive event-based shift assignment updates & reminders.
  /// - Super Admin ONLY receives staff attendance check-ins and leave requests.
  static bool isKindAllowedForRole(NotificationKind kind, UserRole role) {
    switch (role) {
      case UserRole.teacher:
      case UserRole.manager:
        return kind == NotificationKind.classAssigned;
      case UserRole.superAdmin:
        return kind == NotificationKind.attendance ||
            kind == NotificationKind.leave;
    }
  }

  /// Binds the active notification session to a user + role, purging any stale
  /// cross-role or cross-user alerts and monitors if the account changed.
  Future<void> beginSession({
    required UserRole role,
    required String userId,
  }) async {
    final cleanId = userId.trim();
    if (_activeRole == role && _activeUserId == cleanId) {
      return;
    }

    // Bind role + userId synchronously before awaiting monitor shutdown so
    // concurrent init calls for the same session never clobber each other.
    _activeRole = role;
    _activeUserId = cleanId;
    _seenAttendanceKeys.clear();
    clearInbox();

    await stopTeacherProximityMonitor();
    await stopTeacherAssignmentMonitor();
    await stopAdminAttendanceMonitor();
  }

  /// Pure proximity threshold helper: alerts once within max(campus radius, 150m).
  static double proximityThresholdMeters(Campus campus) =>
      math.max(campus.radiusMeters, minProximityAlertMeters);

  /// Returns true when [distanceMeters] is within close proximity of [campus].
  static bool isWithinProximity(double distanceMeters, Campus campus) =>
      distanceMeters.isFinite &&
      distanceMeters >= 0 &&
      distanceMeters <= proximityThresholdMeters(campus);

  Future<bool> hasPermission() async {
    try {
      if (kIsWeb) {
        return await hasWebNotificationPermission();
      }
      if (_isAndroidNative) {
        final granted = await _channel.invokeMethod<bool>('hasPermission');
        return granted ?? false;
      }
      return false;
    } catch (e) {
      debugPrint('[Notifications] hasPermission error: $e');
      return false;
    }
  }

  Future<bool> requestPermission({bool openSettingsIfDenied = false}) async {
    try {
      if (kIsWeb) {
        return await requestWebNotificationPermission();
      }
      if (_isAndroidNative) {
        final granted = await _channel.invokeMethod<bool>(
          'requestPermission',
          <String, dynamic>{'openSettingsIfDenied': openSettingsIfDenied},
        );
        return granted ?? false;
      }
      return false;
    } catch (e) {
      debugPrint('[Notifications] requestPermission error: $e');
      return false;
    }
  }

  Future<bool> openNotificationSettings() async {
    try {
      if (_isAndroidNative) {
        final ok = await _channel.invokeMethod<bool>('openNotificationSettings');
        return ok ?? false;
      }
      return false;
    } catch (e) {
      debugPrint('[Notifications] openNotificationSettings error: $e');
      return false;
    }
  }

  Future<bool> showSystemNotification({
    required int id,
    required String title,
    required String body,
    String channelId = 'icdl_general_alerts',
    String channelName = 'ICDL Notifications',
  }) async {
    try {
      if (kIsWeb) {
        return showWebBrowserNotification(title, body);
      }
      if (_isAndroidNative) {
        final ok = await _channel.invokeMethod<bool>('showNotification', <String, dynamic>{
          'id': id,
          'title': title,
          'body': body,
          'channelId': channelId,
          'channelName': channelName,
        });
        return ok ?? false;
      }
      return false;
    } catch (e) {
      debugPrint('[Notifications] showSystemNotification error: $e');
      return false;
    }
  }

  Future<bool> hasBackgroundLocationPermission() async {
    try {
      if (_isAndroidNative) {
        final granted = await _channel.invokeMethod<bool>('hasBackgroundLocationPermission');
        return granted ?? false;
      }
      return false;
    } catch (e) {
      debugPrint('[Notifications] hasBackgroundLocationPermission error: $e');
      return false;
    }
  }

  bool get isWebStandalonePwa => kIsWeb && checkWebStandalonePwa();

  bool get isWebPushAvailable => kIsWeb && isWebPushSupported();

  Future<bool> hasActiveWebPushSubscription() async {
    if (!kIsWeb || !isWebPushSupported()) return false;
    final perm = await hasWebNotificationPermission();
    if (!perm) return false;
    final sub = await getExistingWebPushSubscription();
    return sub != null;
  }

  /// Syncs existing browser push subscription cleanly to the current signed-in user without prompting.
  Future<bool> syncExistingWebPushIfGranted() async {
    if (!kIsWeb || !isWebPushSupported()) return false;
    try {
      final perm = await hasWebNotificationPermission();
      if (!perm) return false;
      final sub = await subscribeWebPush(webPushVapidPublicKey);
      if (sub == null) return false;
      final platform =
          defaultTargetPlatform == TargetPlatform.iOS ? 'ios_pwa' : 'web_browser';
      return await SupabaseService().upsertPushSubscription(
        endpoint: sub.endpoint,
        p256dh: sub.p256dh,
        auth: sub.auth,
        platform: platform,
        userAgent: sub.userAgent,
      );
    } catch (e) {
      debugPrint('[Notifications] syncExistingWebPushIfGranted error: $e');
      return false;
    }
  }

  /// Requests permission & subscribes to closed-app Web Push directly inside a user tap gesture.
  Future<WebPushActivationResult> enableWebPushAlertsFromUserTap() async {
    if (!kIsWeb) {
      final ok = await requestPermission(openSettingsIfDenied: true);
      return WebPushActivationResult(
        permissionGranted: ok,
        pushSubscribed: ok,
        serverSaved: ok,
      );
    }
    try {
      final sub = await subscribeWebPush(webPushVapidPublicKey);
      final permGranted = await hasWebNotificationPermission();
      if (sub == null) {
        return WebPushActivationResult(
          permissionGranted: permGranted,
          pushSubscribed: false,
          serverSaved: false,
        );
      }
      final platform =
          defaultTargetPlatform == TargetPlatform.iOS ? 'ios_pwa' : 'web_browser';
      final saved = await SupabaseService().upsertPushSubscription(
        endpoint: sub.endpoint,
        p256dh: sub.p256dh,
        auth: sub.auth,
        platform: platform,
        userAgent: sub.userAgent,
      );
      return WebPushActivationResult(
        permissionGranted: true,
        pushSubscribed: true,
        serverSaved: saved,
      );
    } catch (e) {
      debugPrint('[Notifications] enableWebPushAlertsFromUserTap error: $e');
      return const WebPushActivationResult(
        permissionGranted: false,
        pushSubscribed: false,
        serverSaved: false,
      );
    }
  }

  /// Verifies closed-app notifications end-to-end:
  /// - Android APK: schedules a 10s system alarm via AlarmManager.setAlarmClock.
  /// - Web / PWA: sends a live Web Push from Netlify to this browser/PWA.
  Future<ClosedAppPushTestResult> sendTestClosedAppNotification({
    int androidDelaySeconds = 10,
  }) async {
    if (_isAndroidNative) {
      var perm = await hasPermission();
      if (!perm) {
        perm = await requestPermission(openSettingsIfDenied: true);
      }
      if (!perm) {
        return const ClosedAppPushTestResult(
          ok: false,
          code: 'permission_denied',
          message: 'Enable Notifications for ICDL in Android Settings first, then tap Test 10s.',
        );
      }
      try {
        final scheduled = await _channel.invokeMethod<bool>(
          'scheduleTestClosedAppNotification',
          <String, dynamic>{'delaySeconds': androidDelaySeconds},
        );
        if (scheduled == true) {
          return ClosedAppPushTestResult(
            ok: true,
            code: 'android_alarm_scheduled',
            message:
                'Test alarm set for ${androidDelaySeconds}s — close ICDL now to verify delivery. If Huawei blocks it, tap Setup -> App Launch -> Manage manually.',
          );
        }
      } catch (e) {
        debugPrint('[Notifications] scheduleTestClosedAppNotification error: $e');
      }
      return const ClosedAppPushTestResult(
        ok: false,
        code: 'alarm_failed',
        message: 'Could not schedule closed-app test alarm on this device.',
      );
    }

    if (!kIsWeb) {
      return const ClosedAppPushTestResult(
        ok: false,
        code: 'unsupported_platform',
        message: 'Closed-app test alerts are supported on Web/PWA and Android.',
      );
    }

    if (defaultTargetPlatform == TargetPlatform.iOS && !isWebStandalonePwa) {
      return const ClosedAppPushTestResult(
        ok: false,
        code: 'ios_requires_pwa',
        message: 'On iPhone/iPad, first Share -> Add to Home Screen, then enable & test inside the Home Screen app.',
      );
    }

    final subRes = await enableWebPushAlertsFromUserTap();
    if (!subRes.permissionGranted) {
      return const ClosedAppPushTestResult(
        ok: false,
        code: 'permission_denied',
        message: 'Browser notifications are blocked. Allow Notifications in site settings first.',
      );
    }

    final existingSub = await getExistingWebPushSubscription() ??
        await subscribeWebPush(webPushVapidPublicKey);
    if (!subRes.pushSubscribed && existingSub == null) {
      return const ClosedAppPushTestResult(
        ok: false,
        code: 'subscription_missing',
        message: 'Could not create browser push subscription. Reload HTTPS PWA and try again.',
      );
    }

    final token = SupabaseService().client?.auth.currentSession?.accessToken ?? '';
    if (token.isEmpty) {
      return const ClosedAppPushTestResult(
        ok: false,
        code: 'unauthorized',
        message: 'Session expired. Sign in again to test server push.',
      );
    }

    final host = Uri.base.host.toLowerCase();
    final endpointUri = host.endsWith('netlify.app')
        ? Uri.base.resolve('/.netlify/functions/send-test-push')
        : Uri.parse('https://icdl-attendance-portal.netlify.app/.netlify/functions/send-test-push');

    try {
      final response = await http
          .post(
            endpointUri,
            headers: <String, String>{
              'Authorization': 'Bearer $token',
              'Content-Type': 'application/json',
            },
            body: jsonEncode(<String, dynamic>{
              if (existingSub != null) 'endpoint': existingSub.endpoint,
              if (existingSub != null)
                'subscription': <String, dynamic>{
                  'endpoint': existingSub.endpoint,
                  'p256dh': existingSub.p256dh,
                  'auth': existingSub.auth,
                  'platform':
                      defaultTargetPlatform == TargetPlatform.iOS ? 'ios_pwa' : 'web_browser',
                },
            }),
          )
          .timeout(const Duration(seconds: 12));

      Map<String, dynamic> decoded = const {};
      try {
        final raw = jsonDecode(response.body);
        if (raw is Map<String, dynamic>) decoded = raw;
      } catch (_) {}

      final ok = decoded['ok'] == true;
      final code = (decoded['code'] ?? 'http_${response.statusCode}').toString();
      if (ok) {
        return const ClosedAppPushTestResult(
          ok: true,
          code: 'delivered',
          message: 'Live server push sent! Check your device tray (works even when closed).',
        );
      }
      if (code == 'no_subscriptions') {
        return ClosedAppPushTestResult(
          ok: false,
          code: code,
          message: 'No active push subscription saved yet. Tap Enable first.',
        );
      }
      if (code.startsWith('missing_provider_')) {
        return ClosedAppPushTestResult(
          ok: false,
          code: code,
          message: 'Server push provider keys missing ($code).',
        );
      }
      return ClosedAppPushTestResult(
        ok: false,
        code: code,
        message: 'Test push failed ($code). Check browser notification permissions.',
      );
    } catch (e) {
      debugPrint('[Notifications] sendTestClosedAppNotification http error: $e');
      return const ClosedAppPushTestResult(
        ok: false,
        code: 'network_error',
        message: 'Network error reaching push server. Check connection and try again.',
      );
    }
  }

  Future<bool> canScheduleExactAlarms() async {
    try {
      if (_isAndroidNative) {
        final ok = await _channel.invokeMethod<bool>('canScheduleExactAlarms');
        return ok ?? true;
      }
      return true;
    } catch (e) {
      debugPrint('[Notifications] canScheduleExactAlarms error: $e');
      return true;
    }
  }

  Future<bool> requestExactAlarmPermission() async {
    try {
      if (_isAndroidNative) {
        final ok = await _channel.invokeMethod<bool>('requestExactAlarmPermission');
        return ok ?? false;
      }
      return true;
    } catch (e) {
      debugPrint('[Notifications] requestExactAlarmPermission error: $e');
      return false;
    }
  }

  Future<DevicePushEnvironment> getDevicePushEnvironment() async {
    try {
      if (_isAndroidNative) {
        final raw = await _channel.invokeMapMethod<dynamic, dynamic>(
          'getDevicePushEnvironment',
        );
        if (raw != null) {
          return DevicePushEnvironment.fromMap(raw);
        }
      }
      return const DevicePushEnvironment.fallback();
    } catch (e) {
      debugPrint('[Notifications] getDevicePushEnvironment error: $e');
      return const DevicePushEnvironment.fallback();
    }
  }

  Future<bool> openHuaweiBackgroundSettings() async {
    try {
      if (_isAndroidNative) {
        final ok = await _channel.invokeMethod<bool>(
          'openHuaweiBackgroundSettings',
        );
        return ok ?? false;
      }
      return false;
    } catch (e) {
      debugPrint('[Notifications] openHuaweiBackgroundSettings error: $e');
      return false;
    }
  }

  Future<bool> requestOverlayPermission() async {
    try {
      if (_isAndroidNative) {
        final ok = await _channel.invokeMethod<bool>(
          'requestOverlayPermission',
        );
        return ok ?? false;
      }
      return true;
    } catch (e) {
      debugPrint('[Notifications] requestOverlayPermission error: $e');
      return false;
    }
  }

  Future<bool> requestIgnoreBatteryOptimizations() async {
    try {
      if (_isAndroidNative) {
        final ok = await _channel.invokeMethod<bool>(
          'requestIgnoreBatteryOptimizations',
        );
        return ok ?? false;
      }
      return true;
    } catch (e) {
      debugPrint('[Notifications] requestIgnoreBatteryOptimizations error: $e');
      return false;
    }
  }

  Future<bool> requestBackgroundLocationPermission() async {
    try {
      if (_isAndroidNative) {
        final granted = await _channel.invokeMethod<bool>('requestBackgroundLocationPermission');
        return granted ?? false;
      }
      return false;
    } catch (e) {
      debugPrint('[Notifications] requestBackgroundLocationPermission error: $e');
      return false;
    }
  }

  Future<void> configureNativeBackgroundProximity({
    required bool enabled,
    String? teacherId,
    Campus? campus,
    bool markedToday = false,
  }) async {
    if (!_isAndroidNative) return;
    // Continuous campus-proximity geofencing and background GPS are permanently
    // disabled in favor of event-based shift alarms and manual 10m check-in.
    try {
      await _channel.invokeMethod<bool>('configureBackgroundProximity', <String, dynamic>{
        'enabled': false,
        'teacherId': teacherId?.trim() ?? '',
        'campusName': campus?.name ?? 'Campus',
        'latitude': 0.0,
        'longitude': 0.0,
        'radiusMeters': minProximityAlertMeters,
        'checkoutRadiusMeters': campus?.radiusMeters ?? 10.0,
        'markedToday': markedToday,
      });
    } catch (e) {
      debugPrint('[Notifications] configureNativeBackgroundProximity error: $e');
    }
  }

  /// Returns a SHA-256 hex digest of the persistent native Android device token
  /// used for closed-app campus auto check-out, or null on non-Android/tests.
  Future<String?> getOrCreateAndroidAutoCheckoutTokenHash({String? teacherId}) async {
    if (!_isAndroidNative) return null;
    try {
      return await _channel.invokeMethod<String>(
        'getOrCreateAutoCheckoutTokenHash',
        <String, dynamic>{'teacherId': (teacherId ?? '').trim()},
      );
    } catch (e) {
      debugPrint('[Notifications] getOrCreateAndroidAutoCheckoutTokenHash skipped: $e');
      return null;
    }
  }

  Future<void> configureAndroidBackgroundSyncMonitor({
    required bool enabled,
    String? userId,
    UserRole? role,
  }) async {
    if (!_isAndroidNative) return;
    try {
      await _channel.invokeMethod<bool>(
        'configureBackgroundSyncMonitor',
        <String, dynamic>{
          'enabled': enabled,
          'userId': (userId ?? '').trim(),
          'role': role?.value ?? 'teacher',
        },
      );
    } catch (e) {
      debugPrint('[Notifications] configureBackgroundSyncMonitor skipped: $e');
    }
  }

  Future<void> markBackgroundProximityDone() async {
    if (!_isAndroidNative) return;
    try {
      await _channel.invokeMethod<bool>('markBackgroundProximityDone');
    } catch (_) {}
  }

  Future<bool> shouldPromptBackgroundLocationOnce(String teacherId) async => false;

  void pushInboxItem(AppNotificationItem item) {
    final role = _activeRole;
    if (role != null && !isKindAllowedForRole(item.kind, role)) {
      return;
    }
    if (inbox.value.any((existing) => existing.id == item.id)) {
      return;
    }
    final next = <AppNotificationItem>[item, ...inbox.value];
    if (next.length > 50) {
      next.removeRange(50, next.length);
    }
    inbox.value = List<AppNotificationItem>.unmodifiable(next);
    unreadCount.value = inbox.value.where((n) => !n.isRead).length;
  }

  void markAllRead() {
    if (inbox.value.isEmpty) {
      unreadCount.value = 0;
      return;
    }
    inbox.value = List<AppNotificationItem>.unmodifiable(
      inbox.value.map((item) => item.isRead ? item : item.copyWith(isRead: true)),
    );
    unreadCount.value = 0;
  }

  void clearInbox() {
    inbox.value = const [];
    unreadCount.value = 0;
  }

  // ---------------------------------------------------------------------------
  // TEACHER: EVENT-BASED SESSION BINDING (CONTINUOUS PROXIMITY GPS REMOVED)
  // ---------------------------------------------------------------------------

  Future<void> startTeacherProximityMonitor({
    required String teacherId,
    required Campus? Function() getCampus,
    required bool Function() hasMarkedToday,
    required void Function(double distanceMeters) onProximityTriggered,
  }) async {
    await beginSession(role: UserRole.teacher, userId: teacherId);
    await configureNativeBackgroundProximity(
      enabled: false,
      teacherId: teacherId,
      campus: getCampus(),
      markedToday: hasMarkedToday(),
    );
  }

  Future<void> evaluateTeacherProximityNow({
    required String teacherId,
    required Campus? Function() getCampus,
    required bool Function() hasMarkedToday,
    required void Function(double distanceMeters) onProximityTriggered,
  }) async {}

  Future<void> stopTeacherProximityMonitor() async {}

  // ---------------------------------------------------------------------------
  // TEACHER: ASSIGNED CLASS & SUBJECT UPDATES
  // ---------------------------------------------------------------------------

  static String classAssignmentSignature(TimetableEntry entry) =>
      '${entry.id}|${entry.subjectName.trim()}|${entry.dayOfWeek.trim()}|'
      '${entry.startTime.trim()}|${entry.endTime.trim()}|${entry.room.trim()}';

  static TeacherAssignmentDiff diffTeacherAssignments({
    required List<String> knownClassSignatures,
    required List<String> knownSubjects,
    required List<TimetableEntry> currentTimetable,
    required List<String> currentSubjects,
  }) {
    final knownSigSet = knownClassSignatures.toSet();
    final knownIds = knownClassSignatures
        .map((sig) => sig.split('|').first)
        .where((id) => id.isNotEmpty)
        .toSet();
    final knownSubjSet =
        knownSubjects.map((s) => s.trim()).where((s) => s.isNotEmpty).toSet();

    final currentSigs = <String>[];
    final addedClasses = <TimetableEntry>[];
    final updatedClasses = <TimetableEntry>[];
    final coveredSubjects = <String>{};

    for (final entry in currentTimetable) {
      final sig = classAssignmentSignature(entry);
      currentSigs.add(sig);
      if (!knownSigSet.contains(sig)) {
        if (knownIds.contains(entry.id)) {
          updatedClasses.add(entry);
        } else {
          addedClasses.add(entry);
        }
        if (entry.subjectName.trim().isNotEmpty) {
          coveredSubjects.add(entry.subjectName.trim().toLowerCase());
        }
      }
    }

    final cleanCurrentSubjects = currentSubjects
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toSet()
        .toList()
      ..sort();

    final addedSubjects = <String>[];
    for (final subject in cleanCurrentSubjects) {
      if (!knownSubjSet.contains(subject) &&
          !coveredSubjects.contains(subject.toLowerCase())) {
        addedSubjects.add(subject);
      }
    }

    return TeacherAssignmentDiff(
      addedClasses: addedClasses,
      updatedClasses: updatedClasses,
      addedSubjects: addedSubjects,
      currentClassSignatures: currentSigs,
      currentSubjects: cleanCurrentSubjects,
    );
  }

  static const Map<String, int> _weekdayTokens = <String, int>{
    'monday': DateTime.monday,
    'mon': DateTime.monday,
    'tuesday': DateTime.tuesday,
    'tue': DateTime.tuesday,
    'tues': DateTime.tuesday,
    'wednesday': DateTime.wednesday,
    'wed': DateTime.wednesday,
    'thursday': DateTime.thursday,
    'thu': DateTime.thursday,
    'thur': DateTime.thursday,
    'thurs': DateTime.thursday,
    'friday': DateTime.friday,
    'fri': DateTime.friday,
    'saturday': DateTime.saturday,
    'sat': DateTime.saturday,
    'sunday': DateTime.sunday,
    'sun': DateTime.sunday,
  };

  /// Parses timetable `dayOfWeek` strings such as `'Monday - Thursday'`,
  /// `'Friday & Saturday'`, `'Mon'`, `'Daily'`, or `'Saturday & Sunday'` into ISO weekdays (`1..7`).
  static Set<int> parseWeekdays(String raw) {
    final lower = raw.trim().toLowerCase();
    if (lower.isEmpty) return const <int>{};
    if (lower.contains('daily') || lower.contains('every day') || lower == 'all') {
      return {
        DateTime.monday,
        DateTime.tuesday,
        DateTime.wednesday,
        DateTime.thursday,
        DateTime.friday,
        DateTime.saturday,
        DateTime.sunday,
      };
    }

    // Handle explicit ranges like "Monday - Thursday", "Mon – Fri", or "Monday to Thursday".
    final rangeParts = lower.split(RegExp(r'\s*(?:[-–—]+|\bto\b)\s*'));
    if (rangeParts.length == 2) {
      final startDay = _weekdayTokens[rangeParts[0].trim()];
      final endDay = _weekdayTokens[rangeParts[1].trim()];
      if (startDay != null && endDay != null) {
        final days = <int>{};
        var d = startDay;
        for (var i = 0; i < 7; i++) {
          days.add(d);
          if (d == endDay) break;
          d = (d % 7) + 1;
        }
        return days;
      }
    }

    // Extract any named weekdays separated by &, commas, or spaces.
    final found = <int>{};
    final words = lower.split(RegExp(r'[^a-z]+')).where((w) => w.isNotEmpty);
    for (final word in words) {
      final wd = _weekdayTokens[word];
      if (wd != null) found.add(wd);
    }
    return found;
  }

  /// Parses `'09:00 AM'`, `'02:15 PM'`, `'14:30'`, `'9:05 am'` into 24-hour `{hour, minute}`.
  static ({int hour, int minute})? parseTimeOfDay(String raw) {
    final clean = raw.trim().toUpperCase();
    final match = RegExp(r'^(\d{1,2})[:.](\d{2})(?:\s*(AM|PM))?$').firstMatch(clean);
    if (match == null) return null;

    var hour = int.tryParse(match.group(1)!) ?? -1;
    final minute = int.tryParse(match.group(2)!) ?? -1;
    final period = match.group(3);
    if (minute < 0 || minute > 59 || hour < 0) return null;

    if (period != null) {
      if (hour < 1 || hour > 12) return null;
      if (period == 'PM' && hour != 12) {
        hour += 12;
      } else if (period == 'AM' && hour == 12) {
        hour = 0;
      }
    } else if (hour > 23) {
      return null;
    }

    return (hour: hour, minute: minute);
  }

  /// Returns entries whose scheduled start time is within `[now, now + leadWindow]` today (default 15m).
  static List<TimetableEntry> findDueClassReminders({
    required List<TimetableEntry> timetable,
    required DateTime now,
    Duration leadWindow = const Duration(minutes: 15),
  }) {
    final due = <TimetableEntry>[];
    for (final entry in timetable) {
      final weekdays = parseWeekdays(entry.dayOfWeek);
      if (!weekdays.contains(now.weekday)) continue;

      final hm = parseTimeOfDay(entry.startTime);
      if (hm == null) continue;

      final classStart = DateTime(now.year, now.month, now.day, hm.hour, hm.minute);
      final triggerStart = classStart.subtract(leadWindow);
      final triggerEnd = classStart.add(const Duration(minutes: 1));
      if (!now.isBefore(triggerStart) && now.isBefore(triggerEnd)) {
        due.add(entry);
      }
    }
    return due;
  }

  /// Returns entries currently checked in (not yet checked out) whose class end time is due.
  static List<TimetableEntry> findDueClassCheckoutReminders({
    required List<TimetableEntry> timetable,
    required DateTime now,
    Set<String> checkedInEntryIds = const <String>{},
    Set<String> checkedOutEntryIds = const <String>{},
    Duration earlyWindow = const Duration(minutes: 10),
    Duration overdueWindow = const Duration(minutes: 30),
  }) {
    final due = <TimetableEntry>[];
    for (final entry in timetable) {
      if (!checkedInEntryIds.contains(entry.id) || checkedOutEntryIds.contains(entry.id)) {
        continue;
      }
      final weekdays = parseWeekdays(entry.dayOfWeek);
      if (!weekdays.contains(now.weekday)) continue;

      final endHm = parseTimeOfDay(entry.endTime);
      if (endHm == null) continue;

      final classEnd = DateTime(now.year, now.month, now.day, endHm.hour, endHm.minute);
      final triggerStart = classEnd.subtract(earlyWindow);
      final triggerEnd = classEnd.add(overdueWindow);
      if (!now.isBefore(triggerStart) && now.isBefore(triggerEnd)) {
        due.add(entry);
      }
    }
    return due;
  }

  Future<void> syncClassCheckState({
    required String teacherId,
    required String entryId,
    required bool checkedIn,
    required bool checkedOut,
  }) async {
    if (!_isAndroidNative) return;
    final cleanTeacher = teacherId.trim();
    final cleanEntry = entryId.trim();
    if (cleanTeacher.isEmpty || cleanEntry.isEmpty) return;
    try {
      await _channel.invokeMethod<bool>('markClassCheckedInToday', <String, dynamic>{
        'teacherId': cleanTeacher,
        'entryId': cleanEntry,
        'checkedIn': checkedIn || checkedOut,
      });
      await _channel.invokeMethod<bool>('markClassCheckedOutToday', <String, dynamic>{
        'teacherId': cleanTeacher,
        'entryId': cleanEntry,
        'checkedOut': checkedOut,
      });
    } catch (_) {}
  }

  Future<void> syncTeacherClassReminders({
    required String teacherId,
    required List<TimetableEntry> timetable,
    bool onLeaveToday = false,
    Set<String> leaveEntryIds = const <String>{},
    Set<String> checkedInEntryIds = const <String>{},
    Set<String> checkedOutEntryIds = const <String>{},
  }) async {
    _activeClassSchedule = List<TimetableEntry>.unmodifiable(timetable);

    if (_isAndroidNative) {
      try {
        final payload = <Map<String, dynamic>>[];
        for (final entry in timetable) {
          final weekdays = parseWeekdays(entry.dayOfWeek).toList()..sort();
          final hm = parseTimeOfDay(entry.startTime);
          final endHm = parseTimeOfDay(entry.endTime);
          if (weekdays.isEmpty || hm == null) continue;
          payload.add(<String, dynamic>{
            'id': entry.id,
            'subject': entry.subjectName,
            'startTime': entry.startTime,
            'endTime': entry.endTime,
            'room': entry.room,
            'weekdays': weekdays,
            'hour': hm.hour,
            'minute': hm.minute,
            if (endHm != null) 'endHour': endHm.hour,
            if (endHm != null) 'endMinute': endHm.minute,
            'checkedIn': checkedInEntryIds.contains(entry.id),
            'checkedOut': checkedOutEntryIds.contains(entry.id),
            'onLeave': leaveEntryIds.contains(entry.id),
          });
          await syncClassCheckState(
            teacherId: teacherId,
            entryId: entry.id,
            checkedIn: checkedInEntryIds.contains(entry.id),
            checkedOut: checkedOutEntryIds.contains(entry.id),
          );
        }
        await _channel.invokeMethod<bool>('scheduleClassReminders', <String, dynamic>{
          'enabled': payload.isNotEmpty && teacherId.trim().isNotEmpty,
          'teacherId': teacherId.trim(),
          'onLeaveToday': onLeaveToday,
          'entriesJson': jsonEncode(payload),
        });
      } catch (e) {
        debugPrint('[Notifications] scheduleClassReminders error: $e');
      }
    }

    await evaluateUpcomingClassRemindersNow(
      teacherId: teacherId,
      timetable: timetable,
      onLeaveToday: onLeaveToday,
      leaveEntryIds: leaveEntryIds,
      checkedInEntryIds: checkedInEntryIds,
      checkedOutEntryIds: checkedOutEntryIds,
    );
  }

  Future<void> evaluateUpcomingClassRemindersNow({
    required String teacherId,
    List<TimetableEntry>? timetable,
    bool? onLeaveToday,
    Set<String>? leaveEntryIds,
    Set<String>? checkedInEntryIds,
    Set<String>? checkedOutEntryIds,
    DateTime? nowOverride,
  }) async {
    if (!_isStaffRole(_activeRole) || _activeUserId != teacherId.trim()) return;
    if (_isCheckingClassReminders) return;
    final onLeave = onLeaveToday ?? (_isOnLeaveTodayProvider?.call() ?? false);
    if (onLeave) return;

    final schedule = timetable ?? _activeClassSchedule;
    if (schedule.isEmpty) return;

    final leaveIds = leaveEntryIds ?? (_onLeaveEntryIdsProvider?.call() ?? const <String>{});
    final checkedInIds = checkedInEntryIds ?? (_checkedInEntryIdsProvider?.call() ?? const <String>{});
    final checkedOutIds = checkedOutEntryIds ?? (_checkedOutEntryIdsProvider?.call() ?? const <String>{});

    _isCheckingClassReminders = true;
    try {
      final now = nowOverride ?? DateTime.now();
      final todayKey = _todayDateKey();
      final cleanId = teacherId.trim();

      // Pre-shift (-15m) Check-In reminders (Check-In Only mode)
      final dueEntries = findDueClassReminders(timetable: schedule, now: now);
      for (final entry in dueEntries) {
        if (leaveIds.contains(entry.id) ||
            checkedInIds.contains(entry.id) ||
            checkedOutIds.contains(entry.id)) {
          continue;
        }
        final memKey = '${cleanId}_${entry.id}_$todayKey';
        if (_classRemindedTodayKeys.contains(memKey)) continue;

        final prefKey = 'icdl_cls_rem_${cleanId}_${entry.id}_$todayKey';
        try {
          final prefs = await SharedPreferences.getInstance();
          if (prefs.getBool(prefKey) == true) {
            _classRemindedTodayKeys.add(memKey);
            continue;
          }
          await prefs.setBool(prefKey, true);
        } catch (_) {}

        if (!_isStaffRole(_activeRole)) return;
        _classRemindedTodayKeys.add(memKey);

        if (_isAndroidNative) {
          try {
            await _channel.invokeMethod<bool>('markClassRemindedToday', <String, dynamic>{
              'teacherId': cleanId,
              'entryId': entry.id,
              'reminderType': 'checkin',
            });
          } catch (_) {}
        }

        final title = 'Shift Starting in 15m — ${entry.subjectName}';
        final body = '${entry.timeSlot} · ${entry.room} · Open ICDL to Check In.';

        pushInboxItem(
          AppNotificationItem(
            id: 'cls_rem_$memKey',
            kind: NotificationKind.classAssigned,
            title: title,
            body: body,
            timestamp: now,
            teacherId: cleanId,
          ),
        );

        await showSystemNotification(
          id: 3000 + (entry.id.hashCode.abs() % 5000),
          title: title,
          body: body,
          channelId: 'icdl_class_reminders',
          channelName: 'Shift Check-In Reminders',
        );
      }
    } finally {
      _isCheckingClassReminders = false;
    }
  }

  Future<void> startTeacherAssignmentMonitor({
    required String teacherId,
    required List<TimetableEntry> initialTimetable,
    required List<String> initialSubjects,
    bool Function()? isOnLeaveToday,
    Set<String> Function()? onLeaveEntryIds,
    Set<String> Function()? checkedInEntryIds,
    Set<String> Function()? checkedOutEntryIds,
    required void Function(List<TimetableEntry> timetable, List<String>? subjects)
        onAssignmentsChanged,
  }) async {
    await beginSession(role: UserRole.teacher, userId: teacherId);
    await stopTeacherAssignmentMonitor();

    _isOnLeaveTodayProvider = isOnLeaveToday;
    _onLeaveEntryIdsProvider = onLeaveEntryIds;
    _checkedInEntryIdsProvider = checkedInEntryIds;
    _checkedOutEntryIdsProvider = checkedOutEntryIds;

    await evaluateTeacherAssignments(
      teacherId: teacherId,
      currentTimetable: initialTimetable,
      currentSubjects: initialSubjects,
    );
    await syncTeacherClassReminders(
      teacherId: teacherId,
      timetable: initialTimetable,
      onLeaveToday: isOnLeaveToday?.call() ?? false,
      leaveEntryIds: onLeaveEntryIds?.call() ?? const <String>{},
      checkedInEntryIds: checkedInEntryIds?.call() ?? const <String>{},
      checkedOutEntryIds: checkedOutEntryIds?.call() ?? const <String>{},
    );

    _classReminderTimer = Timer.periodic(
      const Duration(seconds: 30),
      (_) => evaluateUpcomingClassRemindersNow(teacherId: teacherId),
    );

    final service = SupabaseService();
    final client = service.client;
    if (client == null) return;

    Future<void> refreshFromServer() async {
      if (!_isStaffRole(_activeRole) || _activeUserId != teacherId.trim()) return;
      try {
        final nextTimetable = await service.getTeacherTimetable(teacherId);
        final freshProfile = await service.fetchCurrentUserProfile(teacherId);
        final nextSubjects = freshProfile?.assignedClasses ?? initialSubjects;
        if (!_isStaffRole(_activeRole) || _activeUserId != teacherId.trim()) return;

        await evaluateTeacherAssignments(
          teacherId: teacherId,
          currentTimetable: nextTimetable,
          currentSubjects: nextSubjects,
        );
        await syncTeacherClassReminders(
          teacherId: teacherId,
          timetable: nextTimetable,
          onLeaveToday: _isOnLeaveTodayProvider?.call() ?? false,
          leaveEntryIds: _onLeaveEntryIdsProvider?.call() ?? const <String>{},
          checkedInEntryIds: _checkedInEntryIdsProvider?.call() ?? const <String>{},
          checkedOutEntryIds: _checkedOutEntryIdsProvider?.call() ?? const <String>{},
        );
        onAssignmentsChanged(nextTimetable, freshProfile?.assignedClasses);
      } catch (_) {}
    }

    bool realtimeHealthy = false;
    try {
      final ttChannel = client.channel('teacher_timetable_watch_$teacherId');
      ttChannel
          .onPostgresChanges(
            event: PostgresChangeEvent.all,
            schema: 'public',
            table: 'timetable_schedules',
            callback: (PostgresChangePayload payload) {
              final row = payload.newRecord.isNotEmpty
                  ? payload.newRecord
                  : payload.oldRecord;
              final rowTeacherId = row['teacher_id']?.toString().trim();
              if (rowTeacherId == null || rowTeacherId == teacherId.trim()) {
                refreshFromServer();
              }
            },
          )
          .subscribe();
      _teacherTimetableChannel = ttChannel;

      final profChannel = client.channel('teacher_profile_watch_$teacherId');
      profChannel
          .onPostgresChanges(
            event: PostgresChangeEvent.update,
            schema: 'public',
            table: 'profiles',
            callback: (PostgresChangePayload payload) {
              final rowId = payload.newRecord['id']?.toString().trim();
              if (rowId == teacherId.trim()) {
                refreshFromServer();
              }
            },
          )
          .subscribe();
      _teacherProfileChannel = profChannel;
      realtimeHealthy = true;
    } catch (e) {
      debugPrint('[Notifications] Teacher assignment realtime fallback to poll: $e');
    }

    // Back off background REST poll to 5 minutes when Realtime is subscribed.
    _teacherAssignmentPollTimer = Timer.periodic(
      realtimeHealthy ? const Duration(minutes: 5) : const Duration(seconds: 45),
      (_) => refreshFromServer(),
    );
  }

  Future<TeacherAssignmentDiff> evaluateTeacherAssignments({
    required String teacherId,
    required List<TimetableEntry> currentTimetable,
    required List<String> currentSubjects,
  }) async {
    if (_activeRole != null && !_isStaffRole(_activeRole)) {
      return const TeacherAssignmentDiff();
    }
    if (_isCheckingAssignments) {
      return const TeacherAssignmentDiff();
    }

    _isCheckingAssignments = true;
    try {
      final cleanId = teacherId.trim();
      final classesKey = 'icdl_known_classes_$cleanId';
      final subjectsKey = 'icdl_known_subjects_$cleanId';

      bool hasBaseline = false;
      List<String> knownClasses = const <String>[];
      List<String> knownSubjects = const <String>[];

      try {
        final prefs = await SharedPreferences.getInstance();
        hasBaseline = prefs.containsKey(classesKey) || prefs.containsKey(subjectsKey);
        if (hasBaseline) {
          knownClasses = prefs.getStringList(classesKey) ?? const <String>[];
          knownSubjects = prefs.getStringList(subjectsKey) ?? const <String>[];
        }
      } catch (_) {
        hasBaseline = _knownClassSignaturesByTeacher.containsKey(cleanId) ||
            _knownSubjectsByTeacher.containsKey(cleanId);
        if (hasBaseline) {
          knownClasses = _knownClassSignaturesByTeacher[cleanId] ?? const <String>[];
          knownSubjects = _knownSubjectsByTeacher[cleanId] ?? const <String>[];
        }
      }

      final diff = diffTeacherAssignments(
        knownClassSignatures: knownClasses,
        knownSubjects: knownSubjects,
        currentTimetable: currentTimetable,
        currentSubjects: currentSubjects,
      );

      _knownClassSignaturesByTeacher[cleanId] = diff.currentClassSignatures;
      _knownSubjectsByTeacher[cleanId] = diff.currentSubjects;
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setStringList(classesKey, diff.currentClassSignatures);
        await prefs.setStringList(subjectsKey, diff.currentSubjects);
      } catch (_) {}

      if (!hasBaseline || !diff.hasChanges) {
        return const TeacherAssignmentDiff();
      }

      if (_activeRole != null && !_isStaffRole(_activeRole)) {
        return const TeacherAssignmentDiff();
      }

      final now = DateTime.now();

      for (final entry in diff.addedClasses) {
        final sig = classAssignmentSignature(entry);
        final title = 'Class Assigned — ${entry.subjectName}';
        final body = '${entry.dayOfWeek}, ${entry.timeSlot} (${entry.room})';
        pushInboxItem(
          AppNotificationItem(
            id: 'class_add_$sig',
            kind: NotificationKind.classAssigned,
            title: title,
            body: body,
            timestamp: now,
            teacherId: cleanId,
          ),
        );
        await showSystemNotification(
          id: 1500 + (sig.hashCode.abs() % 400),
          title: title,
          body: body,
          channelId: 'icdl_class_assignments',
          channelName: 'Class & Schedule Updates',
        );
      }

      for (final entry in diff.updatedClasses) {
        final sig = classAssignmentSignature(entry);
        final title = 'Schedule Updated — ${entry.subjectName}';
        final body = '${entry.dayOfWeek}, ${entry.timeSlot} (${entry.room})';
        pushInboxItem(
          AppNotificationItem(
            id: 'class_upd_$sig',
            kind: NotificationKind.classAssigned,
            title: title,
            body: body,
            timestamp: now,
            teacherId: cleanId,
          ),
        );
        await showSystemNotification(
          id: 1500 + (sig.hashCode.abs() % 400),
          title: title,
          body: body,
          channelId: 'icdl_class_assignments',
          channelName: 'Class & Schedule Updates',
        );
      }

      for (final subject in diff.addedSubjects) {
        final title = 'Subject Assigned — $subject';
        final body = '$subject has been assigned to your teaching profile.';
        pushInboxItem(
          AppNotificationItem(
            id: 'subj_add_${cleanId}_${subject.toLowerCase()}',
            kind: NotificationKind.classAssigned,
            title: title,
            body: body,
            timestamp: now,
            teacherId: cleanId,
          ),
        );
        await showSystemNotification(
          id: 1900 + (subject.hashCode.abs() % 99),
          title: title,
          body: body,
          channelId: 'icdl_class_assignments',
          channelName: 'Class & Schedule Updates',
        );
      }

      return diff;
    } catch (_) {
      return const TeacherAssignmentDiff();
    } finally {
      _isCheckingAssignments = false;
    }
  }

  Future<void> stopTeacherAssignmentMonitor() async {
    _classReminderTimer?.cancel();
    _classReminderTimer = null;
    _teacherAssignmentPollTimer?.cancel();
    _teacherAssignmentPollTimer = null;
    final ttChannel = _teacherTimetableChannel;
    _teacherTimetableChannel = null;
    if (ttChannel != null) {
      try {
        await ttChannel.unsubscribe();
      } catch (_) {}
      try {
        await SupabaseService().client?.removeChannel(ttChannel);
      } catch (_) {}
    }
    final profChannel = _teacherProfileChannel;
    _teacherProfileChannel = null;
    if (profChannel != null) {
      try {
        await profChannel.unsubscribe();
      } catch (_) {}
      try {
        await SupabaseService().client?.removeChannel(profChannel);
      } catch (_) {}
    }
  }

  // ---------------------------------------------------------------------------
  // SUPER ADMIN: REAL-TIME ATTENDANCE & LEAVE REQUEST ALERTS
  // ---------------------------------------------------------------------------

  Future<void> startAdminAttendanceMonitor({
    required String adminId,
    required List<UserProfile> Function() getTeachers,
    required void Function(AppNotificationItem item, TeacherAttendanceRecord? record)
        onAttendanceAlert,
  }) async {
    await beginSession(role: UserRole.superAdmin, userId: adminId);
    await stopAdminAttendanceMonitor();

    final service = SupabaseService();
    final client = service.client;
    if (client == null) return;

    // Snapshot existing today attendance so pre-existing records do not re-alert on login.
    await _snapshotTodayAttendance(service);

    bool adminRealtimeHealthy = false;
    try {
      final channel = client.channel('admin_teacher_attendance_watch');
      channel
          .onPostgresChanges(
            event: PostgresChangeEvent.all,
            schema: 'public',
            table: 'teacher_attendance',
            callback: (PostgresChangePayload payload) {
              _handleRealtimeRow(
                payload.newRecord,
                getTeachers: getTeachers,
                onAttendanceAlert: onAttendanceAlert,
              );
            },
          )
          .subscribe();
      _attendanceRealtimeChannel = channel;

      final classChannel = client.channel('admin_class_attendance_watch');
      classChannel
          .onPostgresChanges(
            event: PostgresChangeEvent.all,
            schema: 'public',
            table: 'class_attendance',
            callback: (PostgresChangePayload payload) {
              _handleRealtimeClassRow(
                payload.newRecord,
                getTeachers: getTeachers,
                onAttendanceAlert: onAttendanceAlert,
              );
            },
          )
          .subscribe();
      _classAttendanceRealtimeChannel = classChannel;
      adminRealtimeHealthy = true;
    } catch (e) {
      debugPrint('[Notifications] Realtime subscribe fallback to polling: $e');
    }

    // Back off polling to 5 minutes while Realtime channels are subscribed.
    _adminPollTimer = Timer.periodic(
      adminRealtimeHealthy ? const Duration(minutes: 5) : const Duration(seconds: 30),
      (_) {
        _pollTodayAttendance(
          service: service,
          getTeachers: getTeachers,
          onAttendanceAlert: onAttendanceAlert,
        );
      },
    );
  }

  Future<void> _snapshotTodayAttendance(SupabaseService service) async {
    try {
      final today = DateTime.now();
      final list = await service.getAllTeachersAttendance(today);
      final dateKey = _todayDateKey();
      for (final rec in list) {
        if (rec.isSyntheticAbsent) continue;
        if (rec.status == AttendanceStatus.absent && !rec.isLeavePending) continue;
        _seenAttendanceKeys.add(
          _attendanceKey(
            teacherId: rec.teacherId,
            dateStr: dateKey,
            statusCode: rec.status.code,
            leaveState: rec.leaveStatus.value,
            checkInMs: rec.checkInTime?.toUtc().millisecondsSinceEpoch.toString() ?? '',
          ),
        );
      }
    } catch (_) {}
  }

  Future<void> _pollTodayAttendance({
    required SupabaseService service,
    required List<UserProfile> Function() getTeachers,
    required void Function(AppNotificationItem item, TeacherAttendanceRecord? record)
        onAttendanceAlert,
  }) async {
    if (_activeRole != UserRole.superAdmin) return;
    try {
      final today = DateTime.now();
      final list = await service.getAllTeachersAttendance(today);
      final dateKey = _todayDateKey();

      for (final rec in list) {
        if (_activeRole != UserRole.superAdmin) return;
        if (rec.isSyntheticAbsent) continue;
        if (rec.isLockedByAdmin) continue;
        if (rec.leaveStatus == LeaveRequestStatus.approved ||
            rec.leaveStatus == LeaveRequestStatus.declined) {
          continue;
        }
        final remLower = (rec.remarks ?? '').trim().toLowerCase();
        if (remLower.startsWith('leave approved') ||
            remLower.startsWith('leave declined')) {
          continue;
        }
        if (rec.status == AttendanceStatus.absent && !rec.isLeavePending) continue;
        if (rec.status == AttendanceStatus.leave && !rec.isLeavePending) continue;

        final key = _attendanceKey(
          teacherId: rec.teacherId,
          dateStr: dateKey,
          statusCode: rec.status.code,
          leaveState: rec.leaveStatus.value,
          checkInMs: rec.checkInTime?.toUtc().millisecondsSinceEpoch.toString() ?? '',
        );
        if (_seenAttendanceKeys.contains(key)) continue;
        _seenAttendanceKeys.add(key);

        final teacherName = _resolveTeacherName(
          rec.teacherId,
          fallback: rec.teacherName,
          teachers: getTeachers(),
        );
        await _dispatchAdminAlert(
          dedupeKey: key,
          teacherId: rec.teacherId,
          teacherName: teacherName,
          status: rec.status,
          isPendingLeave: rec.isLeavePending,
          leaveReason: rec.leaveReason,
          eventTime: rec.checkInTime ?? DateTime.now(),
          record: rec,
          onAttendanceAlert: onAttendanceAlert,
        );
      }
    } catch (_) {}
  }

  Future<void> _handleRealtimeRow(
    Map<String, dynamic> row, {
    required List<UserProfile> Function() getTeachers,
    required void Function(AppNotificationItem item, TeacherAttendanceRecord? record)
        onAttendanceAlert,
  }) async {
    if (_activeRole != UserRole.superAdmin) return;
    if (row.isEmpty) return;

    final teacherId = row['teacher_id']?.toString();
    final rawStatus = row['status']?.toString();
    final rawDate = row['date']?.toString() ?? '';
    if (teacherId == null || rawStatus == null) return;

    final todayKey = _todayDateKey();
    final normalizedRowDate = rawDate.length >= 10 ? rawDate.substring(0, 10) : rawDate;
    if (normalizedRowDate != todayKey) return;

    final isAdminOverride = row['is_admin_override'] == true;
    final remarks = row['remarks']?.toString() ?? '';
    final remLower = remarks.trim().toLowerCase();
    if (isAdminOverride ||
        remLower.startsWith('admin override:') ||
        remLower.startsWith('leave approved') ||
        remLower.startsWith('leave declined')) {
      return;
    }

    final status = AttendanceStatus.fromCode(rawStatus);
    final leaveReason = row['leave_reason']?.toString();
    final leaveStatus = LeaveRequestStatus.fromRaw(
      rawLeaveStatus: row['leave_status']?.toString(),
      status: status,
      remarks: remarks,
      leaveReason: leaveReason,
    );
    if (leaveStatus == LeaveRequestStatus.approved ||
        leaveStatus == LeaveRequestStatus.declined) {
      return;
    }

    final bool isPendingLeave =
        status == AttendanceStatus.absent && leaveStatus == LeaveRequestStatus.pending;

    if (status == AttendanceStatus.absent && !isPendingLeave) return;
    if (status == AttendanceStatus.leave && !isPendingLeave) return;

    final checkInRaw = row['check_in_time']?.toString();
    final checkInDt = CampusTime.parseServerTimestamp(checkInRaw);
    final key = _attendanceKey(
      teacherId: teacherId,
      dateStr: todayKey,
      statusCode: status.code,
      leaveState: leaveStatus.value,
      checkInMs: checkInDt?.toUtc().millisecondsSinceEpoch.toString() ?? '',
    );
    if (_seenAttendanceKeys.contains(key)) return;
    _seenAttendanceKeys.add(key);

    final teachers = getTeachers();
    final teacherName = _resolveTeacherName(
      teacherId,
      fallback: 'Faculty Member',
      teachers: teachers,
    );

    await _dispatchAdminAlert(
      dedupeKey: key,
      teacherId: teacherId,
      teacherName: teacherName,
      status: status,
      isPendingLeave: isPendingLeave,
      leaveReason: leaveReason,
      eventTime: checkInDt ?? DateTime.now(),
      record: null,
      onAttendanceAlert: onAttendanceAlert,
    );
  }

  Future<void> _dispatchAdminAlert({
    required String dedupeKey,
    required String teacherId,
    required String teacherName,
    required AttendanceStatus status,
    bool isPendingLeave = false,
    required String? leaveReason,
    required DateTime eventTime,
    required TeacherAttendanceRecord? record,
    required void Function(AppNotificationItem item, TeacherAttendanceRecord? record)
        onAttendanceAlert,
  }) async {
    if (_activeRole != UserRole.superAdmin) return;

    final timeStr = _formatTime(eventTime);
    final bool isLeaveEvent = isPendingLeave || status == AttendanceStatus.leave;

    final title = isLeaveEvent
        ? 'Leave Request — $teacherName'
        : 'Attendance Marked — $teacherName';

    final String body;
    if (isLeaveEvent) {
      final cleanReason = (leaveReason ?? '').trim();
      body = cleanReason.isNotEmpty
          ? 'Leave requested ($cleanReason) at $timeStr.'
          : 'Leave requested at $timeStr.';
    } else {
      body = 'Marked Present at $timeStr.';
    }

    final item = AppNotificationItem(
      id: dedupeKey,
      kind: isLeaveEvent ? NotificationKind.leave : NotificationKind.attendance,
      title: title,
      body: body,
      timestamp: eventTime,
      teacherId: teacherId,
    );

    pushInboxItem(item);

    await showSystemNotification(
      id: 2000 + (dedupeKey.hashCode.abs() % 50000),
      title: title,
      body: body,
      channelId: 'icdl_admin_attendance',
      channelName: 'Faculty Attendance Alerts',
    );

    onAttendanceAlert(item, record);
  }

  Future<void> _handleRealtimeClassRow(
    Map<String, dynamic> row, {
    required List<UserProfile> Function() getTeachers,
    required void Function(AppNotificationItem item, TeacherAttendanceRecord? record)
        onAttendanceAlert,
  }) async {
    if (_activeRole != UserRole.superAdmin) return;
    if (row.isEmpty) return;

    final teacherId = row['teacher_id']?.toString();
    final rawStatus = row['status']?.toString() ?? '';
    final subject = row['subject_name']?.toString() ?? 'Class';
    final rawDate = row['date']?.toString() ?? '';
    if (teacherId == null) return;

    final todayKey = _todayDateKey();
    final normalizedRowDate = rawDate.length >= 10 ? rawDate.substring(0, 10) : rawDate;
    if (normalizedRowDate != todayKey) return;
    if (row['is_admin_override'] == true) return;
    if (rawStatus != 'checked_in' && rawStatus != 'P') return;

    final stamp = rawStatus == 'P'
        ? (row['check_out_time']?.toString() ?? '')
        : (row['check_in_time']?.toString() ?? '');
    final dedupeKey = 'cls:$teacherId:${row['timetable_entry_id']}:$todayKey:$rawStatus:$stamp';
    if (_seenAttendanceKeys.contains(dedupeKey)) return;
    _seenAttendanceKeys.add(dedupeKey);

    final eventDt = CampusTime.parseServerTimestamp(stamp) ?? CampusTime.nowIst();
    final timeStr = _formatTime(eventDt);
    final teacherName = _resolveTeacherName(
      teacherId,
      fallback: 'Faculty Member',
      teachers: getTeachers(),
    );

    final title = rawStatus == 'P'
        ? 'Class Completed — $teacherName'
        : 'Class Check-In — $teacherName';
    final body = rawStatus == 'P'
        ? '$subject checked out and marked Present at $timeStr.'
        : '$subject checked in at $timeStr (awaiting Check-Out).';

    final item = AppNotificationItem(
      id: dedupeKey,
      kind: NotificationKind.attendance,
      title: title,
      body: body,
      timestamp: eventDt,
      teacherId: teacherId,
    );

    pushInboxItem(item);
    await showSystemNotification(
      id: 40000 + (dedupeKey.hashCode.abs() % 20000),
      title: title,
      body: body,
      channelId: 'icdl_admin_attendance',
      channelName: 'Faculty Attendance Alerts',
    );
    onAttendanceAlert(item, null);
  }

  Future<void> stopAdminAttendanceMonitor() async {
    _adminPollTimer?.cancel();
    _adminPollTimer = null;
    final channel = _attendanceRealtimeChannel;
    _attendanceRealtimeChannel = null;
    if (channel != null) {
      try {
        await channel.unsubscribe();
      } catch (_) {}
      try {
        await SupabaseService().client?.removeChannel(channel);
      } catch (_) {}
    }
    final clsChannel = _classAttendanceRealtimeChannel;
    _classAttendanceRealtimeChannel = null;
    if (clsChannel != null) {
      try {
        await clsChannel.unsubscribe();
      } catch (_) {}
      try {
        await SupabaseService().client?.removeChannel(clsChannel);
      } catch (_) {}
    }
  }

  Future<void> stopAll() async {
    await stopTeacherProximityMonitor();
    await stopTeacherAssignmentMonitor();
    await stopAdminAttendanceMonitor();
    if (kIsWeb) {
      try {
        final existing = await getExistingWebPushSubscription();
        if (existing != null) {
          await SupabaseService().disablePushSubscription(existing.endpoint);
        }
      } catch (_) {}
    }
    await configureNativeBackgroundProximity(enabled: false);
    await configureAndroidBackgroundSyncMonitor(enabled: false);
    if (_isAndroidNative) {
      try {
        await _channel.invokeMethod<bool>('scheduleClassReminders', <String, dynamic>{
          'enabled': false,
          'teacherId': '',
          'onLeaveToday': false,
          'entriesJson': '[]',
        });
      } catch (_) {}
    }
    _activeRole = null;
    _activeUserId = null;
    _isOnLeaveTodayProvider = null;
    _onLeaveEntryIdsProvider = null;
    _checkedInEntryIdsProvider = null;
    _checkedOutEntryIdsProvider = null;
    _activeClassSchedule = const [];
    _classRemindedTodayKeys.clear();
    _classCheckoutRemindedTodayKeys.clear();
    _seenAttendanceKeys.clear();
    clearInbox();
  }

  String _resolveTeacherName(
    String teacherId, {
    required String fallback,
    required List<UserProfile> teachers,
  }) {
    for (final t in teachers) {
      if (t.id == teacherId && t.fullName.trim().isNotEmpty) {
        return t.fullName.trim();
      }
    }
    return fallback;
  }

  static String _attendanceKey({
    required String teacherId,
    required String dateStr,
    required String statusCode,
    String leaveState = 'none',
    required String checkInMs,
  }) =>
      '$teacherId:$dateStr:$statusCode:$leaveState:$checkInMs';

  static String _todayDateKey() {
    final now = DateTime.now();
    final mm = now.month.toString().padLeft(2, '0');
    final dd = now.day.toString().padLeft(2, '0');
    return '${now.year}-$mm-$dd';
  }

  static String _formatTime(DateTime dt) =>
      CampusTime.formatTime12(dt, padHour: false);
}
