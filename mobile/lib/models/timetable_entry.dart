// timetable_entry.dart — Domain model for institutional class schedules & teacher timetables.

/// Canonical 5 classroom halls across ICDL.
const List<String> kDefaultClassRooms = [
  'Library Hall',
  'Room 1',
  'Room 2',
  'Room 3',
  'Room 4',
];

class TimetableEntry {
  final String id;
  final String teacherId;
  final String teacherName;
  final String? teacherIssuedId;
  final String subjectName;
  final String? subjectCode;
  final String dayOfWeek;
  final String startTime;
  final String endTime;
  final String room;
  final DateTime? createdAt;

  const TimetableEntry({
    required this.id,
    required this.teacherId,
    required this.teacherName,
    this.teacherIssuedId,
    required this.subjectName,
    this.subjectCode,
    this.dayOfWeek = 'Monday - Thursday',
    this.startTime = '09:00 AM',
    this.endTime = '10:30 AM',
    this.room = 'Library Hall',
    this.createdAt,
  });

  String get timeSlot => '$startTime - $endTime';

  /// Compact weekday label without clipping words like `'Daily'` into `'Dai'`.
  static String formatShortDay(String raw) {
    final clean = raw.trim();
    final lower = clean.toLowerCase();
    if (lower == 'daily') return 'Daily';
    if (lower == 'all') return 'All';
    if (lower == 'monday - thursday') return 'Mon–Thu';
    if (lower == 'friday & saturday') return 'Fri–Sat';
    if (lower == 'saturday & sunday') return 'Sat–Sun';
    if (lower == 'monday - friday') return 'Mon–Fri';
    const fullDays = <String, String>{
      'monday': 'Mon',
      'tuesday': 'Tue',
      'wednesday': 'Wed',
      'thursday': 'Thu',
      'friday': 'Fri',
      'saturday': 'Sat',
      'sunday': 'Sun',
    };
    if (fullDays.containsKey(lower)) return fullDays[lower]!;
    if (clean.length <= 7) return clean;
    return clean.split(',').map((part) {
      final p = part.trim();
      return fullDays[p.toLowerCase()] ?? p;
    }).join(', ');
  }

  factory TimetableEntry.fromJson(Map<String, dynamic> json) {
    return TimetableEntry(
      id: (json['id'] as String?) ??
          'tt_${DateTime.now().microsecondsSinceEpoch}',
      teacherId: (json['teacher_id'] as String?) ?? '',
      teacherName: (json['teacher_name'] as String?) ?? 'Teacher',
      teacherIssuedId: json['teacher_issued_id'] as String?,
      subjectName: (json['subject_name'] as String?) ?? 'Subject',
      subjectCode: json['subject_code'] as String?,
      dayOfWeek: (json['day_of_week'] as String?) ?? 'Monday - Thursday',
      startTime: (json['start_time'] as String?) ?? '09:00 AM',
      endTime: (json['end_time'] as String?) ?? '10:30 AM',
      room: (json['room'] as String?) ?? 'Library Hall',
      createdAt: json['created_at'] != null
          ? DateTime.tryParse(json['created_at'] as String)
          : null,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'teacher_id': teacherId,
      'teacher_name': teacherName,
      'teacher_issued_id': teacherIssuedId,
      'subject_name': subjectName,
      'subject_code': subjectCode,
      'day_of_week': dayOfWeek,
      'start_time': startTime,
      'end_time': endTime,
      'room': room,
    };
  }

  TimetableEntry copyWith({
    String? id,
    String? teacherId,
    String? teacherName,
    String? teacherIssuedId,
    String? subjectName,
    String? subjectCode,
    String? dayOfWeek,
    String? startTime,
    String? endTime,
    String? room,
    DateTime? createdAt,
  }) {
    return TimetableEntry(
      id: id ?? this.id,
      teacherId: teacherId ?? this.teacherId,
      teacherName: teacherName ?? this.teacherName,
      teacherIssuedId: teacherIssuedId ?? this.teacherIssuedId,
      subjectName: subjectName ?? this.subjectName,
      subjectCode: subjectCode ?? this.subjectCode,
      dayOfWeek: dayOfWeek ?? this.dayOfWeek,
      startTime: startTime ?? this.startTime,
      endTime: endTime ?? this.endTime,
      room: room ?? this.room,
      createdAt: createdAt ?? this.createdAt,
    );
  }
}
