import 'dart:convert';
import 'package:flutter/foundation.dart'
    show TargetPlatform, debugPrint, defaultTargetPlatform, kIsWeb;
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';
import '../widgets/editorial_ui.dart';
import 'supabase_service.dart';

class AppReleaseInfo {
  static const int currentBuild = 5;
  static const String currentVersion = '1.1.3';
  static const String portalOrigin = 'https://icdl-attendance-portal.netlify.app';
  static const String fallbackApkUrl =
      'https://github.com/FaheemorFAB/ICDL/releases/latest/download/ICDL.apk';

  final String latestVersion;
  final int latestBuild;
  final int minRequiredBuild;
  final String announcementKey;
  final String title;
  final String message;
  final String apkUrl;
  final bool broadcastActive;

  const AppReleaseInfo({
    required this.latestVersion,
    required this.latestBuild,
    required this.minRequiredBuild,
    required this.announcementKey,
    required this.title,
    required this.message,
    required this.apkUrl,
    required this.broadcastActive,
  });

  factory AppReleaseInfo.fromJson(Map<String, dynamic> json) {
    final latestBuildRaw = json['latest_build'];
    final minBuildRaw = json['min_required_build'];
    final latestBuild = latestBuildRaw is num ? latestBuildRaw.toInt() : currentBuild;
    final minBuild = minBuildRaw is num ? minBuildRaw.toInt() : 1;
    final rawUrl = (json['apk_url'] as String?)?.trim() ?? '';
    return AppReleaseInfo(
      latestVersion: ((json['latest_version'] as String?) ?? currentVersion).trim(),
      latestBuild: latestBuild,
      minRequiredBuild: minBuild,
      announcementKey:
          ((json['announcement_key'] as String?) ?? 'app_update_b$latestBuild').trim(),
      title: ((json['title'] as String?) ?? 'ICDL Update Available').trim(),
      message: ((json['message'] as String?) ??
              'A newer version of ICDL is ready to download.')
          .trim(),
      apkUrl: rawUrl.isNotEmpty ? rawUrl : fallbackApkUrl,
      broadcastActive: json['broadcast_active'] != false,
    );
  }

  bool get hasUpdate => latestBuild > currentBuild;
  bool get isMandatory => currentBuild < minRequiredBuild;
}

class AppUpdateService {
  static const String _kDismissedKeyPref = 'icdl_dismissed_update_key';
  static bool _checkedThisSession = false;

  static Future<AppReleaseInfo?> fetchLatestRelease({String? origin}) async {
    final baseOrigin = (origin != null && origin.isNotEmpty)
        ? origin
        : AppReleaseInfo.portalOrigin;
    final uri = Uri.parse(
      '$baseOrigin/app-version.json?t=${DateTime.now().millisecondsSinceEpoch ~/ 60000}',
    );
    try {
      final res = await http.get(uri).timeout(const Duration(seconds: 4));
      if (res.statusCode >= 200 && res.statusCode < 300 && res.body.isNotEmpty) {
        final decoded = jsonDecode(res.body);
        if (decoded is Map<String, dynamic>) {
          return AppReleaseInfo.fromJson(decoded);
        }
      }
    } catch (e) {
      debugPrint('[AppUpdate] Version check skipped: $e');
    }
    return null;
  }

  /// Checks once per cold Android start whether a newer APK build exists.
  static Future<void> checkAndroidUpdateIfNeeded(BuildContext context) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    if (_checkedThisSession) return;
    if (WidgetsBinding.instance.runtimeType.toString().contains('Test')) return;
    _checkedThisSession = true;

    final info = await fetchLatestRelease();
    if (info == null || !info.hasUpdate) return;

    if (!info.isMandatory) {
      try {
        final prefs = await SharedPreferences.getInstance();
        final dismissed = prefs.getString(_kDismissedKeyPref) ?? '';
        if (dismissed == info.announcementKey) return;
      } catch (_) {}
    }

    if (!context.mounted) return;
    await _showUpdateDialog(context, info);
  }

  static Future<void> _showUpdateDialog(
    BuildContext context,
    AppReleaseInfo info,
  ) async {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final cardBg = EditorialTokens.surface(isDark);
    final textDark = EditorialTokens.text(isDark);
    final textSub = EditorialTokens.subText(isDark);
    final brand = EditorialTokens.primary(isDark);
    final ctaFg = EditorialTokens.ctaFg(isDark);

    await showDialog<void>(
      context: context,
      barrierDismissible: !info.isMandatory,
      builder: (ctx) => PopScope(
        canPop: !info.isMandatory,
        child: AlertDialog(
          backgroundColor: cardBg,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          title: Row(
            children: [
              Icon(Icons.system_update_rounded, color: brand, size: 22),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  info.title,
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w800,
                    color: textDark,
                  ),
                ),
              ),
            ],
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                info.message,
                style: TextStyle(fontSize: 13.5, height: 1.45, color: textSub),
              ),
              const SizedBox(height: 10),
              Text(
                'Installed: v${AppReleaseInfo.currentVersion} (${AppReleaseInfo.currentBuild}) -> Latest: v${info.latestVersion} (${info.latestBuild})',
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                  color: textSub,
                ),
              ),
            ],
          ),
          actions: [
            if (!info.isMandatory)
              TextButton(
                onPressed: () async {
                  try {
                    final prefs = await SharedPreferences.getInstance();
                    await prefs.setString(_kDismissedKeyPref, info.announcementKey);
                  } catch (_) {}
                  if (ctx.mounted) Navigator.pop(ctx);
                },
                child: Text('Later', style: TextStyle(color: textSub)),
              ),
            ElevatedButton.icon(
              icon: const Icon(Icons.download_rounded, size: 17),
              label: const Text(
                'Download APK',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
              style: ElevatedButton.styleFrom(
                backgroundColor: brand,
                foregroundColor: ctaFg,
                elevation: 0,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(6),
                ),
              ),
              onPressed: () async {
                final uri = Uri.tryParse(info.apkUrl);
                if (uri != null) {
                  await launchUrl(uri, mode: LaunchMode.externalApplication);
                }
                if (!info.isMandatory && ctx.mounted) {
                  Navigator.pop(ctx);
                }
              },
            ),
          ],
        ),
      ),
    );
  }

  /// Admin-only trigger to push an update notification globally to all subscribed users.
  static Future<({bool ok, int sent, int total, String message})> broadcastGlobalUpdate({
    required String title,
    required String body,
    String? announcementKey,
    bool force = false,
  }) async {
    final token = SupabaseService().client?.auth.currentSession?.accessToken ?? '';
    if (token.isEmpty) {
      return (
        ok: false,
        sent: 0,
        total: 0,
        message: 'Sign in session missing. Refresh and retry.',
      );
    }

    try {
      final res = await http
          .post(
            Uri.parse('${AppReleaseInfo.portalOrigin}/.netlify/functions/broadcast-app-update'),
            headers: {
              'Authorization': 'Bearer $token',
              'Content-Type': 'application/json',
            },
            body: jsonEncode({
              'title': title.trim(),
              'body': body.trim(),
              if (announcementKey != null && announcementKey.trim().isNotEmpty)
                'event_key': announcementKey.trim(),
              'force': force,
            }),
          )
          .timeout(const Duration(seconds: 12));

      final data = res.body.isNotEmpty ? jsonDecode(res.body) : {};
      if (res.statusCode >= 200 && res.statusCode < 300 && data is Map && data['ok'] == true) {
        final sent = (data['sent'] as num?)?.toInt() ?? 0;
        final total = (data['total_subscriptions'] as num?)?.toInt() ?? 0;
        return (
          ok: true,
          sent: sent,
          total: total,
          message: 'Alert queued & delivered to $sent of $total subscribed device(s).',
        );
      }
      final err = (data is Map ? (data['message'] ?? data['code']) : null)?.toString() ??
          'HTTP ${res.statusCode}';
      return (ok: false, sent: 0, total: 0, message: err);
    } catch (e) {
      return (ok: false, sent: 0, total: 0, message: e.toString());
    }
  }
}
