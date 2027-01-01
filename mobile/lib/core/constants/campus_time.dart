// Campus timezone normalization and formatting helpers for ICDL (Asia/Kolkata, UTC+05:30).

class CampusTime {
  CampusTime._();

  /// Fixed UTC+05:30 offset for ICDL campus operations (`Asia/Kolkata`).
  static const Duration istOffset = Duration(hours: 5, minutes: 30);

  /// Earliest campus activity hour (Fajr window starts 04:00 AM IST).
  /// Any synthetic off-hours timestamp (`00:00`–`03:59` AM) on an admin-override
  /// row came from midnight admin entry or legacy missing-`Z` serialization and
  /// must not be surfaced as a faculty check-in clock time.
  static const int earliestCampusHour = 4;

  /// Returns current wall-clock time in `Asia/Kolkata` (`UTC+05:30`).
  static DateTime nowIst() => toCampusIst(DateTime.now().toUtc());

  /// Current UTC instant formatted with trailing `Z` for PostgreSQL `timestamptz`.
  static String utcIsoNow() => DateTime.now().toUtc().toIso8601String();

  /// Converts a [DateTime] to its UTC ISO string for wire serialization.
  static String toUtcIso(DateTime dt) => dt.toUtc().toIso8601String();

  /// Converts any UTC instant to campus IST wall-clock `DateTime`.
  /// Non-UTC `DateTime` instances are assumed to already represent local/campus
  /// wall clock (preserving unit test fixtures such as `DateTime(2026, 12, 11, 17, 52)`).
  static DateTime toCampusIst(DateTime dt) {
    if (!dt.isUtc) return dt;
    final shifted = dt.add(istOffset);
    return DateTime(
      shifted.year,
      shifted.month,
      shifted.day,
      shifted.hour,
      shifted.minute,
      shifted.second,
      shifted.millisecond,
      shifted.microsecond,
    );
  }

  /// Parses an ISO timestamp string from Supabase/REST APIs into campus IST
  /// wall-clock `DateTime`, avoiding `UTC` display (e.g. `01:00 AM` for `06:30 AM IST`)
  /// regardless of the viewer's device or browser timezone.
  static DateTime? parseServerTimestamp(String? raw) {
    if (raw == null) return null;
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    final parsed = DateTime.tryParse(trimmed);
    if (parsed == null) return null;
    final hasExplicitTz = RegExp(
      r'(Z|[+-]\d{2}:?\d{2})$',
      caseSensitive: false,
    ).hasMatch(trimmed);
    if (!parsed.isUtc && !hasExplicitTz) {
      return parsed;
    }
    return toCampusIst(parsed.toUtc());
  }

  /// Formats a [DateTime] in 12-hour `HH:MM AM/PM` campus IST.
  static String formatTime12(DateTime dt, {bool padHour = true}) {
    final c = toCampusIst(dt);
    final period = c.hour >= 12 ? 'PM' : 'AM';
    final h12 = c.hour % 12 == 0 ? 12 : c.hour % 12;
    final hStr = padHour ? h12.toString().padLeft(2, '0') : '$h12';
    final mStr = c.minute.toString().padLeft(2, '0');
    return '$hStr:$mStr $period';
  }

  /// Returns `true` if [dt] falls inside genuine campus activity hours
  /// (`04:00 AM` onward) OR was recorded directly by geofence check-in.
  static bool isPlausibleOverrideClock(DateTime dt, {required bool isAdminOverride}) {
    if (!isAdminOverride) return true;
    final c = toCampusIst(dt);
    return c.hour >= earliestCampusHour;
  }
}
