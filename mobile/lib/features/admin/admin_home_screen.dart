// admin_home_screen.dart — Mobbin-Inspired Minimal Super Admin Console.

import 'dart:math' as math;
import 'package:flutter/foundation.dart' show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import '../../core/constants/app_colors.dart';
import '../../core/constants/campus_time.dart';
import '../../core/services/app_update_service.dart';
import '../../core/services/excel_export_service.dart';
import '../../core/services/location_service.dart';
import '../../core/services/notification_service.dart';
import '../../core/services/supabase_service.dart';
import '../../core/widgets/editorial_ui.dart';
import '../../models/attendance_record.dart';
import '../../models/campus.dart';
import '../../models/class_attendance_record.dart';
import '../../models/subject.dart';
import '../../models/timetable_entry.dart';
import '../../models/user_profile.dart';
import '../../widgets/attendance_charts.dart';

class AdminHomeScreen extends StatefulWidget {
  final UserProfile admin;
  final VoidCallback onLogout;
  final bool isDarkMode;
  final VoidCallback onToggleTheme;

  const AdminHomeScreen({
    super.key,
    required this.admin,
    required this.onLogout,
    required this.isDarkMode,
    required this.onToggleTheme,
  });

  /// Computes exact integer per-shift attendance totals for [date] by counting
  /// how many people assigned to each shift are Present, On Leave, or Absent.
  /// Never uses fractional decimals.
  static ShiftDayStats computeShiftDayStats({
    required DateTime date,
    required List<UserProfile> teachers,
    required List<TimetableEntry> timetable,
    required List<ClassAttendanceRecord> classRecords,
    required List<TeacherAttendanceRecord> dailyRecords,
    DateTime? todayOverride,
  }) {
    final now = todayOverride ?? DateTime.now();
    final todayDay = DateTime(now.year, now.month, now.day);
    final targetDay = DateTime(date.year, date.month, date.day);

    final teacherById = {for (final t in teachers) t.id: t};
    final dailyByTeacher = {for (final r in dailyRecords) r.teacherId: r};

    final Map<String, ClassAttendanceRecord> classBySlotAndTeacher = {};
    for (final c in classRecords) {
      final slotKey = c.timetableEntryId.isNotEmpty ? c.timetableEntryId : c.id;
      classBySlotAndTeacher['${c.teacherId}::$slotKey'] = c;
    }

    final Set<String> accountedKeys = {};
    final Map<String, _MutableShiftGroup> groups = {};

    void recordSlot({
      required String startTime,
      required String endTime,
      required String fallbackTitle,
      required int statusBucket, // 0=present, 1=leave, 2=absent
    }) {
      final presetName = StandardShiftSpec.matchName(startTime, endTime);
      final label = presetName ?? fallbackTitle;
      final key = '${startTime.trim().toUpperCase()}|${endTime.trim().toUpperCase()}|$label';
      final g = groups.putIfAbsent(
        key,
        () => _MutableShiftGroup(
          name: label,
          startTime: startTime,
          endTime: endTime,
          startMinutes: StandardShiftSpec.parseTimeMinutes(startTime) ?? 1440,
        ),
      );
      if (statusBucket == 0) {
        g.present++;
      } else if (statusBucket == 1) {
        g.leave++;
      } else {
        g.absent++;
      }
    }

    int classifySlot({
      required ClassAttendanceRecord? ca,
      required TeacherAttendanceRecord? ta,
    }) {
      if (ca != null && ca.isAdminOverride) {
        if (ca.isPresent || (ca.isCheckedIn && !ca.isFlaggedShift)) return 0;
        if (ca.isLeaveApproved) return 1;
        return 2;
      }
      if (ta != null && ta.isLockedByAdmin) {
        if (ta.status == AttendanceStatus.present) return 0;
        if (ta.status == AttendanceStatus.leave) return 1;
        return 2;
      }
      if ((ca != null && (ca.isPresent || (ca.isCheckedIn && !ca.isFlaggedShift))) ||
          (ca == null && ta?.isLockedByAdmin == true && ta?.status == AttendanceStatus.present)) {
        return 0; // Present
      }
      if ((ca != null && ca.isLeaveApproved) ||
          (ta != null && ta.status == AttendanceStatus.leave)) {
        return 1; // Leave
      }
      return 2; // Absent (includes unmarked, incomplete/flagged, pending/declined leave)
    }

    // 1. Evaluate every scheduled shift assignment matching target weekday
    for (final entry in timetable) {
      final weekdays = NotificationService.parseWeekdays(entry.dayOfWeek);
      if (!weekdays.contains(targetDay.weekday)) continue;

      final teacher = teacherById[entry.teacherId];
      final key = '${entry.teacherId}::${entry.id}';
      final ca = classBySlotAndTeacher[key];
      final ta = dailyByTeacher[entry.teacherId];

      final includeTeacher = ca != null ||
          ta != null ||
          (teacher != null &&
              SupabaseService.shouldSynthesizeAbsentForDate(
                teacher: teacher,
                targetDate: targetDay,
                today: todayDay,
              ));
      if (!includeTeacher) continue;

      accountedKeys.add(key);
      final bucket = classifySlot(ca: ca, ta: ta);
      recordSlot(
        startTime: entry.startTime,
        endTime: entry.endTime,
        fallbackTitle: '${entry.startTime}–${entry.endTime}',
        statusBucket: bucket,
      );
    }

    // 2. Include any ad-hoc/orphaned classRecords on targetDay not in timetable
    for (final ca in classRecords) {
      final slotKey = ca.timetableEntryId.isNotEmpty ? ca.timetableEntryId : ca.id;
      final key = '${ca.teacherId}::$slotKey';
      if (accountedKeys.contains(key)) continue;
      accountedKeys.add(key);
      final bucket = classifySlot(ca: ca, ta: dailyByTeacher[ca.teacherId]);
      recordSlot(
        startTime: ca.scheduledStart,
        endTime: ca.scheduledEnd,
        fallbackTitle: '${ca.scheduledStart}–${ca.scheduledEnd}',
        statusBucket: bucket,
      );
    }

    final sortedGroups = groups.values.toList()
      ..sort((a, b) => a.startMinutes.compareTo(b.startMinutes));
    final groupStats = sortedGroups
        .map(
          (g) => ShiftGroupStat(
            name: g.name,
            startTime: g.startTime,
            endTime: g.endTime,
            present: g.present,
            leave: g.leave,
            absent: g.absent,
          ),
        )
        .toList();

    final shiftPresent = groupStats.fold<int>(0, (s, g) => s + g.present);
    final shiftLeave = groupStats.fold<int>(0, (s, g) => s + g.leave);
    final shiftAbsent = groupStats.fold<int>(0, (s, g) => s + g.absent);
    final shiftTotal = shiftPresent + shiftLeave + shiftAbsent;

    if (shiftTotal > 0) {
      return ShiftDayStats(
        present: shiftPresent,
        leave: shiftLeave,
        absent: shiftAbsent,
        total: shiftTotal,
        usingShiftTotals: true,
        groups: groupStats,
      );
    }

    // Fallback when zero shifts are scheduled: pure integer staff headcount
    final dailyPresent = dailyRecords.where((r) => r.status == AttendanceStatus.present).length;
    final dailyLeave = dailyRecords.where((r) => r.status == AttendanceStatus.leave).length;
    final dailyAbsent = dailyRecords.where((r) => r.status == AttendanceStatus.absent).length;
    final dailyTotal = dailyPresent + dailyLeave + dailyAbsent;
    return ShiftDayStats(
      present: dailyPresent,
      leave: dailyLeave,
      absent: dailyAbsent,
      total: dailyTotal,
      usingShiftTotals: false,
      groups: const [],
    );
  }

  @override
  State<AdminHomeScreen> createState() => _AdminHomeScreenState();
}

class _AdminHomeScreenState extends State<AdminHomeScreen> {
  final SupabaseService _service = SupabaseService();
  final NotificationService _notifications = NotificationService();
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();
  bool _hasNotificationPermission = false;

  // Section indices:
  // 0=Attendance, 1=Shifts, 2=Subjects, 3=Staff, 4=Records, 5=Geofence, 6=Audit Log
  int _selectedSectionIndex = 0;
  bool _isSidebarOpen = true;

  List<Subject> _subjects = [];
  bool _isLoadingSubjects = false;

  List<UserProfile> _teachers = [];
  bool _isLoadingTeachers = false;
  String _teacherSearch = '';
  String _teacherRoleFilter = 'All';

  List<TimetableEntry> _timetable = [];
  List<StandardShiftSpec> _shiftTemplates = StandardShiftSpec.presets;
  bool _isLoadingTimetable = false;
  String _timetableFilterDay = 'All';

  DateTime _selectedDate = DateTime.now();
  List<TeacherAttendanceRecord> _dailyAttendance = [];
  List<ClassAttendanceRecord> _dailyClassAttendance = [];
  bool _isLoadingAttendance = false;
  String _attendanceFilter = 'All';
  String _classShiftFilter = 'All';
  String _selectedAttendanceShiftKey = 'ALL';

  Campus? _campus;
  final _latController = TextEditingController();
  final _lngController = TextEditingController();
  final _radiusController = TextEditingController(text: '100');
  final _nameController = TextEditingController();
  final _addressController = TextEditingController();
  bool _isSavingCampus = false;
  bool _isLocating = false;
  String? _locatingStatusText;

  List<AttendanceAuditRecord> _auditLogs = [];
  bool _isLoadingAudit = false;

  UserProfile? _selectedRecordTeacher;
  List<TeacherAttendanceRecord> _recordHistory = [];
  List<ClassAttendanceRecord> _recordClassHistory = [];
  bool _isLoadingPersonalRecord = false;
  String _recordFilter = 'All';
  int _recordWindowDays = 14;

  static const List<_NavSection> _sections = [
    _NavSection(icon: Icons.event_note_rounded, label: 'Attendance'),
    _NavSection(icon: Icons.calendar_month_rounded, label: 'Shifts'),
    _NavSection(icon: Icons.auto_stories_rounded, label: 'Subjects'),
    _NavSection(icon: Icons.people_alt_rounded, label: 'Staff'),
    _NavSection(icon: Icons.folder_shared_outlined, label: 'Records'),
    _NavSection(icon: Icons.my_location_rounded, label: 'Geofence'),
    _NavSection(icon: Icons.history_rounded, label: 'Audit Log'),
  ];

  @override
  void initState() {
    super.initState();
    _loadAllData();
    _initNotifications();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) AppUpdateService.checkAndroidUpdateIfNeeded(context);
    });
  }

  @override
  void dispose() {
    _notifications.stopAdminAttendanceMonitor();
    _latController.dispose();
    _lngController.dispose();
    _radiusController.dispose();
    _nameController.dispose();
    _addressController.dispose();
    super.dispose();
  }

  Future<void> _initNotifications() async {
    final granted = kIsWeb
        ? await _notifications.hasPermission()
        : await _notifications.requestPermission();
    if (kIsWeb && granted && _notifications.isWebPushAvailable) {
      await _notifications.syncExistingWebPushIfGranted();
    }
    if (mounted) {
      setState(() => _hasNotificationPermission = granted);
    }
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      final hash = await _notifications.getOrCreateAndroidAutoCheckoutTokenHash(
        teacherId: widget.admin.id,
      );
      if (hash != null && hash.isNotEmpty) {
        await _service.registerAutoCheckoutDeviceToken(
          tokenHash: hash,
          platform: 'android',
        );
        await _notifications.configureAndroidBackgroundSyncMonitor(
          enabled: true,
          userId: widget.admin.id,
          role: UserRole.superAdmin,
        );
      }
    }
    await _notifications.startAdminAttendanceMonitor(
      adminId: widget.admin.id,
      getTeachers: () => _teachers,
      onAttendanceAlert: (item, _) {
        if (!mounted) return;
        final isLeave = item.kind == NotificationKind.leave;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('${item.title} · ${item.body}'),
            backgroundColor: isLeave ? AppColors.leave : AppColors.emeraldDark,
            behavior: SnackBarBehavior.floating,
            duration: const Duration(seconds: 4),
          ),
        );
        final now = DateTime.now();
        if (_selectedDate.year == now.year &&
            _selectedDate.month == now.month &&
            _selectedDate.day == now.day) {
          _loadDailyAttendance(_selectedDate);
        }
      },
    );
  }

  Future<void> _loadAllData() async {
    _loadShiftTemplates();
    _loadSubjects();
    _loadTeachers();
    _loadTimetable();
    _loadDailyAttendance(_selectedDate);
    _loadCampus();
    _loadAuditLogs();
  }

  Future<void> _loadShiftTemplates() async {
    try {
      final list = await _service.getGlobalShiftTemplates();
      if (mounted) {
        setState(() => _shiftTemplates = list);
      }
    } catch (_) {
      if (mounted) {
        setState(() => _shiftTemplates = StandardShiftSpec.presets);
      }
    }
  }

  Future<void> _loadTimetable() async {
    setState(() => _isLoadingTimetable = true);
    try {
      final list = await _service.getAllTimetable();
      if (mounted) {
        setState(() {
          _timetable = list;
          _isLoadingTimetable = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _isLoadingTimetable = false);
    }
  }

  Future<void> _loadSubjects() async {
    setState(() => _isLoadingSubjects = true);
    try {
      final list = await _service.getSubjects();
      if (mounted) {
        setState(() {
          _subjects = list;
          _isLoadingSubjects = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _isLoadingSubjects = false);
    }
  }

  Future<void> _loadTeachers() async {
    setState(() => _isLoadingTeachers = true);
    try {
      final list = await _service.getTeachersList();
      if (mounted) {
        UserProfile? nextSelected = _selectedRecordTeacher;
        if (nextSelected != null) {
          final match = list.where((t) => t.id == nextSelected!.id);
          nextSelected = match.isNotEmpty ? match.first : (list.isNotEmpty ? list.first : null);
        } else if (list.isNotEmpty) {
          nextSelected = list.first;
        }
        setState(() {
          _teachers = list;
          _selectedRecordTeacher = nextSelected;
          _isLoadingTeachers = false;
        });
        if (nextSelected != null) _loadPersonalRecord(nextSelected);
      }
    } catch (_) {
      if (mounted) setState(() => _isLoadingTeachers = false);
    }
  }

  Future<void> _loadPersonalRecord(UserProfile teacher) async {
    setState(() {
      _selectedRecordTeacher = teacher;
      _isLoadingPersonalRecord = true;
    });
    try {
      final results = await Future.wait([
        _service.getTeacherAttendanceHistory(
          teacher.id,
          teacherProfile: teacher,
          windowDays: 30,
        ),
        _service
            .getTeacherClassAttendanceHistory(
              teacher.id,
              windowDays: 30,
            )
            .catchError((_) => <ClassAttendanceRecord>[]),
      ]);
      if (mounted) {
        setState(() {
          _recordHistory = results[0] as List<TeacherAttendanceRecord>;
          _recordClassHistory = results[1] as List<ClassAttendanceRecord>;
          _isLoadingPersonalRecord = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _isLoadingPersonalRecord = false);
    }
  }

  void _openPersonalRecord(UserProfile teacher) {
    setState(() {
      _selectedSectionIndex = 4;
      _recordFilter = 'All';
    });
    _loadPersonalRecord(teacher);
  }

  void _openPersonalRecordById(String teacherId, {String? fallbackName}) {
    final matches = _teachers.where((t) => t.id == teacherId);
    if (matches.isNotEmpty) {
      _openPersonalRecord(matches.first);
    } else {
      _showSnack('Syncing ${fallbackName ?? "teacher"} record...');
      _loadTeachers();
    }
  }

  Future<void> _loadDailyAttendance(DateTime date) async {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final targetDate = date.isAfter(today) ? today : date;

    setState(() => _isLoadingAttendance = true);
    try {
      final listFuture = _service.getAllTeachersAttendance(targetDate);
      final classFuture = _service.getAllClassAttendance(targetDate).catchError((_) => <ClassAttendanceRecord>[]);
      final list = await listFuture;
      final classList = await classFuture;
      if (mounted) {
        setState(() {
          _selectedDate = targetDate;
          _dailyAttendance = list;
          _dailyClassAttendance = classList;
          _isLoadingAttendance = false;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _selectedDate = targetDate;
          _isLoadingAttendance = false;
        });
      }
    }
  }

  Future<void> _loadCampus() async {
    try {
      final campus = await _service.getActiveCampus();
      if (mounted) {
        setState(() {
          _campus = campus;
          _latController.text = campus.latitude.toString();
          _lngController.text = campus.longitude.toString();
          _radiusController.text = campus.radiusMeters.toStringAsFixed(0);
          _nameController.text = campus.name;
          _addressController.text = campus.address ?? '';
        });
      }
    } catch (_) {}
  }

  Future<void> _loadAuditLogs() async {
    setState(() => _isLoadingAudit = true);
    try {
      final list = await _service.getAuditLogs();
      if (mounted) {
        setState(() {
          _auditLogs = list;
          _isLoadingAudit = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _isLoadingAudit = false);
    }
  }

  Future<bool> _confirmAction({
    required String title,
    required String message,
    required String confirmLabel,
    Color? confirmColor,
  }) async {
    final isDark = widget.isDarkMode;
    final textDark = isDark ? AppColors.darkTextPrimary : AppColors.lightTextPrimary;
    final textSub = isDark ? AppColors.darkTextSecondary : AppColors.lightTextSecondary;
    final btnColor = confirmColor ?? (isDark ? AppColors.emerald : AppColors.emeraldDark);

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: isDark ? AppColors.darkCard : AppColors.lightCard,
        title: Text(title, style: TextStyle(fontWeight: FontWeight.bold, color: textDark)),
        content: Text(message, style: TextStyle(fontSize: 13.5, color: textSub)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text('Cancel', style: TextStyle(color: textSub, fontWeight: FontWeight.w600)),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(backgroundColor: btnColor, foregroundColor: Colors.white),
            child: Text(confirmLabel, style: const TextStyle(fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );
    return ok == true;
  }

  Future<void> _confirmSignOut() async {
    final ok = await _confirmAction(
      title: 'Are you sure?',
      message: 'Log out of the ICDL Super Admin Console?',
      confirmLabel: 'Yes, Log Out',
      confirmColor: AppColors.absent,
    );
    if (ok && mounted) widget.onLogout();
  }

  void _showSnack(String msg, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg),
        backgroundColor: isError ? AppColors.absent : AppColors.present,
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // SUBJECTS CRUD DIALOG
  // ---------------------------------------------------------------------------
  void _openAddSubjectDialog({Subject? editSubject}) {
    final nameCtrl = TextEditingController(text: editSubject?.name ?? '');
    final codeCtrl = TextEditingController(text: editSubject?.code ?? '');
    final deptCtrl = TextEditingController(text: editSubject?.department ?? 'Islamic Studies');
    final descCtrl = TextEditingController(text: editSubject?.description ?? '');
    final isDark = widget.isDarkMode;
    final sheetBg = isDark ? AppColors.darkCard : AppColors.lightCard;
    final border = isDark ? AppColors.darkBorder : AppColors.lightBorder;
    final textDark = isDark ? AppColors.darkTextPrimary : AppColors.lightTextPrimary;
    final textSub = isDark ? AppColors.darkTextSecondary : AppColors.lightTextSecondary;
    final brandColor = EditorialTokens.primary(isDark);
    bool isSaving = false;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: sheetBg,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(22))),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) {
          final bottomInset = MediaQuery.of(ctx).viewInsets.bottom;
          return SafeArea(
            top: false,
            child: SingleChildScrollView(
              padding: EdgeInsets.fromLTRB(20, 12, 20, 20 + bottomInset),
              child: Center(
                heightFactor: 1.0,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 480),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Center(
                        child: Container(
                          width: 36,
                          height: 4,
                          decoration: BoxDecoration(color: border, borderRadius: BorderRadius.circular(2)),
                        ),
                      ),
                      const SizedBox(height: 14),
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              editSubject == null ? 'New Subject' : 'Edit Subject',
                              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: textDark),
                            ),
                          ),
                          IconButton(
                            onPressed: isSaving ? null : () => Navigator.pop(ctx),
                            icon: Icon(Icons.close_rounded, color: textSub, size: 20),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      _buildField(
                        'Subject Name *',
                        'e.g. Al-Qur\'an & Tajweed',
                        nameCtrl,
                        isDark,
                        textDark,
                        textSub,
                        brandColor,
                        textCapitalization: TextCapitalization.words,
                        textInputAction: TextInputAction.next,
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: _buildField(
                              'Code',
                              'QRN-101',
                              codeCtrl,
                              isDark,
                              textDark,
                              textSub,
                              brandColor,
                              textCapitalization: TextCapitalization.characters,
                              textInputAction: TextInputAction.next,
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: _buildField(
                              'Department',
                              'Islamic Studies',
                              deptCtrl,
                              isDark,
                              textDark,
                              textSub,
                              brandColor,
                              textCapitalization: TextCapitalization.words,
                              textInputAction: TextInputAction.next,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      _buildField(
                        'Notes',
                        'Optional short description',
                        descCtrl,
                        isDark,
                        textDark,
                        textSub,
                        brandColor,
                        maxLines: 2,
                        textCapitalization: TextCapitalization.sentences,
                        textInputAction: TextInputAction.done,
                      ),
                      const SizedBox(height: 18),
                      SizedBox(
                        height: 48,
                        child: ElevatedButton(
                          onPressed: isSaving
                              ? null
                              : () async {
                                  final name = nameCtrl.text.trim();
                                  if (name.isEmpty) {
                                    _showSnack('Subject name required', isError: true);
                                    return;
                                  }
                                  setSheetState(() => isSaving = true);
                                  try {
                                    if (editSubject == null) {
                                      await _service.createSubject(
                                        name: name,
                                        code: codeCtrl.text.trim().isNotEmpty ? codeCtrl.text.trim() : null,
                                        department: deptCtrl.text.trim().isNotEmpty ? deptCtrl.text.trim() : null,
                                        description: descCtrl.text.trim().isNotEmpty ? descCtrl.text.trim() : null,
                                      );
                                      if (ctx.mounted) Navigator.pop(ctx);
                                      _showSnack('Subject added');
                                    } else {
                                      await _service.updateSubject(
                                        id: editSubject.id,
                                        name: name,
                                        code: codeCtrl.text.trim().isNotEmpty ? codeCtrl.text.trim() : null,
                                        department: deptCtrl.text.trim().isNotEmpty ? deptCtrl.text.trim() : null,
                                        description: descCtrl.text.trim().isNotEmpty ? descCtrl.text.trim() : null,
                                      );
                                      if (ctx.mounted) Navigator.pop(ctx);
                                      _showSnack('Subject updated');
                                    }
                                    _loadSubjects();
                                  } catch (e) {
                                    if (ctx.mounted) setSheetState(() => isSaving = false);
                                    _showSnack('Error: $e', isError: true);
                                  }
                                },
                          style: ElevatedButton.styleFrom(
                            backgroundColor: brandColor,
                            foregroundColor: Colors.white,
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                          ),
                          child: isSaving
                              ? const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                                )
                              : Text(
                                  editSubject == null ? 'Add Subject' : 'Save Changes',
                                  style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
                                ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  void _confirmDeleteSubject(Subject subject) async {
    final ok = await _confirmAction(
      title: 'Delete Subject?',
      message: 'Remove "${subject.name}"?',
      confirmLabel: 'Delete',
      confirmColor: AppColors.absent,
    );
    if (!ok) return;
    try {
      await _service.deleteSubject(subject.id);
      _showSnack('Subject removed');
      _loadSubjects();
    } catch (e) {
      _showSnack('Error: $e', isError: true);
    }
  }

  // ---------------------------------------------------------------------------
  // FACULTY CRUD DIALOGS
  // ---------------------------------------------------------------------------
  String _generateInitialPassword() {
    const chars = 'ABCDEFGHJKLMNPQRSTUVWXYZabcdefghjkmnpqrstuvwxyz23456789!@#\$*';
    final rand = math.Random.secure();
    return List.generate(14, (_) => chars[rand.nextInt(chars.length)]).join();
  }

  void _openAddTeacherDialog({UserProfile? editTeacher}) {
    UserRole selectedRole = editTeacher?.role == UserRole.manager
        ? UserRole.manager
        : UserRole.teacher;
    final defaultIdNum = 1000 + _teachers.length + 1;
    final nameCtrl = TextEditingController(text: editTeacher?.fullName ?? '');
    final emailCtrl = TextEditingController(text: editTeacher?.email ?? '');
    final idCtrl = TextEditingController(
      text: editTeacher?.issuedId ?? '${selectedRole == UserRole.manager ? "M" : "T"}-$defaultIdNum',
    );
    final pwCtrl = TextEditingController(text: editTeacher == null ? _generateInitialPassword() : '');
    final deptCtrl = TextEditingController(text: editTeacher?.department ?? 'Islamic Studies');
    final selectedClasses = List<String>.from(editTeacher?.assignedClasses ?? []);

    final isDark = widget.isDarkMode;
    final sheetBg = isDark ? AppColors.darkCard : AppColors.lightCard;
    final mutedBg = isDark ? AppColors.darkCardMuted : AppColors.lightCardMuted;
    final border = isDark ? AppColors.darkBorder : AppColors.lightBorder;
    final textDark = isDark ? AppColors.darkTextPrimary : AppColors.lightTextPrimary;
    final textSub = isDark ? AppColors.darkTextSecondary : AppColors.lightTextSecondary;
    final brandColor = EditorialTokens.primary(isDark);

    bool isSaving = false;
    bool obscurePw = false;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      isDismissible: false,
      backgroundColor: sheetBg,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(22))),
      builder: (ctx) => StatefulBuilder(
        builder: (context, setSheetState) {
          final bottomInset = MediaQuery.of(ctx).viewInsets.bottom;
          final maxHeight = MediaQuery.of(ctx).size.height * 0.88;
          return SafeArea(
            top: false,
            child: ConstrainedBox(
              constraints: BoxConstraints(maxHeight: maxHeight),
              child: SingleChildScrollView(
                padding: EdgeInsets.fromLTRB(20, 12, 20, 20 + bottomInset),
                child: Center(
                  heightFactor: 1.0,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 520),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Center(
                          child: Container(
                            width: 36,
                            height: 4,
                            decoration: BoxDecoration(color: border, borderRadius: BorderRadius.circular(2)),
                          ),
                        ),
                        const SizedBox(height: 14),
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                editTeacher == null ? 'Add Staff' : 'Edit Staff',
                                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: textDark),
                              ),
                            ),
                            IconButton(
                              onPressed: isSaving ? null : () => Navigator.pop(ctx),
                              icon: Icon(Icons.close_rounded, color: textSub, size: 20),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        Text(
                          'Badge',
                          style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: textSub),
                        ),
                        const SizedBox(height: 6),
                        Row(
                          children: [UserRole.teacher, UserRole.manager].asMap().entries.map((entry) {
                            final idx = entry.key;
                            final roleOpt = entry.value;
                            final active = selectedRole == roleOpt;
                            final Color badgeAccent = roleOpt == UserRole.manager
                                ? (isDark ? AppColors.goldAccent : AppColors.leave)
                                : brandColor;
                            return Expanded(
                              child: Padding(
                                padding: EdgeInsets.only(right: idx == 0 ? 8 : 0),
                                child: InkWell(
                                  onTap: () => setSheetState(() {
                                    selectedRole = roleOpt;
                                    if (editTeacher == null) {
                                      final curId = idCtrl.text.trim();
                                      if (curId == 'T-$defaultIdNum' || curId == 'M-$defaultIdNum') {
                                        idCtrl.text =
                                            '${roleOpt == UserRole.manager ? "M" : "T"}-$defaultIdNum';
                                      }
                                    }
                                  }),
                                  borderRadius: BorderRadius.circular(6),
                                  child: Container(
                                    height: 42,
                                    padding: const EdgeInsets.symmetric(horizontal: 10),
                                    decoration: BoxDecoration(
                                      color: active
                                          ? badgeAccent.withValues(alpha: isDark ? 0.16 : 0.10)
                                          : mutedBg,
                                      borderRadius: BorderRadius.circular(6),
                                      border: Border.all(
                                        color: active ? badgeAccent : border,
                                        width: 1.2,
                                      ),
                                    ),
                                    child: Row(
                                      mainAxisAlignment: MainAxisAlignment.center,
                                      children: [
                                        EditorialRoleBadge(
                                          roleValue: roleOpt.value,
                                          isDark: isDark,
                                          compact: true,
                                        ),
                                        const SizedBox(width: 8),
                                        Text(
                                          roleOpt.label,
                                          style: TextStyle(
                                            fontSize: 13,
                                            fontWeight: FontWeight.w700,
                                            color: active ? badgeAccent : textDark,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            );
                          }).toList(),
                        ),
                        const SizedBox(height: 12),
                        _buildField(
                          'Full Name *',
                          'e.g. Tariq Al-Mansoor',
                          nameCtrl,
                          isDark,
                          textDark,
                          textSub,
                          brandColor,
                          textCapitalization: TextCapitalization.words,
                          textInputAction: TextInputAction.next,
                        ),
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Expanded(
                              child: _buildField(
                                'Teacher ID *',
                                'T-1002',
                                idCtrl,
                                isDark,
                                textDark,
                                textSub,
                                brandColor,
                                textCapitalization: TextCapitalization.characters,
                                textInputAction: TextInputAction.next,
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: _buildField(
                                'Department',
                                'Islamic Studies',
                                deptCtrl,
                                isDark,
                                textDark,
                                textSub,
                                brandColor,
                                textCapitalization: TextCapitalization.words,
                                textInputAction: TextInputAction.next,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        _buildField(
                          'Email *',
                          'teacher2@icdl.org',
                          emailCtrl,
                          isDark,
                          textDark,
                          textSub,
                          brandColor,
                          keyboardType: TextInputType.emailAddress,
                          textInputAction: editTeacher == null ? TextInputAction.next : TextInputAction.done,
                        ),
                        if (editTeacher == null) ...[
                          const SizedBox(height: 12),
                          _buildField(
                            'Initial Password *',
                            'Min 8 chars',
                            pwCtrl,
                            isDark,
                            textDark,
                            textSub,
                            brandColor,
                            obscureText: obscurePw,
                            textInputAction: TextInputAction.done,
                            suffixIcon: IconButton(
                              onPressed: () => setSheetState(() => obscurePw = !obscurePw),
                              icon: Icon(
                                obscurePw ? Icons.visibility_rounded : Icons.visibility_off_rounded,
                                size: 18,
                                color: textSub,
                              ),
                            ),
                          ),
                        ],
                        const SizedBox(height: 14),
                        Text(
                          'Assigned Subjects (${selectedClasses.length})',
                          style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5, color: textSub),
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: <String>{
                            ..._subjects.map((s) => s.name),
                            ...kDefaultSubjects,
                            ...selectedClasses,
                          }.map((subName) {
                            final isSelected = selectedClasses.contains(subName);
                            return _buildSelectableTile(
                              label: subName,
                              selected: isSelected,
                              accent: brandColor,
                              isDark: isDark,
                              onTap: () => setSheetState(() {
                                isSelected ? selectedClasses.remove(subName) : selectedClasses.add(subName);
                              }),
                            );
                          }).toList(),
                        ),
                        const SizedBox(height: 18),
                        SizedBox(
                          height: 48,
                          child: ElevatedButton(
                            onPressed: isSaving
                                ? null
                                : () async {
                                    final name = nameCtrl.text.trim();
                                    final email = emailCtrl.text.trim().toLowerCase();
                                    final id = idCtrl.text.trim().toUpperCase();
                                    final pw = pwCtrl.text.trim();
                                    final dept = deptCtrl.text.trim();
                                    if (name.isEmpty || id.isEmpty || email.isEmpty) {
                                      _showSnack('Name, Teacher ID, and Email are required.', isError: true);
                                      return;
                                    }
                                    if (editTeacher == null) {
                                      if (pw.length < 8) {
                                        _showSnack('Password must be at least 8 characters.', isError: true);
                                        return;
                                      }
                                      final dupId = _teachers.any(
                                        (t) => (t.issuedId ?? '').trim().toUpperCase() == id,
                                      );
                                      if (dupId) {
                                        _showSnack('Teacher ID $id already exists.', isError: true);
                                        return;
                                      }
                                      final dupEmail = _teachers.any(
                                        (t) => (t.email ?? '').trim().toLowerCase() == email,
                                      );
                                      if (dupEmail) {
                                        _showSnack('A faculty account with $email already exists.', isError: true);
                                        return;
                                      }
                                    }

                                    setSheetState(() => isSaving = true);
                                    try {
                                      if (editTeacher == null) {
                                        await _service.adminCreateTeacher(
                                          email: email,
                                          password: pw,
                                          fullName: name,
                                          issuedId: id,
                                          department: dept,
                                          assignedClasses: selectedClasses,
                                          role: selectedRole,
                                        );
                                        if (ctx.mounted) Navigator.pop(ctx);
                                        if (mounted) {
                                          _showCredentialsCard(name: name, id: id, email: email, password: pw);
                                        }
                                      } else {
                                        await _service.adminUpdateTeacher(
                                          teacherId: editTeacher.id,
                                          fullName: name,
                                          issuedId: id,
                                          department: dept,
                                          assignedClasses: selectedClasses,
                                          role: selectedRole,
                                        );
                                        if (ctx.mounted) Navigator.pop(ctx);
                                        if (mounted) _showSnack('Staff profile updated');
                                      }
                                      await _loadTeachers();
                                      await _loadDailyAttendance(_selectedDate);
                                    } catch (e) {
                                      if (ctx.mounted) setSheetState(() => isSaving = false);
                                      _showSnack('Error saving faculty: ${e.toString().replaceFirst('Exception: ', '')}', isError: true);
                                    }
                                  },
                            style: ElevatedButton.styleFrom(
                              backgroundColor: brandColor,
                              foregroundColor: Colors.white,
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                            ),
                            child: isSaving
                                ? const SizedBox(
                                    width: 18,
                                    height: 18,
                                    child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                                  )
                                : Text(
                                    editTeacher == null ? 'Register Faculty' : 'Save Faculty',
                                    style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
                                  ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  void _openAssignClassesDialog(UserProfile teacher) {
    final selected = List<String>.from(teacher.assignedClasses);
    final isDark = widget.isDarkMode;
    final sheetBg = isDark ? AppColors.darkCard : AppColors.lightCard;
    final border = isDark ? AppColors.darkBorder : AppColors.lightBorder;
    final textDark = isDark ? AppColors.darkTextPrimary : AppColors.lightTextPrimary;
    final textSub = isDark ? AppColors.darkTextSecondary : AppColors.lightTextSecondary;
    final brandColor = EditorialTokens.primary(isDark);

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: sheetBg,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(22))),
      builder: (ctx) => StatefulBuilder(
        builder: (context, setSheetState) {
          final maxHeight = MediaQuery.of(ctx).size.height * 0.78;
          return SafeArea(
            top: false,
            child: ConstrainedBox(
              constraints: BoxConstraints(maxHeight: maxHeight),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
                child: Center(
                  heightFactor: 1.0,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 480),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Center(
                          child: Container(
                            width: 36,
                            height: 4,
                            decoration: BoxDecoration(color: border, borderRadius: BorderRadius.circular(2)),
                          ),
                        ),
                        const SizedBox(height: 14),
                        Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Assign Subjects',
                                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: textDark),
                                  ),
                                  Text(
                                    '${teacher.fullName} · ${selected.length} selected',
                                    style: TextStyle(fontSize: 12.5, color: textSub),
                                  ),
                                ],
                              ),
                            ),
                            IconButton(
                              onPressed: () => Navigator.pop(ctx),
                              icon: Icon(Icons.close_rounded, color: textSub, size: 20),
                            ),
                          ],
                        ),
                        const SizedBox(height: 14),
                        Flexible(
                          child: SingleChildScrollView(
                            child: Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: <String>{
                                ..._subjects.map((s) => s.name),
                                ...kDefaultSubjects,
                                ...selected,
                              }.map((subName) {
                                final isSel = selected.contains(subName);
                                return _buildSelectableTile(
                                  label: subName,
                                  selected: isSel,
                                  accent: brandColor,
                                  isDark: isDark,
                                  onTap: () => setSheetState(() {
                                    isSel ? selected.remove(subName) : selected.add(subName);
                                  }),
                                );
                              }).toList(),
                            ),
                          ),
                        ),
                        const SizedBox(height: 18),
                        SizedBox(
                          height: 48,
                          child: ElevatedButton(
                            onPressed: () async {
                              Navigator.pop(ctx);
                              await _service.assignTeacherClasses(teacherId: teacher.id, classes: selected);
                              _showSnack('Subjects updated');
                              _loadTeachers();
                              _loadDailyAttendance(_selectedDate);
                            },
                            style: ElevatedButton.styleFrom(
                              backgroundColor: brandColor,
                              foregroundColor: Colors.white,
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                            ),
                            child: const Text('Save Assignments', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  void _showCredentialsCard({
    required String name,
    required String id,
    required String email,
    required String password,
    bool isReset = false,
  }) {
    final isDark = widget.isDarkMode;
    final textDark = isDark ? AppColors.darkTextPrimary : AppColors.lightTextPrimary;
    final textSub = isDark ? AppColors.darkTextSecondary : AppColors.lightTextSecondary;
    final brandColor = EditorialTokens.primary(isDark);
    final host = Uri.base.host.toLowerCase();
    final portalUrl = (kIsWeb && host.isNotEmpty && host != 'localhost' && host != '127.0.0.1')
        ? Uri.base.origin
        : 'https://icdl-attendance-portal.netlify.app';

    final credentialText = 'ICDL Portal Login\nName: $name\nID: $id\nEmail: $email\nPassword: $password\nURL: $portalUrl';

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: isDark ? AppColors.darkCard : AppColors.lightCard,
        title: Text(isReset ? 'Password Reset' : 'Account Ready', style: TextStyle(fontWeight: FontWeight.bold, color: textDark)),
        content: SizedBox(
          width: 400,
          child: Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: isDark ? AppColors.darkBackground : const Color(0xFFF0FDF4),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: brandColor.withValues(alpha: 0.3)),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _credRow('Name', name, textDark, textSub),
                const SizedBox(height: 6),
                _credRow('ID', id, brandColor, textSub, isBold: true),
                const SizedBox(height: 6),
                _credRow('Email', email, textDark, textSub),
                const SizedBox(height: 6),
                _credRow('Password', password, AppColors.goldAccent, textSub, isMonospace: true, isBold: true),
                const SizedBox(height: 6),
                _credRow('URL', portalUrl, brandColor, textSub),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text('Close', style: TextStyle(color: textSub))),
          ElevatedButton.icon(
            onPressed: () {
              Clipboard.setData(ClipboardData(text: credentialText));
              Navigator.pop(ctx);
              _showSnack('Credentials copied');
            },
            icon: const Icon(Icons.copy_rounded, size: 16),
            label: const Text('Copy', style: TextStyle(fontWeight: FontWeight.bold)),
            style: ElevatedButton.styleFrom(backgroundColor: brandColor, foregroundColor: Colors.white),
          ),
        ],
      ),
    );
  }

  Widget _credRow(String label, String value, Color valueColor, Color labelColor, {bool isMonospace = false, bool isBold = false}) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(width: 72, child: Text(label, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: labelColor))),
        Expanded(
          child: Text(
            value,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: isBold ? FontWeight.bold : FontWeight.w600,
              color: valueColor,
              fontFamily: isMonospace ? 'monospace' : null,
            ),
          ),
        ),
      ],
    );
  }

  void _openResetPasswordDialog(UserProfile teacher) {
    final pwCtrl = TextEditingController(text: 'ICDL#${DateTime.now().year}!${teacher.issuedId ?? "Teacher"}');
    final isDark = widget.isDarkMode;
    final textDark = isDark ? AppColors.darkTextPrimary : AppColors.lightTextPrimary;
    final textSub = isDark ? AppColors.darkTextSecondary : AppColors.lightTextSecondary;
    final brandColor = EditorialTokens.primary(isDark);
    bool obscure = false;

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setDlgState) => AlertDialog(
          backgroundColor: isDark ? AppColors.darkCard : AppColors.lightCard,
          title: Text('Reset Password · ${teacher.fullName}', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: textDark)),
          content: SizedBox(
            width: 400,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('${teacher.issuedId ?? "T-XXXX"} · ${teacher.email ?? ""}', style: TextStyle(fontSize: 12, color: textSub)),
                const SizedBox(height: 12),
                TextField(
                  controller: pwCtrl,
                  obscureText: obscure,
                  style: TextStyle(fontWeight: FontWeight.w600, color: textDark, fontSize: 14),
                  decoration: InputDecoration(
                    hintText: 'Min 8 characters',
                    filled: true,
                    fillColor: isDark ? AppColors.darkBackground : AppColors.lightBackground,
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(6)),
                    suffixIcon: IconButton(
                      icon: Icon(obscure ? Icons.visibility_rounded : Icons.visibility_off_rounded, size: 18, color: textSub),
                      onPressed: () => setDlgState(() => obscure = !obscure),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                TextButton.icon(
                  onPressed: () {
                    final code = DateTime.now().millisecondsSinceEpoch.toString().substring(9);
                    setDlgState(() => pwCtrl.text = 'ICDL#$code!${teacher.issuedId ?? "Teacher"}');
                  },
                  icon: const Icon(Icons.autorenew_rounded, size: 14),
                  label: const Text('Generate Password', style: TextStyle(fontSize: 12)),
                  style: TextButton.styleFrom(foregroundColor: brandColor),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: Text('Cancel', style: TextStyle(color: textSub))),
            ElevatedButton(
              onPressed: () async {
                final newPw = pwCtrl.text.trim();
                if (newPw.length < 8) {
                  _showSnack('Min 8 characters', isError: true);
                  return;
                }
                final email = teacher.email;
                if (email == null || email.isEmpty) {
                  _showSnack('Missing email', isError: true);
                  return;
                }
                Navigator.pop(ctx);
                try {
                  await _service.adminResetFacultyPassword(teacherEmail: email, newPassword: newPw);
                  _showCredentialsCard(
                    name: teacher.fullName,
                    id: teacher.issuedId ?? 'T-XXXX',
                    email: email,
                    password: newPw,
                    isReset: true,
                  );
                } catch (e) {
                  _showSnack('Error: $e', isError: true);
                }
              },
              style: ElevatedButton.styleFrom(backgroundColor: brandColor, foregroundColor: Colors.white),
              child: const Text('Apply', style: TextStyle(fontWeight: FontWeight.bold)),
            ),
          ],
        ),
      ),
    );
  }

  void _confirmDeleteTeacher(UserProfile teacher) async {
    final ok = await _confirmAction(
      title: 'Remove Staff Member?',
      message: 'Remove ${teacher.fullName} (${teacher.issuedId ?? "T-XXXX"})?',
      confirmLabel: 'Remove',
      confirmColor: AppColors.absent,
    );
    if (!ok) return;
    try {
      await _service.adminDeleteTeacher(teacher.id);
      _showSnack('Faculty removed');
      _loadTeachers();
      _loadDailyAttendance(_selectedDate);
    } catch (e) {
      _showSnack('Error: $e', isError: true);
    }
  }

  // ---------------------------------------------------------------------------
  // LEAVE REQUEST APPROVAL / DECLINE WORKFLOW
  // ---------------------------------------------------------------------------
  Future<void> _handleReviewLeave(TeacherAttendanceRecord record, bool approve) async {
    final ok = await _confirmAction(
      title: approve ? 'Approve Leave Request?' : 'Decline Leave Request?',
      message: approve
          ? 'Approve leave for ${record.teacherName} (${record.leaveReason ?? "Leave"}) on ${_formatDate(record.date)}? Their status will update to Leave.'
          : 'Decline leave request for ${record.teacherName} on ${_formatDate(record.date)}? Their attendance remains Absent.',
      confirmLabel: approve ? 'Approve' : 'Decline',
      confirmColor: approve ? EditorialTokens.primary(widget.isDarkMode) : AppColors.absent,
    );
    if (!ok) return;

    try {
      await _service.reviewTeacherLeave(
        teacherId: record.teacherId,
        date: record.date,
        approve: approve,
        leaveReason: record.leaveReason,
      );
      _showSnack(
        approve
            ? 'Leave approved for ${record.teacherName}'
            : 'Leave declined — ${record.teacherName} remains Absent',
      );
      _loadDailyAttendance(_selectedDate);
      _loadAuditLogs();
      if (_selectedRecordTeacher?.id == record.teacherId) {
        _loadPersonalRecord(_selectedRecordTeacher!);
      }
    } catch (e) {
      _showSnack('Error reviewing leave: $e', isError: true);
    }
  }

  Future<void> _handleReviewShiftLeave(ClassAttendanceRecord record, bool approve) async {
    final shiftMeta = '${record.subjectName} (${record.scheduledStart}–${record.scheduledEnd})';
    final ok = await _confirmAction(
      title: approve ? 'Approve Shift Leave?' : 'Decline Shift Leave?',
      message: approve
          ? 'Approve leave for ${record.teacherName} on $shiftMeta (${_formatDate(record.date)})?\nReason: ${record.leaveReason ?? "Leave"}'
          : 'Decline leave request for ${record.teacherName} on $shiftMeta (${_formatDate(record.date)})? Other shifts remain unaffected.',
      confirmLabel: approve ? 'Approve' : 'Decline',
      confirmColor: approve ? EditorialTokens.primary(widget.isDarkMode) : AppColors.absent,
    );
    if (!ok) return;

    try {
      await _service.reviewShiftLeave(record: record, approve: approve);
      _showSnack(
        approve
            ? 'Shift leave approved for ${record.teacherName} · ${record.subjectName}'
            : 'Shift leave declined for ${record.teacherName} · ${record.subjectName}',
      );
      _loadDailyAttendance(_selectedDate);
      _loadAuditLogs();
      if (_selectedRecordTeacher?.id == record.teacherId) {
        _loadPersonalRecord(_selectedRecordTeacher!);
      }
    } catch (e) {
      _showSnack('Error reviewing shift leave: $e', isError: true);
    }
  }

  // ---------------------------------------------------------------------------
  // ATTENDANCE OVERRIDE SHEET (LOCKS RECORD SO TEACHER CANNOT CHANGE IT)
  // ---------------------------------------------------------------------------
  void _openOverrideDialog(TeacherAttendanceRecord record) {
    AttendanceStatus targetStatus = record.status;
    final reasonController = TextEditingController();
    final isDark = widget.isDarkMode;
    final sheetBg = isDark ? AppColors.darkCard : AppColors.lightCard;
    final border = isDark ? AppColors.darkBorder : AppColors.lightBorder;
    final textDark = isDark ? AppColors.darkTextPrimary : AppColors.lightTextPrimary;
    final textSub = isDark ? AppColors.darkTextSecondary : AppColors.lightTextSecondary;
    final brandColor = EditorialTokens.primary(isDark);

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: sheetBg,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(22))),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) {
          final bottomInset = MediaQuery.of(ctx).viewInsets.bottom;
          return Center(
            heightFactor: 1.0,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 520),
              child: Padding(
                padding: EdgeInsets.fromLTRB(20, 12, 20, 20 + bottomInset),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Center(
                      child: Container(
                        width: 36,
                        height: 4,
                        decoration: BoxDecoration(color: border, borderRadius: BorderRadius.circular(2)),
                      ),
                    ),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Override · ${record.teacherName}',
                                style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: textDark),
                              ),
                              Text(
                                '${_formatDate(record.date)} · Locks teacher edits',
                                style: TextStyle(fontSize: 12, color: textSub),
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          onPressed: () => Navigator.pop(ctx),
                          icon: Icon(Icons.close_rounded, color: textSub, size: 20),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    Row(
                      children: AttendanceStatus.values.map((s) {
                        final isSel = targetStatus == s;
                        return Expanded(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 4),
                            child: ElevatedButton(
                              onPressed: () => setSheetState(() => targetStatus = s),
                              style: ElevatedButton.styleFrom(
                                elevation: 0,
                                shadowColor: Colors.transparent,
                                padding: const EdgeInsets.symmetric(vertical: 11),
                                backgroundColor: isSel
                                    ? s.color.withValues(alpha: isDark ? 0.20 : 0.12)
                                    : EditorialTokens.surfaceMuted(isDark),
                                foregroundColor: textDark,
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                              ),
                              child: Text(
                                s.label,
                                style: TextStyle(
                                  color: textDark,
                                  fontWeight: isSel ? FontWeight.w700 : FontWeight.w500,
                                  fontSize: 13,
                                ),
                              ),
                            ),
                          ),
                        );
                      }).toList(),
                    ),
                    const SizedBox(height: 14),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: ['Verified on campus', 'Approved leave', 'Official duty', 'Unexcused absence']
                          .map((preset) => _buildSelectableTile(
                                label: preset,
                                selected: reasonController.text == preset,
                                accent: brandColor,
                                isDark: isDark,
                                onTap: () => setSheetState(() => reasonController.text = preset),
                              ))
                          .toList(),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: reasonController,
                      maxLines: 2,
                      onChanged: (_) => setSheetState(() {}),
                      style: TextStyle(fontWeight: FontWeight.w600, color: textDark, fontSize: 13.5),
                      decoration: InputDecoration(
                        hintText: 'Mandatory audit reason...',
                        hintStyle: TextStyle(color: textSub, fontSize: 12.5),
                        filled: true,
                        fillColor: isDark ? AppColors.darkBackground : AppColors.lightBackground,
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                        enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: BorderSide(color: border)),
                        contentPadding: const EdgeInsets.all(12),
                      ),
                    ),
                    const SizedBox(height: 16),
                    SizedBox(
                      height: 48,
                      child: ElevatedButton.icon(
                        icon: const Icon(Icons.lock_outline_rounded, size: 17),
                        label: const Text('Lock & Apply Override', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: brandColor,
                          foregroundColor: Colors.white,
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                        ),
                        onPressed: () async {
                          final reason = reasonController.text.trim();
                          if (reason.isEmpty) {
                            _showSnack('Audit reason is required.', isError: true);
                            return;
                          }
                          final ok = await _confirmAction(
                            title: 'Are you sure?',
                            message: 'Lock ${record.teacherName} on ${_formatDate(record.date)} as "${targetStatus.label}"?',
                            confirmLabel: 'Confirm Override',
                          );
                          if (!ok) return;
                          if (ctx.mounted) Navigator.pop(ctx);
                          try {
                            await _service.adminOverrideAttendance(
                              teacherId: record.teacherId,
                              date: record.date,
                              newStatus: targetStatus,
                              reason: reason,
                            );
                            _showSnack('Locked & overridden for ${record.teacherName}');
                            _loadDailyAttendance(_selectedDate);
                            _loadAuditLogs();
                            if (_selectedRecordTeacher?.id == record.teacherId) {
                              _loadPersonalRecord(_selectedRecordTeacher!);
                            }
                          } catch (e) {
                            _showSnack('Error applying override: $e', isError: true);
                          }
                        },
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // TIMETABLE & GLOBAL SHIFT TEMPLATE CRUD DIALOGS
  // ---------------------------------------------------------------------------
  List<StandardShiftSpec> get _shiftPresets =>
      _shiftTemplates.isNotEmpty ? _shiftTemplates : StandardShiftSpec.presets;

  static const List<String> _quickRoomPresets = kDefaultClassRooms;

  static Set<int> _parseDaysToSet(String dayStr) {
    final parsed = NotificationService.parseWeekdays(dayStr);
    if (parsed.isNotEmpty) return parsed;
    return {DateTime.monday, DateTime.tuesday, DateTime.wednesday, DateTime.thursday};
  }

  static String _formatDaysSet(Set<int> days) {
    final sorted = days.toList()..sort();
    if (sorted.isEmpty) return 'Monday - Thursday';
    const fullNames = [
      'Monday',
      'Tuesday',
      'Wednesday',
      'Thursday',
      'Friday',
      'Saturday',
      'Sunday',
    ];
    if (sorted.length == 7) return 'Daily';
    if (sorted.length == 4 &&
        sorted[0] == 1 &&
        sorted[1] == 2 &&
        sorted[2] == 3 &&
        sorted[3] == 4) {
      return 'Monday - Thursday';
    }
    if (sorted.length == 5 && sorted.first == 1 && sorted.last == 5) {
      return 'Monday - Friday';
    }
    if (sorted.length == 6 && sorted.first == 1 && sorted.last == 6) {
      return 'Monday - Saturday';
    }
    if (sorted.length == 2 && sorted[0] == 5 && sorted[1] == 6) {
      return 'Friday & Saturday';
    }
    if (sorted.length == 2 && sorted[0] == 6 && sorted[1] == 7) {
      return 'Saturday & Sunday';
    }
    if (sorted.length == 1) return fullNames[sorted.first - 1];
    if (sorted.length == 2) {
      return '${fullNames[sorted[0] - 1]} & ${fullNames[sorted[1] - 1]}';
    }
    return sorted.map((d) => fullNames[d - 1]).join(', ');
  }

  static int? _toMinutesOfDay(String timeStr) {
    final hm = NotificationService.parseTimeOfDay(timeStr);
    if (hm == null) return null;
    return hm.hour * 60 + hm.minute;
  }

  static String? _formatDurationBetween(String start, String end) {
    final s = _toMinutesOfDay(start);
    final e = _toMinutesOfDay(end);
    if (s == null || e == null || e <= s) return null;
    final diff = e - s;
    final h = diff ~/ 60;
    final m = diff % 60;
    if (h == 0) return '${m}m';
    if (m == 0) return '${h}h';
    return '${h}h ${m}m';
  }

  static String _formatClockParts(int hour12, int minute, bool isPm) {
    return '${hour12.toString().padLeft(2, '0')}:${minute.toString().padLeft(2, '0')} ${isPm ? 'PM' : 'AM'}';
  }

  Future<String?> _openTimeSelectionSheet({
    required String title,
    required String initialTime,
  }) {
    final parsed = NotificationService.parseTimeOfDay(initialTime);
    final initHour24 = parsed?.hour ?? 9;
    int selectedMinute = parsed?.minute ?? 0;
    bool isPm = initHour24 >= 12;
    int selectedHour12 = initHour24 % 12 == 0 ? 12 : initHour24 % 12;

    final isDark = widget.isDarkMode;
    final sheetBg = isDark ? AppColors.darkCard : AppColors.lightCard;
    final mutedBg = isDark ? AppColors.darkCardMuted : AppColors.lightCardMuted;
    final border = isDark ? AppColors.darkBorder : AppColors.lightBorder;
    final textDark = isDark ? AppColors.darkTextPrimary : AppColors.lightTextPrimary;
    final textSub = isDark ? AppColors.darkTextSecondary : AppColors.lightTextSecondary;
    final brandColor = EditorialTokens.primary(isDark);
    final softBg = isDark ? AppColors.darkEmeraldSoft : AppColors.emeraldSoft;

    const quickTimes = [
      '04:00 AM',
      '08:00 AM',
      '03:00 PM',
      '05:30 PM',
      '08:00 PM',
    ];

    return showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: sheetBg,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(22))),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) {
          final currentFormatted = _formatClockParts(selectedHour12, selectedMinute, isPm);
          final maxHeight = MediaQuery.of(ctx).size.height * 0.86;
          return SafeArea(
            top: false,
            child: ConstrainedBox(
              constraints: BoxConstraints(maxHeight: maxHeight),
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
                child: Center(
                  heightFactor: 1.0,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 440),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Center(
                          child: Container(
                            width: 36,
                            height: 4,
                            decoration: BoxDecoration(color: border, borderRadius: BorderRadius.circular(2)),
                          ),
                        ),
                        const SizedBox(height: 14),
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                title,
                                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: textDark),
                              ),
                            ),
                            TextButton.icon(
                              onPressed: () async {
                                final h24 = isPm
                                    ? (selectedHour12 == 12 ? 12 : selectedHour12 + 12)
                                    : (selectedHour12 == 12 ? 0 : selectedHour12);
                                final picked = await showTimePicker(
                                  context: ctx,
                                  initialTime: TimeOfDay(hour: h24, minute: selectedMinute),
                                );
                                if (picked != null && ctx.mounted) {
                                  setSheetState(() {
                                    isPm = picked.hour >= 12;
                                    selectedHour12 = picked.hour % 12 == 0 ? 12 : picked.hour % 12;
                                    selectedMinute = picked.minute;
                                  });
                                }
                              },
                              icon: Icon(Icons.access_time_rounded, size: 16, color: brandColor),
                              label: Text('Dial', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: brandColor)),
                            ),
                            IconButton(
                              onPressed: () => Navigator.pop(ctx),
                              icon: Icon(Icons.close_rounded, color: textSub, size: 20),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        // Large tabular digital readout + AM / PM switch
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                          decoration: BoxDecoration(
                            color: mutedBg,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: border),
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  currentFormatted,
                                  style: TextStyle(
                                    fontSize: 28,
                                    fontWeight: FontWeight.w800,
                                    letterSpacing: -0.5,
                                    color: textDark,
                                    fontFeatures: const [FontFeature.tabularFigures()],
                                  ),
                                ),
                              ),
                              Container(
                                decoration: BoxDecoration(
                                  color: sheetBg,
                                  borderRadius: BorderRadius.circular(6),
                                  border: Border.all(color: border),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [false, true].map((pmOpt) {
                                    final sel = isPm == pmOpt;
                                    return InkWell(
                                      onTap: () => setSheetState(() => isPm = pmOpt),
                                      borderRadius: BorderRadius.circular(6),
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                                        decoration: BoxDecoration(
                                          color: sel ? brandColor : Colors.transparent,
                                          borderRadius: BorderRadius.circular(6),
                                        ),
                                        child: Text(
                                          pmOpt ? 'PM' : 'AM',
                                          style: TextStyle(
                                            fontSize: 13,
                                            fontWeight: FontWeight.w800,
                                            color: sel ? Colors.white : textSub,
                                          ),
                                        ),
                                      ),
                                    );
                                  }).toList(),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 14),
                        Text('Quick Times', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: textSub)),
                        const SizedBox(height: 6),
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: quickTimes.map((qt) {
                            final sel = currentFormatted == qt;
                            return InkWell(
                              onTap: () {
                                final p = NotificationService.parseTimeOfDay(qt);
                                if (p != null) {
                                  setSheetState(() {
                                    isPm = p.hour >= 12;
                                    selectedHour12 = p.hour % 12 == 0 ? 12 : p.hour % 12;
                                    selectedMinute = p.minute;
                                  });
                                }
                              },
                              borderRadius: BorderRadius.circular(6),
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                                decoration: BoxDecoration(
                                  color: sel ? softBg : mutedBg,
                                  borderRadius: BorderRadius.circular(6),
                                  border: Border.all(color: sel ? brandColor : border),
                                ),
                                child: Text(
                                  qt,
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: sel ? FontWeight.w700 : FontWeight.w600,
                                    color: sel ? brandColor : textDark,
                                    fontFeatures: const [FontFeature.tabularFigures()],
                                  ),
                                ),
                              ),
                            );
                          }).toList(),
                        ),
                        const SizedBox(height: 14),
                        Text('Hour', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: textSub)),
                        const SizedBox(height: 6),
                        GridView.count(
                          crossAxisCount: 6,
                          mainAxisSpacing: 6,
                          crossAxisSpacing: 6,
                          childAspectRatio: 1.45,
                          shrinkWrap: true,
                          physics: const NeverScrollableScrollPhysics(),
                          children: List.generate(12, (idx) {
                            final h = idx + 1;
                            final sel = selectedHour12 == h;
                            return Material(
                              color: Colors.transparent,
                              child: InkWell(
                                onTap: () => setSheetState(() => selectedHour12 = h),
                                borderRadius: BorderRadius.circular(6),
                                child: Container(
                                  alignment: Alignment.center,
                                  decoration: BoxDecoration(
                                    color: sel ? brandColor : mutedBg,
                                    borderRadius: BorderRadius.circular(6),
                                    border: Border.all(color: sel ? brandColor : border),
                                  ),
                                  child: Text(
                                    '$h',
                                    style: TextStyle(
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w700,
                                      color: sel ? Colors.white : textDark,
                                      fontFeatures: const [FontFeature.tabularFigures()],
                                    ),
                                  ),
                                ),
                              ),
                            );
                          }),
                        ),
                        const SizedBox(height: 14),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text('Minute', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: textSub)),
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                InkWell(
                                  onTap: () => setSheetState(() => selectedMinute = (selectedMinute - 1 + 60) % 60),
                                  borderRadius: BorderRadius.circular(6),
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                    decoration: BoxDecoration(
                                      color: mutedBg,
                                      borderRadius: BorderRadius.circular(6),
                                      border: Border.all(color: border),
                                    ),
                                    child: Text('-1m', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: textDark)),
                                  ),
                                ),
                                const SizedBox(width: 6),
                                InkWell(
                                  onTap: () => setSheetState(() => selectedMinute = (selectedMinute + 1) % 60),
                                  borderRadius: BorderRadius.circular(6),
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                    decoration: BoxDecoration(
                                      color: mutedBg,
                                      borderRadius: BorderRadius.circular(6),
                                      border: Border.all(color: border),
                                    ),
                                    child: Text('+1m', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: textDark)),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        GridView.count(
                          crossAxisCount: 6,
                          mainAxisSpacing: 6,
                          crossAxisSpacing: 6,
                          childAspectRatio: 1.45,
                          shrinkWrap: true,
                          physics: const NeverScrollableScrollPhysics(),
                          children: List.generate(12, (idx) {
                            final m = idx * 5;
                            final sel = selectedMinute == m;
                            return Material(
                              color: Colors.transparent,
                              child: InkWell(
                                onTap: () => setSheetState(() => selectedMinute = m),
                                borderRadius: BorderRadius.circular(6),
                                child: Container(
                                  alignment: Alignment.center,
                                  decoration: BoxDecoration(
                                    color: sel ? brandColor : mutedBg,
                                    borderRadius: BorderRadius.circular(6),
                                    border: Border.all(color: sel ? brandColor : border),
                                  ),
                                  child: Text(
                                    m.toString().padLeft(2, '0'),
                                    style: TextStyle(
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w700,
                                      color: sel ? Colors.white : textDark,
                                      fontFeatures: const [FontFeature.tabularFigures()],
                                    ),
                                  ),
                                ),
                              ),
                            );
                          }),
                        ),
                        const SizedBox(height: 18),
                        SizedBox(
                          height: 48,
                          child: ElevatedButton(
                            onPressed: () => Navigator.pop(ctx, currentFormatted),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: brandColor,
                              foregroundColor: Colors.white,
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                            ),
                            child: Text(
                              'Set Time · $currentFormatted',
                              style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14.5),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Future<T?> _showSelectionMenuSheet<T>({
    required String title,
    required List<_PickerMenuOption<T>> options,
    required T? currentValue,
    bool enableSearch = false,
    String searchHint = 'Search...',
  }) {
    final isDark = widget.isDarkMode;
    final sheetBg = isDark ? AppColors.darkCard : AppColors.lightCard;
    final mutedBg = isDark ? AppColors.darkCardMuted : AppColors.lightCardMuted;
    final border = isDark ? AppColors.darkBorder : AppColors.lightBorder;
    final textDark = isDark ? AppColors.darkTextPrimary : AppColors.lightTextPrimary;
    final textSub = isDark ? AppColors.darkTextSecondary : AppColors.lightTextSecondary;
    final brandColor = EditorialTokens.primary(isDark);

    String query = '';
    final showSearchBox = enableSearch || options.length > 5;

    return showModalBottomSheet<T>(
      context: context,
      isScrollControlled: true,
      backgroundColor: sheetBg,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(22))),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) {
          final bottomInset = MediaQuery.of(ctx).viewInsets.bottom;
          final maxHeight = MediaQuery.of(ctx).size.height * 0.78;
          final q = query.trim().toLowerCase();
          final filtered = q.isEmpty
              ? options
              : options.where((o) {
                  final sub = (o.subtitle ?? '').toLowerCase();
                  return o.label.toLowerCase().contains(q) || sub.contains(q);
                }).toList();

          return SafeArea(
            top: false,
            child: ConstrainedBox(
              constraints: BoxConstraints(maxHeight: maxHeight),
              child: Padding(
                padding: EdgeInsets.fromLTRB(20, 12, 20, 18 + bottomInset),
                child: Center(
                  heightFactor: 1.0,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 480),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Center(
                          child: Container(
                            width: 36,
                            height: 4,
                            decoration: BoxDecoration(color: border, borderRadius: BorderRadius.circular(2)),
                          ),
                        ),
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                title,
                                style: TextStyle(fontSize: 17.5, fontWeight: FontWeight.w800, color: textDark),
                              ),
                            ),
                            IconButton(
                              onPressed: () => Navigator.pop(ctx),
                              icon: Icon(Icons.close_rounded, color: textSub, size: 20),
                            ),
                          ],
                        ),
                        if (showSearchBox) ...[
                          const SizedBox(height: 8),
                          TextField(
                            onChanged: (v) => setSheetState(() => query = v),
                            style: TextStyle(fontSize: 13.5, color: textDark),
                            decoration: InputDecoration(
                              isDense: true,
                              hintText: searchHint,
                              hintStyle: TextStyle(fontSize: 13, color: textSub),
                              prefixIcon: Icon(Icons.search_rounded, size: 18, color: textSub),
                              filled: true,
                              fillColor: mutedBg,
                              contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(6),
                                borderSide: BorderSide(color: border),
                              ),
                              enabledBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(6),
                                borderSide: BorderSide(color: border),
                              ),
                              focusedBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(6),
                                borderSide: BorderSide(color: brandColor, width: 1.5),
                              ),
                            ),
                          ),
                        ],
                        const SizedBox(height: 10),
                        Flexible(
                          child: filtered.isEmpty
                              ? Padding(
                                  padding: const EdgeInsets.symmetric(vertical: 28),
                                  child: Text(
                                    'No matching options',
                                    textAlign: TextAlign.center,
                                    style: TextStyle(fontSize: 13.5, color: textSub),
                                  ),
                                )
                              : ListView.separated(
                                  shrinkWrap: true,
                                  itemCount: filtered.length,
                                  separatorBuilder: (_, _) => const SizedBox(height: 6),
                                  itemBuilder: (_, idx) {
                                    final opt = filtered[idx];
                                    final isSelected = opt.value == currentValue;
                                    return Material(
                                      color: Colors.transparent,
                                      child: InkWell(
                                        onTap: () => Navigator.pop(ctx, opt.value),
                                        borderRadius: BorderRadius.circular(8),
                                        child: Container(
                                          constraints: const BoxConstraints(minHeight: 52),
                                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                                          decoration: BoxDecoration(
                                            color: isSelected ? mutedBg : Colors.transparent,
                                            borderRadius: BorderRadius.circular(8),
                                            border: Border.all(
                                              color: isSelected
                                                  ? brandColor.withValues(alpha: 0.34)
                                                  : border,
                                              width: 1.0,
                                            ),
                                          ),
                                          child: Row(
                                            children: [
                                              Expanded(
                                                child: Column(
                                                  crossAxisAlignment: CrossAxisAlignment.start,
                                                  mainAxisAlignment: MainAxisAlignment.center,
                                                  children: [
                                                    Text(
                                                      opt.label,
                                                      style: TextStyle(
                                                        fontSize: 14,
                                                        fontWeight: FontWeight.w700,
                                                        color: textDark,
                                                      ),
                                                    ),
                                                    if (opt.subtitle != null && opt.subtitle!.isNotEmpty) ...[
                                                      const SizedBox(height: 2),
                                                      Text(
                                                        opt.subtitle!,
                                                        style: TextStyle(fontSize: 12, color: textSub),
                                                      ),
                                                    ],
                                                  ],
                                                ),
                                              ),
                                              Icon(
                                                isSelected
                                                    ? Icons.check_circle_rounded
                                                    : Icons.radio_button_unchecked_rounded,
                                                size: 20,
                                                color: isSelected ? brandColor : textSub.withValues(alpha: 0.45),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                    );
                                  },
                                ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildPickerField({
    required String label,
    required String valueText,
    String? subtitleText,
    required IconData icon,
    required VoidCallback onTap,
    required bool isDark,
    required Color textDark,
    required Color textSub,
    required Color brandColor,
  }) {
    final borderColor = isDark ? AppColors.darkBorder : AppColors.lightBorder;
    final fillBg = isDark ? AppColors.darkBackground : AppColors.lightBackground;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: textSub)),
        const SizedBox(height: 6),
        Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(8),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
              decoration: BoxDecoration(
                color: fillBg,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: borderColor),
              ),
              child: Row(
                children: [
                  Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      color: brandColor.withValues(alpha: isDark ? 0.16 : 0.10),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Icon(icon, size: 18, color: brandColor),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          valueText,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: textDark),
                        ),
                        if (subtitleText != null && subtitleText.isNotEmpty)
                          Text(
                            subtitleText,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 11.5, color: textSub),
                          ),
                      ],
                    ),
                  ),
                  Icon(Icons.keyboard_arrow_down_rounded, size: 22, color: textSub),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  void _openCustomizeShiftTimesSheet() {
    final isDark = widget.isDarkMode;
    final sheetBg = isDark ? AppColors.darkCard : AppColors.lightCard;
    final mutedBg = isDark ? AppColors.darkCardMuted : AppColors.lightCardMuted;
    final border = isDark ? AppColors.darkBorder : AppColors.lightBorder;
    final textDark = isDark ? AppColors.darkTextPrimary : AppColors.lightTextPrimary;
    final textSub = isDark ? AppColors.darkTextSecondary : AppColors.lightTextSecondary;
    final brandColor = EditorialTokens.primary(isDark);

    final rows = _shiftPresets.map((p) {
      return _ShiftEditorRow(
        spec: p,
        nameController: TextEditingController(text: p.name),
        startTime: p.startTime,
        endTime: p.endTime,
        oldStartTime: p.startTime,
        oldEndTime: p.endTime,
      );
    }).toList();
    bool isSaving = false;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: sheetBg,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(22))),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) {
          final mq = MediaQuery.of(ctx);
          final bottomInset = mq.viewInsets.bottom;
          final maxHeight = (mq.size.height * 0.90).clamp(360.0, 820.0);
          final hasInvalid = rows.any((r) =>
              r.nameController.text.trim().isEmpty ||
              _formatDurationBetween(r.startTime, r.endTime) == null);

          return SafeArea(
            top: false,
            child: ConstrainedBox(
              constraints: BoxConstraints(maxHeight: maxHeight),
              child: Padding(
                padding: EdgeInsets.only(bottom: bottomInset),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 12, 12, 8),
                      child: Column(
                        children: [
                          Center(
                            child: Container(
                              width: 36,
                              height: 4,
                              decoration: BoxDecoration(color: border, borderRadius: BorderRadius.circular(2)),
                            ),
                          ),
                          const SizedBox(height: 12),
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      'Customize Global Shifts',
                                      style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: textDark),
                                    ),
                                    const SizedBox(height: 3),
                                    Text(
                                      'Adjust shift names or start/end times globally for all faculty & managers.',
                                      style: TextStyle(fontSize: 12.5, color: textSub),
                                    ),
                                  ],
                                ),
                              ),
                              IconButton(
                                onPressed: isSaving ? null : () => Navigator.pop(ctx),
                                icon: Icon(Icons.close_rounded, color: textSub, size: 20),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    Flexible(
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.fromLTRB(20, 4, 20, 14),
                        child: Center(
                          heightFactor: 1.0,
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 520),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                for (int idx = 0; idx < rows.length; idx++) ...[
                                  Builder(
                                    builder: (_) {
                                      final row = rows[idx];
                                      final dur = _formatDurationBetween(row.startTime, row.endTime);
                                      final badRange = dur == null;
                                      return Container(
                                        margin: const EdgeInsets.only(bottom: 12),
                                        padding: const EdgeInsets.all(14),
                                        decoration: BoxDecoration(
                                          color: mutedBg,
                                          borderRadius: BorderRadius.circular(8),
                                          border: Border.all(
                                            color: badRange ? AppColors.absent : border,
                                          ),
                                        ),
                                        child: Column(
                                          crossAxisAlignment: CrossAxisAlignment.stretch,
                                          children: [
                                            Row(
                                              children: [
                                                Expanded(
                                                  child: Text(
                                                    'Shift ${idx + 1}${dur != null ? " · $dur" : " · Invalid range"}',
                                                    style: TextStyle(
                                                      fontSize: 11.5,
                                                      fontWeight: FontWeight.w700,
                                                      color: badRange ? AppColors.absent : brandColor,
                                                    ),
                                                  ),
                                                ),
                                                if (rows.length > 1)
                                                  IconButton(
                                                    visualDensity: VisualDensity.compact,
                                                    tooltip: 'Remove shift',
                                                    onPressed: isSaving
                                                        ? null
                                                        : () => setSheetState(() {
                                                              final removed = rows.removeAt(idx);
                                                              removed.nameController.dispose();
                                                            }),
                                                    icon: Icon(
                                                      Icons.delete_outline_rounded,
                                                      size: 18,
                                                      color: EditorialTokens.danger(isDark),
                                                    ),
                                                  ),
                                              ],
                                            ),
                                            const SizedBox(height: 6),
                                            TextField(
                                              controller: row.nameController,
                                              textCapitalization: TextCapitalization.words,
                                              onChanged: (_) => setSheetState(() {}),
                                              style: TextStyle(
                                                fontSize: 14.5,
                                                fontWeight: FontWeight.w700,
                                                color: textDark,
                                              ),
                                              decoration: InputDecoration(
                                                labelText: 'Shift Name',
                                                labelStyle: TextStyle(fontSize: 12, color: textSub),
                                                hintText: 'e.g. Fajr, Asr, Maghrib',
                                                hintStyle: TextStyle(fontSize: 13.5, color: textSub),
                                                isDense: true,
                                                filled: true,
                                                fillColor: sheetBg,
                                                contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
                                                border: OutlineInputBorder(borderRadius: BorderRadius.circular(6)),
                                                enabledBorder: OutlineInputBorder(
                                                  borderRadius: BorderRadius.circular(6),
                                                  borderSide: BorderSide(color: border),
                                                ),
                                                focusedBorder: OutlineInputBorder(
                                                  borderRadius: BorderRadius.circular(6),
                                                  borderSide: BorderSide(color: brandColor, width: 1.5),
                                                ),
                                              ),
                                            ),
                                            const SizedBox(height: 10),
                                            Row(
                                              children: [
                                                Expanded(
                                                  child: InkWell(
                                                    onTap: isSaving
                                                        ? null
                                                        : () async {
                                                            final picked = await _openTimeSelectionSheet(
                                                              title: '${row.nameController.text.trim().isEmpty ? "Shift" : row.nameController.text.trim()} Start Time',
                                                              initialTime: row.startTime,
                                                            );
                                                            if (picked != null && ctx.mounted) {
                                                              setSheetState(() => row.startTime = picked);
                                                            }
                                                          },
                                                    borderRadius: BorderRadius.circular(6),
                                                    child: Container(
                                                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                                                      decoration: BoxDecoration(
                                                        color: sheetBg,
                                                        borderRadius: BorderRadius.circular(6),
                                                        border: Border.all(color: border),
                                                      ),
                                                      child: Column(
                                                        crossAxisAlignment: CrossAxisAlignment.start,
                                                        children: [
                                                          Text('Start Time', style: TextStyle(fontSize: 10.5, color: textSub)),
                                                          const SizedBox(height: 2),
                                                          Text(
                                                            row.startTime,
                                                            style: TextStyle(
                                                              fontSize: 13.5,
                                                              fontWeight: FontWeight.w800,
                                                              color: textDark,
                                                              fontFeatures: const [FontFeature.tabularFigures()],
                                                            ),
                                                          ),
                                                        ],
                                                      ),
                                                    ),
                                                  ),
                                                ),
                                                const SizedBox(width: 8),
                                                Expanded(
                                                  child: InkWell(
                                                    onTap: isSaving
                                                        ? null
                                                        : () async {
                                                            final picked = await _openTimeSelectionSheet(
                                                              title: '${row.nameController.text.trim().isEmpty ? "Shift" : row.nameController.text.trim()} End Time',
                                                              initialTime: row.endTime,
                                                            );
                                                            if (picked != null && ctx.mounted) {
                                                              setSheetState(() => row.endTime = picked);
                                                            }
                                                          },
                                                    borderRadius: BorderRadius.circular(6),
                                                    child: Container(
                                                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                                                      decoration: BoxDecoration(
                                                        color: sheetBg,
                                                        borderRadius: BorderRadius.circular(6),
                                                        border: Border.all(color: badRange ? AppColors.absent : border),
                                                      ),
                                                      child: Column(
                                                        crossAxisAlignment: CrossAxisAlignment.start,
                                                        children: [
                                                          Text('End Time', style: TextStyle(fontSize: 10.5, color: textSub)),
                                                          const SizedBox(height: 2),
                                                          Text(
                                                            row.endTime,
                                                            style: TextStyle(
                                                              fontSize: 13.5,
                                                              fontWeight: FontWeight.w800,
                                                              color: badRange ? AppColors.absent : textDark,
                                                              fontFeatures: const [FontFeature.tabularFigures()],
                                                            ),
                                                          ),
                                                        ],
                                                      ),
                                                    ),
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ],
                                        ),
                                      );
                                    },
                                  ),
                                ],
                                ElevatedButton.icon(
                                  onPressed: isSaving
                                      ? null
                                      : () => setSheetState(() {
                                            rows.add(
                                              _ShiftEditorRow(
                                                spec: StandardShiftSpec(
                                                  id: 'custom-${DateTime.now().microsecondsSinceEpoch}',
                                                  name: 'Shift ${rows.length + 1}',
                                                  startTime: '01:00 PM',
                                                  endTime: '02:30 PM',
                                                  startMinutes: 780,
                                                  endMinutes: 870,
                                                  sortOrder: rows.length,
                                                ),
                                                nameController: TextEditingController(text: 'Shift ${rows.length + 1}'),
                                                startTime: '01:00 PM',
                                                endTime: '02:30 PM',
                                              ),
                                            );
                                          }),
                                  icon: const Icon(Icons.add_rounded, size: 18),
                                  label: const Text('Add Shift', style: TextStyle(fontWeight: FontWeight.w700)),
                                  style: ElevatedButton.styleFrom(
                                    elevation: 0,
                                    shadowColor: Colors.transparent,
                                    foregroundColor: textDark,
                                    backgroundColor: mutedBg,
                                    padding: const EdgeInsets.symmetric(vertical: 12),
                                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                                  ),
                                ),
                                const SizedBox(height: 14),
                                SizedBox(
                                  height: 48,
                                  child: ElevatedButton(
                                    onPressed: isSaving || hasInvalid
                                        ? null
                                        : () async {
                                            setSheetState(() => isSaving = true);
                                            try {
                                              final drafts = rows.map((r) {
                                                return ShiftTemplateDraft(
                                                  spec: r.spec.copyWith(
                                                    name: r.nameController.text.trim(),
                                                    startTime: r.startTime,
                                                    endTime: r.endTime,
                                                  ),
                                                  oldStartTime: r.oldStartTime,
                                                  oldEndTime: r.oldEndTime,
                                                );
                                              }).toList();
                                              final propagated = await _service.saveGlobalShiftTemplates(drafts);
                                              if (ctx.mounted) Navigator.pop(ctx);
                                              if (mounted) {
                                                await _loadShiftTemplates();
                                                await _loadTimetable();
                                                _loadDailyAttendance(_selectedDate);
                                                _loadAuditLogs();
                                                _showSnack(
                                                  propagated > 0
                                                      ? 'Global shifts saved ($propagated schedules updated)'
                                                      : 'Global shift times saved',
                                                );
                                              }
                                            } catch (e) {
                                              if (ctx.mounted) setSheetState(() => isSaving = false);
                                              _showSnack('Error saving shifts: $e', isError: true);
                                            }
                                          },
                                    style: ElevatedButton.styleFrom(
                                      backgroundColor: brandColor,
                                      disabledBackgroundColor: mutedBg,
                                      foregroundColor: Colors.white,
                                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                                    ),
                                    child: isSaving
                                        ? const SizedBox(
                                            width: 18,
                                            height: 18,
                                            child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                                          )
                                        : const Text(
                                            'Save & Apply Globally',
                                            style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                                          ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    ).whenComplete(() {
      for (final r in rows) {
        r.nameController.dispose();
      }
    });
  }

  void _openAddTimetableDialog({TimetableEntry? editEntry}) {
    final isDark = widget.isDarkMode;
    final sheetBg = isDark ? AppColors.darkCard : AppColors.lightCard;
    final mutedBg = isDark ? AppColors.darkCardMuted : AppColors.lightCardMuted;
    final border = isDark ? AppColors.darkBorder : AppColors.lightBorder;
    final textDark = isDark ? AppColors.darkTextPrimary : AppColors.lightTextPrimary;
    final textSub = isDark ? AppColors.darkTextSecondary : AppColors.lightTextSecondary;
    final brandColor = EditorialTokens.primary(isDark);
    final softBg = isDark ? AppColors.darkEmeraldSoft : AppColors.emeraldSoft;

    String selectedTeacherId = editEntry?.teacherId ?? (_teachers.isNotEmpty ? _teachers.first.id : '');
    String selectedSubjectName = editEntry?.subjectName ?? (_subjects.isNotEmpty ? _subjects.first.name : kDefaultSubjects.first);
    Set<int> selectedDays = _parseDaysToSet(editEntry?.dayOfWeek ?? 'Monday - Thursday');
    String startTime = editEntry?.startTime ??
        (_shiftPresets.isNotEmpty ? _shiftPresets.first.startTime : '04:00 AM');
    String endTime = editEntry?.endTime ??
        (_shiftPresets.isNotEmpty ? _shiftPresets.first.endTime : '08:00 AM');
    final roomCtrl = TextEditingController(text: editEntry?.room ?? kDefaultClassRooms.first);
    bool isSaving = false;

    const weekdayLabels = ['M', 'T', 'W', 'T', 'F', 'S', 'S'];
    const weekdayFull = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: sheetBg,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(22))),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) {
          final bottomInset = MediaQuery.of(ctx).viewInsets.bottom;
          final maxHeight = MediaQuery.of(ctx).size.height * 0.90;

          final matchedTeacher = _teachers.isEmpty
              ? null
              : _teachers.firstWhere(
                  (t) => t.id == selectedTeacherId,
                  orElse: () => _teachers.first,
                );
          final teacherTitle = matchedTeacher?.fullName ?? 'Select faculty member';
          final teacherSub = matchedTeacher != null
              ? '${matchedTeacher.issuedId ?? "Faculty"} · ${matchedTeacher.department ?? "Academic"}'
              : 'No faculty accounts yet';

          final allSubjectNames = <String>{
            ..._subjects.map((s) => s.name),
            ...kDefaultSubjects,
            selectedSubjectName,
          }.toList();
          final matchedSub = _subjects.where((s) => s.name == selectedSubjectName);
          final subCode = matchedSub.isNotEmpty ? (matchedSub.first.code ?? '') : '';

          final formattedDayStr = _formatDaysSet(selectedDays);
          final durationLabel = _formatDurationBetween(startTime, endTime);
          final isInvalidRange = durationLabel == null;

          return SafeArea(
            top: false,
            child: ConstrainedBox(
              constraints: BoxConstraints(maxHeight: maxHeight),
              child: SingleChildScrollView(
                padding: EdgeInsets.fromLTRB(20, 12, 20, 20 + bottomInset),
                child: Center(
                  heightFactor: 1.0,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 520),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Center(
                          child: Container(
                            width: 36,
                            height: 4,
                            decoration: BoxDecoration(color: border, borderRadius: BorderRadius.circular(2)),
                          ),
                        ),
                        const SizedBox(height: 14),
                        Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    editEntry == null ? 'Assign Shift' : 'Edit Shift',
                                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: textDark),
                                  ),
                                ],
                              ),
                            ),
                            IconButton(
                              onPressed: isSaving ? null : () => Navigator.pop(ctx),
                              icon: Icon(Icons.close_rounded, color: textSub, size: 20),
                            ),
                          ],
                        ),
                        const SizedBox(height: 14),
                        // Quick Shift Presets
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text('Shift Presets', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: textSub)),
                            InkWell(
                              onTap: () {
                                Navigator.pop(ctx);
                                _openCustomizeShiftTimesSheet();
                              },
                              child: Text(
                                'Customize times',
                                style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: brandColor),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: _shiftPresets.map((preset) {
                            final active = startTime == preset.startTime && endTime == preset.endTime;
                            return InkWell(
                              onTap: () => setSheetState(() {
                                startTime = preset.startTime;
                                endTime = preset.endTime;
                              }),
                              borderRadius: BorderRadius.circular(6),
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                                decoration: BoxDecoration(
                                  color: active ? brandColor.withValues(alpha: isDark ? 0.22 : 0.12) : mutedBg,
                                  borderRadius: BorderRadius.circular(6),
                                  border: Border.all(
                                    color: active ? brandColor.withValues(alpha: 0.36) : border,
                                    width: 1.0,
                                  ),
                                ),
                                child: Text(
                                  '${preset.name} · ${preset.startTime}',
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w600,
                                    color: textDark,
                                  ),
                                ),
                              ),
                            );
                          }).toList(),
                        ),
                        const SizedBox(height: 14),
                        _buildPickerField(
                          label: 'Staff Member',
                          valueText: teacherTitle,
                          subtitleText: teacherSub,
                          icon: Icons.person_outline_rounded,
                          isDark: isDark,
                          textDark: textDark,
                          textSub: textSub,
                          brandColor: brandColor,
                          onTap: () async {
                            if (_teachers.isEmpty) return;
                            final picked = await _showSelectionMenuSheet<String>(
                              title: 'Select Staff Member',
                              searchHint: 'Search by name, ID, or department...',
                              enableSearch: true,
                              currentValue: matchedTeacher?.id,
                              options: _teachers
                                  .map((t) => _PickerMenuOption<String>(
                                        value: t.id,
                                        label: '${t.role == UserRole.manager ? "M" : "T"} · ${t.fullName}',
                                        subtitle: '${t.issuedId ?? "Staff"} · ${t.department ?? "Academic"}',
                                      ))
                                  .toList(),
                            );
                            if (picked != null && ctx.mounted) {
                              setSheetState(() => selectedTeacherId = picked);
                            }
                          },
                        ),
                        const SizedBox(height: 12),
                        _buildPickerField(
                          label: 'Subject',
                          valueText: selectedSubjectName,
                          subtitleText: subCode.isNotEmpty ? 'Code: $subCode' : 'Course module',
                          icon: Icons.menu_book_outlined,
                          isDark: isDark,
                          textDark: textDark,
                          textSub: textSub,
                          brandColor: brandColor,
                          onTap: () async {
                            final picked = await _showSelectionMenuSheet<String>(
                              title: 'Select Subject',
                              searchHint: 'Search subject...',
                              currentValue: selectedSubjectName,
                              options: allSubjectNames.map((name) {
                                final s = _subjects.where((e) => e.name == name);
                                final code = s.isNotEmpty ? (s.first.code ?? '') : '';
                                return _PickerMenuOption<String>(
                                  value: name,
                                  label: name,
                                  subtitle: code.isNotEmpty ? code : null,
                                );
                              }).toList(),
                            );
                            if (picked != null && ctx.mounted) {
                              setSheetState(() => selectedSubjectName = picked);
                            }
                          },
                        ),
                        const SizedBox(height: 14),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text('Active Days', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: textSub)),
                            Flexible(
                              child: Text(
                                formattedDayStr,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: brandColor),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Row(
                          children: List.generate(7, (idx) {
                            final wd = idx + 1;
                            final isSel = selectedDays.contains(wd);
                            return Expanded(
                              child: Padding(
                                padding: EdgeInsets.only(right: idx == 6 ? 0 : 4),
                                child: Tooltip(
                                  message: weekdayFull[idx],
                                  child: Material(
                                    color: Colors.transparent,
                                    child: InkWell(
                                      onTap: () => setSheetState(() {
                                        if (isSel && selectedDays.length > 1) {
                                          selectedDays = Set<int>.from(selectedDays)..remove(wd);
                                        } else {
                                          selectedDays = Set<int>.from(selectedDays)..add(wd);
                                        }
                                      }),
                                      borderRadius: BorderRadius.circular(6),
                                      child: Container(
                                        height: 40,
                                        alignment: Alignment.center,
                                        decoration: BoxDecoration(
                                          color: isSel
                                              ? brandColor.withValues(alpha: isDark ? 0.22 : 0.13)
                                              : mutedBg,
                                          borderRadius: BorderRadius.circular(6),
                                          border: Border.all(
                                            color: isSel
                                                ? brandColor.withValues(alpha: 0.38)
                                                : border,
                                          ),
                                        ),
                                        child: Text(
                                          weekdayLabels[idx],
                                          style: TextStyle(
                                            fontSize: 13,
                                            fontWeight: isSel ? FontWeight.w700 : FontWeight.w600,
                                            color: textDark,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            );
                          }),
                        ),
                        const SizedBox(height: 8),
                        Row(
                          children: <MapEntry<String, Set<int>>>[
                            const MapEntry('Mon–Thu', {1, 2, 3, 4}),
                            const MapEntry('Mon–Sat', {1, 2, 3, 4, 5, 6}),
                            const MapEntry('Fri–Sat', {5, 6}),
                            const MapEntry('Daily', {1, 2, 3, 4, 5, 6, 7}),
                          ].asMap().entries.map((entry) {
                            final idx = entry.key;
                            final p = entry.value;
                            final active = selectedDays.length == p.value.length && selectedDays.containsAll(p.value);
                            return Expanded(
                              child: Padding(
                                padding: EdgeInsets.only(right: idx == 3 ? 0 : 6),
                                child: InkWell(
                                  onTap: () => setSheetState(() => selectedDays = Set<int>.from(p.value)),
                                  borderRadius: BorderRadius.circular(6),
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
                                    alignment: Alignment.center,
                                    decoration: BoxDecoration(
                                      color: active ? brandColor.withValues(alpha: isDark ? 0.20 : 0.12) : mutedBg,
                                      borderRadius: BorderRadius.circular(6),
                                      border: Border.all(
                                        color: active ? brandColor.withValues(alpha: 0.36) : border,
                                        width: 1.0,
                                      ),
                                    ),
                                    child: Text(
                                      p.key,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 11.5,
                                        fontWeight: FontWeight.w600,
                                        color: active ? textDark : textSub,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            );
                          }).toList(),
                        ),
                        const SizedBox(height: 14),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text('Shift Timing', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: textSub)),
                            const SizedBox(width: 12), Flexible(child: Text(
                              durationLabel ?? 'Invalid range',
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w700,
                                color: durationLabel != null ? brandColor : AppColors.absent,
                              ),
                            )),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            Expanded(
                              child: Material(
                                color: Colors.transparent,
                                child: InkWell(
                                  onTap: () async {
                                    final picked = await _openTimeSelectionSheet(
                                      title: 'Shift Start Time',
                                      initialTime: startTime,
                                    );
                                    if (picked != null && ctx.mounted) {
                                      setSheetState(() => startTime = picked);
                                    }
                                  },
                                  borderRadius: BorderRadius.circular(8),
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
                                    decoration: BoxDecoration(
                                      color: mutedBg,
                                      borderRadius: BorderRadius.circular(8),
                                      border: Border.all(color: border),
                                    ),
                                    child: Row(
                                      children: [
                                        Icon(Icons.login_rounded, size: 17, color: brandColor),
                                        const SizedBox(width: 8),
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment: CrossAxisAlignment.start,
                                            children: [
                                              Text('Start Time', style: TextStyle(fontSize: 11, color: textSub)),
                                              Text(
                                                startTime,
                                                style: TextStyle(
                                                  fontSize: 14.5,
                                                  fontWeight: FontWeight.w800,
                                                  color: textDark,
                                                  fontFeatures: const [FontFeature.tabularFigures()],
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Material(
                                color: Colors.transparent,
                                child: InkWell(
                                  onTap: () async {
                                    final picked = await _openTimeSelectionSheet(
                                      title: 'Shift End Time',
                                      initialTime: endTime,
                                    );
                                    if (picked != null && ctx.mounted) {
                                      setSheetState(() => endTime = picked);
                                    }
                                  },
                                  borderRadius: BorderRadius.circular(8),
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
                                    decoration: BoxDecoration(
                                      color: mutedBg,
                                      borderRadius: BorderRadius.circular(8),
                                      border: Border.all(
                                        color: isInvalidRange ? AppColors.absent : border,
                                      ),
                                    ),
                                    child: Row(
                                      children: [
                                        Icon(
                                          Icons.logout_rounded,
                                          size: 17,
                                          color: isInvalidRange ? AppColors.absent : brandColor,
                                        ),
                                        const SizedBox(width: 8),
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment: CrossAxisAlignment.start,
                                            children: [
                                              Text('End Time', style: TextStyle(fontSize: 11, color: textSub)),
                                              Text(
                                                endTime,
                                                style: TextStyle(
                                                  fontSize: 14.5,
                                                  fontWeight: FontWeight.w800,
                                                  color: isInvalidRange ? AppColors.absent : textDark,
                                                  fontFeatures: const [FontFeature.tabularFigures()],
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 14),
                        _buildField(
                          'Hall / Room',
                          'Library Hall',
                          roomCtrl,
                          isDark,
                          textDark,
                          textSub,
                          brandColor,
                          textCapitalization: TextCapitalization.words,
                          textInputAction: TextInputAction.done,
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: _quickRoomPresets.map((rm) {
                            final active = roomCtrl.text.trim() == rm;
                            return InkWell(
                              onTap: () => setSheetState(() => roomCtrl.text = rm),
                              borderRadius: BorderRadius.circular(6),
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                decoration: BoxDecoration(
                                  color: active ? softBg : Colors.transparent,
                                  borderRadius: BorderRadius.circular(6),
                                  border: Border.all(
                                    color: active ? brandColor : border,
                                    width: 1.2,
                                  ),
                                ),
                                child: Text(
                                  rm,
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w600,
                                    color: active ? brandColor : textSub,
                                  ),
                                ),
                              ),
                            );
                          }).toList(),
                        ),
                        const SizedBox(height: 18),
                        SizedBox(
                          height: 48,
                          child: ElevatedButton(
                            onPressed: isSaving || isInvalidRange
                                ? null
                                : () async {
                                    final room = roomCtrl.text.trim();
                                    final teacher = _teachers.firstWhere(
                                      (t) => t.id == selectedTeacherId,
                                      orElse: () => _teachers.isNotEmpty ? _teachers.first : widget.admin,
                                    );
                                    final subject = _subjects.firstWhere(
                                      (s) => s.name == selectedSubjectName,
                                      orElse: () => Subject(id: '', name: selectedSubjectName, code: 'ISL-101'),
                                    );
                                    setSheetState(() => isSaving = true);
                                    try {
                                      await _service.saveTimetableEntry(
                                        TimetableEntry(
                                          id: editEntry?.id ?? 'tt_${DateTime.now().microsecondsSinceEpoch}',
                                          teacherId: teacher.id,
                                          teacherName: teacher.fullName,
                                          teacherIssuedId: teacher.issuedId,
                                          subjectName: selectedSubjectName,
                                          subjectCode: subject.code,
                                          dayOfWeek: formattedDayStr,
                                          startTime: startTime,
                                          endTime: endTime,
                                          room: room.isNotEmpty ? room : kDefaultClassRooms.first,
                                        ),
                                      );
                                      if (ctx.mounted) Navigator.pop(ctx);
                                      _showSnack('Schedule saved');
                                      _loadTimetable();
                                      _loadTeachers();
                                    } catch (e) {
                                      if (ctx.mounted) setSheetState(() => isSaving = false);
                                      _showSnack('Error: $e', isError: true);
                                    }
                                  },
                            style: ElevatedButton.styleFrom(
                              backgroundColor: brandColor,
                              disabledBackgroundColor: mutedBg,
                              foregroundColor: Colors.white,
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                            ),
                            child: isSaving
                                ? const SizedBox(
                                    width: 18,
                                    height: 18,
                                    child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                                  )
                                : Text(
                                    editEntry == null ? 'Save Shift Schedule' : 'Update Shift Schedule',
                                    style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14.5),
                                  ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  void _deleteTimetableDialog(TimetableEntry entry) async {
    final ok = await _confirmAction(
      title: 'Remove Class?',
      message: 'Remove "${entry.subjectName}" for ${entry.teacherName}?',
      confirmLabel: 'Remove',
      confirmColor: AppColors.absent,
    );
    if (!ok) return;
    try {
      await _service.deleteTimetableEntry(entry.id);
      _showSnack('Class removed');
      _loadTimetable();
    } catch (e) {
      _showSnack('Error: $e', isError: true);
    }
  }

  // ---------------------------------------------------------------------------
  // GEOFENCE ACTIONS
  // ---------------------------------------------------------------------------
  Future<void> _saveGeofence() async {
    if (_campus == null) return;
    final lat = double.tryParse(_latController.text.trim());
    final lng = double.tryParse(_lngController.text.trim());
    final radius = double.tryParse(_radiusController.text.trim());

    if (lat == null || lng == null || lat < -90 || lat > 90 || lng < -180 || lng > 180) {
      _showSnack('Invalid coordinates.', isError: true);
      return;
    }
    if (radius == null || radius < 10 || radius > 2000) {
      _showSnack('Radius must be 10m–2000m.', isError: true);
      return;
    }

    final ok = await _confirmAction(
      title: 'Are you sure?',
      message: 'Set campus center (${lat.toStringAsFixed(5)}, ${lng.toStringAsFixed(5)}) · ${radius.toStringAsFixed(0)}m radius?',
      confirmLabel: 'Save',
    );
    if (!ok) return;

    setState(() => _isSavingCampus = true);
    try {
      await _service.updateCampusCoordinates(
        campusId: _campus!.id,
        latitude: lat,
        longitude: lng,
        name: _nameController.text.trim(),
        address: _addressController.text.trim(),
        radiusMeters: radius,
      );
      if (mounted) {
        setState(() {
          _isSavingCampus = false;
          _campus = Campus(
            id: _campus!.id,
            name: _nameController.text.trim(),
            address: _addressController.text.trim(),
            latitude: lat,
            longitude: lng,
            radiusMeters: radius,
          );
        });
        _showSnack('Geofence updated (${radius.toStringAsFixed(0)}m)');
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isSavingCampus = false);
        _showSnack('Error: $e', isError: true);
      }
    }
  }

  Future<void> _useCurrentLocation() async {
    final status = await LocationService.checkLocationStatus();
    if (!mounted) return;
    if (status != LocationStatus.ready) {
      _showSnack('Enable Precise Location in settings to detect campus coordinates.', isError: true);
      if (!kIsWeb) {
        status == LocationStatus.serviceDisabled
            ? LocationService.openLocationSettings()
            : LocationService.openAppSettings();
      }
      return;
    }

    setState(() {
      _isLocating = true;
      _locatingStatusText = 'Locking GPS...';
    });
    try {
      final pos = await LocationService.getBestCurrentPosition(
        onProgress: (_, sampleCount, bestAcc) {
          if (mounted) setState(() => _locatingStatusText = 'Signal $sampleCount (±${bestAcc.toStringAsFixed(0)}m)');
        },
      );
      if (!mounted) return;
      if (pos == null) {
        _showSnack('GPS lock failed. Try outdoors.', isError: true);
      } else {
        setState(() {
          _latController.text = pos.latitude.toString();
          _lngController.text = pos.longitude.toString();
        });
        _showSnack('GPS locked (±${pos.accuracy.toStringAsFixed(0)}m)');
      }
    } catch (e) {
      if (mounted) _showSnack('GPS error: $e', isError: true);
    } finally {
      if (mounted) {
        setState(() {
          _isLocating = false;
          _locatingStatusText = null;
        });
      }
    }
  }

  // ---------------------------------------------------------------------------
  // MAIN SHELL — Desktop Sidebar + Mobile 4-Tab Bottom Bar + Drawer
  // ---------------------------------------------------------------------------
  void _openMoreSheet() {
    final isDark = widget.isDarkMode;
    final cardBg = isDark ? AppColors.darkCard : AppColors.lightCard;
    final border = isDark ? AppColors.darkBorder : AppColors.lightBorder;
    final textDark = isDark ? AppColors.darkTextPrimary : AppColors.lightTextPrimary;
    final textMuted = isDark ? AppColors.darkTextMuted : AppColors.lightTextMuted;
    final brandColor = EditorialTokens.primary(isDark);

    final moreItems = [
      (1, _sections[1]),
      (2, _sections[2]),
      (5, _sections[5]),
      (6, _sections[6]),
    ];

    showModalBottomSheet(
      context: context,
      backgroundColor: cardBg,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(22))),
      builder: (ctx) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(color: border, borderRadius: BorderRadius.circular(2)),
              ),
            ),
            const SizedBox(height: 16),
            Text('More Modules', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: textDark)),
            const SizedBox(height: 12),
            ...moreItems.map((pair) {
              final idx = pair.$1;
              final item = pair.$2;
              final sel = _selectedSectionIndex == idx;
              return ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 10),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                tileColor: sel ? brandColor.withValues(alpha: 0.12) : null,
                leading: Icon(item.icon, color: sel ? brandColor : textMuted),
                title: Text(
                  item.label,
                  style: TextStyle(fontWeight: sel ? FontWeight.w700 : FontWeight.w600, color: textDark),
                ),
                trailing: Icon(Icons.chevron_right_rounded, color: textMuted),
                onTap: () {
                  Navigator.pop(ctx);
                  setState(() => _selectedSectionIndex = idx);
                },
              );
            }),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = widget.isDarkMode;
    final bg = isDark ? AppColors.darkBackground : AppColors.lightBackground;
    final cardBg = isDark ? AppColors.darkCard : AppColors.lightCard;
    final border = isDark ? AppColors.darkBorder : AppColors.lightBorder;
    final textDark = isDark ? AppColors.darkTextPrimary : AppColors.lightTextPrimary;
    final textSub = isDark ? AppColors.darkTextSecondary : AppColors.lightTextSecondary;
    final textMuted = isDark ? AppColors.darkTextMuted : AppColors.lightTextMuted;
    final brandColor = EditorialTokens.primary(isDark);

    final bodies = [
      _buildAttendanceTab(),
      _buildTimetableTab(),
      _buildSubjectsTab(),
      _buildTeachersTab(),
      _buildPersonalRecordsTab(),
      _buildGeofenceTab(),
      _buildAuditTab(),
    ];

    return LayoutBuilder(
      builder: (context, constraints) {
        final isWide = constraints.maxWidth >= 900;

        // Bottom bar active state: 0=Attendance, 1=Faculty(3), 2=Records(4), 3=More
        final mobileBottomIdx = _selectedSectionIndex == 0
            ? 0
            : _selectedSectionIndex == 3
                ? 1
                : _selectedSectionIndex == 4
                    ? 2
                    : 3;

        return Scaffold(
          key: _scaffoldKey,
          backgroundColor: bg,
          drawer: isWide
              ? null
              : _buildDrawer(isDark, cardBg, border, brandColor, textDark, textMuted),
          appBar: AppBar(
            backgroundColor: bg,
            surfaceTintColor: Colors.transparent,
            foregroundColor: textDark,
            elevation: 0,
            leading: IconButton(
              icon: Icon(
                isWide
                    ? (_isSidebarOpen ? Icons.menu_open_rounded : Icons.menu_rounded)
                    : Icons.menu_rounded,
                size: 22,
                color: textDark,
              ),
              tooltip: isWide
                  ? (_isSidebarOpen ? 'Collapse Menu' : 'Expand Menu')
                  : 'Open Menu',
              onPressed: isWide
                  ? () => setState(() => _isSidebarOpen = !_isSidebarOpen)
                  : () => _scaffoldKey.currentState?.openDrawer(),
            ),
            title: isWide
                ? null
                : Text(
                    _sections[_selectedSectionIndex].label,
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: textDark),
                  ),
            actions: [
              ValueListenableBuilder<int>(
                valueListenable: _notifications.unreadCount,
                builder: (context, unread, _) {
                  return IconButton(
                    icon: Stack(
                      clipBehavior: Clip.none,
                      children: [
                        Icon(
                          unread > 0
                              ? Icons.notifications_active_rounded
                              : Icons.notifications_outlined,
                          size: 21,
                          color: unread > 0 ? brandColor : textSub,
                        ),
                        if (unread > 0)
                          Positioned(
                            right: -5,
                            top: -4,
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 4.5, vertical: 1),
                              decoration: BoxDecoration(
                                color: brandColor,
                                borderRadius: BorderRadius.circular(6),
                                border: Border.all(color: bg, width: 1.2),
                              ),
                              child: Text(
                                unread > 9 ? '9+' : '$unread',
                                style: TextStyle(
                                  color: EditorialTokens.ctaFg(isDark),
                                  fontSize: 9.5,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                    tooltip: 'Live Alerts',
                    onPressed: _showNotificationsSheet,
                  );
                },
              ),
              if (constraints.maxWidth >= 400)
                IconButton(
                  icon: Icon(Icons.palette_outlined, size: 20, color: textSub),
                  tooltip: 'Themes & Fonts',
                  onPressed: () => openAppearanceCustomizerSheet(
                    context,
                    isDarkMode: isDark,
                    onToggleLightDark: widget.onToggleTheme,
                  ),
                ),
              IconButton(
                icon: Icon(isDark ? Icons.light_mode_outlined : Icons.dark_mode_outlined, size: 20, color: textSub),
                tooltip: isDark ? 'Switch to Light Mode' : 'Switch to Dark Mode',
                onPressed: widget.onToggleTheme,
              ),
              IconButton(
                icon: Icon(Icons.table_chart_outlined, size: 20, color: textDark),
                tooltip: 'Export Attendance (.xls)',
                onPressed: _openExportExcelSheet,
              ),
              if (constraints.maxWidth >= 380)
                IconButton(
                  icon: Icon(Icons.refresh_rounded, size: 21, color: textDark),
                  tooltip: 'Refresh Data',
                  onPressed: _loadAllData,
                ),
              IconButton(
                icon: Icon(Icons.logout_rounded, size: 20, color: textSub),
                tooltip: 'Log Out',
                onPressed: _confirmSignOut,
              ),
              const SizedBox(width: 4),
            ],
          ),
          bottomNavigationBar: isWide
              ? null
              : EditorialBottomNav(
                  isDark: isDark,
                  currentIndex: mobileBottomIdx,
                  onTap: (idx) {
                    if (idx == 0) setState(() => _selectedSectionIndex = 0);
                    if (idx == 1) setState(() => _selectedSectionIndex = 3);
                    if (idx == 2) setState(() => _selectedSectionIndex = 4);
                    if (idx == 3) _openMoreSheet();
                  },
                  destinations: const [
                    EditorialNavDestination(icon: Icons.home_outlined, label: 'Attendance'),
                    EditorialNavDestination(icon: Icons.people_outline_rounded, label: 'Staff'),
                    EditorialNavDestination(icon: Icons.description_outlined, label: 'Records'),
                    EditorialNavDestination(icon: Icons.grid_view_outlined, label: 'More'),
                  ],
                ),
          body: isWide
              ? Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      AnimatedContainer(
                        duration: const Duration(milliseconds: 220),
                        curve: Curves.easeOutCubic,
                        width: _isSidebarOpen ? 244 : 0,
                        child: ClipRect(
                          child: _isSidebarOpen
                              ? OverflowBox(
                                  alignment: Alignment.topLeft,
                                  minWidth: 244,
                                  maxWidth: 244,
                                  child: _buildDesktopSidebar(
                                    isDark,
                                    cardBg,
                                    border,
                                    brandColor,
                                    textDark,
                                    textMuted,
                                  ),
                                )
                              : const SizedBox.shrink(),
                        ),
                      ),
                      Expanded(
                        child: EditorialPageTransitionSwitcher(
                          duration: const Duration(milliseconds: 240),
                          child: KeyedSubtree(
                            key: ValueKey('admin-tab-$_selectedSectionIndex'),
                            child: bodies[_selectedSectionIndex],
                          ),
                        ),
                      ),
                    ],
                  )
                : EditorialPageTransitionSwitcher(
                    duration: const Duration(milliseconds: 240),
                    child: KeyedSubtree(
                      key: ValueKey('admin-tab-$_selectedSectionIndex'),
                      child: bodies[_selectedSectionIndex],
                    ),
                  ),
        );
      },
    );
  }

  Widget _buildDesktopSidebar(
    bool isDark,
    Color cardBg,
    Color border,
    Color brandColor,
    Color textDark,
    Color textMuted,
  ) {
    return Container(
      width: 244,
      decoration: BoxDecoration(
        color: cardBg,
        border: Border(right: BorderSide(color: border)),
      ),
      padding: const EdgeInsets.fromLTRB(16, 18, 16, 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 2, 8, 10),
            child: Row(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: Image.asset(
                    'assets/images/logo.png',
                    width: 36,
                    height: 36,
                    fit: BoxFit.cover,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Super Admin', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: textDark)),
                      Text('ICDL Console', style: TextStyle(fontSize: 11.5, color: textMuted)),
                    ],
                  ),
                ),
              ],
            ),
          ),
          Divider(height: 1, color: border),
          const SizedBox(height: 10),
          Expanded(
            child: ListView.builder(
              itemCount: _sections.length,
              itemBuilder: (_, i) {
                final item = _sections[i];
                final sel = _selectedSectionIndex == i;
                return Padding(
                  padding: const EdgeInsets.only(bottom: 3),
                  child: InkWell(
                    onTap: () => setState(() => _selectedSectionIndex = i),
                    borderRadius: BorderRadius.circular(6),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                      decoration: BoxDecoration(
                        color: sel
                            ? (isDark ? Colors.white.withValues(alpha: 0.07) : textDark.withValues(alpha: 0.05))
                            : Colors.transparent,
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Row(
                        children: [
                          Icon(item.icon, size: 17, color: sel ? brandColor : textMuted),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              item.label,
                              style: TextStyle(
                                fontSize: 13.5,
                                fontWeight: sel ? FontWeight.w700 : FontWeight.w500,
                                color: sel ? textDark : textMuted,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: 12),
          ElevatedButton.icon(
            onPressed: _openExportExcelSheet,
            icon: Icon(Icons.table_chart_outlined, size: 16, color: brandColor),
            label: Text(
              'Export Excel (.xls)',
              style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: textDark),
            ),
            style: ElevatedButton.styleFrom(
              elevation: 0,
              shadowColor: Colors.transparent,
              backgroundColor: EditorialTokens.surfaceMuted(isDark),
              foregroundColor: textDark,
              minimumSize: const Size(0, 42),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDrawer(
    bool isDark,
    Color cardBg,
    Color border,
    Color brandColor,
    Color textDark,
    Color textMuted,
  ) {
    return Drawer(
      width: 268,
      backgroundColor: cardBg,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.fromLTRB(20, 52, 20, 20),
            decoration: BoxDecoration(
              border: Border(bottom: BorderSide(color: border)),
            ),
            child: Row(
              children: [
                ClipOval(
                  child: Image.asset(
                    'assets/images/logo.png',
                    width: 42,
                    height: 42,
                    fit: BoxFit.cover,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Super Admin', style: TextStyle(color: textDark, fontWeight: FontWeight.bold, fontSize: 15)),
                      Text('ICDL Console', style: TextStyle(color: textMuted, fontSize: 12)),
                    ],
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: ListView.builder(
              padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 10),
              itemCount: _sections.length,
              itemBuilder: (_, i) {
                final item = _sections[i];
                final sel = _selectedSectionIndex == i;
                return Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(6),
                    onTap: () {
                      setState(() => _selectedSectionIndex = i);
                      Navigator.of(context).pop();
                    },
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(6),
                        color: sel
                            ? (isDark ? Colors.white.withValues(alpha: 0.07) : textDark.withValues(alpha: 0.05))
                            : Colors.transparent,
                      ),
                      child: Row(
                        children: [
                          Icon(item.icon, size: 18, color: sel ? brandColor : textMuted),
                          const SizedBox(width: 12),
                          Text(
                            item.label,
                            style: TextStyle(
                              color: sel ? textDark : textMuted,
                              fontWeight: sel ? FontWeight.bold : FontWeight.w500,
                              fontSize: 14,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                Expanded(
                  child: _drawerActionBtn(
                    icon: Icons.palette_outlined,
                    label: 'Themes',
                    isDark: isDark,
                    textMuted: textMuted,
                    border: border,
                    onTap: () {
                      Navigator.of(context).pop();
                      openAppearanceCustomizerSheet(
                        context,
                        isDarkMode: isDark,
                        onToggleLightDark: widget.onToggleTheme,
                      );
                    },
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _drawerActionBtn(
                    icon: isDark ? Icons.light_mode_rounded : Icons.dark_mode_rounded,
                    label: isDark ? 'Light' : 'Dark',
                    isDark: isDark,
                    textMuted: textMuted,
                    border: border,
                    onTap: widget.onToggleTheme,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _drawerActionBtn(
                    icon: Icons.logout_rounded,
                    label: 'Sign Out',
                    isDark: isDark,
                    textMuted: textMuted,
                    border: border,
                    onTap: () {
                      Navigator.of(context).pop();
                      _confirmSignOut();
                    },
                    isDestructive: true,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _drawerActionBtn({
    required IconData icon,
    required String label,
    required bool isDark,
    required Color textMuted,
    required Color border,
    required VoidCallback onTap,
    bool isDestructive = false,
  }) {
    final fg = isDestructive ? AppColors.absent : textMuted;
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 8),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(6),
          color: isDestructive
              ? Colors.red.withValues(alpha: isDark ? 0.16 : 0.08)
              : EditorialTokens.bg(isDark),
          border: Border.all(
            color: isDestructive ? Colors.red.withValues(alpha: 0.30) : border,
          ),
        ),
        child: Column(
          children: [
            Icon(icon, color: fg, size: 18),
            const SizedBox(height: 3),
            Text(label, style: TextStyle(color: fg, fontSize: 10.5, fontWeight: FontWeight.w600)),
          ],
        ),
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // TAB 0: ATTENDANCE & LEAVES
  // ---------------------------------------------------------------------------
  Widget _buildAttendanceTab() {
    final isDark = widget.isDarkMode;
    final textDark = EditorialTokens.text(isDark);
    final textSub = EditorialTokens.subText(isDark);
    final textMuted = EditorialTokens.muted(isDark);
    final cardBg = EditorialTokens.surface(isDark);
    final cardBorder = EditorialTokens.border(isDark);
    final brandColor = EditorialTokens.primary(isDark);
    final warningColor = EditorialTokens.warning(isDark);
    final dangerColor = EditorialTokens.danger(isDark);

    final presentCount = _dailyAttendance.where((r) => r.status == AttendanceStatus.present).length;
    final pendingDailyLeaves = _dailyAttendance.where((r) => r.isLeavePending).toList();
    final pendingShiftLeaves = _dailyClassAttendance.where((c) => c.isLeavePending).toList();
    final totalPendingLeaves = pendingShiftLeaves.length + pendingDailyLeaves.length;
    final approvedLeaveCount = _dailyAttendance.where((r) => r.status == AttendanceStatus.leave).length;
    final absentCount = _dailyAttendance.where((r) => r.status == AttendanceStatus.absent).length;
    final flaggedClassCount = _dailyClassAttendance.where((c) => c.isFlaggedShift).length;

    final shiftStats = AdminHomeScreen.computeShiftDayStats(
      date: _selectedDate,
      teachers: _teachers,
      timetable: _timetable,
      classRecords: _dailyClassAttendance,
      dailyRecords: _dailyAttendance,
    );

    String shiftGroupKey(ShiftGroupStat g) =>
        '${g.startTime.trim().toUpperCase()}|${g.endTime.trim().toUpperCase()}|${g.name}';

    final Map<String, ShiftGroupStat> shiftGroupMap = {
      for (final g in shiftStats.groups) shiftGroupKey(g): g,
    };
    final String activeShiftKey = (_selectedAttendanceShiftKey != 'ALL' &&
            shiftGroupMap.containsKey(_selectedAttendanceShiftKey))
        ? _selectedAttendanceShiftKey
        : 'ALL';
    final ShiftGroupStat? activeShiftGroup =
        activeShiftKey != 'ALL' ? shiftGroupMap[activeShiftKey] : null;

    final int kpiTotal = activeShiftGroup?.total ?? shiftStats.total;
    final int kpiPresent = activeShiftGroup?.present ?? shiftStats.present;
    final int kpiLeave = activeShiftGroup?.leave ?? shiftStats.leave;
    final int kpiAbsent = activeShiftGroup?.absent ?? shiftStats.absent;

    final filteredClassShifts = _dailyClassAttendance.where((c) {
      if (activeShiftGroup != null) {
        final sameTimes =
            c.scheduledStart.trim().toUpperCase() == activeShiftGroup.startTime.trim().toUpperCase() &&
            c.scheduledEnd.trim().toUpperCase() == activeShiftGroup.endTime.trim().toUpperCase();
        if (!sameTimes) return false;
      }
      if (_classShiftFilter == 'Flagged') return c.isFlaggedShift;
      if (_classShiftFilter == 'Present') return c.isPresent;
      if (_classShiftFilter == 'CheckedIn') return c.isCheckedIn && !c.isFlaggedShift;
      if (_classShiftFilter == 'Leave') return c.hasActiveLeave;
      return true;
    }).toList();

    final pendingTeacherIds = <String>{
      ...pendingDailyLeaves.map((r) => r.teacherId),
      ...pendingShiftLeaves.map((c) => c.teacherId),
    };

    final filteredAttendance = _dailyAttendance.where((r) {
      if (_attendanceFilter == 'Present') return r.status == AttendanceStatus.present;
      if (_attendanceFilter == 'Pending') return pendingTeacherIds.contains(r.teacherId);
      if (_attendanceFilter == 'Leave') {
        return r.status == AttendanceStatus.leave ||
            _dailyClassAttendance.any((c) => c.teacherId == r.teacherId && c.isLeaveApproved);
      }
      if (_attendanceFilter == 'Absent') return r.status == AttendanceStatus.absent;
      return true;
    }).toList();

    return LayoutBuilder(
      builder: (context, constraints) {
        final w = constraints.maxWidth;
        final isWide = w >= 900;
        final isTablet = w >= 600 && w < 900;
        final hPadding = isWide
            ? EditorialTokens.desktopGutter
            : (isTablet ? 24.0 : (w < 360 ? 12.0 : EditorialTokens.mobileGutter));
        final contentMaxW = isWide ? 1040.0 : (isTablet ? 680.0 : 540.0);
        final now = DateTime.now();
        final today = DateTime(now.year, now.month, now.day);
        final isTodayOrFuture = !_selectedDate.isBefore(today);
        final presentHighlight = EditorialTokens.present(isDark);
        final dayAveragePct = kpiTotal == 0
            ? 0
            : ((kpiPresent * 100) / kpiTotal).round();

        final recordsColumn = Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (totalPendingLeaves > 0) ...[
              EditorialSectionHeading(
                title: 'Pending Leave Requests ($totalPendingLeaves)',
                isDark: isDark,
              ),
              const SizedBox(height: 10),
              Container(
                decoration: BoxDecoration(
                  color: cardBg,
                  borderRadius: BorderRadius.circular(EditorialTokens.cardRadius),
                  border: Border.all(color: cardBorder),
                ),
                child: Column(
                  children: [
                    for (int idx = 0; idx < pendingShiftLeaves.length; idx++) ...[
                      if (idx > 0) Divider(height: 1, color: cardBorder),
                      Builder(
                        builder: (_) {
                          final lr = pendingShiftLeaves[idx];
                          final matched = _teachers.where((t) => t.id == lr.teacherId).firstOrNull;
                          final tName = lr.teacherName.isNotEmpty
                              ? lr.teacherName
                              : (matched?.fullName ?? 'Staff');
                          final tId = lr.teacherIssuedId.isNotEmpty
                              ? lr.teacherIssuedId
                              : (matched?.issuedId ?? '');
                          return Padding(
                            padding: const EdgeInsets.all(14),
                            child: EditorialLeaveRequestRow(
                              teacherName: tName,
                              teacherId: tId,
                              shiftLabel: '${lr.subjectName} · ${lr.scheduledStart}–${lr.scheduledEnd}',
                              reason: lr.leaveReason ?? 'Shift leave request',
                              onApprove: () => _handleReviewShiftLeave(lr, true),
                              onDecline: () => _handleReviewShiftLeave(lr, false),
                              onViewRecord: () => _openPersonalRecordById(lr.teacherId, fallbackName: tName),
                              isDark: isDark,
                            ),
                          );
                        },
                      ),
                    ],
                    for (int idx = 0; idx < pendingDailyLeaves.length; idx++) ...[
                      if (pendingShiftLeaves.isNotEmpty || idx > 0) Divider(height: 1, color: cardBorder),
                      Builder(
                        builder: (_) {
                          final lr = pendingDailyLeaves[idx];
                          return Padding(
                            padding: const EdgeInsets.all(14),
                            child: EditorialLeaveRequestRow(
                              teacherName: lr.teacherName,
                              teacherId: lr.teacherIssuedId,
                              shiftLabel: 'Full Day',
                              reason: lr.leaveReason ?? 'Leave request',
                              onApprove: () => _handleReviewLeave(lr, true),
                              onDecline: () => _handleReviewLeave(lr, false),
                              onViewRecord: () => _openPersonalRecordById(lr.teacherId, fallbackName: lr.teacherName),
                              isDark: isDark,
                            ),
                          );
                        },
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 24),
            ],
            if (filteredClassShifts.isNotEmpty) ...[
              EditorialSectionHeading(
                title: 'Shift Check-Ins (${filteredClassShifts.length})',
                isDark: isDark,
              ),
              if (flaggedClassCount > 0) ...[
                const SizedBox(height: 8),
                EditorialFilterTabs<String>(
                  selected: _classShiftFilter,
                  onChanged: (v) => setState(() => _classShiftFilter = v),
                  isDark: isDark,
                  options: [
                    EditorialFilterOption('All', 'All (${_dailyClassAttendance.length})'),
                    EditorialFilterOption('Flagged', 'Flagged ($flaggedClassCount)'),
                    EditorialFilterOption(
                      'Present',
                      'Present (${_dailyClassAttendance.where((c) => c.isPresent).length})',
                    ),
                    EditorialFilterOption(
                      'CheckedIn',
                      'Checked In (${_dailyClassAttendance.where((c) => c.isCheckedIn && !c.isFlaggedShift).length})',
                    ),
                  ],
                ),
              ],
              const SizedBox(height: 10),
              Container(
                decoration: BoxDecoration(
                  color: cardBg,
                  borderRadius: BorderRadius.circular(EditorialTokens.cardRadius),
                  border: Border.all(color: cardBorder),
                ),
                child: ListView.separated(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  itemCount: filteredClassShifts.length,
                  separatorBuilder: (_, _) => Divider(height: 1, color: cardBorder),
                  itemBuilder: (_, idx) {
                    final cr = filteredClassShifts[idx];
                    final matchedStaff = _teachers.where((t) => t.id == cr.teacherId).firstOrNull;
                    final bool markedOk = cr.isPresent || (cr.isCheckedIn && !cr.isFlaggedShift);
                    final crColor = cr.hasActiveLeave
                        ? warningColor
                        : (markedOk ? EditorialTokens.present(isDark) : cr.status.color(isDark));
                    final validIn = cr.checkInTime != null &&
                        CampusTime.isPlausibleOverrideClock(
                          cr.checkInTime!,
                          isAdminOverride: cr.isAdminOverride,
                        );
                    final validOut = cr.checkOutTime != null &&
                        CampusTime.isPlausibleOverrideClock(
                          cr.checkOutTime!,
                          isAdminOverride: cr.isAdminOverride,
                        );
                    final inStr = validIn ? _formatTime(cr.checkInTime!) : (cr.isAdminOverride && cr.isPresent ? 'Admin' : '--');
                    final outStr = validOut ? _formatTime(cr.checkOutTime!) : null;
                    final badgeText = cr.isFlaggedShift
                        ? 'Flagged'
                        : (cr.isLeavePending
                            ? 'Leave Pending'
                            : (cr.isLeaveApproved
                                ? 'On Leave'
                                : (cr.isLeaveDeclined && !markedOk
                                    ? 'Declined'
                                    : (markedOk ? 'Present' : cr.status.label))));
                    final name = cr.teacherName.isNotEmpty
                        ? cr.teacherName
                        : (matchedStaff?.fullName ?? 'Staff');

                    final isCompactShiftRow = constraints.maxWidth < 560;
                    final badgeWidget = IslamicStatusBadge(
                      label: badgeText,
                      textColor: crColor,
                      backgroundColor: crColor.withValues(alpha: isDark ? 0.16 : 0.10),
                      dotColor: crColor,
                      locked: cr.isLockedByAdmin,
                    );
                    final actionControls = Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        if (cr.isLeavePending) ...[
                          EditorialTextAction(
                            label: 'Approve',
                            onPressed: () => _handleReviewShiftLeave(cr, true),
                            color: brandColor,
                            isDark: isDark,
                          ),
                          EditorialTextAction(
                            label: 'Decline',
                            onPressed: () => _handleReviewShiftLeave(cr, false),
                            color: dangerColor,
                            isDark: isDark,
                          ),
                        ],
                        EditorialTextAction(
                          label: 'Edit',
                          onPressed: () => _openClassOverrideDialog(cr),
                          color: textSub,
                          isDark: isDark,
                        ),
                      ],
                    );

                    final infoCol = Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Wrap(
                          crossAxisAlignment: WrapCrossAlignment.center,
                          spacing: 8,
                          runSpacing: 4,
                          children: [
                            Text(
                              '$name · ${cr.subjectName}',
                              style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700, color: textDark),
                            ),
                            EditorialRoleBadge(
                              roleValue: (matchedStaff?.role ?? UserRole.teacher).value,
                              isDark: isDark,
                              compact: true,
                            ),
                          ],
                        ),
                        const SizedBox(height: 3),
                        Text(
                          cr.hasActiveLeave || cr.isLeaveDeclined
                              ? '${cr.scheduledStart}–${cr.scheduledEnd} · ${cr.leaveReason ?? badgeText}'
                              : (outStr != null
                                  ? '${cr.scheduledStart}–${cr.scheduledEnd} · In $inStr · Out $outStr'
                                  : '${cr.scheduledStart}–${cr.scheduledEnd} · In $inStr'),
                          style: TextStyle(
                            fontSize: 12.5,
                            color: textSub,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                        if (cr.isFlaggedShift && (cr.flaggedReason ?? '').isNotEmpty) ...[
                          const SizedBox(height: 3),
                          Text(
                            cr.flaggedReason!,
                            style: TextStyle(fontSize: 12, color: warningColor, fontWeight: FontWeight.w600),
                          ),
                        ],
                      ],
                    );

                    return Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
                      child: isCompactShiftRow
                          ? Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Expanded(child: infoCol),
                                    const SizedBox(width: 8),
                                    badgeWidget,
                                  ],
                                ),
                                const SizedBox(height: 8),
                                actionControls,
                              ],
                            )
                          : Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Expanded(child: infoCol),
                                const SizedBox(width: 12),
                                Column(
                                  crossAxisAlignment: CrossAxisAlignment.end,
                                  children: [
                                    badgeWidget,
                                    const SizedBox(height: 4),
                                    actionControls,
                                  ],
                                ),
                              ],
                            ),
                    );
                  },
                ),
              ),
              const SizedBox(height: 24),
            ],
            EditorialSectionHeading(
              title: 'Daily & Leave Status',
              isDark: isDark,
            ),
            const SizedBox(height: 8),
            EditorialFilterTabs<String>(
              selected: _attendanceFilter,
              onChanged: (v) => setState(() => _attendanceFilter = v),
              isDark: isDark,
              options: [
                EditorialFilterOption('All', 'All (${_dailyAttendance.length})'),
                EditorialFilterOption('Present', 'Present ($presentCount)'),
                if (totalPendingLeaves > 0)
                  EditorialFilterOption('Pending', 'Pending ($totalPendingLeaves)'),
                EditorialFilterOption('Leave', 'Leave ($approvedLeaveCount)'),
                EditorialFilterOption('Absent', 'Absent ($absentCount)'),
              ],
            ),
            const SizedBox(height: 14),
            if (_isLoadingAttendance)
              Center(child: Padding(padding: const EdgeInsets.all(36), child: CircularProgressIndicator(color: brandColor)))
            else if (filteredAttendance.isEmpty)
              EditorialEmptyState(
                title: 'No attendance records match this filter',
                isDark: isDark,
              )
            else
              Container(
                decoration: BoxDecoration(
                  color: cardBg,
                  borderRadius: BorderRadius.circular(EditorialTokens.cardRadius),
                  border: Border.all(color: cardBorder),
                ),
                child: ListView.separated(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  itemCount: filteredAttendance.length,
                  separatorBuilder: (_, _) => Divider(height: 1, color: cardBorder),
                  itemBuilder: (_, idx) {
                    final rec = filteredAttendance[idx];
                    final isPending = rec.isLeavePending;
                    final statusColor = isPending
                        ? warningColor
                        : AppColors.statusColor(rec.status.code, isDark);
                    final fractionTag = rec.shiftFractionLabel;
                    final statusText = isPending
                        ? 'Pending approval'
                        : rec.isLeaveDeclined
                            ? 'Declined · Absent'
                            : (fractionTag != null
                                ? '${rec.status.label} · $fractionTag'
                                : rec.status.label);
                    final isCompactRow = constraints.maxWidth < 640;

                    String? detailLine;
                    if (rec.status == AttendanceStatus.present &&
                        rec.checkInTime != null &&
                        CampusTime.isPlausibleOverrideClock(
                          rec.checkInTime!,
                          isAdminOverride: rec.isLockedByAdmin,
                        )) {
                      final timePart = _formatTime(rec.checkInTime!);
                      final distPart = rec.distanceMeters != null
                          ? ' · ${rec.distanceMeters!.toStringAsFixed(0)}m'
                          : '';
                      final overridePart = rec.overrideReasonText != null
                          ? ' · ${rec.overrideReasonText}'
                          : '';
                      detailLine = '$timePart$distPart$overridePart';
                    } else if (isPending) {
                      detailLine = rec.leaveReason ?? 'Leave requested (marked Absent until approved)';
                    } else if (rec.status == AttendanceStatus.leave) {
                      detailLine = rec.leaveReason ?? 'Approved leave';
                    } else if (rec.overrideReasonText != null) {
                      detailLine = rec.overrideReasonText!;
                    }

                    final actions = Wrap(
                      spacing: 4,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        if (isPending) ...[
                          EditorialTextAction(
                            label: 'Approve',
                            onPressed: () => _handleReviewLeave(rec, true),
                            color: brandColor,
                            isDark: isDark,
                          ),
                          EditorialTextAction(
                            label: 'Decline',
                            onPressed: () => _handleReviewLeave(rec, false),
                            color: dangerColor,
                            isDark: isDark,
                          ),
                        ],
                        EditorialTextAction(
                          label: 'View record',
                          onPressed: () => _openPersonalRecordById(rec.teacherId, fallbackName: rec.teacherName),
                          color: brandColor,
                          isDark: isDark,
                        ),
                        EditorialTextAction(
                          label: 'Edit',
                          onPressed: () => _openOverrideDialog(rec),
                          color: textSub,
                          isDark: isDark,
                        ),
                      ],
                    );

                    return Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Wrap(
                                      crossAxisAlignment: WrapCrossAlignment.center,
                                      spacing: 8,
                                      runSpacing: 4,
                                      children: [
                                        Text(
                                          rec.teacherName,
                                          style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: textDark),
                                        ),
                                        EditorialRoleBadge(
                                          roleValue: (_teachers
                                                      .where((t) => t.id == rec.teacherId)
                                                      .firstOrNull
                                                      ?.role ??
                                                  UserRole.teacher)
                                              .value,
                                          isDark: isDark,
                                          compact: true,
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 4),
                                    Row(
                                      children: [
                                        if (rec.teacherIssuedId.isNotEmpty) ...[
                                          Text(
                                            '${rec.teacherIssuedId} · ',
                                            style: TextStyle(fontSize: 12.5, color: textMuted),
                                          ),
                                        ],
                                        Flexible(
                                          child: IslamicStatusBadge(
                                            label: statusText,
                                            textColor: statusColor,
                                            backgroundColor: statusColor.withValues(alpha: isDark ? 0.16 : 0.10),
                                            dotColor: statusColor,
                                            locked: rec.isLockedByAdmin,
                                          ),
                                        ),
                                      ],
                                    ),
                                    if (detailLine != null) ...[
                                      const SizedBox(height: 4),
                                      Text(
                                        detailLine,
                                        style: TextStyle(fontSize: 12.5, color: textSub),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                              if (!isCompactRow) Flexible(child: actions),
                            ],
                          ),
                          if (isCompactRow) ...[
                            const SizedBox(height: 6),
                            actions,
                          ],
                        ],
                      ),
                    );
                  },
                ),
              ),
          ],
        );

        final donutCard = IslamicDonutArchCard(
          present: kpiPresent,
          leave: kpiLeave,
          absent: kpiAbsent,
          averagePct: dayAveragePct,
          countNoun: activeShiftGroup != null
              ? '${activeShiftGroup.name} assigned'
              : (shiftStats.usingShiftTotals ? 'shift assignments' : 'staff'),
          isDarkMode: isDark,
        );

        return RefreshIndicator(
          color: brandColor,
          onRefresh: () => _loadDailyAttendance(_selectedDate),
          child: SingleChildScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: EdgeInsets.fromLTRB(hPadding, 8, hPadding, 28),
            child: Center(
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: contentMaxW),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    EditorialPageHeading(
                      title: 'Attendance',
                      subtitle: '${HijriCalendarHelper.formatMonthYear(_selectedDate)} · ${_selectedDate.day} ${_month(_selectedDate.month)} ${_selectedDate.year} · ${_teachers.length} staff',
                      isDark: isDark,
                      trailing: EditorialPrimaryButton(
                        label: 'Export XLS',
                        icon: Icons.download_rounded,
                        isDark: isDark,
                        onPressed: _openExportExcelSheet,
                      ),
                    ),
                    const SizedBox(height: 14),
                    EditorialDateNavigator(
                      dateLabel: '${_selectedDate.day} ${_month(_selectedDate.month)} ${_selectedDate.year}',
                      onPrevious: () => _loadDailyAttendance(_selectedDate.subtract(const Duration(days: 1))),
                      onNext: isTodayOrFuture ? null : () => _loadDailyAttendance(_selectedDate.add(const Duration(days: 1))),
                      onPickDate: () async {
                        final picked = await showDatePicker(
                          context: context,
                          initialDate: _selectedDate.isAfter(today) ? today : _selectedDate,
                          firstDate: DateTime(2025),
                          lastDate: today,
                        );
                        if (picked != null) _loadDailyAttendance(picked);
                      },
                      onToday: isTodayOrFuture ? null : () => _loadDailyAttendance(today),
                      isDark: isDark,
                    ),
                    const SizedBox(height: 14),
                    if (shiftStats.groups.isNotEmpty) ...[
                      DropdownButtonFormField<String>(
                        key: ValueKey('admin-shift-dropdown-$activeShiftKey-${shiftStats.groups.length}'),
                        initialValue: activeShiftKey,
                        isExpanded: true,
                        dropdownColor: cardBg,
                        icon: Icon(Icons.keyboard_arrow_down_rounded, color: textDark),
                        style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: textDark),
                        decoration: InputDecoration(
                          isDense: true,
                          filled: true,
                          fillColor: cardBg,
                          prefixIcon: Icon(Icons.schedule_rounded, size: 18, color: brandColor),
                          contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(EditorialTokens.cardRadius),
                            borderSide: BorderSide(color: cardBorder),
                          ),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(EditorialTokens.cardRadius),
                            borderSide: BorderSide(color: cardBorder),
                          ),
                          focusedBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(EditorialTokens.cardRadius),
                            borderSide: BorderSide(color: brandColor, width: 1.4),
                          ),
                        ),
                        items: [
                          const DropdownMenuItem<String>(
                            value: 'ALL',
                            child: Text('All Shifts (Whole Totals)'),
                          ),
                          for (final g in shiftStats.groups)
                            DropdownMenuItem<String>(
                              value: shiftGroupKey(g),
                              child: Text(
                                g.name.contains(g.startTime)
                                    ? g.name
                                    : '${g.name} · ${g.startTime}–${g.endTime}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                        ],
                        onChanged: (v) {
                          if (v != null) {
                            setState(() => _selectedAttendanceShiftKey = v);
                          }
                        },
                      ),
                      const SizedBox(height: 12),
                    ],
                    EditorialSummaryMetric(
                      isDark: isDark,
                      items: [
                        EditorialMetricItem(
                          label: shiftStats.usingShiftTotals ? 'Assigned' : 'Total',
                          value: '$kpiTotal',
                          valueColor: textDark,
                          icon: Icons.people_outline_rounded,
                        ),
                        EditorialMetricItem(
                          label: 'Present',
                          value: '$kpiPresent',
                          valueColor: presentHighlight,
                          icon: Icons.check_rounded,
                        ),
                        EditorialMetricItem(
                          label: 'On leave',
                          value: '$kpiLeave',
                          valueColor: kpiLeave > 0 ? warningColor : textDark,
                          icon: Icons.event_available_outlined,
                        ),
                        EditorialMetricItem(
                          label: 'Absent',
                          value: '$kpiAbsent',
                          valueColor: kpiAbsent > 0 ? dangerColor : textDark,
                          icon: Icons.close_rounded,
                        ),
                      ],
                    ),
                    const SizedBox(height: 22),
                    if (isWide)
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(child: recordsColumn),
                          const SizedBox(width: 24),
                          SizedBox(width: 280, child: donutCard),
                        ],
                      )
                    else ...[
                      recordsColumn,
                      const SizedBox(height: 22),
                      donutCard,
                    ],
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Future<void> _openExportExcelSheet() async {
    final isDark = widget.isDarkMode;
    final sheetBg = isDark ? AppColors.darkCard : AppColors.lightCard;
    final border = isDark ? AppColors.darkBorder : AppColors.lightBorder;
    final mutedBg = isDark ? AppColors.darkCardMuted : AppColors.lightCardMuted;
    final textDark = EditorialTokens.text(isDark);
    final textSub = EditorialTokens.subText(isDark);
    final brandColor = EditorialTokens.primary(isDark);

    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    String preset = '30d';
    DateTime fromDate = today.subtract(const Duration(days: 29));
    DateTime toDate = today;
    bool exporting = false;
    String? errorMsg;

    void applyPreset(String key, void Function(void Function()) setSheetState) {
      setSheetState(() {
        preset = key;
        errorMsg = null;
        if (key == 'today') {
          fromDate = today;
          toDate = today;
        } else if (key == '7d') {
          fromDate = today.subtract(const Duration(days: 6));
          toDate = today;
        } else if (key == 'month') {
          fromDate = DateTime(today.year, today.month, 1);
          toDate = today;
        } else if (key == '30d') {
          fromDate = today.subtract(const Duration(days: 29));
          toDate = today;
        }
      });
    }

    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: sheetBg,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) {
          final bottomInset = MediaQuery.of(ctx).viewInsets.bottom;
          const presets = <MapEntry<String, String>>[
            MapEntry('today', 'Today'),
            MapEntry('7d', 'Last 7 Days'),
            MapEntry('month', 'This Month'),
            MapEntry('30d', 'Last 30 Days'),
            MapEntry('custom', 'Custom'),
          ];

          return SafeArea(
            top: false,
            child: SingleChildScrollView(
              padding: EdgeInsets.fromLTRB(22, 14, 22, 24 + bottomInset),
              child: Center(
                heightFactor: 1.0,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 480),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Center(
                        child: Container(
                          width: 36,
                          height: 4,
                          margin: const EdgeInsets.only(bottom: 16),
                          decoration: BoxDecoration(
                            color: border,
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                      ),
                      Text(
                        'Export Attendance (.xls)',
                        style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -0.4,
                          color: textDark,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Exports every faculty member across 3 Excel sheets: Faculty Summary, Shift Attendance Log, and Leaves.',
                        style: TextStyle(fontSize: 13, height: 1.4, color: textSub),
                      ),
                      const SizedBox(height: 18),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: presets.map((p) {
                          final active = preset == p.key;
                          return InkWell(
                            onTap: exporting ? null : () => applyPreset(p.key, setSheetState),
                            borderRadius: BorderRadius.circular(6),
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                              decoration: BoxDecoration(
                                color: active
                                    ? brandColor.withValues(alpha: isDark ? 0.18 : 0.10)
                                    : mutedBg,
                                borderRadius: BorderRadius.circular(6),
                                border: Border.all(
                                  color: active ? brandColor : border,
                                  width: active ? 1.4 : 1.0,
                                ),
                              ),
                              child: Text(
                                p.value,
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: active ? FontWeight.w700 : FontWeight.w600,
                                  color: active ? brandColor : textDark,
                                ),
                              ),
                            ),
                          );
                        }).toList(),
                      ),
                      const SizedBox(height: 16),
                      Row(
                        children: [
                          Expanded(
                            child: InkWell(
                              onTap: exporting
                                  ? null
                                  : () async {
                                      final picked = await showDatePicker(
                                        context: ctx,
                                        initialDate: fromDate.isAfter(today) ? today : fromDate,
                                        firstDate: DateTime(2025),
                                        lastDate: today,
                                      );
                                      if (picked != null) {
                                        setSheetState(() {
                                          preset = 'custom';
                                          fromDate = picked;
                                          if (toDate.isBefore(fromDate)) toDate = fromDate;
                                        });
                                      }
                                    },
                              borderRadius: BorderRadius.circular(6),
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                                decoration: BoxDecoration(
                                  color: mutedBg,
                                  borderRadius: BorderRadius.circular(6),
                                  border: Border.all(color: border),
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      'FROM',
                                      style: TextStyle(fontSize: 10, fontWeight: FontWeight.w700, letterSpacing: 0.7, color: textSub),
                                    ),
                                    const SizedBox(height: 3),
                                    Text(
                                      _formatDate(fromDate),
                                      style: TextStyle(
                                        fontSize: 13.5,
                                        fontWeight: FontWeight.w700,
                                        color: textDark,
                                        fontFeatures: const [FontFeature.tabularFigures()],
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: InkWell(
                              onTap: exporting
                                  ? null
                                  : () async {
                                      final picked = await showDatePicker(
                                        context: ctx,
                                        initialDate: toDate.isAfter(today) ? today : toDate,
                                        firstDate: fromDate,
                                        lastDate: today,
                                      );
                                      if (picked != null) {
                                        setSheetState(() {
                                          preset = 'custom';
                                          toDate = picked;
                                        });
                                      }
                                    },
                              borderRadius: BorderRadius.circular(6),
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                                decoration: BoxDecoration(
                                  color: mutedBg,
                                  borderRadius: BorderRadius.circular(6),
                                  border: Border.all(color: border),
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      'TO',
                                      style: TextStyle(fontSize: 10, fontWeight: FontWeight.w700, letterSpacing: 0.7, color: textSub),
                                    ),
                                    const SizedBox(height: 3),
                                    Text(
                                      _formatDate(toDate),
                                      style: TextStyle(
                                        fontSize: 13.5,
                                        fontWeight: FontWeight.w700,
                                        color: textDark,
                                        fontFeatures: const [FontFeature.tabularFigures()],
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                      if (errorMsg != null) ...[
                        const SizedBox(height: 12),
                        Text(
                          errorMsg!,
                          style: TextStyle(fontSize: 12.5, color: EditorialTokens.danger(isDark)),
                        ),
                      ],
                      const SizedBox(height: 20),
                      EditorialPrimaryButton(
                        label: exporting ? 'Preparing Workbook...' : 'Download Excel (.xls)',
                        icon: Icons.download_rounded,
                        isLoading: exporting,
                        isDark: isDark,
                        onPressed: exporting
                            ? null
                            : () async {
                                setSheetState(() {
                                  exporting = true;
                                  errorMsg = null;
                                });
                                try {
                                  final bundle = await _service.getExportReportBundle(
                                    fromDate: fromDate,
                                    toDate: toDate,
                                  );
                                  final res = await ExcelExportService.exportBundle(bundle);
                                  if (!ctx.mounted) return;
                                  Navigator.pop(ctx);
                                  if (mounted) {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      SnackBar(
                                        content: Text(res.message),
                                        backgroundColor: res.success ? brandColor : EditorialTokens.danger(isDark),
                                        behavior: SnackBarBehavior.floating,
                                      ),
                                    );
                                  }
                                } catch (e) {
                                  if (ctx.mounted) {
                                    setSheetState(() {
                                      exporting = false;
                                      errorMsg = 'Export failed: $e';
                                    });
                                  }
                                }
                              },
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  void _openClassOverrideDialog(ClassAttendanceRecord rec) {
    final isDark = widget.isDarkMode;
    final sheetBg = isDark ? AppColors.darkCard : AppColors.lightCard;
    final border = isDark ? AppColors.darkBorder : AppColors.lightBorder;
    final textDark = EditorialTokens.text(isDark);
    final textSub = EditorialTokens.subText(isDark);
    final brandColor = EditorialTokens.primary(isDark);
    String selectedCode = rec.status.code;
    final reasonCtrl = TextEditingController();

    const options = <MapEntry<String, String>>[
      MapEntry('P', 'Present (Verified)'),
      MapEntry('checked_in', 'Checked In (Marked)'),
      MapEntry('incomplete', 'Flagged (Legacy)'),
      MapEntry('L', 'Approved Leave'),
      MapEntry('A', 'Absent'),
    ];

    final currentLabel = options
        .firstWhere((o) => o.key == selectedCode, orElse: () => options.first)
        .value;
    String statusTitle = currentLabel;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: sheetBg,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(22))),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) {
          final bottomInset = MediaQuery.of(ctx).viewInsets.bottom;
          return SafeArea(
            top: false,
            child: SingleChildScrollView(
              padding: EdgeInsets.fromLTRB(20, 12, 20, 20 + bottomInset),
              child: Center(
                heightFactor: 1.0,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 480),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Center(
                        child: Container(
                          width: 36,
                          height: 4,
                          decoration: BoxDecoration(color: border, borderRadius: BorderRadius.circular(2)),
                        ),
                      ),
                      const SizedBox(height: 14),
                      Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Override Class Shift · ${rec.subjectName}',
                                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: textDark),
                                ),
                                Text(
                                  '${rec.scheduledStart} – ${rec.scheduledEnd}',
                                  style: TextStyle(fontSize: 12.5, color: textSub),
                                ),
                              ],
                            ),
                          ),
                          IconButton(
                            onPressed: () => Navigator.pop(ctx),
                            icon: Icon(Icons.close_rounded, color: textSub, size: 20),
                          ),
                        ],
                      ),
                      const SizedBox(height: 14),
                      _buildPickerField(
                        label: 'Shift Status',
                        valueText: statusTitle,
                        icon: Icons.fact_check_outlined,
                        isDark: isDark,
                        textDark: textDark,
                        textSub: textSub,
                        brandColor: brandColor,
                        onTap: () async {
                          final picked = await _showSelectionMenuSheet<String>(
                            title: 'Select Shift Status',
                            currentValue: selectedCode,
                            options: options
                                .map((o) => _PickerMenuOption<String>(value: o.key, label: o.value))
                                .toList(),
                          );
                          if (picked != null && ctx.mounted) {
                            setSheetState(() {
                              selectedCode = picked;
                              statusTitle = options.firstWhere((o) => o.key == picked, orElse: () => options.first).value;
                            });
                          }
                        },
                      ),
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: ['Verified on campus', 'Approved leave', 'Technical checkout issue', 'Unexcused absence']
                            .map((preset) => _buildSelectableTile(
                                  label: preset,
                                  selected: reasonCtrl.text == preset,
                                  accent: brandColor,
                                  isDark: isDark,
                                  onTap: () => setSheetState(() => reasonCtrl.text = preset),
                                ))
                            .toList(),
                      ),
                      const SizedBox(height: 10),
                      _buildField(
                        'Audit Reason',
                        'Enter mandatory reason...',
                        reasonCtrl,
                        isDark,
                        textDark,
                        textSub,
                        brandColor,
                        maxLines: 2,
                        textCapitalization: TextCapitalization.sentences,
                        textInputAction: TextInputAction.done,
                      ),
                      const SizedBox(height: 16),
                      SizedBox(
                        height: 48,
                        child: ElevatedButton(
                          onPressed: () async {
                            final reason = reasonCtrl.text.trim();
                            if (reason.isEmpty) {
                              _showSnack('Audit reason is required.', isError: true);
                              return;
                            }
                            Navigator.pop(ctx);
                            try {
                              await _service.adminOverrideClassAttendance(
                                timetableEntryId: rec.timetableEntryId,
                                teacherId: rec.teacherId,
                                date: rec.date,
                                newStatus: selectedCode,
                                reason: reason,
                              );
                              _loadDailyAttendance(_selectedDate);
                              _loadAuditLogs();
                              if (_selectedRecordTeacher?.id == rec.teacherId) {
                                _loadPersonalRecord(_selectedRecordTeacher!);
                              }
                              _showSnack('Class status updated and logged.');
                            } catch (e) {
                              _showSnack(e.toString(), isError: true);
                            }
                          },
                          style: ElevatedButton.styleFrom(
                            backgroundColor: brandColor,
                            foregroundColor: Colors.white,
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                          ),
                          child: const Text('Save Override', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // TAB 1: TIMETABLE
  // ---------------------------------------------------------------------------
  Widget _buildTimetableTab() {
    final isDark = widget.isDarkMode;
    final textDark = EditorialTokens.text(isDark);
    final textSub = EditorialTokens.subText(isDark);
    final textMuted = EditorialTokens.muted(isDark);
    final cardBg = EditorialTokens.surface(isDark);
    final cardBorder = EditorialTokens.border(isDark);
    final brandColor = EditorialTokens.primary(isDark);

    final filtered = _timetableFilterDay == 'All'
        ? _timetable
        : _timetable.where((t) => t.dayOfWeek.toLowerCase().contains(_timetableFilterDay.toLowerCase())).toList();

    return LayoutBuilder(
      builder: (context, constraints) {
        final w = constraints.maxWidth;
        final isWide = w >= 900;
        final isTablet = w >= 600 && w < 900;
        final hPadding = isWide
            ? EditorialTokens.desktopGutter
            : (isTablet ? 24.0 : (w < 360 ? 12.0 : EditorialTokens.mobileGutter));
        final contentMaxW = isWide ? 960.0 : (isTablet ? 680.0 : 540.0);
        const days = [
          'All',
          'Daily',
          'Monday - Thursday',
          'Friday & Saturday',
          'Monday',
          'Tuesday',
          'Wednesday',
          'Thursday',
          'Friday',
          'Saturday',
        ];

        return RefreshIndicator(
          color: brandColor,
          onRefresh: _loadTimetable,
          child: SingleChildScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: EdgeInsets.fromLTRB(hPadding, 8, hPadding, 28),
            child: Center(
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: contentMaxW),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    EditorialPageHeading(
                      title: 'Shifts',
                      subtitle: '${_timetable.length} assigned shifts · ${kDefaultClassRooms.join(", ")}',
                      isDark: isDark,
                      trailing: EditorialPrimaryButton(
                        label: 'Assign Shift',
                        icon: Icons.add_rounded,
                        isDark: isDark,
                        onPressed: _openAddTimetableDialog,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                      decoration: BoxDecoration(
                        color: cardBg,
                        borderRadius: BorderRadius.circular(EditorialTokens.cardRadius),
                        border: Border.all(color: cardBorder),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Wrap(
                            spacing: 8,
                            runSpacing: 6,
                            alignment: WrapAlignment.spaceBetween,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Text(
                                'Global Shift Windows',
                                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: textDark),
                              ),
                              EditorialTextAction(
                                label: 'Edit Global Times',
                                leadingIcon: Icons.tune_rounded,
                                onPressed: _openCustomizeShiftTimesSheet,
                                color: brandColor,
                                isDark: isDark,
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 8,
                            runSpacing: 6,
                            children: _shiftPresets.map((p) {
                              return Container(
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                decoration: BoxDecoration(
                                  color: isDark ? AppColors.darkCardMuted : AppColors.lightCardMuted,
                                  borderRadius: BorderRadius.circular(6),
                                  border: Border.all(color: cardBorder),
                                ),
                                child: Text(
                                  '${p.name} · ${p.startTime} – ${p.endTime}',
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: textDark,
                                    fontFeatures: const [FontFeature.tabularFigures()],
                                  ),
                                ),
                              );
                            }).toList(),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),
                    EditorialFilterTabs<String>(
                      selected: _timetableFilterDay,
                      onChanged: (d) => setState(() => _timetableFilterDay = d),
                      isDark: isDark,
                      options: days
                          .map((d) => EditorialFilterOption(d, TimetableEntry.formatShortDay(d)))
                          .toList(),
                    ),
                    const SizedBox(height: 14),
                    if (_isLoadingTimetable)
                      Center(child: Padding(padding: const EdgeInsets.all(36), child: CircularProgressIndicator(color: brandColor)))
                    else if (filtered.isEmpty)
                      EditorialEmptyState(
                        title: 'No shifts scheduled',
                        subtitle: 'Use Assign Shift to set Fajr, Asr, or Maghrib shifts.',
                        isDark: isDark,
                      )
                    else
                      Container(
                        decoration: BoxDecoration(
                          color: cardBg,
                          borderRadius: BorderRadius.circular(EditorialTokens.cardRadius),
                          border: Border.all(color: cardBorder),
                        ),
                        child: ListView.separated(
                          shrinkWrap: true,
                          physics: const NeverScrollableScrollPhysics(),
                          itemCount: filtered.length,
                          separatorBuilder: (_, _) => Divider(height: 1, color: cardBorder),
                          itemBuilder: (_, i) {
                            final entry = filtered[i];
                            final matchedStaff = _teachers.where((t) => t.id == entry.teacherId).firstOrNull;
                            final shiftLabel = StandardShiftSpec.matchName(entry.startTime, entry.endTime);
                            final eyebrowText = shiftLabel != null
                                ? '${shiftLabel.toUpperCase()} · ${entry.dayOfWeek.toUpperCase()}'
                                : entry.dayOfWeek.toUpperCase();
                            return Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(eyebrowText, style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: brandColor, letterSpacing: 0.4)),
                                        const SizedBox(height: 3),
                                        Wrap(
                                          crossAxisAlignment: WrapCrossAlignment.center,
                                          spacing: 8,
                                          runSpacing: 4,
                                          children: [
                                            Text(entry.subjectName, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: textDark)),
                                            EditorialRoleBadge(
                                              roleValue: (matchedStaff?.role ?? UserRole.teacher).value,
                                              isDark: isDark,
                                              compact: true,
                                            ),
                                          ],
                                        ),
                                        const SizedBox(height: 3),
                                        Text('${entry.teacherName} · ${entry.timeSlot} · ${entry.room}',
                                            style: TextStyle(fontSize: 12.5, color: textMuted)),
                                      ],
                                    ),
                                  ),
                                  EditorialTextAction(
                                    label: 'Edit',
                                    color: textSub,
                                    isDark: isDark,
                                    onPressed: () => _openAddTimetableDialog(editEntry: entry),
                                  ),
                                  IconButton(
                                    icon: Icon(Icons.delete_outline_rounded, size: 18, color: EditorialTokens.danger(isDark)),
                                    tooltip: 'Delete slot',
                                    onPressed: () => _deleteTimetableDialog(entry),
                                  ),
                                ],
                              ),
                            );
                          },
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  // ---------------------------------------------------------------------------
  // TAB 2: SUBJECTS
  // ---------------------------------------------------------------------------
  Widget _buildSubjectsTab() {
    final isDark = widget.isDarkMode;
    final textDark = EditorialTokens.text(isDark);
    final textSub = EditorialTokens.subText(isDark);
    final textMuted = EditorialTokens.muted(isDark);
    final cardBg = EditorialTokens.surface(isDark);
    final cardBorder = EditorialTokens.border(isDark);
    final brandColor = EditorialTokens.primary(isDark);

    return LayoutBuilder(
      builder: (context, constraints) {
        final w = constraints.maxWidth;
        final isWide = w >= 900;
        final isTablet = w >= 600 && w < 900;
        final hPadding = isWide
            ? EditorialTokens.desktopGutter
            : (isTablet ? 24.0 : (w < 360 ? 12.0 : EditorialTokens.mobileGutter));
        final contentMaxW = isWide ? 960.0 : (isTablet ? 680.0 : 540.0);

        return RefreshIndicator(
          color: brandColor,
          onRefresh: _loadSubjects,
          child: SingleChildScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: EdgeInsets.fromLTRB(hPadding, 8, hPadding, 28),
            child: Center(
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: contentMaxW),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    EditorialPageHeading(
                      title: 'Subjects',
                      subtitle: '${_subjects.length} active modules',
                      isDark: isDark,
                      trailing: EditorialPrimaryButton(
                        label: 'Add',
                        icon: Icons.add_rounded,
                        isDark: isDark,
                        onPressed: _openAddSubjectDialog,
                      ),
                    ),
                    const SizedBox(height: 16),
                    if (_isLoadingSubjects)
                      Center(child: Padding(padding: const EdgeInsets.all(36), child: CircularProgressIndicator(color: brandColor)))
                    else if (_subjects.isEmpty)
                      EditorialEmptyState(title: 'No subjects yet', isDark: isDark)
                    else
                      Container(
                        decoration: BoxDecoration(
                          color: cardBg,
                          borderRadius: BorderRadius.circular(EditorialTokens.cardRadius),
                          border: Border.all(color: cardBorder),
                        ),
                        child: ListView.separated(
                          shrinkWrap: true,
                          physics: const NeverScrollableScrollPhysics(),
                          itemCount: _subjects.length,
                          separatorBuilder: (_, _) => Divider(height: 1, color: cardBorder),
                          itemBuilder: (_, idx) {
                            final sub = _subjects[idx];
                            return Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        if (sub.code != null && sub.code!.isNotEmpty)
                                          Text(sub.code!.toUpperCase(), style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: brandColor)),
                                        Text(sub.name, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: textDark)),
                                        if (sub.department != null && sub.department!.isNotEmpty)
                                          Text(sub.department!, style: TextStyle(fontSize: 12.5, color: textMuted)),
                                      ],
                                    ),
                                  ),
                                  EditorialTextAction(
                                    label: 'Edit',
                                    color: textSub,
                                    isDark: isDark,
                                    onPressed: () => _openAddSubjectDialog(editSubject: sub),
                                  ),
                                  IconButton(
                                    icon: Icon(Icons.delete_outline_rounded, size: 18, color: EditorialTokens.danger(isDark)),
                                    tooltip: 'Delete subject',
                                    onPressed: () => _confirmDeleteSubject(sub),
                                  ),
                                ],
                              ),
                            );
                          },
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  // ---------------------------------------------------------------------------
  // TAB 3: FACULTY DIRECTORY
  // ---------------------------------------------------------------------------
  Widget _buildTeachersTab() {
    final isDark = widget.isDarkMode;
    final textDark = EditorialTokens.text(isDark);
    final textSub = EditorialTokens.subText(isDark);
    final textMuted = EditorialTokens.muted(isDark);
    final cardBg = EditorialTokens.surface(isDark);
    final cardBorder = EditorialTokens.border(isDark);
    final brandColor = EditorialTokens.primary(isDark);

    final q = _teacherSearch.trim().toLowerCase();
    final roleFiltered = _teacherRoleFilter == 'Managers'
        ? _teachers.where((t) => t.role == UserRole.manager).toList()
        : (_teacherRoleFilter == 'Teachers'
            ? _teachers.where((t) => t.role == UserRole.teacher).toList()
            : _teachers);
    final filtered = q.isEmpty
        ? roleFiltered
        : roleFiltered
            .where((t) =>
                t.fullName.toLowerCase().contains(q) ||
                (t.issuedId ?? '').toLowerCase().contains(q) ||
                (t.department ?? '').toLowerCase().contains(q))
            .toList();
    final teacherCount = _teachers.where((t) => t.role == UserRole.teacher).length;
    final managerCount = _teachers.where((t) => t.role == UserRole.manager).length;

    return LayoutBuilder(
      builder: (context, constraints) {
        final w = constraints.maxWidth;
        final isWide = w >= 900;
        final isTablet = w >= 600 && w < 900;
        final hPadding = isWide
            ? EditorialTokens.desktopGutter
            : (isTablet ? 24.0 : (w < 360 ? 12.0 : EditorialTokens.mobileGutter));
        final contentMaxW = isWide ? 960.0 : (isTablet ? 680.0 : 540.0);

        return RefreshIndicator(
          color: brandColor,
          onRefresh: _loadTeachers,
          child: SingleChildScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: EdgeInsets.fromLTRB(hPadding, 8, hPadding, 28),
            child: Center(
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: contentMaxW),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    EditorialPageHeading(
                      title: 'Staff',
                      subtitle: '${_teachers.length} registered members',
                      isDark: isDark,
                      trailing: EditorialPrimaryButton(
                        label: 'Add Staff',
                        icon: Icons.person_add_outlined,
                        isDark: isDark,
                        onPressed: _openAddTeacherDialog,
                      ),
                    ),
                    const SizedBox(height: 12),
                    EditorialFilterTabs<String>(
                      selected: _teacherRoleFilter,
                      onChanged: (v) => setState(() => _teacherRoleFilter = v),
                      isDark: isDark,
                      options: [
                        EditorialFilterOption('All', 'All (${_teachers.length})'),
                        EditorialFilterOption('Teachers', 'Teachers ($teacherCount)'),
                        EditorialFilterOption('Managers', 'Managers ($managerCount)'),
                      ],
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      onChanged: (v) => setState(() => _teacherSearch = v),
                      style: TextStyle(fontSize: 13.5, color: textDark),
                      decoration: InputDecoration(
                        hintText: 'Search name, ID, or department...',
                        hintStyle: TextStyle(fontSize: 13, color: textMuted),
                        prefixIcon: Icon(Icons.search_rounded, size: 18, color: textMuted),
                        filled: true,
                        fillColor: cardBg,
                        isDense: true,
                        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(6), borderSide: BorderSide(color: cardBorder)),
                        enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(6), borderSide: BorderSide(color: cardBorder)),
                        focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(6), borderSide: BorderSide(color: brandColor, width: 1.5)),
                      ),
                    ),
                    const SizedBox(height: 14),
                    if (_isLoadingTeachers)
                      Center(child: Padding(padding: const EdgeInsets.all(36), child: CircularProgressIndicator(color: brandColor)))
                    else if (filtered.isEmpty)
                      EditorialEmptyState(title: 'No staff members found', isDark: isDark)
                    else
                      Container(
                        decoration: BoxDecoration(
                          color: cardBg,
                          borderRadius: BorderRadius.circular(EditorialTokens.cardRadius),
                          border: Border.all(color: cardBorder),
                        ),
                        child: ListView.separated(
                          shrinkWrap: true,
                          physics: const NeverScrollableScrollPhysics(),
                          itemCount: filtered.length,
                          separatorBuilder: (_, _) => Divider(height: 1, color: cardBorder),
                          itemBuilder: (_, idx) {
                            final t = filtered[idx];
                            final subjectsSummary = t.assignedClasses.isEmpty
                                ? 'No subjects assigned'
                                : t.assignedClasses.join(', ');

                            return Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            Wrap(
                                              crossAxisAlignment: WrapCrossAlignment.center,
                                              spacing: 8,
                                              runSpacing: 4,
                                              children: [
                                                Text(t.fullName, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: textDark)),
                                                EditorialRoleBadge(
                                                  roleValue: t.role.value,
                                                  isDark: isDark,
                                                  compact: true,
                                                ),
                                              ],
                                            ),
                                            const SizedBox(height: 2),
                                            Text(
                                              '${t.issuedId ?? "T-XXXX"} · ${t.department ?? "Faculty"}',
                                              style: TextStyle(fontSize: 12.5, color: textMuted),
                                            ),
                                          ],
                                        ),
                                      ),
                                      IconButton(
                                        icon: Icon(Icons.key_rounded, size: 17, color: AppColors.goldAccent),
                                        tooltip: 'Reset Password',
                                        onPressed: () => _openResetPasswordDialog(t),
                                      ),
                                      IconButton(
                                        icon: Icon(Icons.edit_outlined, size: 17, color: textSub),
                                        tooltip: 'Edit',
                                        onPressed: () => _openAddTeacherDialog(editTeacher: t),
                                      ),
                                      IconButton(
                                        icon: Icon(Icons.delete_outline_rounded, size: 17, color: EditorialTokens.danger(isDark)),
                                        tooltip: 'Delete',
                                        onPressed: () => _confirmDeleteTeacher(t),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    subjectsSummary,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(fontSize: 12, color: textSub),
                                  ),
                                  const SizedBox(height: 6),
                                  Wrap(
                                    spacing: 10,
                                    children: [
                                      EditorialTextAction(
                                        label: 'View record',
                                        onPressed: () => _openPersonalRecord(t),
                                        color: brandColor,
                                        isDark: isDark,
                                      ),
                                      EditorialTextAction(
                                        label: 'Subjects',
                                        onPressed: () => _openAssignClassesDialog(t),
                                        color: textSub,
                                        isDark: isDark,
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            );
                          },
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  // ---------------------------------------------------------------------------
  // TAB 4: PERSONAL RECORDS
  // ---------------------------------------------------------------------------
  Widget _buildPersonalRecordsTab() {
    final isDark = widget.isDarkMode;
    final textDark = EditorialTokens.text(isDark);
    final textSub = EditorialTokens.subText(isDark);
    final textMuted = EditorialTokens.muted(isDark);
    final cardBg = EditorialTokens.surface(isDark);
    final cardBorder = EditorialTokens.border(isDark);
    final brandColor = EditorialTokens.primary(isDark);
    final warningColor = EditorialTokens.warning(isDark);
    final dangerColor = EditorialTokens.danger(isDark);

    final selected = _selectedRecordTeacher ?? (_teachers.isNotEmpty ? _teachers.first : null);
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final cutoff = today.subtract(Duration(days: _recordWindowDays - 1));
    final windowedHistory = _recordHistory.where((r) {
      final d = DateTime(r.date.year, r.date.month, r.date.day);
      return !d.isBefore(cutoff) && !d.isAfter(today);
    }).toList();

    final windowedClasses = _recordClassHistory.where((c) {
      final d = DateTime(c.date.year, c.date.month, c.date.day);
      return !d.isBefore(cutoff) && !d.isAfter(today);
    }).toList();
    final Map<String, List<ClassAttendanceRecord>> shiftsByDate = {};
    for (final c in windowedClasses) {
      final key = '${c.date.year}-${c.date.month}-${c.date.day}';
      shiftsByDate.putIfAbsent(key, () => []).add(c);
    }

    final flaggedShiftsCount = windowedClasses.where((c) => c.isFlaggedShift).length;
    final presentTotal = windowedHistory.where((r) => r.status == AttendanceStatus.present).length;
    final leaveTotal = windowedHistory.where((r) => r.status == AttendanceStatus.leave).length;
    final absentTotal = windowedHistory.where((r) => r.status == AttendanceStatus.absent).length;
    final recordedTotal = windowedHistory.length;

    // Exact integer shift counts across all scheduled slots in the selected window
    final teacherTimetable = selected != null
        ? _timetable.where((t) => t.teacherId == selected.id).toList()
        : const <TimetableEntry>[];
    int totalShiftSlots = 0;
    int presentShiftSlots = 0;
    int leaveShiftSlots = 0;
    int absentShiftSlots = 0;
    for (final dayRec in windowedHistory) {
      final dayKey = '${dayRec.date.year}-${dayRec.date.month}-${dayRec.date.day}';
      final dayCls = shiftsByDate[dayKey] ?? const <ClassAttendanceRecord>[];
      final scheduledIds = teacherTimetable
          .where((t) => NotificationService.parseWeekdays(t.dayOfWeek).contains(dayRec.date.weekday))
          .map((t) => t.id)
          .toSet();
      final byEntry = {
        for (final c in dayCls) (c.timetableEntryId.isNotEmpty ? c.timetableEntryId : c.id): c
      };
      final keys = <String>{...scheduledIds, ...byEntry.keys};
      for (final k in keys) {
        totalShiftSlots++;
        final c = byEntry[k];
        if ((c != null && (c.isPresent || (c.isCheckedIn && !c.isFlaggedShift))) ||
            (c == null && dayRec.isLockedByAdmin && dayRec.status == AttendanceStatus.present)) {
          presentShiftSlots++;
        } else if ((c != null && c.isLeaveApproved) ||
            dayRec.status == AttendanceStatus.leave) {
          leaveShiftSlots++;
        } else {
          absentShiftSlots++;
        }
      }
    }
    final bool useShiftCounts = totalShiftSlots > 0;
    final int metricPresent = useShiftCounts ? presentShiftSlots : presentTotal;
    final int metricLeave = useShiftCounts ? leaveShiftSlots : leaveTotal;
    final int metricAbsent = useShiftCounts ? absentShiftSlots : absentTotal;
    final int metricTotal = useShiftCounts ? totalShiftSlots : recordedTotal;
    final ratePct = metricTotal > 0 ? ((metricPresent / metricTotal) * 100).round() : 0;

    final filtered = windowedHistory.where((r) {
      if (_recordFilter == 'Leaves') return r.status == AttendanceStatus.leave;
      if (_recordFilter == 'Pending') return r.isLeavePending;
      if (_recordFilter == 'Present') return r.status == AttendanceStatus.present;
      if (_recordFilter == 'Absent') return r.status == AttendanceStatus.absent;
      if (_recordFilter == 'Flagged') {
        final key = '${r.date.year}-${r.date.month}-${r.date.day}';
        return (shiftsByDate[key] ?? const []).any((c) => c.isFlaggedShift);
      }
      return true;
    }).toList();

    return LayoutBuilder(
      builder: (context, constraints) {
        final w = constraints.maxWidth;
        final isWide = w >= 900;
        final isTablet = w >= 600 && w < 900;
        final hPadding = isWide
            ? EditorialTokens.desktopGutter
            : (isTablet ? 24.0 : (w < 360 ? 12.0 : EditorialTokens.mobileGutter));
        final contentMaxW = isWide ? 960.0 : (isTablet ? 680.0 : 540.0);

        return RefreshIndicator(
          color: brandColor,
          onRefresh: () async {
            if (selected != null) await _loadPersonalRecord(selected);
          },
          child: SingleChildScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: EdgeInsets.fromLTRB(hPadding, 8, hPadding, 28),
            child: Center(
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: contentMaxW),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    EditorialPageHeading(
                      title: 'Records',
                      subtitle: '$ratePct% attendance over $_recordWindowDays days',
                      isDark: isDark,
                      trailing: EditorialPrimaryButton(
                        label: 'Export XLS',
                        icon: Icons.download_rounded,
                        isDark: isDark,
                        onPressed: _openExportExcelSheet,
                      ),
                    ),
                    const SizedBox(height: 14),
                    if (_teachers.isEmpty)
                      EditorialEmptyState(title: 'No staff members registered', isDark: isDark)
                    else ...[
                      _buildPickerField(
                        label: 'Staff Member',
                        valueText: selected != null
                            ? '${selected.role == UserRole.manager ? "M" : "T"} · ${selected.fullName}'
                            : 'Select staff member',
                        subtitleText: selected != null
                            ? '${selected.issuedId ?? "Staff"} · ${selected.department ?? "Academic"}'
                            : null,
                        icon: Icons.person_search_outlined,
                        isDark: isDark,
                        textDark: textDark,
                        textSub: textSub,
                        brandColor: brandColor,
                        onTap: () async {
                          final picked = await _showSelectionMenuSheet<String>(
                            title: 'Select Staff',
                            searchHint: 'Search name, ID, or badge...',
                            enableSearch: true,
                            currentValue: selected?.id,
                            options: _teachers
                                .map((t) => _PickerMenuOption<String>(
                                      value: t.id,
                                      label: t.fullName,
                                      subtitle: '${t.role.label} · ${t.issuedId ?? "Staff"} · ${t.department ?? "Academic"}',
                                    ))
                                .toList(),
                          );
                          if (picked != null) {
                            _loadPersonalRecord(_teachers.firstWhere((t) => t.id == picked));
                          }
                        },
                      ),
                      const SizedBox(height: 14),
                      if (selected != null) ...[
                        EditorialSummaryMetric(
                          isDark: isDark,
                          items: [
                            EditorialMetricItem(
                              label: 'Present',
                              value: '$metricPresent',
                              valueColor: brandColor,
                            ),
                            EditorialMetricItem(
                              label: 'Leave',
                              value: '$metricLeave',
                              valueColor: metricLeave > 0 ? warningColor : textDark,
                            ),
                            EditorialMetricItem(
                              label: 'Flagged',
                              value: '$flaggedShiftsCount',
                              valueColor: flaggedShiftsCount > 0 ? warningColor : textDark,
                            ),
                            EditorialMetricItem(
                              label: 'Absent',
                              value: '$metricAbsent',
                              valueColor: metricAbsent > 0 ? dangerColor : textDark,
                            ),
                            EditorialMetricItem(label: 'Rate', value: '$ratePct%', valueColor: textDark),
                          ],
                        ),
                        const SizedBox(height: 14),
                        AttendanceAnalyticsPanel(
                          records: _recordHistory,
                          windowDays: _recordWindowDays,
                          onWindowChanged: (days) => setState(() => _recordWindowDays = days),
                          isDarkMode: isDark,
                          onTapRecordAction: _openOverrideDialog,
                        ),
                        const SizedBox(height: 16),
                        EditorialFilterTabs<String>(
                          selected: _recordFilter,
                          onChanged: (v) => setState(() => _recordFilter = v),
                          isDark: isDark,
                          options: [
                            EditorialFilterOption('All', 'All ($recordedTotal)'),
                            EditorialFilterOption('Present', 'Present ($presentTotal)'),
                            if (flaggedShiftsCount > 0)
                              EditorialFilterOption('Flagged', 'Flagged ($flaggedShiftsCount)'),
                            EditorialFilterOption('Leaves', 'Leave ($leaveTotal)'),
                            EditorialFilterOption('Absent', 'Absent ($absentTotal)'),
                          ],
                        ),
                        const SizedBox(height: 12),
                        if (_isLoadingPersonalRecord)
                          Center(child: Padding(padding: const EdgeInsets.all(36), child: CircularProgressIndicator(color: brandColor)))
                        else if (filtered.isEmpty)
                          EditorialEmptyState(title: 'No matching records', isDark: isDark)
                        else
                          Container(
                            decoration: BoxDecoration(
                              color: cardBg,
                              borderRadius: BorderRadius.circular(EditorialTokens.cardRadius),
                              border: Border.all(color: cardBorder),
                            ),
                            child: ListView.separated(
                              shrinkWrap: true,
                              physics: const NeverScrollableScrollPhysics(),
                              itemCount: filtered.length,
                              separatorBuilder: (_, _) => Divider(height: 1, color: cardBorder),
                              itemBuilder: (_, idx) {
                                final rec = filtered[idx];
                                final isPending = rec.isLeavePending;
                                final sc = isPending
                                    ? warningColor
                                    : AppColors.statusColor(rec.status.code, isDark);
                                final statusLabel = isPending
                                    ? 'Pending approval'
                                    : (rec.shiftFractionLabel != null
                                        ? '${rec.status.label} · ${rec.shiftFractionLabel}'
                                        : rec.status.label);
                                final hasValidClock = rec.status == AttendanceStatus.present &&
                                    rec.checkInTime != null &&
                                    CampusTime.isPlausibleOverrideClock(
                                      rec.checkInTime!,
                                      isAdminOverride: rec.isLockedByAdmin,
                                    );
                                final detail = hasValidClock
                                    ? 'In ${_formatTime(rec.checkInTime!)}'
                                    : (rec.leaveReason ?? rec.overrideReasonText);
                                final dayKey = '${rec.date.year}-${rec.date.month}-${rec.date.day}';
                                final dayShifts = shiftsByDate[dayKey] ?? const <ClassAttendanceRecord>[];

                                return Padding(
                                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        children: [
                                          Expanded(
                                            child: Column(
                                              crossAxisAlignment: CrossAxisAlignment.start,
                                              children: [
                                                Text(_formatDate(rec.date), style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: textDark)),
                                                const SizedBox(height: 3),
                                                Row(
                                                  children: [
                                                    EditorialStatusText(
                                                      label: statusLabel,
                                                      color: sc,
                                                      locked: rec.isLockedByAdmin,
                                                    ),
                                                    if (detail != null) ...[
                                                      Text(' · ', style: TextStyle(fontSize: 12, color: textMuted)),
                                                      Flexible(
                                                        child: Text(
                                                          detail,
                                                          maxLines: 1,
                                                          overflow: TextOverflow.ellipsis,
                                                          style: TextStyle(fontSize: 12, color: textMuted),
                                                        ),
                                                      ),
                                                    ],
                                                  ],
                                                ),
                                              ],
                                            ),
                                          ),
                                          if (isPending) ...[
                                            EditorialTextAction(
                                              label: 'Approve',
                                              onPressed: () => _handleReviewLeave(rec, true),
                                              color: brandColor,
                                              isDark: isDark,
                                            ),
                                          ],
                                          EditorialTextAction(
                                            label: 'Edit',
                                            onPressed: () => _openOverrideDialog(rec),
                                            color: textSub,
                                            isDark: isDark,
                                          ),
                                        ],
                                      ),
                                      if (dayShifts.isNotEmpty) ...[
                                        const SizedBox(height: 8),
                                        ...dayShifts.map((cls) {
                                          final validIn = cls.checkInTime != null &&
                                              CampusTime.isPlausibleOverrideClock(
                                                cls.checkInTime!,
                                                isAdminOverride: cls.isAdminOverride,
                                              );
                                          final validOut = cls.checkOutTime != null &&
                                              CampusTime.isPlausibleOverrideClock(
                                                cls.checkOutTime!,
                                                isAdminOverride: cls.isAdminOverride,
                                              );
                                          final inStr = validIn ? _formatTime(cls.checkInTime!) : (cls.isAdminOverride && cls.isPresent ? 'Admin' : '--');
                                          final outStr = validOut
                                              ? _formatTime(cls.checkOutTime!)
                                              : (cls.isFlaggedShift ? 'Missing' : '--');
                                          final clsColor = cls.hasActiveLeave
                                              ? warningColor
                                              : cls.status.color(isDark);
                                          final clsLabel = cls.isFlaggedShift
                                              ? 'Flagged'
                                              : (cls.isLeavePending
                                                  ? 'Leave Pending'
                                                  : (cls.isLeaveApproved
                                                      ? 'On Leave'
                                                      : (cls.arrivalStatus == ClassArrivalStatus.late && cls.isPresent
                                                          ? 'Present · Late'
                                                          : cls.status.label)));
                                          final clsLine = cls.hasActiveLeave
                                              ? '${cls.subjectName} · ${cls.leaveReason ?? clsLabel}'
                                              : '${cls.subjectName} · In $inStr · Out $outStr';
                                          return Padding(
                                            padding: const EdgeInsets.only(top: 6),
                                            child: Wrap(
                                              spacing: 8,
                                              runSpacing: 4,
                                              crossAxisAlignment: WrapCrossAlignment.center,
                                              alignment: WrapAlignment.spaceBetween,
                                              children: [
                                                Text(
                                                  clsLine,
                                                  style: TextStyle(
                                                    fontSize: 12.5,
                                                    color: textSub,
                                                    fontFeatures: const [FontFeature.tabularFigures()],
                                                  ),
                                                ),
                                                Row(
                                                  mainAxisSize: MainAxisSize.min,
                                                  children: [
                                                    Text(
                                                      clsLabel,
                                                      style: TextStyle(
                                                        fontSize: 11.5,
                                                        fontWeight: FontWeight.w700,
                                                        color: clsColor,
                                                      ),
                                                    ),
                                                    if (cls.isLeavePending) ...[
                                                      const SizedBox(width: 8),
                                                      EditorialTextAction(
                                                        label: 'Approve',
                                                        onPressed: () => _handleReviewShiftLeave(cls, true),
                                                        color: brandColor,
                                                        isDark: isDark,
                                                      ),
                                                    ],
                                                  ],
                                                ),
                                              ],
                                            ),
                                          );
                                        }),
                                      ],
                                    ],
                                  ),
                                );
                              },
                            ),
                          ),
                      ],
                    ],
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  // ---------------------------------------------------------------------------
  // TAB 5: GEOFENCE
  // ---------------------------------------------------------------------------
  Widget _buildGeofenceTab() {
    final isDark = widget.isDarkMode;
    final textDark = EditorialTokens.text(isDark);
    final textSub = EditorialTokens.subText(isDark);
    final cardBg = EditorialTokens.surface(isDark);
    final cardBorder = EditorialTokens.border(isDark);
    final brandColor = EditorialTokens.primary(isDark);

    return LayoutBuilder(
      builder: (context, constraints) {
        final w = constraints.maxWidth;
        final isWide = w >= 900;
        final isTablet = w >= 600 && w < 900;
        final hPadding = isWide
            ? EditorialTokens.desktopGutter
            : (isTablet ? 24.0 : (w < 360 ? 12.0 : EditorialTokens.mobileGutter));
        final contentMaxW = isWide ? 720.0 : (isTablet ? 640.0 : 540.0);
        final stackCoords = w < 380;

        return RefreshIndicator(
          color: brandColor,
          onRefresh: _loadCampus,
          child: SingleChildScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: EdgeInsets.fromLTRB(hPadding, 8, hPadding, 28),
            child: Center(
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: contentMaxW),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    EditorialPageHeading(
                      title: 'Geofence',
                      subtitle: 'Active radius: ${(_campus?.radiusMeters ?? 100.0).toStringAsFixed(0)}m',
                      isDark: isDark,
                    ),
                    const SizedBox(height: 16),
                    Container(
                      padding: const EdgeInsets.all(18),
                      decoration: BoxDecoration(
                        color: cardBg,
                        borderRadius: BorderRadius.circular(EditorialTokens.cardRadius),
                        border: Border.all(color: cardBorder),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          _buildField(
                            'Campus Name',
                            'ICDL Main Campus',
                            _nameController,
                            isDark,
                            textDark,
                            textSub,
                            brandColor,
                            textCapitalization: TextCapitalization.words,
                            textInputAction: TextInputAction.next,
                          ),
                          const SizedBox(height: 12),
                          _buildField(
                            'Address',
                            'Campus grounds',
                            _addressController,
                            isDark,
                            textDark,
                            textSub,
                            brandColor,
                            textCapitalization: TextCapitalization.words,
                            textInputAction: TextInputAction.next,
                          ),
                          const SizedBox(height: 12),
                          if (stackCoords) ...[
                            _buildField(
                              'Latitude',
                              '0.000000',
                              _latController,
                              isDark,
                              textDark,
                              textSub,
                              brandColor,
                              keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true),
                              textInputAction: TextInputAction.next,
                            ),
                            const SizedBox(height: 12),
                            _buildField(
                              'Longitude',
                              '0.000000',
                              _lngController,
                              isDark,
                              textDark,
                              textSub,
                              brandColor,
                              keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true),
                              textInputAction: TextInputAction.next,
                            ),
                          ] else
                            Row(
                              children: [
                                Expanded(
                                  child: _buildField(
                                    'Latitude',
                                    '0.000000',
                                    _latController,
                                    isDark,
                                    textDark,
                                    textSub,
                                    brandColor,
                                    keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true),
                                    textInputAction: TextInputAction.next,
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: _buildField(
                                    'Longitude',
                                    '0.000000',
                                    _lngController,
                                    isDark,
                                    textDark,
                                    textSub,
                                    brandColor,
                                    keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true),
                                    textInputAction: TextInputAction.next,
                                  ),
                                ),
                              ],
                            ),
                          const SizedBox(height: 12),
                          _buildField(
                            'Radius (m)',
                            '100',
                            _radiusController,
                            isDark,
                            textDark,
                            textSub,
                            brandColor,
                            keyboardType: TextInputType.number,
                            textInputAction: TextInputAction.done,
                          ),
                          const SizedBox(height: 10),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: ['30', '50', '100', '150'].map((r) {
                              final sel = _radiusController.text.trim() == r;
                              return _buildSelectableTile(
                                label: '${r}m',
                                selected: sel,
                                accent: brandColor,
                                isDark: isDark,
                                onTap: () => setState(() => _radiusController.text = r),
                              );
                            }).toList(),
                          ),
                          const SizedBox(height: 18),
                          EditorialPrimaryButton(
                            label: 'Save Geofence',
                            icon: Icons.save_outlined,
                            isLoading: _isSavingCampus,
                            isDark: isDark,
                            onPressed: _isSavingCampus ? null : _saveGeofence,
                          ),
                          const SizedBox(height: 10),
                          EditorialSecondaryButton(
                            label: _isLocating ? (_locatingStatusText ?? 'Locating...') : 'Detect Current Location',
                            icon: Icons.my_location_rounded,
                            foregroundColor: brandColor,
                            isDark: isDark,
                            onPressed: _isLocating ? null : _useCurrentLocation,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  // ---------------------------------------------------------------------------
  // TAB 6: AUDIT TRAIL
  // ---------------------------------------------------------------------------
  Widget _buildAuditTab() {
    final isDark = widget.isDarkMode;
    final textDark = EditorialTokens.text(isDark);
    final textMuted = EditorialTokens.muted(isDark);
    final cardBg = EditorialTokens.surface(isDark);
    final cardBorder = EditorialTokens.border(isDark);
    final brandColor = EditorialTokens.primary(isDark);

    return LayoutBuilder(
      builder: (context, constraints) {
        final w = constraints.maxWidth;
        final isWide = w >= 900;
        final isTablet = w >= 600 && w < 900;
        final hPadding = isWide
            ? EditorialTokens.desktopGutter
            : (isTablet ? 24.0 : (w < 360 ? 12.0 : EditorialTokens.mobileGutter));
        final contentMaxW = isWide ? 960.0 : (isTablet ? 680.0 : 540.0);

        return RefreshIndicator(
          color: brandColor,
          onRefresh: _loadAuditLogs,
          child: SingleChildScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: EdgeInsets.fromLTRB(hPadding, 8, hPadding, 28),
            child: Center(
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: contentMaxW),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    EditorialPageHeading(
                      title: 'Audit Log',
                      subtitle: '${_auditLogs.length} administrative overrides & leave reviews',
                      isDark: isDark,
                    ),
                    const SizedBox(height: 16),
                    if (_isLoadingAudit)
                      Center(child: Padding(padding: const EdgeInsets.all(36), child: CircularProgressIndicator(color: brandColor)))
                    else if (_auditLogs.isEmpty)
                      EditorialEmptyState(title: 'No audit events recorded yet', isDark: isDark)
                    else
                      Container(
                        decoration: BoxDecoration(
                          color: cardBg,
                          borderRadius: BorderRadius.circular(EditorialTokens.cardRadius),
                          border: Border.all(color: cardBorder),
                        ),
                        child: ListView.separated(
                          shrinkWrap: true,
                          physics: const NeverScrollableScrollPhysics(),
                          itemCount: _auditLogs.length,
                          separatorBuilder: (_, _) => Divider(height: 1, color: cardBorder),
                          itemBuilder: (_, idx) {
                            final log = _auditLogs[idx];
                            final oldCol = AppColors.statusColor(log.oldStatus.code, isDark);
                            final newCol = AppColors.statusColor(log.newStatus.code, isDark);
                            return Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Expanded(
                                        child: Text(
                                          log.teacherName,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700, color: textDark),
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      Text(_formatDateTime(log.createdAt), style: TextStyle(fontSize: 11.5, color: textMuted)),
                                    ],
                                  ),
                                  const SizedBox(height: 4),
                                  Row(
                                    children: [
                                      EditorialStatusText(label: log.oldStatus.label, color: oldCol),
                                      Padding(
                                        padding: const EdgeInsets.symmetric(horizontal: 8),
                                        child: Icon(Icons.arrow_forward_rounded, size: 13, color: textMuted),
                                      ),
                                      EditorialStatusText(label: log.newStatus.label, color: newCol),
                                    ],
                                  ),
                                  const SizedBox(height: 4),
                                  Text(log.reason, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500, color: textDark)),
                                  Text('By ${log.changedByName}', style: TextStyle(fontSize: 11.5, color: textMuted)),
                                ],
                              ),
                            );
                          },
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  // ---------------------------------------------------------------------------
  // SHARED UI HELPERS
  // ---------------------------------------------------------------------------
  Widget _buildSelectableTile({
    required String label,
    required bool selected,
    required Color accent,
    required bool isDark,
    required VoidCallback onTap,
  }) {
    final border = EditorialTokens.border(isDark);
    final surface = EditorialTokens.surface(isDark);
    final text = EditorialTokens.text(isDark);

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(EditorialTokens.controlRadius),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: selected ? accent.withValues(alpha: isDark ? 0.18 : 0.10) : surface,
          borderRadius: BorderRadius.circular(EditorialTokens.controlRadius),
          border: Border.all(color: selected ? accent : border, width: selected ? 1.5 : 1),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            color: selected ? accent : text,
          ),
        ),
      ),
    );
  }

  void _showNotificationsSheet() {
    _notifications.markAllRead();
    _notifications.hasPermission().then((granted) {
      if (mounted) setState(() => _hasNotificationPermission = granted);
    });

    final isDark = widget.isDarkMode;
    final sheetBg = isDark ? AppColors.darkCard : AppColors.lightCard;
    final textDark = isDark ? AppColors.darkTextPrimary : AppColors.lightTextPrimary;
    final textSub = isDark ? AppColors.darkTextSecondary : AppColors.lightTextSecondary;
    final border = isDark ? AppColors.darkBorder : AppColors.lightBorder;
    final brand = EditorialTokens.primary(isDark);

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      barrierColor: Colors.black.withValues(alpha: 0.45),
      backgroundColor: sheetBg,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(10)),
      ),
      builder: (ctx) {
        final maxSheetHeight = MediaQuery.of(ctx).size.height * 0.72;
        return SafeArea(
          top: false,
          child: Center(
            heightFactor: 1.0,
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: 520, maxHeight: maxSheetHeight),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const SizedBox(height: 10),
                  Center(
                    heightFactor: 1.0,
                    child: Container(
                      width: 36,
                      height: 4,
                      decoration: BoxDecoration(
                        color: border,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(8, 8, 12, 8),
                    child: Row(
                      children: [
                        IconButton(
                          icon: Icon(Icons.arrow_back_rounded, color: textDark, size: 22),
                          tooltip: 'Back',
                          style: IconButton.styleFrom(
                            minimumSize: const Size(40, 40),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
                          ),
                          onPressed: () => Navigator.pop(ctx),
                        ),
                        const SizedBox(width: 2),
                        Icon(Icons.notifications_active_outlined, color: brand, size: 19),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Live Attendance Alerts',
                            style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: textDark),
                          ),
                        ),
                        if (!_hasNotificationPermission)
                          TextButton(
                            onPressed: () async {
                              final res = await _notifications.enableWebPushAlertsFromUserTap();
                              if (mounted) {
                                setState(() => _hasNotificationPermission = res.permissionGranted);
                              }
                              if (ctx.mounted) Navigator.pop(ctx);
                            },
                            child: Text(
                              'Enable Alerts',
                              style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: brand),
                            ),
                          ),
                        ValueListenableBuilder<List<AppNotificationItem>>(
                          valueListenable: _notifications.inbox,
                          builder: (_, items, _) {
                            if (items.isEmpty) return const SizedBox.shrink();
                            return TextButton(
                              onPressed: _notifications.clearInbox,
                              child: Text(
                                'Clear',
                                style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: textSub),
                              ),
                            );
                          },
                        ),
                      ],
                    ),
                  ),
                  Divider(height: 1, thickness: 1, color: border),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
                    child: Container(
                      padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
                      decoration: BoxDecoration(
                        color: isDark ? AppColors.darkEmeraldSoft : AppColors.emeraldSoft,
                        borderRadius: BorderRadius.circular(4),
                        border: Border.all(color: border),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              kIsWeb
                                  ? 'Verify closed-app Web Push.'
                                  : 'Test closed-app alert delivery.',
                              style: TextStyle(fontSize: 12.5, color: textDark),
                            ),
                          ),
                          TextButton(
                            onPressed: () {
                              Navigator.pop(ctx);
                              _openBroadcastUpdateDialog();
                            },
                            child: Text(
                              'Broadcast',
                              style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: brand),
                            ),
                          ),
                          TextButton(
                            onPressed: () async {
                              final messenger = ScaffoldMessenger.of(context);
                              Navigator.pop(ctx);
                              final testRes = await _notifications.sendTestClosedAppNotification();
                              final granted = await _notifications.hasPermission();
                              if (mounted) {
                                setState(() => _hasNotificationPermission = granted);
                              }
                              messenger.showSnackBar(
                                SnackBar(
                                  content: Text(testRes.message),
                                  behavior: SnackBarBehavior.floating,
                                  duration: const Duration(seconds: 6),
                                ),
                              );
                            },
                            child: Text(
                              kIsWeb ? 'Test Push' : 'Test 10s',
                              style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: textDark),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  Flexible(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
                      child: ValueListenableBuilder<List<AppNotificationItem>>(
                        valueListenable: _notifications.inbox,
                        builder: (context, items, _) {
                          if (items.isEmpty) {
                            return SingleChildScrollView(
                              child: Padding(
                                padding: const EdgeInsets.symmetric(vertical: 20),
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Container(
                                      width: 44,
                                      height: 44,
                                      decoration: BoxDecoration(
                                        color: brand.withValues(alpha: 0.10),
                                        borderRadius: BorderRadius.circular(4),
                                      ),
                                      child: Icon(Icons.notifications_none_rounded, size: 24, color: brand),
                                    ),
                                    const SizedBox(height: 12),
                                    Text(
                                      'Listening for faculty check-ins',
                                      style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: textDark),
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      'Check-ins, check-outs, and leave alerts appear here.',
                                      textAlign: TextAlign.center,
                                      style: TextStyle(fontSize: 12.5, color: textSub),
                                    ),
                                  ],
                                ),
                              ),
                            );
                          }
                          return ListView.separated(
                            shrinkWrap: true,
                            itemCount: items.length,
                            separatorBuilder: (_, _) => Divider(height: 12, color: border),
                            itemBuilder: (_, idx) {
                              final item = items[idx];
                              final isLeave = item.kind == NotificationKind.leave;
                              final badgeColor = isLeave ? AppColors.leave : brand;
                              return ListTile(
                                contentPadding: EdgeInsets.zero,
                                onTap: item.teacherId != null
                                    ? () {
                                        Navigator.pop(ctx);
                                        _openPersonalRecordById(item.teacherId!);
                                      }
                                    : null,
                                leading: Container(
                                  width: 36,
                                  height: 36,
                                  decoration: BoxDecoration(
                                    color: badgeColor.withValues(alpha: 0.12),
                                    borderRadius: BorderRadius.circular(4),
                                  ),
                                  child: Icon(
                                    isLeave ? Icons.event_busy_rounded : Icons.check_circle_rounded,
                                    color: badgeColor,
                                    size: 18,
                                  ),
                                ),
                                title: Text(
                                  item.title,
                                  style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: textDark),
                                ),
                                subtitle: Text(
                                  item.body,
                                  style: TextStyle(fontSize: 12, color: textSub),
                                ),
                                trailing: Text(
                                  _formatTime(item.timestamp),
                                  style: TextStyle(fontSize: 11, color: textSub),
                                ),
                              );
                            },
                          );
                        },
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Future<void> _openBroadcastUpdateDialog() async {
    final isDark = widget.isDarkMode;
    final cardBg = EditorialTokens.surface(isDark);
    final textDark = EditorialTokens.text(isDark);
    final textSub = EditorialTokens.subText(isDark);
    final brand = EditorialTokens.primary(isDark);
    final ctaFg = EditorialTokens.ctaFg(isDark);

    final titleCtrl = TextEditingController(
      text: 'ICDL Update Ready (v${AppReleaseInfo.currentVersion})',
    );
    final bodyCtrl = TextEditingController(
      text: 'Sleek mobile layout and 7 punchy themes are live. Open icdl-attendance-portal.netlify.app to update.',
    );
    bool forceResend = true;
    bool sending = false;

    try {
      await showDialog<void>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setDialogState) => AlertDialog(
            backgroundColor: cardBg,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
            title: Row(
              children: [
                Icon(Icons.campaign_outlined, color: brand, size: 22),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Broadcast App Update',
                    style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: textDark),
                  ),
                ),
              ],
            ),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'Push an immediate notification to all subscribed Android and PWA users.',
                    style: TextStyle(fontSize: 12.5, height: 1.4, color: textSub),
                  ),
                  const SizedBox(height: 12),
                  _buildField('Notification Title', 'Title', titleCtrl, isDark, textDark, textSub, brand),
                  const SizedBox(height: 10),
                  _buildField(
                    'Message',
                    'Release summary & update link',
                    bodyCtrl,
                    isDark,
                    textDark,
                    textSub,
                    brand,
                    maxLines: 3,
                  ),
                  const SizedBox(height: 8),
                  CheckboxListTile(
                    value: forceResend,
                    onChanged: sending ? null : (v) => setDialogState(() => forceResend = v ?? true),
                    controlAffinity: ListTileControlAffinity.leading,
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    activeColor: brand,
                    title: Text(
                      'Notify everyone (even if notified before)',
                      style: TextStyle(fontSize: 12.5, color: textDark),
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: sending ? null : () => Navigator.pop(ctx),
                child: Text('Cancel', style: TextStyle(color: textSub)),
              ),
              ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: brand,
                  foregroundColor: ctaFg,
                  elevation: 0,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
                ),
                onPressed: sending
                    ? null
                    : () async {
                        final messenger = ScaffoldMessenger.of(context);
                        setDialogState(() => sending = true);
                        final result = await AppUpdateService.broadcastGlobalUpdate(
                          title: titleCtrl.text,
                          body: bodyCtrl.text,
                          force: forceResend,
                        );
                        if (ctx.mounted) Navigator.pop(ctx);
                        if (mounted) {
                          messenger.showSnackBar(
                            SnackBar(
                              content: Text(result.message),
                              behavior: SnackBarBehavior.floating,
                              duration: const Duration(seconds: 5),
                            ),
                          );
                        }
                      },
                child: Text(
                  sending ? 'Sending...' : 'Send Globally',
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
            ],
          ),
        ),
      );
    } finally {
      titleCtrl.dispose();
      bodyCtrl.dispose();
    }
  }

  Widget _buildField(
    String label,
    String hint,
    TextEditingController controller,
    bool isDark,
    Color textDark,
    Color textSub,
    Color brandColor, {
    int maxLines = 1,
    TextInputType? keyboardType,
    TextInputAction? textInputAction,
    TextCapitalization textCapitalization = TextCapitalization.none,
    bool obscureText = false,
    Widget? suffixIcon,
  }) {
    final borderColor = isDark ? AppColors.darkBorder : AppColors.lightBorder;
    final fillBg = isDark ? AppColors.darkBackground : AppColors.lightBackground;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: textSub)),
        const SizedBox(height: 6),
        TextField(
          controller: controller,
          maxLines: obscureText ? 1 : maxLines,
          obscureText: obscureText,
          keyboardType: keyboardType,
          textInputAction: textInputAction,
          textCapitalization: textCapitalization,
          style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: textDark),
          decoration: InputDecoration(
            isDense: true,
            hintText: hint,
            hintStyle: TextStyle(color: textSub.withValues(alpha: 0.6), fontSize: 13),
            filled: true,
            fillColor: fillBg,
            suffixIcon: suffixIcon,
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: BorderSide(color: borderColor)),
            enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: BorderSide(color: borderColor)),
            focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: BorderSide(color: brandColor, width: 1.5)),
            contentPadding: const EdgeInsets.symmetric(horizontal: 13, vertical: 12),
          ),
        ),
      ],
    );
  }

  String _formatDate(DateTime dt) {
    final c = CampusTime.toCampusIst(dt);
    return '${_weekday(c.weekday)}, ${c.day} ${_month(c.month)} ${c.year}';
  }

  String _formatDateTime(DateTime dt) {
    final c = CampusTime.toCampusIst(dt);
    return '${c.day} ${_month(c.month)} · ${_formatTime(c)}';
  }

  String _formatTime(DateTime dt) => CampusTime.formatTime12(dt);

  String _weekday(int d) {
    const days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    return days[(d - 1).clamp(0, 6)];
  }

  String _month(int m) {
    const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    return months[(m - 1).clamp(0, 11)];
  }
}

class _NavSection {
  final IconData icon;
  final String label;
  const _NavSection({required this.icon, required this.label});
}

class _PickerMenuOption<T> {
  final T value;
  final String label;
  final String? subtitle;
  const _PickerMenuOption({
    required this.value,
    required this.label,
    this.subtitle,
  });
}

class _ShiftEditorRow {
  final StandardShiftSpec spec;
  final TextEditingController nameController;
  String startTime;
  String endTime;
  final String? oldStartTime;
  final String? oldEndTime;

  _ShiftEditorRow({
    required this.spec,
    required this.nameController,
    required this.startTime,
    required this.endTime,
    this.oldStartTime,
    this.oldEndTime,
  });
}

class ShiftGroupStat {
  final String name;
  final String startTime;
  final String endTime;
  final int present;
  final int leave;
  final int absent;

  const ShiftGroupStat({
    required this.name,
    required this.startTime,
    required this.endTime,
    required this.present,
    required this.leave,
    required this.absent,
  });

  int get total => present + leave + absent;
}

class ShiftDayStats {
  final int present;
  final int leave;
  final int absent;
  final int total;
  final bool usingShiftTotals;
  final List<ShiftGroupStat> groups;

  const ShiftDayStats({
    required this.present,
    required this.leave,
    required this.absent,
    required this.total,
    required this.usingShiftTotals,
    required this.groups,
  });
}

class _MutableShiftGroup {
  final String name;
  final String startTime;
  final String endTime;
  final int startMinutes;
  int present = 0;
  int leave = 0;
  int absent = 0;

  _MutableShiftGroup({
    required this.name,
    required this.startTime,
    required this.endTime,
    required this.startMinutes,
  });
}
