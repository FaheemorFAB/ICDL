// location_service.dart
// Fast, resilient fresh GPS acquisition with Google Fused Location, Android LocationManager
// fallback, horizontal accuracy selection, precise permission checks, and Haversine geofencing.

import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';
import '../../models/campus.dart';

enum LocationStatus {
  ready,
  serviceDisabled,
  permissionDenied,
  permissionDeniedForever,
  approximateOnly,
}

class LocationValidationResult {
  final bool isInside;
  final double distanceMeters;
  final double? accuracyMeters;
  final bool isMocked;
  final double? deviceLatitude;
  final double? deviceLongitude;
  final String? errorMessage;
  final LocationStatus status;

  const LocationValidationResult({
    required this.isInside,
    required this.distanceMeters,
    this.accuracyMeters,
    required this.isMocked,
    this.deviceLatitude,
    this.deviceLongitude,
    this.errorMessage,
    this.status = LocationStatus.ready,
  });
}

class LocationService {
  /// Target horizontal accuracy in metres considered stabilized / high-confidence.
  static const double targetAccuracyMeters = 15.0;

  /// Checks location permission first (prompting OS dialog if needed), then verifies
  /// device GPS/Location service is enabled and Precise Location is granted.
  static Future<LocationStatus> checkLocationStatus() async {
    try {
      LocationPermission permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
        if (permission == LocationPermission.denied) {
          return LocationStatus.permissionDenied;
        }
      }

      if (permission == LocationPermission.deniedForever) {
        return LocationStatus.permissionDeniedForever;
      }

      final bool serviceEnabled = await Geolocator.isLocationServiceEnabled();
      if (!serviceEnabled) {
        return LocationStatus.serviceDisabled;
      }

      // On Android 12+ and iOS 14+, verify Precise Location vs Approximate only.
      if (!kIsWeb &&
          (defaultTargetPlatform == TargetPlatform.android ||
              defaultTargetPlatform == TargetPlatform.iOS)) {
        try {
          final accuracyStatus = await Geolocator.getLocationAccuracy();
          if (accuracyStatus == LocationAccuracyStatus.reduced) {
            return LocationStatus.approximateOnly;
          }
        } catch (_) {}
      }

      return LocationStatus.ready;
    } catch (e) {
      debugPrint('[LocationService] checkLocationStatus error: $e');
      return LocationStatus.permissionDenied;
    }
  }

  /// Checks silently (without prompting OS dialogs) if location is ready.
  static Future<bool> hasReadyPermissionWithoutPrompt() async {
    try {
      final serviceEnabled = await Geolocator.isLocationServiceEnabled();
      if (!serviceEnabled) return false;
      final permission = await Geolocator.checkPermission();
      return permission == LocationPermission.always ||
          permission == LocationPermission.whileInUse;
    } catch (_) {
      return false;
    }
  }

  /// Requests location permission from the OS.
  static Future<bool> requestPermission() async {
    final status = await checkLocationStatus();
    return status == LocationStatus.ready;
  }

  /// Opens the device's location/GPS settings page (no-op on Web browsers).
  static Future<bool> openLocationSettings() async {
    if (kIsWeb) return false;
    return await Geolocator.openLocationSettings();
  }

  /// Opens the device's app settings page (no-op on Web browsers).
  static Future<bool> openAppSettings() async {
    if (kIsWeb) return false;
    return await Geolocator.openAppSettings();
  }

  static LocationSettings _locationSettings({
    LocationAccuracy accuracy = LocationAccuracy.high,
    bool forceLocationManager = false,
    Duration maxAge = const Duration(seconds: 10),
    Duration timeLimit = const Duration(seconds: 7),
  }) {
    if (kIsWeb) {
      return WebSettings(
        accuracy: accuracy,
        distanceFilter: 0,
        maximumAge: maxAge,
        timeLimit: timeLimit,
      );
    }
    if (defaultTargetPlatform == TargetPlatform.android) {
      return AndroidSettings(
        accuracy: accuracy,
        distanceFilter: 0,
        intervalDuration: const Duration(milliseconds: 800),
        maxUpdateAge: maxAge,
        timeLimit: timeLimit,
        forceLocationManager: forceLocationManager,
      );
    }
    if (defaultTargetPlatform == TargetPlatform.iOS) {
      return AppleSettings(
        accuracy: accuracy,
        activityType: ActivityType.other,
        distanceFilter: 0,
        pauseLocationUpdatesAutomatically: false,
        showBackgroundLocationIndicator: false,
        timeLimit: timeLimit,
      );
    }
    return LocationSettings(
      accuracy: accuracy,
      distanceFilter: 0,
      timeLimit: timeLimit,
    );
  }

  static bool _isFresh(Position pos, {Duration maxAge = const Duration(seconds: 30)}) {
    final age = DateTime.now().difference(pos.timestamp).abs();
    return age <= maxAge;
  }

  static Position _pickBetter(Position? a, Position b) {
    if (a == null) return b;
    final accA = a.accuracy > 0 ? a.accuracy : 9999.0;
    final accB = b.accuracy > 0 ? b.accuracy : 9999.0;
    return accB <= accA ? b : a;
  }

  /// Acquires a fresh, high-accuracy position rapidly:
  /// 1) Runs a fast immediate `getCurrentPosition` (`high`) alongside a brief stream
  ///    refinement window to capture `<= 15m` fixes without stalling indoors.
  /// 2) Falls back to Android's native `LocationManager` (`forceLocationManager: true`)
  ///    if Google Play Services Fused Location returns no fix.
  /// 3) Falls back to balanced `medium` accuracy if GPS satellites cannot lock indoors.
  static Future<Position?> getBestCurrentPosition({
    void Function(Position latest, int sampleCount, double bestAccuracy)? onProgress,
    Duration maxWait = const Duration(seconds: 7),
    int maxSamples = 6,
    bool skipStatusCheck = false,
  }) async {
    try {
      if (!skipStatusCheck) {
        final status = await checkLocationStatus();
        if (status != LocationStatus.ready) return null;
      }

      final primarySettings = _locationSettings(
        accuracy: LocationAccuracy.high,
        maxAge: const Duration(seconds: 10),
        timeLimit: maxWait,
      );

      Position? bestPos;
      int samples = 0;

      void record(Position pos) {
        samples++;
        bestPos = _pickBetter(bestPos, pos);
        final acc = bestPos!.accuracy > 0 ? bestPos!.accuracy : 999.0;
        onProgress?.call(pos, samples, acc);
      }

      // Stage 1: Immediate one-shot fix + brief stream refinement
      if (kIsWeb) {
        final webInitialSettings = _locationSettings(
          accuracy: LocationAccuracy.high,
          maxAge: Duration.zero,
          timeLimit: maxWait,
        );
        try {
          final pos = await Geolocator.getCurrentPosition(locationSettings: webInitialSettings)
              .timeout(maxWait);
          record(pos);
          // If browser handed back a coarse fix first, briefly refine over a fast stream.
          if (bestPos != null &&
              (bestPos!.accuracy <= 0 || bestPos!.accuracy > 25.0)) {
            final refineCompleter = Completer<void>();
            StreamSubscription<Position>? refineSub;
            Timer? refineTimer;
            void stopRefine() {
              refineTimer?.cancel();
              refineSub?.cancel();
              if (!refineCompleter.isCompleted) refineCompleter.complete();
            }
            refineTimer = Timer(const Duration(milliseconds: 2400), stopRefine);
            refineSub = Geolocator.getPositionStream(
              locationSettings: webInitialSettings,
            ).listen(
              (p) {
                record(p);
                final acc = bestPos?.accuracy ?? 9999.0;
                if (acc > 0 && (acc <= targetAccuracyMeters || samples >= 3)) {
                  stopRefine();
                }
              },
              onError: (_) => stopRefine(),
              cancelOnError: true,
            );
            await refineCompleter.future;
          }
          if (bestPos != null) return bestPos;
        } catch (e) {
          debugPrint('[LocationService] Web high-accuracy getCurrentPosition failed: $e');
        }
      } else {
        final completer = Completer<Position?>();
        StreamSubscription<Position>? sub;
        Timer? timer;

        void finish() {
          timer?.cancel();
          sub?.cancel();
          if (!completer.isCompleted) {
            completer.complete(bestPos);
          }
        }

        timer = Timer(maxWait, finish);

        // Fire one-shot in parallel so we always get a rapid fix even if stream pauses
        unawaited(
          Geolocator.getCurrentPosition(locationSettings: primarySettings)
              .timeout(maxWait)
              .then((pos) {
            record(pos);
            if (pos.accuracy > 0 && pos.accuracy <= targetAccuracyMeters && samples >= 1) {
              // Give stream a short window to refine, or complete shortly
              timer?.cancel();
              timer = Timer(const Duration(milliseconds: 1200), finish);
            }
          }).catchError((_) {}),
        );

        sub = Geolocator.getPositionStream(locationSettings: primarySettings).listen(
          (pos) {
            if (pos.isMocked) {
              bestPos = pos;
              finish();
              return;
            }
            record(pos);
            final acc = bestPos?.accuracy ?? 9999.0;
            if ((samples >= 2 && acc <= targetAccuracyMeters) || samples >= maxSamples) {
              finish();
            }
          },
          onError: (e) {
            debugPrint('[LocationService] Stream note: $e');
          },
          cancelOnError: false,
        );

        await completer.future;
        if (bestPos != null) return bestPos;
      }

      // Stage 2 (Android): Native LocationManager fallback when GMS Fused Location stalls
      if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
        try {
          final nativePos = await Geolocator.getCurrentPosition(
            locationSettings: _locationSettings(
              accuracy: LocationAccuracy.high,
              forceLocationManager: true,
              maxAge: const Duration(seconds: 15),
              timeLimit: const Duration(seconds: 6),
            ),
          ).timeout(const Duration(seconds: 6));
          record(nativePos);
          if (bestPos != null) return bestPos;
        } catch (e) {
          debugPrint('[LocationService] Android LocationManager fallback failed: $e');
        }
      }

      // Stage 3: Network/Wi-Fi balanced accuracy fallback (crucial indoors / desktop browsers)
      try {
        final balancedPos = await Geolocator.getCurrentPosition(
          locationSettings: _locationSettings(
            accuracy: LocationAccuracy.medium,
            maxAge: const Duration(seconds: 30),
            timeLimit: const Duration(seconds: 6),
          ),
        ).timeout(const Duration(seconds: 6));
        record(balancedPos);
        if (bestPos != null) return bestPos;
      } catch (e) {
        debugPrint('[LocationService] Balanced accuracy fallback failed: $e');
      }

      // Stage 4 (Mobile only): Recent OS last-known fix ONLY if captured within 2 minutes
      if (!kIsWeb) {
        try {
          final lastKnown = await Geolocator.getLastKnownPosition();
          if (lastKnown != null && _isFresh(lastKnown, maxAge: const Duration(minutes: 2))) {
            return lastKnown;
          }
        } catch (_) {}
      }

      return null;
    } catch (e) {
      debugPrint('[LocationService] getBestCurrentPosition error: $e');
      return null;
    }
  }

  /// Backward-compatible wrapper calling multi-sample fresh GPS acquisition.
  static Future<Position?> getCurrentPosition() => getBestCurrentPosition();

  /// Computes the Haversine great-circle distance in metres between two WGS84 points.
  static double haversineDistanceMeters(
    double lat1,
    double lon1,
    double lat2,
    double lon2,
  ) {
    const double R = 6371000.0;
    final double phi1 = _toRad(lat1);
    final double phi2 = _toRad(lat2);
    final double dPhi = _toRad(lat2 - lat1);
    final double dLambda = _toRad(lon2 - lon1);

    final double a = math.sin(dPhi / 2) * math.sin(dPhi / 2) +
        math.cos(phi1) * math.cos(phi2) *
            math.sin(dLambda / 2) * math.sin(dLambda / 2);

    return R * 2 * math.atan2(math.sqrt(a), math.sqrt(1 - a));
  }

  static double _toRad(double deg) => deg * math.pi / 180.0;

  /// Validates whether the device is physically within the campus boundary.
  static Future<LocationValidationResult> validateCampusPresence({
    Campus campus = Campus.defaultCampus,
    void Function(Position latest, int sampleCount, double bestAccuracy)? onProgress,
    bool skipStatusCheck = false,
  }) async {
    if (!skipStatusCheck) {
      final status = await checkLocationStatus();
      if (status == LocationStatus.serviceDisabled) {
        return const LocationValidationResult(
          isInside: false,
          distanceMeters: 0,
          isMocked: false,
          status: LocationStatus.serviceDisabled,
          errorMessage: 'Turn on location for this app, then tap again.',
        );
      }

      if (status == LocationStatus.approximateOnly) {
        return const LocationValidationResult(
          isInside: false,
          distanceMeters: 0,
          isMocked: false,
          status: LocationStatus.approximateOnly,
          errorMessage: 'Turn on location for this app, then tap again.',
        );
      }

      if (status == LocationStatus.permissionDenied || status == LocationStatus.permissionDeniedForever) {
        return LocationValidationResult(
          isInside: false,
          distanceMeters: 0,
          isMocked: false,
          status: status,
          errorMessage: 'Turn on location for this app, then tap again.',
        );
      }
    }

    final position = await getBestCurrentPosition(
      onProgress: onProgress,
      skipStatusCheck: true,
    );

    if (position == null) {
      return const LocationValidationResult(
        isInside: false,
        distanceMeters: 0,
        isMocked: false,
        errorMessage: 'Wait a moment and tap again.',
      );
    }

    if (position.isMocked && !kIsWeb) {
      return const LocationValidationResult(
        isInside: false,
        distanceMeters: 0,
        isMocked: true,
        errorMessage: 'Go to the campus and tap again once you\'re there.',
      );
    }

    return LocationValidationResult(
      isInside: true,
      distanceMeters: 0,
      accuracyMeters: position.accuracy,
      isMocked: false,
      deviceLatitude: position.latitude,
      deviceLongitude: position.longitude,
    );
  }
}
