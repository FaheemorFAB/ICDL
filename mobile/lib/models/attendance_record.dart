// attendance_record.dart — Domain models for Teacher Attendance & Audit Logging.

import 'package:material_ui/material_ui.dart';
import '../core/constants/campus_time.dart';

enum AttendanceStatus {
  present('P', 'Present', Color(0xFF16845F)),
  absent('A', 'Absent', Color(0xFFC43D43)),
  leave('L', 'Leave', Color(0xFFBD791C));

  final String code;
  final String label;
  final Color color;

  const AttendanceStatus(this.code, this.label, this.color);

  static AttendanceStatus fromCode(String code) {
    switch (code.trim().toUpperCase()) {
      case 'P':
        return AttendanceStatus.present;
      case 'L':
        return AttendanceStatus.leave;
      case 'A':
      default:
        return AttendanceStatus.absent;
    }
  }
}

enum LeaveRequestStatus {
  none('none'),
  pending('pending'),
  approved('approved'),
  declined('declined');

  final String value;
  const LeaveRequestStatus(this.value);

  static LeaveRequestStatus fromRaw({
    String? rawLeaveStatus,
    required AttendanceStatus status,
    String? remarks,
    String? leaveReason,
  }) {
    switch ((rawLeaveStatus ?? '').trim().toLowerCase()) {
      case 'pending':
        return LeaveRequestStatus.pending;
      case 'approved':
        return LeaveRequestStatus.approved;
      case 'declined':
        return LeaveRequestStatus.declined;
      case 'none':
        if (status == AttendanceStatus.leave) return LeaveRequestStatus.approved;
        return LeaveRequestStatus.none;
    }
    final rem = (remarks ?? '').trim().toLowerCase();
    if (status == AttendanceStatus.leave || rem.contains('leave approved')) {
      return LeaveRequestStatus.approved;
    }
    if (rem.startsWith('leave pending approval:') ||
        (status == AttendanceStatus.absent && (leaveReason ?? '').trim().isNotEmpty && !rem.contains('declined'))) {
      return LeaveRequestStatus.pending;
    }
    if (rem.contains('leave declined')) {
      return LeaveRequestStatus.declined;
    }
    return LeaveRequestStatus.none;
  }
}

/// A teacher's attendance record (check-in or leave request/approval).
class TeacherAttendanceRecord {
  final String id;
  final String teacherId;
  final String teacherName;
  final String teacherIssuedId;
  final DateTime date;
  final AttendanceStatus status;
  final LeaveRequestStatus leaveStatus;
  final DateTime? checkInTime;
  final String? leaveReason;
  final double? distanceMeters;
  final bool verifiedByGeofence;
  final String? remarks;
  final List<String> assignedClasses;
  final bool isAdminOverride;
  final String? overriddenBy;
  final DateTime? overriddenAt;
  final bool isSyntheticAbsent;
  final int shiftsMarked;
  final int shiftsTotal;

  const TeacherAttendanceRecord({
    required this.id,
    required this.teacherId,
    required this.teacherName,
    required this.teacherIssuedId,
    required this.date,
    required this.status,
    this.leaveStatus = LeaveRequestStatus.none,
    this.checkInTime,
    this.leaveReason,
    this.distanceMeters,
    this.verifiedByGeofence = false,
    this.remarks,
    this.assignedClasses = const [],
    this.isAdminOverride = false,
    this.overriddenBy,
    this.overriddenAt,
    this.isSyntheticAbsent = false,
    this.shiftsMarked = 0,
    this.shiftsTotal = 0,
  });

  bool get isLeavePending => leaveStatus == LeaveRequestStatus.pending && status == AttendanceStatus.absent;
  bool get isLeaveApproved => status == AttendanceStatus.leave || leaveStatus == LeaveRequestStatus.approved;
  bool get isLeaveDeclined => leaveStatus == LeaveRequestStatus.declined;

  /// Fractional attendance credit for the day (0.0 .. 1.0).
  /// When shifts are assigned (`shiftsTotal > 0`), daily credit = marked / scheduled
  /// (unless locked by Super Admin override or approved Leave).
  double get presentFraction {
    if (status == AttendanceStatus.leave) return 0.0;
    if (isLockedByAdmin) return status == AttendanceStatus.present ? 1.0 : 0.0;
    if (shiftsTotal > 0) return (shiftsMarked / shiftsTotal).clamp(0.0, 1.0);
    return status == AttendanceStatus.present ? 1.0 : 0.0;
  }

  double get absentFraction =>
      status == AttendanceStatus.leave ? 0.0 : (1.0 - presentFraction).clamp(0.0, 1.0);

  bool get isPartialDay =>
      status == AttendanceStatus.present && shiftsTotal > 0 && shiftsMarked > 0 && shiftsMarked < shiftsTotal;

  String? get shiftFractionLabel {
    if (shiftsTotal > 0) return '$shiftsMarked/$shiftsTotal';
    if (shiftsMarked > 0) return '$shiftsMarked/$shiftsMarked';
    return null;
  }

  static String formatFractionCount(double value) {
    final rounded = value.roundToDouble();
    if ((value - rounded).abs() < 0.05) {
      return '${rounded.round()}';
    }
    return value.toStringAsFixed(1);
  }

  TeacherAttendanceRecord copyWith({
    String? teacherName,
    String? teacherIssuedId,
    List<String>? assignedClasses,
    AttendanceStatus? status,
    LeaveRequestStatus? leaveStatus,
    String? leaveReason,
    DateTime? checkInTime,
    double? distanceMeters,
    bool? verifiedByGeofence,
    String? remarks,
    bool? isSyntheticAbsent,
    int? shiftsMarked,
    int? shiftsTotal,
  }) {
    return TeacherAttendanceRecord(
      id: id,
      teacherId: teacherId,
      teacherName: teacherName ?? this.teacherName,
      teacherIssuedId: teacherIssuedId ?? this.teacherIssuedId,
      date: date,
      status: status ?? this.status,
      leaveStatus: leaveStatus ?? this.leaveStatus,
      checkInTime: checkInTime ?? this.checkInTime,
      leaveReason: leaveReason ?? this.leaveReason,
      distanceMeters: distanceMeters ?? this.distanceMeters,
      verifiedByGeofence: verifiedByGeofence ?? this.verifiedByGeofence,
      remarks: remarks ?? this.remarks,
      assignedClasses: assignedClasses ?? this.assignedClasses,
      isAdminOverride: isAdminOverride,
      overriddenBy: overriddenBy,
      overriddenAt: overriddenAt,
      isSyntheticAbsent: isSyntheticAbsent ?? this.isSyntheticAbsent,
      shiftsMarked: shiftsMarked ?? this.shiftsMarked,
      shiftsTotal: shiftsTotal ?? this.shiftsTotal,
    );
  }

  bool get isLockedByAdmin =>
      isAdminOverride ||
      (remarks ?? '').trim().toLowerCase().startsWith('admin override:');

  String? get overrideReasonText {
    final r = remarks?.trim();
    if (r == null || r.isEmpty) return null;
    if (r.toLowerCase().startsWith('admin override:')) {
      final stripped = r.substring('admin override:'.length).trim();
      return stripped.isEmpty ? 'Overridden by Admin' : stripped;
    }
    return isAdminOverride ? r : null;
  }

  factory TeacherAttendanceRecord.fromJson(Map<String, dynamic> json) {
    DateTime recDate;
    if (json['date'] is String) {
      recDate = DateTime.parse(json['date'] as String);
    } else {
      recDate = DateTime.now();
    }

    DateTime? checkIn;
    if (json['check_in_time'] != null) {
      checkIn = CampusTime.parseServerTimestamp(json['check_in_time']?.toString());
    }

    DateTime? overriddenAt;
    if (json['overridden_at'] != null) {
      overriddenAt = CampusTime.parseServerTimestamp(json['overridden_at']?.toString());
    }

    final profile = json['profiles'] as Map<String, dynamic>?;
    final teacherName = profile?['full_name'] as String? ?? json['teacher_name'] as String? ?? 'Teacher';
    final teacherIssuedId = profile?['issued_id'] as String? ?? json['teacher_issued_id'] as String? ?? '';

    List<String> classes = [];
    if (profile?['assigned_classes'] is List) {
      classes = List<String>.from(profile!['assigned_classes'] as List);
    } else if (json['assigned_classes'] is List) {
      classes = List<String>.from(json['assigned_classes'] as List);
    }

    final remarksStr = json['remarks'] as String?;
    final leaveReasonStr = json['leave_reason'] as String?;
    final parsedStatus = AttendanceStatus.fromCode(json['status'] as String? ?? 'A');
    final parsedLeaveStatus = LeaveRequestStatus.fromRaw(
      rawLeaveStatus: json['leave_status'] as String?,
      status: parsedStatus,
      remarks: remarksStr,
      leaveReason: leaveReasonStr,
    );
    final isOverride = (json['is_admin_override'] as bool? ?? false) ||
        (remarksStr ?? '').trim().toLowerCase().startsWith('admin override:');

    return TeacherAttendanceRecord(
      id: json['id'] as String? ?? '',
      teacherId: json['teacher_id'] as String? ?? '',
      teacherName: teacherName,
      teacherIssuedId: teacherIssuedId,
      date: recDate,
      status: parsedStatus,
      leaveStatus: parsedLeaveStatus,
      checkInTime: checkIn,
      leaveReason: leaveReasonStr,
      distanceMeters: (json['distance_meters'] as num?)?.toDouble(),
      verifiedByGeofence: json['verified_by_geofence'] as bool? ?? false,
      remarks: remarksStr,
      assignedClasses: classes,
      isAdminOverride: isOverride,
      overriddenBy: json['overridden_by'] as String?,
      overriddenAt: overriddenAt,
      shiftsMarked: (json['shifts_marked'] as num?)?.toInt() ?? 0,
      shiftsTotal: (json['shifts_total'] as num?)?.toInt() ?? 0,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'teacher_id': teacherId,
      'date': '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}',
      'status': status.code,
      'leave_status': leaveStatus.value,
      'check_in_time': checkInTime != null ? CampusTime.toUtcIso(checkInTime!) : null,
      'leave_reason': leaveReason,
      'distance_meters': distanceMeters,
      'verified_by_geofence': verifiedByGeofence,
      'remarks': remarks,
      'is_admin_override': isAdminOverride,
      'overridden_by': overriddenBy,
      'overridden_at': overriddenAt != null ? CampusTime.toUtcIso(overriddenAt!) : null,
    };
  }
}

/// An audit log entry for administrative overrides.
class AttendanceAuditRecord {
  final String id;
  final String recordId;
  final String teacherName;
  final String changedByName;
  final AttendanceStatus oldStatus;
  final AttendanceStatus newStatus;
  final String reason;
  final DateTime createdAt;

  const AttendanceAuditRecord({
    required this.id,
    required this.recordId,
    required this.teacherName,
    required this.changedByName,
    required this.oldStatus,
    required this.newStatus,
    required this.reason,
    required this.createdAt,
  });

  factory AttendanceAuditRecord.fromJson(Map<String, dynamic> json) {
    return AttendanceAuditRecord(
      id: json['id'] as String? ?? '',
      recordId: json['record_id'] as String? ?? '',
      teacherName: json['teacher_name'] as String? ?? 'Teacher',
      changedByName: json['changed_by_name'] as String? ?? 'Administrator',
      oldStatus: AttendanceStatus.fromCode(json['old_status'] as String? ?? 'A'),
      newStatus: AttendanceStatus.fromCode(json['new_status'] as String? ?? 'P'),
      reason: json['reason'] as String? ?? '',
      createdAt: json['created_at'] != null
          ? (CampusTime.parseServerTimestamp(json['created_at']?.toString()) ?? CampusTime.nowIst())
          : CampusTime.nowIst(),
    );
  }
}
