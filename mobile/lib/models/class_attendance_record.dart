// class_attendance_record.dart — Per-class daily shiftwise attendance model.

import 'package:material_ui/material_ui.dart';
import '../core/constants/app_colors.dart';

/// Canonical three-shift schedule presets used across ICDL:
/// - Fajr Shift: 4:00 AM - 8:00 AM
/// - Asr Shift: 3:00 PM - 5:30 PM
/// - Maghrib Shift: 5:30 PM - 8:00 PM
class StandardShiftSpec {
  final String name;
  final String startTime;
  final String endTime;
  final int startMinutes;
  final int endMinutes;

  const StandardShiftSpec({
    required this.name,
    required this.startTime,
    required this.endTime,
    required this.startMinutes,
    required this.endMinutes,
  });

  static const List<StandardShiftSpec> presets = [
    StandardShiftSpec(
      name: 'Fajr',
      startTime: '04:00 AM',
      endTime: '08:00 AM',
      startMinutes: 240,
      endMinutes: 480,
    ),
    StandardShiftSpec(
      name: 'Asr',
      startTime: '03:00 PM',
      endTime: '05:30 PM',
      startMinutes: 900,
      endMinutes: 1050,
    ),
    StandardShiftSpec(
      name: 'Maghrib',
      startTime: '05:30 PM',
      endTime: '08:00 PM',
      startMinutes: 1050,
      endMinutes: 1200,
    ),
  ];

  static String? matchName(String startTime, String endTime) {
    final s = startTime.trim().toUpperCase();
    final e = endTime.trim().toUpperCase();
    for (final p in presets) {
      if (p.startTime == s && p.endTime == e) return p.name;
    }
    return null;
  }
}

/// Single source of truth for check-in-only per-shift attendance timing.
/// Mirrors SQL `public.icdl_shift_window_rules()` (`Asia/Kolkata`).
class ShiftWindowRules {
  static const int checkInLeadMinutes = 15;
  static const int checkInOnTimeGraceMinutes = 15;
  static const int checkInLateCutoffMinutes = 15;
  static const int checkOutLeadMinutes = 10;
  static const int checkOutGraceMinutes = 30;

  static int checkInOpenMin(int startMinutes) =>
      (startMinutes - checkInLeadMinutes).clamp(0, 1439);

  /// Check-in remains open throughout the shift window up to shift end.
  static int checkInCloseMin(int startMinutes, int endMinutes) =>
      endMinutes.clamp(0, 1439);

  static int checkOutOpenMin(int endMinutes) =>
      (endMinutes - checkOutLeadMinutes).clamp(0, 1439);

  static int checkOutCloseMin(int endMinutes) =>
      (endMinutes + checkOutGraceMinutes).clamp(0, 1439);
}

enum ClassAttendanceStatus {
  present('P', 'Present'),
  checkedIn('checked_in', 'Checked In'),
  absent('A', 'Absent'),
  leave('L', 'Leave'),
  incomplete('incomplete', 'Incomplete');

  final String code;
  final String label;
  const ClassAttendanceStatus(this.code, this.label);

  static ClassAttendanceStatus fromRaw(String? raw) {
    switch ((raw ?? '').trim().toLowerCase()) {
      case 'p':
      case 'present':
        return ClassAttendanceStatus.present;
      case 'checked_in':
      case 'in_progress':
        return ClassAttendanceStatus.checkedIn;
      case 'l':
      case 'leave':
        return ClassAttendanceStatus.leave;
      case 'incomplete':
        return ClassAttendanceStatus.incomplete;
      case 'a':
      case 'absent':
      default:
        return ClassAttendanceStatus.absent;
    }
  }

  Color color(bool isDark) {
    switch (this) {
      case ClassAttendanceStatus.present:
        return isDark ? AppColors.presentDark : AppColors.present;
      case ClassAttendanceStatus.checkedIn:
      case ClassAttendanceStatus.leave:
      case ClassAttendanceStatus.incomplete:
        return isDark ? AppColors.leaveDark : AppColors.leave;
      case ClassAttendanceStatus.absent:
        return isDark ? AppColors.absentDark : AppColors.absent;
    }
  }
}

enum ClassArrivalStatus {
  none('none'),
  onTime('on_time'),
  late('late');

  final String value;
  const ClassArrivalStatus(this.value);

  static ClassArrivalStatus fromRaw(String? raw) {
    switch ((raw ?? '').trim().toLowerCase()) {
      case 'on_time':
        return ClassArrivalStatus.onTime;
      case 'late':
        return ClassArrivalStatus.late;
      default:
        return ClassArrivalStatus.none;
    }
  }
}

class ClassAttendanceRecord {
  final String id;
  final String timetableEntryId;
  final String teacherId;
  final String teacherName;
  final String teacherIssuedId;
  final String? campusId;
  final String subjectName;
  final String? room;
  final DateTime date;
  final String scheduledStart;
  final String scheduledEnd;
  final int scheduledStartMinutes;
  final int scheduledEndMinutes;
  final ClassAttendanceStatus status;
  final ClassArrivalStatus arrivalStatus;
  final DateTime? checkInTime;
  final DateTime? checkOutTime;
  final double? checkInDistanceMeters;
  final double? checkOutDistanceMeters;
  final double? checkInAccuracyMeters;
  final double? checkOutAccuracyMeters;
  final String leaveStatus;
  final String? leaveReason;
  final String verificationMethod;
  final bool isFlagged;
  final DateTime? flaggedAt;
  final String? flaggedReason;
  final DateTime? flagNotifiedAt;
  final bool isAdminOverride;
  final String? remarks;

  const ClassAttendanceRecord({
    required this.id,
    required this.timetableEntryId,
    required this.teacherId,
    this.teacherName = '',
    this.teacherIssuedId = '',
    this.campusId,
    required this.subjectName,
    this.room,
    required this.date,
    required this.scheduledStart,
    required this.scheduledEnd,
    this.scheduledStartMinutes = 0,
    this.scheduledEndMinutes = 0,
    required this.status,
    this.arrivalStatus = ClassArrivalStatus.none,
    this.checkInTime,
    this.checkOutTime,
    this.checkInDistanceMeters,
    this.checkOutDistanceMeters,
    this.checkInAccuracyMeters,
    this.checkOutAccuracyMeters,
    this.leaveStatus = 'none',
    this.leaveReason,
    this.verificationMethod = 'manual_geofence',
    this.isFlagged = false,
    this.flaggedAt,
    this.flaggedReason,
    this.flagNotifiedAt,
    this.isAdminOverride = false,
    this.remarks,
  });

  bool get isPresent => status == ClassAttendanceStatus.present;
  bool get isCheckedIn => status == ClassAttendanceStatus.checkedIn;
  bool get isLeave => status == ClassAttendanceStatus.leave;
  bool get isLeavePending =>
      leaveStatus.trim().toLowerCase() == 'pending' &&
      !isPresent &&
      !isCheckedIn &&
      !isLeave;
  bool get isLeaveApproved =>
      isLeave || leaveStatus.trim().toLowerCase() == 'approved';
  bool get isLeaveDeclined =>
      leaveStatus.trim().toLowerCase() == 'declined';
  bool get hasActiveLeave => isLeavePending || isLeaveApproved;
  bool get isIncomplete => status == ClassAttendanceStatus.incomplete;
  bool get isFlaggedShift => isFlagged || status == ClassAttendanceStatus.incomplete;
  bool get isLockedByAdmin =>
      isAdminOverride ||
      (remarks ?? '').trim().toLowerCase().startsWith('admin override:');

  factory ClassAttendanceRecord.fromJson(Map<String, dynamic> json) {
    final parsedDate = DateTime.tryParse(json['date']?.toString() ?? '') ?? DateTime.now();
    return ClassAttendanceRecord(
      id: (json['id'] as String?) ?? '',
      timetableEntryId: (json['timetable_entry_id'] as String?) ?? '',
      teacherId: (json['teacher_id'] as String?) ?? '',
      teacherName: (json['teacher_name'] as String?) ?? '',
      teacherIssuedId: (json['teacher_issued_id'] as String?) ?? '',
      campusId: json['campus_id'] as String?,
      subjectName: (json['subject_name'] as String?) ?? 'Class',
      room: json['room'] as String?,
      date: DateTime(parsedDate.year, parsedDate.month, parsedDate.day),
      scheduledStart: (json['scheduled_start'] as String?) ?? '',
      scheduledEnd: (json['scheduled_end'] as String?) ?? '',
      scheduledStartMinutes: (json['scheduled_start_minutes'] as num?)?.toInt() ?? 0,
      scheduledEndMinutes: (json['scheduled_end_minutes'] as num?)?.toInt() ?? 0,
      status: ClassAttendanceStatus.fromRaw(json['status'] as String?),
      arrivalStatus: ClassArrivalStatus.fromRaw(json['arrival_status'] as String?),
      checkInTime: json['check_in_time'] != null
          ? DateTime.tryParse(json['check_in_time'] as String)?.toLocal()
          : null,
      checkOutTime: json['check_out_time'] != null
          ? DateTime.tryParse(json['check_out_time'] as String)?.toLocal()
          : null,
      checkInDistanceMeters: (json['check_in_distance_meters'] as num?)?.toDouble(),
      checkOutDistanceMeters: (json['check_out_distance_meters'] as num?)?.toDouble(),
      checkInAccuracyMeters: (json['check_in_accuracy_meters'] as num?)?.toDouble(),
      checkOutAccuracyMeters: (json['check_out_accuracy_meters'] as num?)?.toDouble(),
      leaveStatus: (json['leave_status'] as String?) ?? 'none',
      leaveReason: json['leave_reason'] as String?,
      verificationMethod: (json['verification_method'] as String?) ?? 'manual_geofence',
      isFlagged: (json['is_flagged'] as bool?) ?? false,
      flaggedAt: json['flagged_at'] != null
          ? DateTime.tryParse(json['flagged_at'] as String)?.toLocal()
          : null,
      flaggedReason: json['flagged_reason'] as String?,
      flagNotifiedAt: json['flag_notified_at'] != null
          ? DateTime.tryParse(json['flag_notified_at'] as String)?.toLocal()
          : null,
      isAdminOverride: (json['is_admin_override'] as bool?) ?? false,
      remarks: json['remarks'] as String?,
    );
  }

  ClassAttendanceRecord copyWith({
    String? teacherName,
    String? teacherIssuedId,
    ClassAttendanceStatus? status,
    DateTime? checkInTime,
    DateTime? checkOutTime,
    bool? isFlagged,
    DateTime? flaggedAt,
    String? flaggedReason,
    String? leaveStatus,
    String? leaveReason,
  }) {
    return ClassAttendanceRecord(
      id: id,
      timetableEntryId: timetableEntryId,
      teacherId: teacherId,
      teacherName: teacherName ?? this.teacherName,
      teacherIssuedId: teacherIssuedId ?? this.teacherIssuedId,
      campusId: campusId,
      subjectName: subjectName,
      room: room,
      date: date,
      scheduledStart: scheduledStart,
      scheduledEnd: scheduledEnd,
      scheduledStartMinutes: scheduledStartMinutes,
      scheduledEndMinutes: scheduledEndMinutes,
      status: status ?? this.status,
      arrivalStatus: arrivalStatus,
      checkInTime: checkInTime ?? this.checkInTime,
      checkOutTime: checkOutTime ?? this.checkOutTime,
      checkInDistanceMeters: checkInDistanceMeters,
      checkOutDistanceMeters: checkOutDistanceMeters,
      checkInAccuracyMeters: checkInAccuracyMeters,
      checkOutAccuracyMeters: checkOutAccuracyMeters,
      leaveStatus: leaveStatus ?? this.leaveStatus,
      leaveReason: leaveReason ?? this.leaveReason,
      verificationMethod: verificationMethod,
      isFlagged: isFlagged ?? this.isFlagged,
      flaggedAt: flaggedAt ?? this.flaggedAt,
      flaggedReason: flaggedReason ?? this.flaggedReason,
      flagNotifiedAt: flagNotifiedAt,
      isAdminOverride: isAdminOverride,
      remarks: remarks,
    );
  }
}
