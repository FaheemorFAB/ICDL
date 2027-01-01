// teacher_home_screen.dart — Mobbin-Inspired Minimal Emerald & Obsidian Teacher Portal.

import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import '../../core/constants/app_colors.dart';
import '../../core/constants/campus_time.dart';
import '../../core/services/app_update_service.dart';
import '../../core/services/location_service.dart';
import '../../core/services/notification_service.dart';
import '../../core/services/supabase_service.dart';
import '../../core/widgets/editorial_ui.dart';
import '../../models/attendance_record.dart';
import '../../models/campus.dart';
import '../../models/class_attendance_record.dart';
import '../../models/timetable_entry.dart';
import '../../models/user_profile.dart';
import '../../widgets/attendance_charts.dart';

enum ClassShiftPhase {
  leave,
  present,
  incomplete,
  checkoutOpen,
  checkedInWaiting,
  checkinOpen,
  upcoming,
  missed,
}

class ClassShiftEvaluation {
  final TimetableEntry entry;
  final ClassAttendanceRecord? record;
  final ClassShiftPhase phase;
  final String? actionType; // 'CHECK_IN' | 'CHECK_OUT' | null
  final String badgeLabel;
  final String inLabel;
  final String outLabel;
  final String subtitleHint;
  final int startMinutes;
  final int endMinutes;

  const ClassShiftEvaluation({
    required this.entry,
    required this.record,
    required this.phase,
    required this.actionType,
    required this.badgeLabel,
    required this.inLabel,
    required this.outLabel,
    required this.subtitleHint,
    required this.startMinutes,
    required this.endMinutes,
  });
}

class TeacherHomeScreen extends StatefulWidget {
  final UserProfile teacher;
  final VoidCallback onLogout;
  final bool isDarkMode;
  final VoidCallback onToggleTheme;
  final List<TimetableEntry>? initialTimetableOverride;
  final List<ClassAttendanceRecord>? initialClassAttendanceOverride;
  final List<ClassAttendanceRecord>? initialClassHistoryOverride;
  final DateTime? clockNowOverride;

  const TeacherHomeScreen({
    super.key,
    required this.teacher,
    required this.onLogout,
    required this.isDarkMode,
    required this.onToggleTheme,
    this.initialTimetableOverride,
    this.initialClassAttendanceOverride,
    this.initialClassHistoryOverride,
    this.clockNowOverride,
  });

  /// Evaluates a single allotted class slot against the current local clock and database record.
  static ClassShiftEvaluation evaluateClassSlot({
    required TimetableEntry entry,
    required ClassAttendanceRecord? record,
    required DateTime now,
    bool isOnLeaveToday = false,
    bool isDayLocked = false,
  }) {
    final startHm = NotificationService.parseTimeOfDay(entry.startTime);
    final endHm = NotificationService.parseTimeOfDay(entry.endTime);
    final startMins = startHm != null ? (startHm.hour * 60 + startHm.minute) : 540;
    final endMins = endHm != null ? (endHm.hour * 60 + endHm.minute) : (startMins + 90);
    final nowMins = now.hour * 60 + now.minute;

    String fmtDt(DateTime dt) => CampusTime.formatTime12(dt, padHour: false);

    String fmtMins(int total) {
      final clamped = total.clamp(0, 1439);
      final h24 = clamped ~/ 60;
      final m = (clamped % 60).toString().padLeft(2, '0');
      final h = h24 % 12 == 0 ? 12 : h24 % 12;
      final ap = h24 >= 12 ? 'PM' : 'AM';
      return '$h:$m $ap';
    }

    final checkInText = record?.checkInTime != null &&
            CampusTime.isPlausibleOverrideClock(
              record!.checkInTime!,
              isAdminOverride: record.isAdminOverride,
            )
        ? fmtDt(record.checkInTime!)
        : null;
    final checkOutText = record?.checkOutTime != null &&
            CampusTime.isPlausibleOverrideClock(
              record!.checkOutTime!,
              isAdminOverride: record.isAdminOverride,
            )
        ? fmtDt(record.checkOutTime!)
        : null;

    final bool slotPendingLeave = record?.isLeavePending == true;
    final bool slotApprovedLeave = isOnLeaveToday || record?.isLeaveApproved == true;
    if (slotPendingLeave || slotApprovedLeave) {
      return ClassShiftEvaluation(
        entry: entry,
        record: record,
        phase: ClassShiftPhase.leave,
        actionType: null,
        badgeLabel: slotPendingLeave ? 'Leave Pending' : 'On Leave',
        inLabel: checkInText ?? (slotPendingLeave ? 'Pending' : 'Leave'),
        outLabel: entry.endTime,
        subtitleHint: record?.leaveReason?.trim().isNotEmpty == true
            ? record!.leaveReason!.trim()
            : (slotPendingLeave ? 'Awaiting approval' : 'Approved leave'),
        startMinutes: startMins,
        endMinutes: endMins,
      );
    }

    if (record?.isPresent == true ||
        (record?.isCheckedIn == true && record?.isFlaggedShift != true)) {
      return ClassShiftEvaluation(
        entry: entry,
        record: record,
        phase: ClassShiftPhase.present,
        actionType: null,
        badgeLabel: 'Present',
        inLabel: checkInText ?? entry.startTime,
        outLabel: checkOutText ?? entry.endTime,
        subtitleHint: record?.arrivalStatus == ClassArrivalStatus.late ? 'Late' : '',
        startMinutes: startMins,
        endMinutes: endMins,
      );
    }

    if (record?.isFlaggedShift == true) {
      return ClassShiftEvaluation(
        entry: entry,
        record: record,
        phase: ClassShiftPhase.incomplete,
        actionType: null,
        badgeLabel: 'Flagged',
        inLabel: checkInText ?? entry.startTime,
        outLabel: 'Flagged',
        subtitleHint: record?.flaggedReason?.trim().isNotEmpty == true
            ? record!.flaggedReason!.trim()
            : 'Flagged',
        startMinutes: startMins,
        endMinutes: endMins,
      );
    }

    final checkInOpenMin = ShiftWindowRules.checkInOpenMin(startMins);
    final checkInCloseMin = ShiftWindowRules.checkInCloseMin(startMins, endMins);

    if (isDayLocked) {
      return ClassShiftEvaluation(
        entry: entry,
        record: record,
        phase: ClassShiftPhase.missed,
        actionType: null,
        badgeLabel: 'Locked',
        inLabel: '--:--',
        outLabel: entry.endTime,
        subtitleHint: 'Day locked',
        startMinutes: startMins,
        endMinutes: endMins,
      );
    }

    if (nowMins >= checkInOpenMin && nowMins <= checkInCloseMin) {
      final isPreStart = nowMins < startMins;
      final isLateWindow = nowMins > (startMins + ShiftWindowRules.checkInOnTimeGraceMinutes);
      return ClassShiftEvaluation(
        entry: entry,
        record: record,
        phase: ClassShiftPhase.checkinOpen,
        actionType: 'CHECK_IN',
        badgeLabel: isPreStart ? '-15m Open' : (isLateWindow ? 'Late' : 'Open'),
        inLabel: 'Tap circle',
        outLabel: entry.endTime,
        subtitleHint: '',
        startMinutes: startMins,
        endMinutes: endMins,
      );
    }

    if (nowMins < checkInOpenMin) {
      return ClassShiftEvaluation(
        entry: entry,
        record: record,
        phase: ClassShiftPhase.upcoming,
        actionType: null,
        badgeLabel: 'Upcoming',
        inLabel: 'At ${fmtMins(checkInOpenMin)}',
        outLabel: entry.endTime,
        subtitleHint: 'Opens ${fmtMins(checkInOpenMin)}',
        startMinutes: startMins,
        endMinutes: endMins,
      );
    }

    return ClassShiftEvaluation(
      entry: entry,
      record: record,
      phase: ClassShiftPhase.missed,
      actionType: null,
      badgeLabel: 'Missed',
      inLabel: 'Missed',
      outLabel: entry.endTime,
      subtitleHint: 'Closed ${fmtMins(checkInCloseMin)}',
      startMinutes: startMins,
      endMinutes: endMins,
    );
  }

  /// Check-in-only workflow does not run automatic campus check-out sweeps.
  static List<ClassShiftEvaluation> findDueAutoCheckOutShifts({
    required List<ClassShiftEvaluation> evaluations,
    required DateTime now,
  }) =>
      const [];

  @override
  State<TeacherHomeScreen> createState() => _TeacherHomeScreenState();
}

class _TeacherHomeScreenState extends State<TeacherHomeScreen>
    with TickerProviderStateMixin, WidgetsBindingObserver {
  final SupabaseService _service = SupabaseService();
  final NotificationService _notifications = NotificationService();
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();

  late final AnimationController _shakeController;

  late UserProfile _currentTeacher;
  Campus _campus = Campus.defaultCampus;
  TeacherAttendanceRecord? _todayRecord;
  List<TeacherAttendanceRecord> _history = [];
  List<ClassAttendanceRecord> _classHistory = [];
  List<TimetableEntry> _timetable = [];
  List<ClassAttendanceRecord> _todayClassesAttendance = [];
  String? _selectedClassEntryId;
  String? _activeClassActionId;
  String? _classActionFeedback;

  bool _isLoading = true;
  bool _isSubmittingLeave = false;
  String? _checkInErrorCode;
  Timer? _errorFlashTimer;
  Timer? _highlightTimer;
  bool _didRegisterAutoCheckoutToken = false;
  bool _hasNotificationPermission = false;
  bool _canScheduleExactAlarms = true;
  bool _isHuaweiDevice = false;
  bool _ignoringBatteryOptimizations = true;
  bool _canDrawOverlays = true;
  bool _hasWebPushSubscription = false;
  bool _isActivatingPushAlerts = false;
  LocationStatus? _lastLocationStatus;
  bool _didPromptGpsOnBoot = false;
  bool _didPromptPermissionsOnBoot = false;

  int _selectedTabIndex = 0; // 0 = Today, 1 = Schedule, 2 = Performance
  int? _selectedWeekDay;
  int _perfWindowDays = 30;
  String _perfActivityFilter = 'All';
  String? _selectedHeatmapDateKey;

  DateTime get _clockNow => widget.clockNowOverride ?? DateTime.now();

  int get _activeSelectedWeekDay => _selectedWeekDay ?? _clockNow.weekday;

  List<TimetableEntry> _classesForWeekday(int weekday) {
    final list = _timetable
        .where((t) => NotificationService.parseWeekdays(t.dayOfWeek).contains(weekday))
        .toList();
    list.sort((a, b) {
      final am = NotificationService.parseTimeOfDay(a.startTime);
      final bm = NotificationService.parseTimeOfDay(b.startTime);
      final av = am != null ? (am.hour * 60 + am.minute) : 9999;
      final bv = bm != null ? (bm.hour * 60 + bm.minute) : 9999;
      return av.compareTo(bv);
    });
    return list;
  }

  List<TimetableEntry> get _todaysClasses => _classesForWeekday(_clockNow.weekday);

  Map<String, ClassAttendanceRecord> get _todayClassAttendanceMap =>
      {for (final r in _todayClassesAttendance) r.timetableEntryId: r};

  List<ClassShiftEvaluation> get _todayClassEvaluations {
    final byId = _todayClassAttendanceMap;
    final onLeave = _isOnLeaveToday();
    final dayLocked = _todayRecord?.isLockedByAdmin == true;
    final now = _clockNow;
    return _todaysClasses
        .map(
          (entry) => TeacherHomeScreen.evaluateClassSlot(
            entry: entry,
            record: byId[entry.id],
            now: now,
            isOnLeaveToday: onLeave,
            isDayLocked: dayLocked,
          ),
        )
        .toList();
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _shakeController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 450),
    );
    _currentTeacher = widget.teacher;
    if (widget.initialTimetableOverride != null) {
      _timetable = List<TimetableEntry>.from(widget.initialTimetableOverride!);
    }
    if (widget.initialClassAttendanceOverride != null) {
      _todayClassesAttendance = List<ClassAttendanceRecord>.from(widget.initialClassAttendanceOverride!);
    }
    if (widget.initialClassHistoryOverride != null) {
      _classHistory = List<ClassAttendanceRecord>.from(widget.initialClassHistoryOverride!);
    }
    if (widget.initialTimetableOverride != null ||
        widget.initialClassAttendanceOverride != null ||
        widget.initialClassHistoryOverride != null) {
      _isLoading = false;
    }
    _notifications.beginSession(role: _currentTeacher.role, userId: _currentTeacher.id);
    _initNotificationsAndLocation();
    _loadData();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) AppUpdateService.checkAndroidUpdateIfNeeded(context);
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _errorFlashTimer?.cancel();
    _highlightTimer?.cancel();
    _notifications.stopTeacherAssignmentMonitor();
    _shakeController.dispose();
    super.dispose();
  }

  bool get _reducedMotion => MediaQuery.maybeDisableAnimationsOf(context) ?? false;
  bool get _isIosWeb => kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && mounted) {
      _refreshNotificationPermission();
      _recheckLocationAfterSettingsReturn();
      if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
        _syncAssignmentMonitor();
      }
    }
  }

  Future<void> _recheckLocationAfterSettingsReturn() async {
    final ready = await LocationService.hasReadyPermissionWithoutPrompt();
    if (!mounted) return;
    if (ready) {
      final exact = await LocationService.checkLocationStatus();
      if (!mounted) return;
      if (exact == LocationStatus.ready) {
        setState(() {
          _lastLocationStatus = LocationStatus.ready;
          if (_checkInErrorCode == 'location_unavailable') {
            _checkInErrorCode = null;
          }
        });
      } else {
        setState(() => _lastLocationStatus = exact);
      }
    }
  }

  bool _isTodayMarked() {
    final rec = _todayRecord;
    if (rec == null) return false;
    final st = rec.status;
    return st == AttendanceStatus.present ||
        st == AttendanceStatus.leave ||
        rec.isLeavePending ||
        rec.isLockedByAdmin;
  }

  Future<void> _initNotificationsAndLocation() async {
    bool granted;
    bool webPushActive = false;
    bool exactAlarmsOk = true;
    bool overlayOk = true;
    var pushEnv = const DevicePushEnvironment.fallback();

    if (kIsWeb) {
      granted = await _notifications.hasPermission();
      if (granted && _notifications.isWebPushAvailable) {
        await _notifications.syncExistingWebPushIfGranted();
        webPushActive = await _notifications.hasActiveWebPushSubscription();
      }
    } else {
      granted = await _notifications.requestPermission();
      if (defaultTargetPlatform == TargetPlatform.android) {
        pushEnv = await _notifications.getDevicePushEnvironment();
        exactAlarmsOk = pushEnv.canScheduleExactAlarms;
        overlayOk = pushEnv.canDrawOverlays;
      }
    }
    if (mounted) {
      setState(() {
        _hasNotificationPermission = granted;
        _hasWebPushSubscription = webPushActive;
        _canScheduleExactAlarms = exactAlarmsOk;
        _isHuaweiDevice = pushEnv.isHuaweiOrHonor;
        _ignoringBatteryOptimizations = pushEnv.ignoringBatteryOptimizations;
        _canDrawOverlays = overlayOk;
      });
    }

    if (mounted &&
        widget.initialTimetableOverride == null &&
        !_didPromptPermissionsOnBoot) {
      if (kIsWeb &&
          _notifications.isWebPushAvailable &&
          (!granted || !webPushActive) &&
          !(_isIosWeb && !_notifications.isWebStandalonePwa)) {
        _didPromptPermissionsOnBoot = true;
        _showWebPushPromptDialog();
      } else if (!kIsWeb &&
          defaultTargetPlatform == TargetPlatform.android &&
          (!granted ||
              !exactAlarmsOk ||
              !pushEnv.ignoringBatteryOptimizations ||
              !overlayOk)) {
        _didPromptPermissionsOnBoot = true;
        _showAndroidPermissionsWizardDialog();
      }
    }

    if (!mounted) return;
    await _notifications.beginSession(role: _currentTeacher.role, userId: _currentTeacher.id);
    await _notifications.configureNativeBackgroundProximity(
      enabled: false,
      teacherId: _currentTeacher.id,
      campus: _campus,
      markedToday: _isTodayMarked(),
    );
    if (_isTodayMarked()) return;

    final locStatus = await LocationService.checkLocationStatus();
    if (!mounted) return;
    setState(() => _lastLocationStatus = locStatus);

    if (locStatus == LocationStatus.serviceDisabled && !_didPromptGpsOnBoot) {
      _didPromptGpsOnBoot = true;
      _showEnableGpsDialog(locStatus);
    }
  }

  Future<void> _refreshNotificationPermission() async {
    final granted = await _notifications.hasPermission();
    final pushEnv = !kIsWeb && defaultTargetPlatform == TargetPlatform.android
        ? await _notifications.getDevicePushEnvironment()
        : const DevicePushEnvironment.fallback();
    final exactAlarmsOk = pushEnv.canScheduleExactAlarms;
    final overlayOk = pushEnv.canDrawOverlays;
    final webPushActive = kIsWeb && granted
        ? await _notifications.hasActiveWebPushSubscription()
        : false;
    if (mounted &&
        (granted != _hasNotificationPermission ||
            exactAlarmsOk != _canScheduleExactAlarms ||
            pushEnv.isHuaweiOrHonor != _isHuaweiDevice ||
            pushEnv.ignoringBatteryOptimizations != _ignoringBatteryOptimizations ||
            overlayOk != _canDrawOverlays ||
            webPushActive != _hasWebPushSubscription)) {
      setState(() {
        _hasNotificationPermission = granted;
        _canScheduleExactAlarms = exactAlarmsOk;
        _isHuaweiDevice = pushEnv.isHuaweiOrHonor;
        _ignoringBatteryOptimizations = pushEnv.ignoringBatteryOptimizations;
        _canDrawOverlays = overlayOk;
        _hasWebPushSubscription = webPushActive;
      });
    }
  }

  Future<void> _handleEnableClosedAppAlerts() async {
    if (_isActivatingPushAlerts) return;
    if (kIsWeb && _isIosWeb && !_notifications.isWebStandalonePwa) {
      _showIosHomeScreenGuideDialog();
      return;
    }

    setState(() => _isActivatingPushAlerts = true);
    try {
      if (kIsWeb) {
        final res = await _notifications.enableWebPushAlertsFromUserTap();
        if (!mounted) return;
        setState(() {
          _hasNotificationPermission = res.permissionGranted;
          _hasWebPushSubscription = res.pushSubscribed;
        });
        final String msg;
        if (res.isReady) {
          msg = 'Closed-app shift alerts enabled. You will get -15m check-in reminders even when the app is closed.';
        } else if (res.permissionGranted && res.pushSubscribed) {
          msg = 'Browser alerts enabled. Finish server push sync if reminders do not appear offline.';
        } else if (!res.permissionGranted) {
          msg = 'Notifications are blocked. Open browser or device Settings for ICDL and allow Notifications.';
        } else {
          msg = 'Notifications allowed, but push setup needs HTTPS Home Screen or Chrome.';
        }
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(msg), behavior: SnackBarBehavior.floating),
        );
      } else {
        var granted = _hasNotificationPermission;
        if (!granted) {
          granted = await _notifications.requestPermission(openSettingsIfDenied: true);
        }
        if (defaultTargetPlatform == TargetPlatform.android) {
          if (mounted) setState(() => _hasNotificationPermission = granted);
          final pushEnv = await _notifications.getDevicePushEnvironment();
          if (!mounted) return;
          setState(() {
            _canScheduleExactAlarms = pushEnv.canScheduleExactAlarms;
            _isHuaweiDevice = pushEnv.isHuaweiOrHonor;
            _ignoringBatteryOptimizations = pushEnv.ignoringBatteryOptimizations;
            _canDrawOverlays = pushEnv.canDrawOverlays;
          });
          if (!granted ||
              !pushEnv.canScheduleExactAlarms ||
              !pushEnv.ignoringBatteryOptimizations ||
              !pushEnv.canDrawOverlays ||
              pushEnv.isHuaweiOrHonor) {
            _showAndroidPermissionsWizardDialog();
          }
          await _syncAssignmentMonitor();
          return;
        }
        await _syncAssignmentMonitor();
      }
    } finally {
      if (mounted) {
        setState(() => _isActivatingPushAlerts = false);
      }
    }
  }

  bool get _shouldShowClosedAppAlertsBanner {
    if (kIsWeb) {
      if (_isIosWeb && !_notifications.isWebStandalonePwa) return true;
      if (_notifications.isWebPushAvailable &&
          (!_hasNotificationPermission || !_hasWebPushSubscription)) {
        return true;
      }
      return false;
    }
    if (defaultTargetPlatform == TargetPlatform.android) {
      return !_hasNotificationPermission ||
          !_canScheduleExactAlarms ||
          !_ignoringBatteryOptimizations ||
          !_canDrawOverlays;
    }
    return false;
  }

  bool _isOnLeaveToday() {
    final rec = _todayRecord;
    if (rec == null) return false;
    return rec.isLeavePending || rec.isLeaveApproved || rec.status == AttendanceStatus.leave;
  }

  Set<String> _onLeaveEntryIds() {
    return _todayClassesAttendance
        .where((c) => c.hasActiveLeave)
        .map((c) => c.timetableEntryId)
        .toSet();
  }

  Set<String> _checkedInEntryIds() {
    return _todayClassesAttendance
        .where((c) => c.isPresent || c.isCheckedIn)
        .map((c) => c.timetableEntryId)
        .toSet();
  }

  Set<String> _checkedOutEntryIds() {
    return _todayClassesAttendance
        .where((c) => c.isPresent || c.isCheckedIn)
        .map((c) => c.timetableEntryId)
        .toSet();
  }

  Future<void> _syncAssignmentMonitor() async {
    await _notifications.startTeacherAssignmentMonitor(
      teacherId: _currentTeacher.id,
      initialTimetable: _timetable,
      initialSubjects: _currentTeacher.assignedClasses,
      isOnLeaveToday: _isOnLeaveToday,
      onLeaveEntryIds: _onLeaveEntryIds,
      checkedInEntryIds: _checkedInEntryIds,
      checkedOutEntryIds: _checkedOutEntryIds,
      onAssignmentsChanged: (nextTimetable, nextSubjects) {
        if (!mounted) return;
        setState(() {
          _timetable = nextTimetable;
          if (nextSubjects != null) {
            _currentTeacher = _currentTeacher.copyWith(assignedClasses: nextSubjects);
          }
        });
      },
    );
  }

  Future<void> _syncEventNotificationEngine() async {
    await _notifications.beginSession(role: _currentTeacher.role, userId: _currentTeacher.id);
    await _notifications.configureNativeBackgroundProximity(
      enabled: false,
      teacherId: _currentTeacher.id,
      campus: _campus,
      markedToday: _isTodayMarked(),
    );
  }

  Future<void> _loadData() async {
    final hasOverrides =
        widget.initialTimetableOverride != null || widget.initialClassAttendanceOverride != null;
    if (!hasOverrides) {
      setState(() => _isLoading = true);
    }
    try {
      final campusFuture = _service.getActiveCampus().catchError((_) => _campus);
      final shiftsFuture = _service.getGlobalShiftTemplates().catchError((_) => StandardShiftSpec.presets);
      final profileFuture = _service.fetchCurrentUserProfile(_currentTeacher.id).catchError((_) => null);
      final todayFuture = _service.getTeacherTodayStatus(_currentTeacher.id).catchError((_) => null);
      final timetableFuture = widget.initialTimetableOverride != null
          ? Future.value(widget.initialTimetableOverride!)
          : _service.getTeacherTimetable(_currentTeacher.id).catchError((_) => <TimetableEntry>[]);
      final classAttFuture = widget.initialClassAttendanceOverride != null
          ? Future.value(widget.initialClassAttendanceOverride!)
          : _service.getTeacherTodayClassesAttendance(_currentTeacher.id, date: _clockNow).catchError((_) => <ClassAttendanceRecord>[]);
      final classHistoryFuture = widget.initialClassHistoryOverride != null
          ? Future.value(widget.initialClassHistoryOverride!)
          : _service.getTeacherClassAttendanceHistory(_currentTeacher.id, windowDays: 30).catchError((_) => <ClassAttendanceRecord>[]);

      final campus = await campusFuture;
      await shiftsFuture;
      final freshProfile = await profileFuture;
      final profileToUse = freshProfile ?? _currentTeacher;
      final todayRec = await todayFuture;
      final historyRecs = await _service
          .getTeacherAttendanceHistory(
            _currentTeacher.id,
            teacherProfile: profileToUse,
            windowDays: 30,
          )
          .catchError((_) => <TeacherAttendanceRecord>[]);
      final timetableRecs = await timetableFuture;
      final classAttRecs = await classAttFuture;
      final classHistoryRecs = await classHistoryFuture;

      if (mounted) {
        setState(() {
          _campus = campus;
          if (freshProfile != null) {
            _currentTeacher = freshProfile;
          }
          _todayRecord = todayRec;
          _history = historyRecs;
          if (widget.initialClassHistoryOverride == null) {
            _classHistory = classHistoryRecs;
          }
          if (widget.initialTimetableOverride == null) {
            _timetable = timetableRecs;
          }
          if (widget.initialClassAttendanceOverride == null) {
            _todayClassesAttendance = classAttRecs;
          }
          _isLoading = false;
          _checkInErrorCode = null;
        });
        _syncEventNotificationEngine();
        _syncAssignmentMonitor();
        _registerAndroidAutoCheckoutToken();
      }
    } catch (_) {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _registerAndroidAutoCheckoutToken() async {
    if (_didRegisterAutoCheckoutToken ||
        kIsWeb ||
        defaultTargetPlatform != TargetPlatform.android ||
        widget.initialTimetableOverride != null) {
      return;
    }
    final hash = await _notifications.getOrCreateAndroidAutoCheckoutTokenHash(
      teacherId: _currentTeacher.id,
    );
    if (hash != null && hash.isNotEmpty) {
      final ok = await _service.registerAutoCheckoutDeviceToken(
        tokenHash: hash,
        platform: 'android',
      );
      if (ok) {
        _didRegisterAutoCheckoutToken = true;
      }
      await _notifications.configureAndroidBackgroundSyncMonitor(
        enabled: true,
        userId: _currentTeacher.id,
        role: _currentTeacher.role,
      );
    }
  }

  void _showEnableGpsDialog([LocationStatus status = LocationStatus.serviceDisabled]) {
    final isDark = widget.isDarkMode;
    final cardBg = isDark ? AppColors.darkCard : AppColors.lightCard;
    final textDark = isDark ? AppColors.darkTextPrimary : AppColors.lightTextPrimary;
    final textSub = isDark ? AppColors.darkTextSecondary : AppColors.lightTextSecondary;
    final btnBg = isDark ? const Color(0xFF1C8F68) : const Color(0xFF0F6B55);
    final redCol = isDark ? AppColors.absentDark : AppColors.absent;

    final String title;
    final String body;
    final String actionLabel;
    final IconData actionIcon;

    if (kIsWeb) {
      title = 'Allow Browser Location';
      body = status == LocationStatus.permissionDeniedForever
          ? 'Location access is blocked for this site. Click the site-info / lock icon in your browser address bar → Location → Allow (and on iPhone Safari: Settings → Privacy & Security → Location Services → Safari Websites → While Using + Precise), then tap Try again.'
          : 'Allow Location access when your browser asks so ICDL can confirm you are on campus.';
      actionLabel = 'Got it';
      actionIcon = Icons.check_rounded;
    } else if (status == LocationStatus.serviceDisabled) {
      title = 'Turn On Location';
      body = 'Your phone\'s GPS / Location is turned off. Turn it on to verify you are at campus.';
      actionLabel = 'Turn On GPS';
      actionIcon = Icons.location_on_outlined;
    } else if (status == LocationStatus.approximateOnly) {
      title = 'Enable Precise Location';
      body = 'Only Approximate location is allowed. Open App Settings → Permissions → Location and turn on Use precise location.';
      actionLabel = 'Open App Settings';
      actionIcon = Icons.settings_outlined;
    } else if (status == LocationStatus.permissionDeniedForever) {
      title = 'Allow Location Permission';
      body = 'Location permission was denied. Open App Settings → Permissions → Location and select Allow only while using the app (Precise).';
      actionLabel = 'Open App Settings';
      actionIcon = Icons.settings_outlined;
    } else {
      title = 'Location Permission Needed';
      body = 'ICDL needs Location access while using the app to confirm you are at campus.';
      actionLabel = 'Allow Location';
      actionIcon = Icons.my_location_rounded;
    }

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: cardBg,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
        title: Row(
          children: [
            Icon(Icons.location_off_rounded, color: redCol, size: 22),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                title,
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: textDark),
              ),
            ),
          ],
        ),
        content: Text(
          body,
          style: TextStyle(fontSize: 14, height: 1.45, color: textSub),
        ),
        actions: [
          if (!kIsWeb)
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              style: TextButton.styleFrom(
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
              ),
              child: Text('Cancel', style: TextStyle(color: textSub)),
            ),
          ElevatedButton.icon(
            icon: Icon(actionIcon, size: 16),
            label: Text(actionLabel),
            style: ElevatedButton.styleFrom(
              backgroundColor: btnBg,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
            ),
            onPressed: () {
              Navigator.pop(ctx);
              if (kIsWeb) return;
              if (status == LocationStatus.serviceDisabled) {
                LocationService.openLocationSettings();
              } else if (status == LocationStatus.permissionDeniedForever ||
                  status == LocationStatus.approximateOnly) {
                LocationService.openAppSettings();
              } else {
                _retryLastAction();
              }
            },
          ),
        ],
      ),
    );
  }

  void _openLocationSettingsHelper() {
    final status = _lastLocationStatus ?? LocationStatus.permissionDenied;
    if (kIsWeb) {
      _showEnableGpsDialog(status);
      return;
    }
    if (status == LocationStatus.serviceDisabled) {
      LocationService.openLocationSettings();
    } else if (status == LocationStatus.permissionDeniedForever ||
        status == LocationStatus.approximateOnly) {
      LocationService.openAppSettings();
    } else {
      _retryLastAction();
    }
  }

  // ---------------------------------------------------------------------------
  // SHIFT CHECK-IN / CHECK-OUT (100% SHIFT-BASED ARCHITECTURE)
  // ---------------------------------------------------------------------------
  Future<void> _playTapHaptic() async {
    try {
      await HapticFeedback.selectionClick();
    } catch (_) {}
  }

  Future<void> _playSuccessHaptic() async {
    try {
      await HapticFeedback.lightImpact();
      await Future.delayed(const Duration(milliseconds: 40));
      await HapticFeedback.lightImpact();
    } catch (_) {}
  }

  Future<void> _playFailHaptic() async {
    try {
      await HapticFeedback.mediumImpact();
    } catch (_) {}
  }

  Future<void> _handleClassAttendanceAction(ClassShiftEvaluation slot) async {
    final action = slot.actionType;
    if (action == null || _activeClassActionId != null) return;
    if (slot.phase == ClassShiftPhase.leave ||
        slot.record?.hasActiveLeave == true ||
        slot.record?.isLockedByAdmin == true ||
        _isOnLeaveToday() ||
        _todayRecord?.isLockedByAdmin == true) {
      _triggerFailure('locked');
      return;
    }

    _errorFlashTimer?.cancel();
    _playTapHaptic();
    setState(() {
      _activeClassActionId = slot.entry.id;
      _checkInErrorCode = null;
      _classActionFeedback = null;
    });

    final status = await LocationService.checkLocationStatus();
    if (status == LocationStatus.serviceDisabled ||
        status == LocationStatus.approximateOnly ||
        status == LocationStatus.permissionDenied ||
        status == LocationStatus.permissionDeniedForever) {
      if (mounted) {
        setState(() {
          _activeClassActionId = null;
          _lastLocationStatus = status;
        });
        _triggerFailure('location_unavailable');
        _showEnableGpsDialog(status);
      }
      return;
    }
    _lastLocationStatus = LocationStatus.ready;

    final position = await LocationService.getBestCurrentPosition(skipStatusCheck: true);
    if (position == null) {
      if (mounted) {
        setState(() => _activeClassActionId = null);
        _triggerFailure('weak_signal');
      }
      return;
    }

    if (position.isMocked && !kIsWeb) {
      if (mounted) {
        setState(() => _activeClassActionId = null);
        _triggerFailure('not_on_campus');
      }
      return;
    }

    try {
      final res = await _service.submitTeacherClassAction(
        timetableEntryId: slot.entry.id,
        action: action,
        campusId: _campus.id,
        latitude: position.latitude,
        longitude: position.longitude,
        accuracyMeters: position.accuracy,
        verificationMethod: 'manual_geofence',
        isMocked: position.isMocked && !kIsWeb,
      );

      if (!mounted) return;
      final success = res['success'] == true;
      final code = (res['code'] as String?) ?? (success ? 'ok' : 'error');

      if (success) {
        final now = DateTime.now();
        final existing = _todayClassAttendanceMap[slot.entry.id];
        final rawServerIn = res['check_in_time']?.toString();
        final verifiedIn =
            CampusTime.parseServerTimestamp(rawServerIn) ??
                existing?.checkInTime ??
                now;

        final updatedRec = ClassAttendanceRecord(
          id: (res['attendance_id'] ?? existing?.id ?? 'cls-${now.millisecondsSinceEpoch}').toString(),
          timetableEntryId: slot.entry.id,
          teacherId: _currentTeacher.id,
          teacherName: _currentTeacher.fullName,
          teacherIssuedId: _currentTeacher.issuedId ?? '',
          campusId: _campus.id,
          subjectName: slot.entry.subjectName,
          room: slot.entry.room,
          date: DateTime(now.year, now.month, now.day),
          scheduledStart: slot.entry.startTime,
          scheduledEnd: slot.entry.endTime,
          scheduledStartMinutes: slot.startMinutes,
          scheduledEndMinutes: slot.endMinutes,
          status: ClassAttendanceStatus.present,
          arrivalStatus: ClassArrivalStatus.fromRaw(res['arrival_status'] as String?),
          checkInTime: verifiedIn,
          checkInDistanceMeters: (res['distance_meters'] as num?)?.toDouble() ??
              existing?.checkInDistanceMeters,
        );

        await _notifications.syncClassCheckState(
          teacherId: _currentTeacher.id,
          entryId: slot.entry.id,
          checkedIn: true,
          checkedOut: true,
        );

        setState(() {
          _activeClassActionId = null;
          _todayClassesAttendance = [
            updatedRec,
            ..._todayClassesAttendance.where((c) => c.timetableEntryId != slot.entry.id),
          ];
          _checkInErrorCode = null;
          _classActionFeedback = '${slot.entry.subjectName} marked Present.';
        });
        _playSuccessHaptic();
        _syncAssignmentMonitor();
        _loadData();
      } else {
        setState(() => _activeClassActionId = null);
        _triggerFailure(code);
        if (code == 'locked') _loadData();
      }
    } catch (_) {
      if (mounted) {
        setState(() => _activeClassActionId = null);
        _triggerFailure('network_error');
      }
    }
  }

  void _retryLastAction() {
    if (_todaysClasses.isNotEmpty) {
      final active = _pickActiveDockEvaluation(_todayClassEvaluations);
      if (active != null && active.actionType != null) {
        _handleClassAttendanceAction(active);
        return;
      }
    }
    _loadData();
  }

  void _triggerFailure(String errorCode) {
    _errorFlashTimer?.cancel();
    _playFailHaptic();
    setState(() {
      _checkInErrorCode = errorCode;
    });
    if (!_reducedMotion) {
      _shakeController.forward(from: 0);
    }
    _errorFlashTimer = Timer(const Duration(milliseconds: 650), () {});
  }

  Future<bool> _confirmDialog({
    required String title,
    required String message,
    required String confirmLabel,
    Color? confirmColor,
  }) async {
    final isDark = widget.isDarkMode;
    final textDark = isDark ? AppColors.darkTextPrimary : AppColors.lightTextPrimary;
    final textSub = isDark ? AppColors.darkTextSecondary : AppColors.lightTextSecondary;
    final btnColor = confirmColor ?? EditorialTokens.primary(isDark);
    final btnFg = confirmColor != null ? Colors.white : EditorialTokens.ctaFg(isDark);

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
            style: ElevatedButton.styleFrom(backgroundColor: btnColor, foregroundColor: btnFg),
            child: Text(confirmLabel, style: const TextStyle(fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );
    return ok == true;
  }

  Future<void> _confirmSignOut() async {
    final ok = await _confirmDialog(
      title: 'Are you sure?',
      message: 'Log out of your ICDL Teacher account?',
      confirmLabel: 'Yes, Log Out',
      confirmColor: AppColors.absent,
    );
    if (ok && mounted) widget.onLogout();
  }

  // ---------------------------------------------------------------------------
  // MOBBIN LEAVE REQUEST SHEET
  // ---------------------------------------------------------------------------
  List<TimetableEntry> _eligibleShiftsForLeave() {
    final byId = _todayClassAttendanceMap;
    return _todaysClasses.where((entry) {
      final rec = byId[entry.id];
      if (rec == null) return true;
      return !rec.isPresent &&
          !rec.isCheckedIn &&
          !rec.hasActiveLeave &&
          !rec.isLockedByAdmin;
    }).toList();
  }

  void _openLeaveSheet({TimetableEntry? initialShift}) {
    if (_todayRecord?.isLockedByAdmin == true || _isOnLeaveToday()) return;
    final eligibleShifts = _eligibleShiftsForLeave();
    if (eligibleShifts.isEmpty) return;

    TimetableEntry selectedShift = eligibleShifts.first;
    final preferredId = initialShift?.id ?? _selectedClassEntryId;
    if (preferredId != null) {
      for (final s in eligibleShifts) {
        if (s.id == preferredId) {
          selectedShift = s;
          break;
        }
      }
    }

    const reasons = ['Not feeling well', 'Family matter', 'Travel', 'Other'];
    String? pickedReason;
    final reasonCtrl = TextEditingController();
    final isDark = widget.isDarkMode;
    final sheetBg = isDark ? const Color(0xFF141E19) : Colors.white;
    final border = isDark ? const Color(0xFF22332F) : const Color(0xFFDDE3DE);
    final textDark = isDark ? const Color(0xFFE8F0EA) : const Color(0xFF14201A);
    final textMuted = isDark ? const Color(0xFF8FA196) : const Color(0xFF5D6B63);
    final amber = isDark ? const Color(0xFFE3A73F) : const Color(0xFFA86A0C);
    final mutedBg = EditorialTokens.surfaceMuted(isDark);

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      barrierColor: Colors.black.withValues(alpha: 0.45),
      backgroundColor: sheetBg,
      sheetAnimationStyle: AnimationStyle(
        duration: _reducedMotion ? Duration.zero : const Duration(milliseconds: 280),
        reverseDuration: _reducedMotion ? Duration.zero : const Duration(milliseconds: 200),
      ),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(14)),
      ),
      builder: (sheetCtx) => StatefulBuilder(
        builder: (ctx, setSheetState) {
          final mq = MediaQuery.of(ctx);
          final bottomInset = mq.viewInsets.bottom;
          final maxHeight = (mq.size.height * 0.90).clamp(320.0, 760.0);
          final effectiveReason = reasonCtrl.text.trim().isNotEmpty
              ? reasonCtrl.text.trim()
              : (pickedReason != null && pickedReason != 'Other' ? pickedReason! : '');
          final canSend = effectiveReason.isNotEmpty && !_isSubmittingLeave;

          return SafeArea(
            top: false,
            child: ConstrainedBox(
              constraints: BoxConstraints(maxHeight: maxHeight),
              child: Padding(
                padding: EdgeInsets.only(bottom: bottomInset),
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
                  child: Center(
                    heightFactor: 1.0,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 460),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Center(
                            child: Container(
                              width: 36,
                              height: 4,
                              decoration: BoxDecoration(
                                color: border,
                                borderRadius: BorderRadius.circular(2),
                              ),
                            ),
                          ),
                          const SizedBox(height: 10),
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      'Request shift leave',
                                      style: TextStyle(fontSize: 19, fontWeight: FontWeight.w700, color: textDark),
                                    ),
                                    const SizedBox(height: 3),
                                    Text(
                                      'Leave applies only to the selected shift. Other shifts today remain open.',
                                      style: TextStyle(fontSize: 13, height: 1.35, color: textMuted),
                                    ),
                                  ],
                                ),
                              ),
                              IconButton(
                                onPressed: _isSubmittingLeave ? null : () => Navigator.pop(ctx),
                                visualDensity: VisualDensity.compact,
                                icon: Icon(Icons.close_rounded, color: textMuted, size: 20),
                              ),
                            ],
                          ),
                          const SizedBox(height: 14),
                          Text(
                            'Select shift',
                            style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: textMuted),
                          ),
                          const SizedBox(height: 6),
                          ...eligibleShifts.map((shift) {
                            final isSel = selectedShift.id == shift.id;
                            final preset = StandardShiftSpec.matchName(shift.startTime, shift.endTime);
                            final timeLabel = preset != null
                                ? '$preset · ${shift.startTime} – ${shift.endTime} · ${shift.room}'
                                : '${shift.startTime} – ${shift.endTime} · ${shift.room}';
                            return Padding(
                              padding: const EdgeInsets.only(bottom: 6),
                              child: InkWell(
                                onTap: () => setSheetState(() => selectedShift = shift),
                                borderRadius: BorderRadius.circular(6),
                                child: Container(
                                  constraints: const BoxConstraints(minHeight: 50),
                                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                                  decoration: BoxDecoration(
                                    color: isSel ? mutedBg : Colors.transparent,
                                    borderRadius: BorderRadius.circular(6),
                                    border: Border.all(
                                      color: isSel ? amber.withValues(alpha: 0.42) : border,
                                    ),
                                  ),
                                  child: Row(
                                    children: [
                                      Icon(
                                        isSel ? Icons.radio_button_checked_rounded : Icons.radio_button_off_rounded,
                                        size: 18,
                                        color: isSel ? amber : textMuted,
                                      ),
                                      const SizedBox(width: 10),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              shift.subjectName,
                                              maxLines: 2,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                fontSize: 13.5,
                                                fontWeight: FontWeight.w700,
                                                color: textDark,
                                              ),
                                            ),
                                            const SizedBox(height: 2),
                                            Text(
                                              timeLabel,
                                              softWrap: true,
                                              style: TextStyle(
                                                fontSize: 12,
                                                color: textMuted,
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
                            );
                          }),
                          const SizedBox(height: 8),
                          Text(
                            'Quick reason',
                            style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: textMuted),
                          ),
                          const SizedBox(height: 6),
                          LayoutBuilder(
                            builder: (_, box) {
                              final singleCol = box.maxWidth < 310;
                              final itemW = singleCol
                                  ? box.maxWidth
                                  : (box.maxWidth - 8) / 2;
                              return Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                children: reasons.map((r) {
                                  final isSel = pickedReason == r;
                                  return SizedBox(
                                    width: itemW,
                                    child: InkWell(
                                      onTap: () => setSheetState(() {
                                        pickedReason = r;
                                        if (r == 'Other') {
                                          reasonCtrl.clear();
                                        } else {
                                          reasonCtrl.text = r;
                                          reasonCtrl.selection = TextSelection.fromPosition(
                                            TextPosition(offset: r.length),
                                          );
                                        }
                                      }),
                                      borderRadius: BorderRadius.circular(6),
                                      child: Container(
                                        constraints: const BoxConstraints(minHeight: 42),
                                        alignment: Alignment.centerLeft,
                                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                                        decoration: BoxDecoration(
                                          color: isSel ? mutedBg : Colors.transparent,
                                          borderRadius: BorderRadius.circular(6),
                                          border: Border.all(
                                            color: isSel ? amber.withValues(alpha: 0.42) : border,
                                            width: 1,
                                          ),
                                        ),
                                        child: Text(
                                          r,
                                          softWrap: true,
                                          style: TextStyle(
                                            fontSize: 13.5,
                                            fontWeight: isSel ? FontWeight.w700 : FontWeight.w500,
                                            color: textDark,
                                          ),
                                        ),
                                      ),
                                    ),
                                  );
                                }).toList(),
                              );
                            },
                          ),
                          const SizedBox(height: 12),
                          Text(
                            'Reason',
                            style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: textMuted),
                          ),
                          const SizedBox(height: 6),
                          TextField(
                            controller: reasonCtrl,
                            minLines: 2,
                            maxLines: 3,
                            maxLength: 500,
                            onChanged: (val) => setSheetState(() {
                              if (pickedReason != null &&
                                  pickedReason != 'Other' &&
                                  val.trim() != pickedReason) {
                                pickedReason = 'Other';
                              }
                            }),
                            style: TextStyle(fontSize: 15.5, color: textDark),
                            decoration: InputDecoration(
                              hintText: 'Write your reason for leave...',
                              hintStyle: TextStyle(fontSize: 14.5, color: textMuted),
                              counterText: '',
                              filled: true,
                              fillColor: isDark ? const Color(0xFF0D1511) : const Color(0xFFF3F5F2),
                              border: OutlineInputBorder(borderRadius: BorderRadius.circular(6)),
                              enabledBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(6),
                                borderSide: BorderSide(color: border),
                              ),
                              focusedBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(6),
                                borderSide: BorderSide(color: amber, width: 1.5),
                              ),
                              contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                            ),
                          ),
                          const SizedBox(height: 14),
                          SizedBox(
                            height: 48,
                            child: ElevatedButton(
                              onPressed: !canSend
                                  ? null
                                  : () async {
                                      final reason = effectiveReason;
                                      final shift = selectedShift;
                                      final navigator = Navigator.of(ctx);
                                      setState(() => _isSubmittingLeave = true);
                                      try {
                                        final now = DateTime.now();
                                        final res = await _service.submitShiftLeave(
                                          timetableEntryId: shift.id,
                                          reason: reason,
                                          date: now,
                                        );
                                        if (ctx.mounted) navigator.pop();
                                        if (mounted) {
                                          final newRec = ClassAttendanceRecord(
                                            id: res['attendance_id']?.toString() ??
                                                'shift-leave-${shift.id}-${now.millisecondsSinceEpoch}',
                                            timetableEntryId: shift.id,
                                            teacherId: _currentTeacher.id,
                                            teacherName: _currentTeacher.fullName,
                                            teacherIssuedId: _currentTeacher.issuedId ?? '',
                                            campusId: _campus.id,
                                            subjectName: shift.subjectName,
                                            room: shift.room,
                                            date: DateTime(now.year, now.month, now.day),
                                            scheduledStart: shift.startTime,
                                            scheduledEnd: shift.endTime,
                                            status: ClassAttendanceStatus.absent,
                                            leaveStatus: 'pending',
                                            leaveReason: reason,
                                          );
                                          setState(() {
                                            _isSubmittingLeave = false;
                                            _checkInErrorCode = null;
                                            _classActionFeedback =
                                                'Shift leave requested for ${shift.subjectName}. Other shifts remain open.';
                                            _todayClassesAttendance = [
                                              ..._todayClassesAttendance
                                                  .where((c) => c.timetableEntryId != shift.id),
                                              newRec,
                                            ];
                                          });
                                          _syncEventNotificationEngine();
                                          _syncAssignmentMonitor();
                                          _loadData();
                                        }
                                      } catch (_) {
                                        if (ctx.mounted) navigator.pop();
                                        if (mounted) {
                                          setState(() => _isSubmittingLeave = false);
                                          _triggerFailure('network_error');
                                        }
                                      }
                                    },
                              style: ElevatedButton.styleFrom(
                                backgroundColor: amber,
                                disabledBackgroundColor: amber.withValues(alpha: 0.4),
                                foregroundColor: Colors.white,
                                disabledForegroundColor: Colors.white.withValues(alpha: 0.8),
                                elevation: 0,
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
                              ),
                              child: Text(
                                _isSubmittingLeave ? 'Sending...' : 'Send shift leave request',
                                style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                              ),
                            ),
                          ),
                          const SizedBox(height: 4),
                          SizedBox(
                            height: 44,
                            child: TextButton(
                              onPressed: () => Navigator.pop(ctx),
                              style: TextButton.styleFrom(
                                foregroundColor: textMuted,
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
                              ),
                              child: const Text('Cancel', style: TextStyle(fontSize: 15)),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    ).whenComplete(reasonCtrl.dispose);
  }

  // ---------------------------------------------------------------------------
  // MAIN SHELL — Mobile-first 440px max width centered on Desktop + Bottom Nav
  // ---------------------------------------------------------------------------
  @override
  Widget build(BuildContext context) {
    final isDark = widget.isDarkMode;
    final bg = isDark ? AppColors.darkBackground : AppColors.lightBackground;
    final textDark = isDark ? AppColors.darkTextPrimary : AppColors.lightTextPrimary;
    final textSub = isDark ? AppColors.darkTextSecondary : AppColors.lightTextSecondary;
    final textMuted = isDark ? AppColors.darkTextMuted : AppColors.lightTextMuted;
    final brandColor = EditorialTokens.primary(isDark);
    final drawerBg = EditorialTokens.surface(isDark);

    return LayoutBuilder(
      builder: (context, constraints) {
        final isDesktop = constraints.maxWidth >= 880;
        final isTablet = constraints.maxWidth >= 600 && constraints.maxWidth < 880;
        final isCompact = constraints.maxWidth < 380;
        final shellMaxWidth = isDesktop
            ? 940.0
            : (isTablet ? 680.0 : math.min(constraints.maxWidth, 540.0));
        final hPad = isDesktop
            ? 28.0
            : (isTablet ? 24.0 : (constraints.maxWidth < 360 ? 12.0 : 18.0));
        final desktopNavTabs = Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _buildDesktopNavTab('Today', 0, isDark, brandColor, textDark, textMuted),
            const SizedBox(width: 6),
            _buildDesktopNavTab('Schedule', 1, isDark, brandColor, textDark, textMuted),
            const SizedBox(width: 6),
            _buildDesktopNavTab('Performance', 2, isDark, brandColor, textDark, textMuted),
          ],
        );

        final contentArea = _isLoading
            ? SingleChildScrollView(
                padding: EdgeInsets.fromLTRB(hPad, 8, hPad, 24),
                child: EditorialTeacherTodaySkeleton(isDark: isDark),
              )
            : RefreshIndicator(
                color: brandColor,
                onRefresh: _loadData,
                child: SingleChildScrollView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: EdgeInsets.fromLTRB(hPad, 8, hPad, 24),
                  child: EditorialPageTransitionSwitcher(
                    duration: const Duration(milliseconds: 190),
                    child: KeyedSubtree(
                      key: ValueKey('teacher-tab-$_selectedTabIndex'),
                      child: _buildTabContent(isDesktop, isDark, textDark, textSub, textMuted),
                    ),
                  ),
                ),
              );

        return Scaffold(
          key: _scaffoldKey,
          backgroundColor: bg,
          resizeToAvoidBottomInset: true,
          drawer: isDesktop ? null : _buildDrawer(isDark, drawerBg),
          bottomNavigationBar: isDesktop
              ? null
              : DecoratedBox(
                  decoration: BoxDecoration(
                    color: EditorialTokens.surface(isDark),
                  ),
                  child: SafeArea(
                    top: false,
                    maintainBottomViewPadding: true,
                    child: EditorialBottomNav(
                      isDark: isDark,
                      currentIndex: _selectedTabIndex,
                      onTap: (idx) => setState(() => _selectedTabIndex = idx),
                      destinations: const [
                        EditorialNavDestination(icon: Icons.home_outlined, label: 'Today'),
                        EditorialNavDestination(icon: Icons.calendar_today_outlined, label: 'Schedule'),
                        EditorialNavDestination(icon: Icons.insights_rounded, label: 'Performance'),
                      ],
                    ),
                  ),
                ),
          body: SafeArea(
            bottom: false,
            child: Center(
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: shellMaxWidth),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Container(
                        decoration: BoxDecoration(
                          border: Border(
                            bottom: BorderSide(color: EditorialTokens.border(isDark)),
                          ),
                        ),
                        padding: EdgeInsets.symmetric(horizontal: isDesktop ? 20 : 12, vertical: 10),
                        child: Row(
                          children: [
                            if (!isDesktop) ...[
                              IconButton(
                                icon: Icon(Icons.menu_rounded, size: 21, color: textDark),
                                tooltip: 'Menu',
                                style: IconButton.styleFrom(
                                  minimumSize: const Size(40, 40),
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
                                ),
                                onPressed: () => _scaffoldKey.currentState?.openDrawer(),
                              ),
                              const SizedBox(width: 6),
                            ],
                            Container(
                              width: 3,
                              height: 16,
                              decoration: BoxDecoration(
                                color: EditorialTokens.gold(isDark),
                                borderRadius: BorderRadius.circular(2),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Text(
                              'ICDL',
                              style: EditorialTokens.serifDisplay(
                                fontSize: 19,
                                color: textDark,
                                letterSpacing: 1.2,
                              ),
                            ),
                          if (isDesktop) ...[
                            const SizedBox(width: 28),
                            desktopNavTabs,
                          ],
                          const Spacer(),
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
                                      size: 22,
                                      color: unread > 0 ? brandColor : textSub,
                                    ),
                                    if (unread > 0)
                                      Positioned(
                                        right: -1,
                                        top: -1,
                                        child: Transform.rotate(
                                          angle: math.pi / 4,
                                          child: Container(
                                            width: 7,
                                            height: 7,
                                            color: brandColor,
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                                tooltip: 'Notifications',
                                style: IconButton.styleFrom(
                                  minimumSize: const Size(40, 40),
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
                                ),
                                onPressed: _showNotificationsSheet,
                              );
                            },
                          ),
                          if (!isCompact)
                            IconButton(
                              icon: Icon(
                                Icons.palette_outlined,
                                size: 21,
                                color: textSub,
                              ),
                              tooltip: 'Themes & Fonts',
                              style: IconButton.styleFrom(
                                minimumSize: const Size(40, 40),
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
                              ),
                              onPressed: () => openAppearanceCustomizerSheet(
                                context,
                                isDarkMode: isDark,
                                onToggleLightDark: widget.onToggleTheme,
                              ),
                            ),
                          IconButton(
                            icon: Icon(
                              isDark ? Icons.light_mode_outlined : Icons.dark_mode_outlined,
                              size: 21,
                              color: textSub,
                            ),
                            tooltip: isDark ? 'Switch to Light Mode' : 'Switch to Dark Mode',
                            style: IconButton.styleFrom(
                              minimumSize: const Size(40, 40),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
                            ),
                            onPressed: widget.onToggleTheme,
                          ),
                          IconButton(
                            icon: Icon(Icons.logout_rounded, size: 21, color: textSub),
                            tooltip: 'Log Out',
                            style: IconButton.styleFrom(
                              minimumSize: const Size(40, 40),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
                            ),
                            onPressed: _confirmSignOut,
                          ),
                        ],
                      ),
                    ),
                    Expanded(child: contentArea),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildDesktopNavTab(
    String label,
    int index,
    bool isDark,
    Color brandColor,
    Color textDark,
    Color textMuted,
  ) {
    final sel = _selectedTabIndex == index;
    return InkWell(
      onTap: () => setState(() => _selectedTabIndex = index),
      borderRadius: BorderRadius.circular(4),
      child: AnimatedContainer(
        duration: _reducedMotion ? Duration.zero : const Duration(milliseconds: 180),
        constraints: const BoxConstraints(minHeight: 40),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(
              color: sel ? brandColor : Colors.transparent,
              width: 2.5,
            ),
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 14,
            fontWeight: sel ? FontWeight.w700 : FontWeight.w500,
            color: sel ? textDark : textMuted,
          ),
        ),
      ),
    );
  }

  Widget _buildDrawer(bool isDark, Color drawerBg) {
    final textDark = EditorialTokens.text(isDark);
    final textMuted = EditorialTokens.subText(isDark);
    final border = EditorialTokens.border(isDark);
    final brand = EditorialTokens.primary(isDark);
    final metaParts = <String>[
      if ((_currentTeacher.issuedId ?? '').isNotEmpty) _currentTeacher.issuedId!,
      if ((_currentTeacher.department ?? '').isNotEmpty) _currentTeacher.department!,
    ];
    final metaLine = metaParts.isNotEmpty ? metaParts.join(' - ') : 'Faculty';

    return Drawer(
      width: 268,
      backgroundColor: drawerBg,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.fromLTRB(20, 52, 20, 20),
            decoration: BoxDecoration(
              border: Border(bottom: BorderSide(color: border)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'ICDL',
                  style: TextStyle(
                    color: brand,
                    fontWeight: FontWeight.w800,
                    fontSize: 20,
                    letterSpacing: 0.4,
                  ),
                ),
                const SizedBox(height: 14),
                Text(
                  _currentTeacher.fullName,
                  style: TextStyle(color: textDark, fontWeight: FontWeight.w700, fontSize: 16),
                ),
                const SizedBox(height: 4),
                EditorialRoleBadge(
                  roleValue: _currentTeacher.role.value,
                  isDark: isDark,
                  compact: true,
                ),
                const SizedBox(height: 6),
                Text(
                  metaLine,
                  style: TextStyle(color: textMuted, fontSize: 13),
                ),
              ],
            ),
          ),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.all(12),
              children: [
                _buildDrawerStatusBadge(isDark, textMuted),
                const SizedBox(height: 14),
                _buildDrawerNavItem(isDark: isDark, icon: Icons.home_outlined, label: 'Today', index: 0),
                const SizedBox(height: 4),
                _buildDrawerNavItem(
                  isDark: isDark,
                  icon: Icons.calendar_today_outlined,
                  label: 'Schedule',
                  index: 1,
                  badge: '${_timetable.length}',
                ),
                const SizedBox(height: 4),
                _buildDrawerNavItem(
                  isDark: isDark,
                  icon: Icons.insights_rounded,
                  label: 'Performance',
                  index: 2,
                  badge: '${_classHistory.isNotEmpty ? _classHistory.length : _history.length}',
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _teacherDrawerBtn(
                  isDark: isDark,
                  icon: Icons.palette_outlined,
                  label: 'Themes & Fonts',
                  onTap: () {
                    Navigator.pop(context);
                    openAppearanceCustomizerSheet(
                      context,
                      isDarkMode: isDark,
                      onToggleLightDark: widget.onToggleTheme,
                    );
                  },
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: _teacherDrawerBtn(
                        isDark: isDark,
                        icon: isDark ? Icons.light_mode_outlined : Icons.dark_mode_outlined,
                        label: isDark ? 'Light' : 'Dark',
                        onTap: widget.onToggleTheme,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: _teacherDrawerBtn(
                        isDark: isDark,
                        icon: Icons.logout_rounded,
                        label: 'Sign Out',
                        onTap: () {
                          Navigator.pop(context);
                          _confirmSignOut();
                        },
                        isDestructive: true,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDrawerNavItem({
    required bool isDark,
    required IconData icon,
    required String label,
    required int index,
    String? badge,
  }) {
    final isSelected = _selectedTabIndex == index;
    final textDark = EditorialTokens.text(isDark);
    final textMuted = EditorialTokens.subText(isDark);
    final brand = EditorialTokens.primary(isDark);
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: () {
          Navigator.pop(context);
          setState(() => _selectedTabIndex = index);
        },
        borderRadius: BorderRadius.circular(6),
        child: Container(
          constraints: const BoxConstraints(minHeight: 42),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: isSelected
                ? (isDark ? Colors.white.withValues(alpha: 0.07) : textDark.withValues(alpha: 0.05))
                : Colors.transparent,
            borderRadius: BorderRadius.circular(6),
          ),
          child: Row(
            children: [
              Icon(icon, size: 19, color: isSelected ? brand : textMuted),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  label,
                  style: TextStyle(
                    color: isSelected ? textDark : textMuted,
                    fontSize: 14,
                    fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                  ),
                ),
              ),
              if (badge != null)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                  decoration: BoxDecoration(
                    color: brand.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(5),
                  ),
                  child: Text(
                    badge,
                    style: TextStyle(color: brand, fontSize: 12, fontWeight: FontWeight.w700),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildTabContent(bool isDesktop, bool isDark, Color textDark, Color textSub, Color textMuted) {
    switch (_selectedTabIndex) {
      case 1:
        return _buildScheduleView(isDark, textDark, textSub, textMuted);
      case 2:
        return _buildPerformanceDashboardView(isDark, textDark, textSub, textMuted);
      default:
        return _buildDashboardView(isDesktop, isDark, textDark, textSub, textMuted);
    }
  }

  // ---------------------------------------------------------------------------
  // VIEW 0: TODAY — Pure Shift-Based Attendance, Schedule Strip, Leave Link
  // ---------------------------------------------------------------------------
  ClassShiftEvaluation? _pickActiveDockEvaluation(List<ClassShiftEvaluation> evals) {
    if (evals.isEmpty) return null;
    if (_selectedClassEntryId != null) {
      for (final e in evals) {
        if (e.entry.id == _selectedClassEntryId) {
          return e;
        }
      }
    }
    for (final e in evals) {
      if (e.phase == ClassShiftPhase.checkoutOpen) return e;
    }
    for (final e in evals) {
      if (e.phase == ClassShiftPhase.checkinOpen) return e;
    }
    for (final e in evals) {
      if (e.phase == ClassShiftPhase.checkedInWaiting) return e;
    }
    for (final e in evals) {
      if (e.phase == ClassShiftPhase.upcoming) return e;
    }
    return evals.last;
  }

  Widget _buildDashboardView(
    bool isDesktop,
    bool isDark,
    Color textDark,
    Color textSub,
    Color textMuted,
  ) {
    final hasClassesToday = _todaysClasses.isNotEmpty;
    final evals = hasClassesToday ? _todayClassEvaluations : const <ClassShiftEvaluation>[];
    final activeSlot = hasClassesToday ? _pickActiveDockEvaluation(evals) : null;

    final primaryColumn = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_shouldShowClosedAppAlertsBanner) ...[
          EditorialEntrance(
            index: 0,
            child: _buildClosedAppAlertsBanner(isDark, textDark, textSub),
          ),
          const SizedBox(height: 12),
        ],
        if (hasClassesToday) ...[
          EditorialEntrance(
            index: 1,
            child: _buildChronologicalClassRail(
              evals,
              activeSlot,
              isDark,
              textDark,
              textSub,
              textMuted,
            ),
          ),
          if (_classActionFeedback != null) ...[
            const SizedBox(height: 14),
            _buildClassActionSuccessBanner(isDark, textDark),
          ],
        ] else
          EditorialEntrance(
            index: 1,
            child: _buildNoShiftsTodayCard(isDark, textDark, textSub, textMuted),
          ),
        if (_checkInErrorCode != null) ...[
          const SizedBox(height: 16),
          EditorialEntrance(
            index: 0,
            slideOffsetY: 8,
            child: _buildCheckInErrorBanner(isDark),
          ),
        ],
        if (_shouldShowLeaveTrigger()) ...[
          const SizedBox(height: 18),
          EditorialEntrance(
            index: 2,
            child: _buildLeaveTriggerButton(isDark, textDark, textMuted),
          ),
        ],
      ],
    );

    final showWeekPreview =
        _activeSelectedWeekDay != _clockNow.weekday || !hasClassesToday;

    final secondaryColumn = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        EditorialEntrance(
          index: 3,
          child: _buildThisWeekSection(isDark, textDark, textMuted),
        ),
        if (showWeekPreview) ...[
          const SizedBox(height: 10),
          EditorialEntrance(
            index: 4,
            child: _buildTodaysClassesPreview(isDark, textDark, textSub, textMuted),
          ),
        ],
      ],
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        EditorialEntrance(
          index: 0,
          child: _buildCompactProfileHeader(isDark, textDark, textSub, textMuted),
        ),
        SizedBox(height: isDesktop ? 20 : 12),
        if (isDesktop)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(flex: 6, child: primaryColumn),
              const SizedBox(width: 24),
              Expanded(flex: 5, child: secondaryColumn),
            ],
          )
        else ...[
          primaryColumn,
          const SizedBox(height: 16),
          secondaryColumn,
        ],
      ],
    );
  }

  Widget _buildClosedAppAlertsBanner(bool isDark, Color textDark, Color textSub) {
    final border = isDark ? AppColors.darkBorder : AppColors.lightBorder;
    final brand = EditorialTokens.primary(isDark);
    final iconCol = EditorialTokens.gold(isDark);
    final ctaFg = EditorialTokens.ctaFg(isDark);
    final softBg = isDark ? AppColors.darkCard : AppColors.lightCard;

    final bool needsIosHomeScreen =
        kIsWeb && _isIosWeb && !_notifications.isWebStandalonePwa;
    final bool needsAndroidPermission =
        !kIsWeb && defaultTargetPlatform == TargetPlatform.android && !_hasNotificationPermission;
    final bool needsAndroidOverlay =
        !kIsWeb && defaultTargetPlatform == TargetPlatform.android && !_canDrawOverlays;
    final bool needsBatteryUnrestricted =
        !kIsWeb && defaultTargetPlatform == TargetPlatform.android && !_ignoringBatteryOptimizations;
    final bool needsHuaweiSetup = !kIsWeb &&
        defaultTargetPlatform == TargetPlatform.android &&
        _isHuaweiDevice &&
        !_ignoringBatteryOptimizations;
    final bool needsAndroidExactAlarms =
        !kIsWeb && defaultTargetPlatform == TargetPlatform.android && !_canScheduleExactAlarms;

    final String title;
    final String subtitle;
    final String ctaLabel;
    final IconData iconData;

    if (needsIosHomeScreen) {
      title = 'Add ICDL to Home Screen';
      subtitle = 'Required on iOS for closed-app alerts.';
      ctaLabel = 'How';
      iconData = Icons.add_to_home_screen_rounded;
    } else if (needsAndroidPermission) {
      title = 'Allow Notifications';
      subtitle = '15m pre-shift check-in alerts.';
      ctaLabel = _isActivatingPushAlerts ? 'Saving...' : 'Allow';
      iconData = Icons.notifications_active_outlined;
    } else if (needsAndroidOverlay) {
      title = 'Allow Display Over Apps';
      subtitle = 'Needed for closed-app popup alerts.';
      ctaLabel = 'Setup';
      iconData = Icons.layers_outlined;
    } else if (needsHuaweiSetup || needsBatteryUnrestricted) {
      title = needsHuaweiSetup ? 'Keep Class Alerts Active' : 'Unrestricted Battery';
      subtitle = needsHuaweiSetup
          ? 'Manual App Launch & Unrestricted battery.'
          : 'Prevent Android pausing closed-app alerts.';
      ctaLabel = 'Setup';
      iconData = Icons.battery_saver_outlined;
    } else if (needsAndroidExactAlarms) {
      title = 'Allow Exact Alarms';
      subtitle = 'Fire class alerts on exact minute.';
      ctaLabel = 'Allow';
      iconData = Icons.alarm_on_outlined;
    } else {
      title = 'Enable Closed-App Alerts';
      subtitle = '15m pre-shift check-in reminders.';
      ctaLabel = _isActivatingPushAlerts ? 'Saving...' : 'Enable';
      iconData = Icons.notifications_active_outlined;
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final actionButton = ElevatedButton(
          onPressed: _isActivatingPushAlerts ? null : _handleEnableClosedAppAlerts,
          style: ElevatedButton.styleFrom(
            backgroundColor: brand,
            foregroundColor: ctaFg,
            elevation: 0,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            minimumSize: const Size(0, 32),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
          ),
          child: Text(
            ctaLabel,
            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
          ),
        );

        return Tooltip(
          message: subtitle,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
            decoration: BoxDecoration(
              color: softBg,
              borderRadius: BorderRadius.circular(6),
              border: Border.all(color: border),
            ),
            child: Row(
              children: [
                Icon(iconData, color: iconCol, size: 18),
                const SizedBox(width: 9),
                Expanded(
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: textDark),
                  ),
                ),
                const SizedBox(width: 8),
                actionButton,
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildClassActionSuccessBanner(bool isDark, Color textDark) {
    final brand = isDark ? AppColors.darkPrimary : AppColors.lightPrimary;
    final soft = isDark ? AppColors.darkEmeraldSoft : AppColors.emeraldSoft;
    return _buildLeftAccentFrame(
      accentColor: brand,
      backgroundColor: soft,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 14, 12),
        child: Row(
          children: [
            Icon(Icons.check_circle_outline_rounded, size: 18, color: brand),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                _classActionFeedback ?? '',
                style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: textDark),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildChronologicalClassRail(
    List<ClassShiftEvaluation> evals,
    ClassShiftEvaluation? activeSlot,
    bool isDark,
    Color textDark,
    Color textSub,
    Color textMuted,
  ) {
    final cardBg = isDark ? AppColors.darkCard : AppColors.lightCard;
    final border = isDark ? AppColors.darkBorder : AppColors.lightBorder;
    final brand = EditorialTokens.primary(isDark);
    final greenFill = isDark ? const Color(0xFF059669) : const Color(0xFF047857);
    final redFill = isDark ? const Color(0xFFDC2626) : const Color(0xFFC62828);
    final amber = isDark ? AppColors.leaveDark : AppColors.leave;
    final isMobileWidth = MediaQuery.sizeOf(context).width < 600;
    final double outerRing = isMobileWidth ? 156 : 184;
    final double midRing = isMobileWidth ? 144 : 170;
    final double innerCircle = isMobileWidth ? 130 : 154;

    final selected = activeSlot ?? evals.first;
    final presentCount = evals.where((e) => e.phase == ClassShiftPhase.present).length;

    final String? matchedPreset =
        StandardShiftSpec.matchName(selected.entry.startTime, selected.entry.endTime);
    final String selectedHeader = matchedPreset != null
        ? '$matchedPreset · ${selected.entry.startTime} – ${selected.entry.endTime}'
        : '${selected.entry.startTime} – ${selected.entry.endTime}';

    final bool heroIsPresent = selected.phase == ClassShiftPhase.present;
    final bool heroIsLeave = selected.phase == ClassShiftPhase.leave;
    final bool heroCanTap =
        selected.actionType == 'CHECK_IN' && _activeClassActionId == null;
    final bool heroIsBusy = _activeClassActionId == selected.entry.id;

    final Color circleColor = heroIsPresent
        ? greenFill
        : (heroIsLeave ? amber : redFill);
    final Color ringColor = heroIsPresent
        ? brand
        : (heroIsLeave ? amber : redFill);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Expanded(
              child: Text(
                "Today's Shifts (${evals.length})",
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.1,
                  color: textDark,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Text(
              '$presentCount / ${evals.length} Present',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: presentCount == evals.length ? brand : textSub,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),

        // -------------------------------------------------------------------
        // HERO CIRCULAR SHIFT ATTENDANCE CARD (RED UNTIL MARKED -> GREEN)
        // -------------------------------------------------------------------
        Container(
          padding: isMobileWidth
              ? const EdgeInsets.fromLTRB(14, 15, 14, 12)
              : const EdgeInsets.fromLTRB(20, 20, 20, 18),
          decoration: BoxDecoration(
            color: cardBg,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: border, width: 1.2),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Text(
                selectedHeader,
                textAlign: TextAlign.center,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.2,
                  color: ringColor,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              const SizedBox(height: 3),
              Text(
                selected.entry.subjectName,
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: EditorialTokens.serifDisplay(
                  fontSize: isMobileWidth ? 18.5 : 21,
                  color: textDark,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                selected.entry.room,
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 12, color: textMuted),
              ),
              SizedBox(height: isMobileWidth ? 14 : 18),

              // Concentric Circular Check-In Button
              Semantics(
                button: true,
                label: heroIsPresent
                    ? 'Present at ${selected.inLabel}'
                    : (heroCanTap ? 'Tap to check in' : selected.badgeLabel),
                child: GestureDetector(
                  onTap: heroCanTap ? () => _handleClassAttendanceAction(selected) : null,
                  child: AnimatedContainer(
                    duration: _reducedMotion
                        ? Duration.zero
                        : const Duration(milliseconds: 260),
                    width: outerRing,
                    height: outerRing,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: ringColor.withValues(alpha: 0.24),
                        width: 1.5,
                      ),
                    ),
                    child: AnimatedContainer(
                      duration: _reducedMotion
                          ? Duration.zero
                          : const Duration(milliseconds: 260),
                      width: midRing,
                      height: midRing,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(color: ringColor, width: 2.5),
                      ),
                      child: AnimatedContainer(
                        duration: _reducedMotion
                            ? Duration.zero
                            : const Duration(milliseconds: 260),
                        width: innerCircle,
                        height: innerCircle,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: heroIsLeave || selected.phase == ClassShiftPhase.missed || selected.phase == ClassShiftPhase.upcoming
                              ? circleColor.withValues(alpha: isDark ? 0.85 : 0.90)
                              : circleColor,
                        ),
                        child: heroIsBusy
                            ? const SizedBox(
                                width: 28,
                                height: 28,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2.6,
                                  color: Colors.white,
                                ),
                              )
                            : Padding(
                                padding: const EdgeInsets.all(10),
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    if (heroIsPresent) ...[
                                      Icon(Icons.check_rounded, size: isMobileWidth ? 32 : 36, color: Colors.white),
                                      const SizedBox(height: 3),
                                      Text(
                                        'Present',
                                        textAlign: TextAlign.center,
                                        style: TextStyle(
                                          fontSize: isMobileWidth ? 15.5 : 17,
                                          fontWeight: FontWeight.w800,
                                          color: Colors.white,
                                        ),
                                      ),
                                      const SizedBox(height: 1),
                                      Text(
                                        selected.inLabel,
                                        textAlign: TextAlign.center,
                                        style: TextStyle(
                                          fontSize: 11.5,
                                          fontWeight: FontWeight.w600,
                                          color: Colors.white.withValues(alpha: 0.9),
                                          fontFeatures: const [FontFeature.tabularFigures()],
                                        ),
                                      ),
                                    ] else if (heroIsLeave) ...[
                                      const Icon(Icons.event_busy_outlined, size: 26, color: Colors.white),
                                      const SizedBox(height: 4),
                                      Text(
                                        selected.badgeLabel,
                                        textAlign: TextAlign.center,
                                        style: const TextStyle(
                                          fontSize: 14.5,
                                          fontWeight: FontWeight.w800,
                                          color: Colors.white,
                                        ),
                                      ),
                                    ] else if (heroCanTap) ...[
                                      Text(
                                        'Tap to\ncheck in',
                                        textAlign: TextAlign.center,
                                        style: TextStyle(
                                          fontSize: isMobileWidth ? 16 : 18.5,
                                          height: 1.18,
                                          fontWeight: FontWeight.w800,
                                          color: Colors.white,
                                        ),
                                      ),
                                      const SizedBox(height: 4),
                                      Text(
                                        '10m GPS',
                                        style: TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w600,
                                          color: Colors.white.withValues(alpha: 0.85),
                                        ),
                                      ),
                                    ] else ...[
                                      Text(
                                        selected.phase == ClassShiftPhase.upcoming
                                            ? 'Not Open'
                                            : selected.badgeLabel,
                                        textAlign: TextAlign.center,
                                        style: TextStyle(
                                          fontSize: isMobileWidth ? 14.5 : 16,
                                          fontWeight: FontWeight.w800,
                                          color: Colors.white,
                                        ),
                                      ),
                                      const SizedBox(height: 3),
                                      Text(
                                        selected.inLabel,
                                        textAlign: TextAlign.center,
                                        style: TextStyle(
                                          fontSize: 11.5,
                                          fontWeight: FontWeight.w600,
                                          color: Colors.white.withValues(alpha: 0.88),
                                          fontFeatures: const [FontFeature.tabularFigures()],
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              TextButton(
                onPressed: () => _openShiftDetailSheet(selected.entry, slot: selected, isForToday: true),
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  minimumSize: const Size(0, 30),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
                ),
                child: Text(
                  'Shift details',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: textMuted),
                ),
              ),
            ],
          ),
        ),

        const SizedBox(height: 10),

        // -------------------------------------------------------------------
        // ALL SHIFTS FOR TODAY — FIXED-HEIGHT CARDS WITH RED -> GREEN CIRCLE
        // -------------------------------------------------------------------
        for (int i = 0; i < evals.length; i++) ...[
          Builder(
            builder: (context) {
              final slot = evals[i];
              final isLast = i == evals.length - 1;
              final isTargeted = selected.entry.id == slot.entry.id;
              final isMarked = slot.phase == ClassShiftPhase.present;
              final isLeave = slot.phase == ClassShiftPhase.leave;
              final isBusy = _activeClassActionId == slot.entry.id;
              final canQuickTap = slot.actionType == 'CHECK_IN' && _activeClassActionId == null;

              final presetName = StandardShiftSpec.matchName(
                slot.entry.startTime,
                slot.entry.endTime,
              );
              final shiftLine = presetName != null
                  ? '$presetName · ${slot.entry.startTime} – ${slot.entry.endTime}'
                  : '${slot.entry.startTime} – ${slot.entry.endTime}';

              final Color dotCircleColor = isMarked
                  ? greenFill
                  : (isLeave ? amber : redFill);

              return Padding(
                padding: EdgeInsets.only(bottom: isLast ? 0 : 8),
                child: Material(
                  color: Colors.transparent,
                  child: InkWell(
                    onTap: () => setState(() => _selectedClassEntryId = slot.entry.id),
                    borderRadius: BorderRadius.circular(6),
                    child: AnimatedContainer(
                      duration: _reducedMotion
                          ? Duration.zero
                          : const Duration(milliseconds: 160),
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                      decoration: BoxDecoration(
                        color: isTargeted
                            ? brand.withValues(alpha: isDark ? 0.10 : 0.05)
                            : cardBg,
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(
                          color: isTargeted ? brand : border,
                          width: 1.2,
                        ),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  slot.entry.subjectName,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w700,
                                    color: textDark,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  isMarked
                                      ? '$shiftLine · In ${slot.inLabel}'
                                      : '$shiftLine · ${slot.entry.room}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    color: textSub,
                                    fontFeatures: const [FontFeature.tabularFigures()],
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 10),
                          GestureDetector(
                            onTap: canQuickTap
                                ? () {
                                    setState(() => _selectedClassEntryId = slot.entry.id);
                                    _handleClassAttendanceAction(slot);
                                  }
                                : () => setState(() => _selectedClassEntryId = slot.entry.id),
                            child: Container(
                              width: 32,
                              height: 32,
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: dotCircleColor,
                              ),
                              child: isBusy
                                  ? const SizedBox(
                                      width: 14,
                                      height: 14,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                        color: Colors.white,
                                      ),
                                    )
                                  : Icon(
                                      isMarked
                                          ? Icons.check_rounded
                                          : (isLeave
                                              ? Icons.event_busy_outlined
                                              : Icons.touch_app_rounded),
                                      size: 16,
                                      color: Colors.white,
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
        ],
      ],
    );
  }

  bool _shouldShowLeaveTrigger() {
    if (_isOnLeaveToday()) return false;
    if (_todayRecord?.isLockedByAdmin == true) return false;
    return _eligibleShiftsForLeave().isNotEmpty;
  }

  Widget _buildCompactProfileHeader(bool isDark, Color textDark, Color textSub, Color textMuted) {
    final now = _clockNow;
    const weekdays = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'];
    const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    final dateStr =
        '${weekdays[now.weekday % 7]}, ${now.day} ${months[(now.month - 1).clamp(0, 11)]}';
    final hijriStr = HijriCalendarHelper.formatMonthYear(now);
    final goldCol = EditorialTokens.gold(isDark);

    final metaParts = <String>[
      if ((_currentTeacher.issuedId ?? '').isNotEmpty) _currentTeacher.issuedId!,
      if ((_currentTeacher.department ?? '').isNotEmpty) _currentTeacher.department!,
    ];
    final metaLine = metaParts.isNotEmpty ? metaParts.join(' · ') : 'Faculty';

    return LayoutBuilder(
      builder: (context, constraints) {
        final nameFontSize = constraints.maxWidth < 360
            ? 20.0
            : (constraints.maxWidth < 600 ? 22.0 : 28.0);

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 5,
              runSpacing: 2,
              children: [
                Text(
                  'السلام عليكم',
                  style: TextStyle(
                    fontFamily: 'Amiri',
                    fontFamilyFallback: EditorialTokens.serifFallback,
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: goldCol,
                  ),
                ),
                Text(
                  '· $dateStr · $hijriStr',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w500,
                    color: textMuted,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 3),
            Text(
              _currentTeacher.fullName,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: EditorialTokens.serifDisplay(
                fontSize: nameFontSize,
                height: 1.12,
                color: textDark,
                letterSpacing: -0.35,
              ),
            ),
            const SizedBox(height: 5),
            Wrap(
              spacing: 7,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                EditorialRoleBadge(
                  roleValue: _currentTeacher.role.value,
                  isDark: isDark,
                ),
                Text(
                  metaLine,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w500,
                    color: textMuted,
                  ),
                ),
              ],
            ),
          ],
        );
      },
    );
  }

  Widget _buildNoShiftsTodayCard(
    bool isDark,
    Color textDark,
    Color textSub,
    Color textMuted,
  ) {
    final cardBg = EditorialTokens.surface(isDark);
    final border = isDark ? AppColors.darkBorder : AppColors.lightBorder;
    final brand = isDark ? AppColors.darkPrimary : AppColors.lightPrimary;
    final amber = isDark ? AppColors.leaveDark : AppColors.leave;

    final rec = _todayRecord;
    final isApprovedLeave = rec?.status == AttendanceStatus.leave;
    final isPendingLeave = rec?.isLeavePending == true;

    String? eyebrow;
    String headline = 'No shifts scheduled today';
    String detail = 'Open your full schedule to view assigned shifts or request leave.';
    String? nextSubject;
    String? nextMeta;
    Color accent = brand;

    if (isApprovedLeave) {
      eyebrow = 'Leave approved';
      headline = 'On approved leave today';
      detail = (rec?.leaveReason ?? '').isNotEmpty ? rec!.leaveReason! : 'Leave recorded for today.';
      accent = amber;
    } else if (isPendingLeave) {
      eyebrow = 'Leave pending';
      headline = 'Leave request awaiting review';
      detail = (rec?.leaveReason ?? '').isNotEmpty ? rec!.leaveReason! : 'Submitted to Super Admin.';
      accent = amber;
    } else if (_timetable.isNotEmpty) {
      const dayNames = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];
      final todayWd = _clockNow.weekday;
      for (int offset = 1; offset <= 7; offset++) {
        final nextWd = ((todayWd - 1 + offset) % 7) + 1;
        final upcoming = _classesForWeekday(nextWd);
        if (upcoming.isNotEmpty) {
          final nextSlot = upcoming.first;
          eyebrow = 'Next shift · ${dayNames[nextWd - 1]} ${nextSlot.startTime}';
          nextSubject = nextSlot.subjectName;
          nextMeta = nextSlot.room;
          detail = '${nextSlot.subjectName} · ${nextSlot.room}';
          break;
        }
      }
    }

    return Container(
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(EditorialTokens.cardRadius),
        border: Border.all(color: border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          if (eyebrow != null) ...[
            Text(
              eyebrow,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: nextSubject != null ? textMuted : accent,
              ),
            ),
            const SizedBox(height: 8),
          ],
          Text(
            headline,
            textAlign: TextAlign.center,
            style: EditorialTokens.serifDisplay(
              fontSize: 21,
              color: textDark,
            ),
          ),
          const SizedBox(height: 6),
          if (nextSubject != null && nextMeta != null) ...[
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(Icons.location_on_outlined, size: 14, color: textMuted),
                const SizedBox(width: 4),
                Flexible(
                  child: Text(
                    '$nextSubject · $nextMeta',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 13.5, color: textSub),
                  ),
                ),
              ],
            ),
          ] else
            Text(
              detail,
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 13.5, height: 1.45, color: textSub),
            ),
          const SizedBox(height: 18),
          SizedBox(
            width: double.infinity,
            height: 46,
            child: ElevatedButton.icon(
              onPressed: () => setState(() => _selectedTabIndex = 1),
              icon: const Icon(Icons.calendar_today_outlined, size: 16),
              label: const Text(
                'View full schedule',
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
              ),
              style: ElevatedButton.styleFrom(
                backgroundColor: EditorialTokens.primary(isDark),
                foregroundColor: EditorialTokens.ctaFg(isDark),
                elevation: 0,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLeftAccentFrame({
    required Color accentColor,
    required Color backgroundColor,
    Color? borderColor,
    required Widget child,
  }) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(4),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: backgroundColor,
          borderRadius: BorderRadius.circular(4),
          border: borderColor != null ? Border.all(color: borderColor) : null,
        ),
        child: Stack(
          children: [
            Positioned(
              left: 0,
              top: 0,
              bottom: 0,
              width: 4,
              child: ColoredBox(color: accentColor),
            ),
            child,
          ],
        ),
      ),
    );
  }

  Widget _buildLeaveTriggerButton(bool isDark, Color textDark, Color textMuted) {
    final border = isDark ? AppColors.darkBorder : AppColors.lightBorder;
    final cardBg = isDark ? AppColors.darkCard : AppColors.lightCard;
    final brand = EditorialTokens.primary(isDark);

    return EditorialPressScale(
      onTap: _isSubmittingLeave ? null : _openLeaveSheet,
      child: Semantics(
        button: true,
        label: "Can't make it today? Send a leave request",
        child: Container(
          decoration: BoxDecoration(
            color: cardBg,
            borderRadius: BorderRadius.circular(6),
            border: Border.all(color: border),
          ),
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              onTap: _isSubmittingLeave ? null : _openLeaveSheet,
              borderRadius: BorderRadius.circular(6),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 50),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                  child: Row(
                    children: [
                      Icon(Icons.event_busy_outlined, color: textMuted, size: 18),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          'Need leave for a specific shift?',
                          style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: textDark),
                        ),
                      ),
                      Text(
                        'Request',
                        style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: brand),
                      ),
                      const SizedBox(width: 4),
                      Icon(Icons.chevron_right_rounded, color: brand, size: 18),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildThisWeekSection(bool isDark, Color textDark, Color textMuted) {
    final brandColor = EditorialTokens.primary(isDark);
    final cardBg = EditorialTokens.surface(isDark);
    final border = EditorialTokens.border(isDark);

    final now = _clockNow;
    final today = DateTime(now.year, now.month, now.day);
    final monday = today.subtract(Duration(days: (today.weekday - 1) % 7));
    const dayLabels = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    final activeWeekday = _activeSelectedWeekDay;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(
              child: Text(
                'This week',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: textDark),
              ),
            ),
            const SizedBox(width: 8),
            InkWell(
              onTap: () => setState(() => _selectedTabIndex = 1),
              borderRadius: BorderRadius.circular(6),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      'Full schedule',
                      style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: brandColor),
                    ),
                    const SizedBox(width: 4),
                    Icon(Icons.arrow_forward_rounded, size: 15, color: brandColor),
                  ],
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        LayoutBuilder(
          builder: (context, weekConstraints) {
            final narrowWeek = weekConstraints.maxWidth < 340;
            return Row(
              children: List.generate(7, (i) {
                final dayDate = monday.add(Duration(days: i));
                final weekdayNum = dayDate.weekday;
                final isToday = dayDate.year == today.year &&
                    dayDate.month == today.month &&
                    dayDate.day == today.day;
                final isSelected = activeWeekday == weekdayNum;
                final hasDayClasses = _classesForWeekday(weekdayNum).isNotEmpty;

                final Color mutedTileBg = EditorialTokens.surfaceMuted(isDark);
                final Color tileBg = isSelected
                    ? (isToday
                        ? brandColor.withValues(alpha: isDark ? 0.22 : 0.13)
                        : mutedTileBg)
                    : cardBg;
                final Color tileBorder = isSelected
                    ? brandColor.withValues(alpha: 0.36)
                    : (isToday ? brandColor.withValues(alpha: 0.28) : border);
                final Color topTextColor = isSelected ? textDark : textMuted;
                final Color numTextColor = textDark;

                return Expanded(
                  child: Padding(
                    padding: EdgeInsets.only(right: i == 6 ? 0 : (narrowWeek ? 2 : 4)),
                    child: Material(
                      color: Colors.transparent,
                      child: InkWell(
                        onTap: () => setState(() => _selectedWeekDay = weekdayNum),
                        borderRadius: BorderRadius.circular(6),
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 140),
                          padding: EdgeInsets.symmetric(vertical: narrowWeek ? 6 : 8),
                          decoration: BoxDecoration(
                            color: tileBg,
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(
                              color: tileBorder,
                              width: 1.0,
                            ),
                          ),
                          child: Column(
                            children: [
                              Text(
                                dayLabels[i],
                                style: TextStyle(
                                  fontSize: narrowWeek ? 10 : 11,
                                  fontWeight: FontWeight.w600,
                                  color: topTextColor,
                                ),
                              ),
                              const SizedBox(height: 3),
                              Text(
                                '${dayDate.day}',
                                style: TextStyle(
                                  fontSize: narrowWeek ? 14 : 15.5,
                                  fontWeight: FontWeight.w800,
                                  color: numTextColor,
                                  fontFeatures: const [FontFeature.tabularFigures()],
                                ),
                              ),
                              const SizedBox(height: 3),
                              Container(
                                width: 4,
                                height: 4,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: hasDayClasses ? brandColor : Colors.transparent,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              }),
            );
          },
        ),
      ],
    );
  }

  String _format24Time(DateTime dt) {
    final local = CampusTime.toCampusIst(dt);
    return '${local.hour.toString().padLeft(2, '0')}:${local.minute.toString().padLeft(2, '0')}';
  }

  Widget _buildTodaysClassesPreview(bool isDark, Color textDark, Color textSub, Color textMuted) {
    final cardBg = EditorialTokens.surface(isDark);
    final cardBorder = EditorialTokens.border(isDark);
    final brandColor = EditorialTokens.primary(isDark);
    final selectedWeekday = _activeSelectedWeekDay;
    final isViewingToday = selectedWeekday == _clockNow.weekday;
    final classes = _classesForWeekday(selectedWeekday);
    const fullWeekdays = [
      'Monday',
      'Tuesday',
      'Wednesday',
      'Thursday',
      'Friday',
      'Saturday',
      'Sunday',
    ];
    final dayLabel = fullWeekdays[(selectedWeekday - 1).clamp(0, 6)];

    if (classes.isEmpty) {
      return RepaintBoundary(
        child: CustomPaint(
          painter: _DashedBorderPainter(color: cardBorder, radius: 10),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            child: Text(
              isViewingToday
                  ? 'No classes scheduled today.'
                  : 'No classes scheduled on $dayLabel.',
              style: TextStyle(fontSize: 14, color: textMuted),
            ),
          ),
        ),
      );
    }

    final evalById = isViewingToday
        ? {for (final e in _todayClassEvaluations) e.entry.id: e}
        : const <String, ClassShiftEvaluation>{};

    return Container(
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: cardBorder),
      ),
      child: ListView.separated(
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        itemCount: classes.length,
        separatorBuilder: (_, _) => Divider(height: 1, color: cardBorder),
        itemBuilder: (_, idx) {
          final item = classes[idx];
          final slot = evalById[item.id];
          final hintText = '${item.startTime} – ${item.endTime} · ${item.room}';

          return Material(
            color: Colors.transparent,
            child: InkWell(
              onTap: () => _openShiftDetailSheet(
                item,
                slot: slot,
                isForToday: isViewingToday,
              ),
              borderRadius: BorderRadius.circular(6),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 13, 10, 13),
                child: Row(
                  children: [
                    Icon(Icons.schedule_outlined, size: 17, color: brandColor),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            item.subjectName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: textDark),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            hintText,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12,
                              color: textMuted,
                              fontFeatures: const [FontFeature.tabularFigures()],
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      icon: Icon(Icons.chevron_right_rounded, size: 19, color: textMuted),
                      tooltip: 'Shift details',
                      onPressed: () => _openShiftDetailSheet(
                        item,
                        slot: slot,
                        isForToday: isViewingToday,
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

  String _formatReminderClock(DateTime dt) =>
      CampusTime.formatTime12(dt, padHour: false);

  void _openShiftDetailSheet(
    TimetableEntry entry, {
    ClassShiftEvaluation? slot,
    required bool isForToday,
  }) {
    final isDark = widget.isDarkMode;
    final sheetBg = isDark ? AppColors.darkCard : AppColors.lightCard;
    final mutedBg = isDark ? AppColors.darkCardMuted : AppColors.lightCardMuted;
    final border = isDark ? AppColors.darkBorder : AppColors.lightBorder;
    final textDark = isDark ? AppColors.darkTextPrimary : AppColors.lightTextPrimary;
    final textSub = isDark ? AppColors.darkTextSecondary : AppColors.lightTextSecondary;
    final brand = isDark ? AppColors.darkPrimary : AppColors.lightPrimary;
    final btnFg = isDark ? const Color(0xFF06281C) : Colors.white;

    final canCheckInOrOut = slot != null && slot.actionType != null && isForToday;
    final reminderHm = NotificationService.parseTimeOfDay(entry.startTime);
    final reminderStr = reminderHm != null
        ? _formatReminderClock(
            DateTime(2026, 1, 1, reminderHm.hour, reminderHm.minute)
                .subtract(const Duration(minutes: 15)),
          )
        : '15m before start';

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: sheetBg,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (ctx) => SafeArea(
        top: false,
        child: Center(
          heightFactor: 1.0,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(18, 12, 18, 22),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Center(
                    child: Container(
                      width: 36,
                      height: 4,
                      decoration: BoxDecoration(
                        color: border,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        width: 40,
                        height: 40,
                        decoration: BoxDecoration(
                          color: brand.withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Icon(Icons.event_available_outlined, color: brand, size: 20),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              entry.subjectName,
                              style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: textDark),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              '${entry.dayOfWeek} · ${entry.room}',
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
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: mutedBg,
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(color: border),
                    ),
                    child: Column(
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text('Shift Window', style: TextStyle(fontSize: 12.5, color: textSub)),
                            const SizedBox(width: 12), Flexible(child: Text(
                              '${entry.startTime} – ${entry.endTime}',
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                                color: textDark,
                                fontFeatures: const [FontFeature.tabularFigures()],
                              ),
                            )),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text('Check-In Alert', style: TextStyle(fontSize: 12.5, color: textSub)),
                            const SizedBox(width: 12), Flexible(child: Text(
                              '15m before ($reminderStr)',
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w700,
                                color: brand,
                                fontFeatures: const [FontFeature.tabularFigures()],
                              ),
                            )),
                          ],
                        ),
                        if (slot != null) ...[
                          const SizedBox(height: 8),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text('Check-In Status', style: TextStyle(fontSize: 12.5, color: textSub)),
                              const SizedBox(width: 12), Flexible(child: Text(
                                '${slot.badgeLabel} (${slot.inLabel})',
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w700,
                                  color: textDark,
                                  fontFeatures: const [FontFeature.tabularFigures()],
                                ),
                              )),
                            ],
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                  if (canCheckInOrOut)
                    SizedBox(
                      height: 46,
                      child: ElevatedButton.icon(
                        onPressed: () {
                          Navigator.pop(ctx);
                          setState(() => _selectedClassEntryId = entry.id);
                          _handleClassAttendanceAction(slot);
                        },
                        icon: const Icon(Icons.my_location_outlined, size: 18),
                        label: const Text(
                          'Check In at Campus',
                          style: TextStyle(fontWeight: FontWeight.w800),
                        ),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: brand,
                          foregroundColor: btnFg,
                          elevation: 0,
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
                        ),
                      ),
                    )
                  else
                    Row(
                      children: [
                        if (isForToday && slot != null) ...[
                          Expanded(
                            child: ElevatedButton(
                              onPressed: () {
                                Navigator.pop(ctx);
                                setState(() => _selectedClassEntryId = entry.id);
                              },
                              style: ElevatedButton.styleFrom(
                                backgroundColor: mutedBg,
                                foregroundColor: textDark,
                                elevation: 0,
                                padding: const EdgeInsets.symmetric(vertical: 12),
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
                              ),
                              child: const Text('Select Shift', style: TextStyle(fontWeight: FontWeight.w700)),
                            ),
                          ),
                          const SizedBox(width: 10),
                          if (slot.record?.isPresent != true &&
                              slot.record?.isCheckedIn != true &&
                              slot.record?.hasActiveLeave != true &&
                              slot.record?.isLockedByAdmin != true &&
                              !_isOnLeaveToday()) ...[
                            Expanded(
                              child: ElevatedButton(
                                onPressed: () {
                                  Navigator.pop(ctx);
                                  _openLeaveSheet(initialShift: entry);
                                },
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: mutedBg,
                                  foregroundColor: textDark,
                                  elevation: 0,
                                  padding: const EdgeInsets.symmetric(vertical: 12),
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
                                ),
                                child: const Text('Request Leave', style: TextStyle(fontWeight: FontWeight.w700)),
                              ),
                            ),
                            const SizedBox(width: 10),
                          ],
                        ],
                        Expanded(
                          child: ElevatedButton(
                            onPressed: () {
                              Navigator.pop(ctx);
                              setState(() => _selectedTabIndex = 1);
                            },
                            style: ElevatedButton.styleFrom(
                              backgroundColor: brand.withValues(alpha: isDark ? 0.22 : 0.12),
                              foregroundColor: textDark,
                              elevation: 0,
                              padding: const EdgeInsets.symmetric(vertical: 12),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
                            ),
                            child: const Text('Open Full Schedule', style: TextStyle(fontWeight: FontWeight.w700)),
                          ),
                        ),
                      ],
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildScheduleView(bool isDark, Color textDark, Color textSub, Color textMuted) {
    final cardBg = isDark ? AppColors.darkCard : AppColors.lightCard;
    final cardBorder = isDark ? AppColors.darkBorder : AppColors.lightBorder;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 12, bottom: 10),
          child: Text(
            'Schedule',
            style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: textDark),
          ),
        ),
        if (_timetable.isEmpty)
          EditorialEntrance(
            index: 0,
            child: RepaintBoundary(
              child: CustomPaint(
                painter: _DashedBorderPainter(color: cardBorder, radius: 4),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                  child: Text(
                    'No classes scheduled.',
                    style: TextStyle(fontSize: 14, color: textMuted),
                  ),
                ),
              ),
            ),
          )
        else
          EditorialEntrance(
            index: 0,
            child: Container(
              decoration: BoxDecoration(
                color: cardBg,
                borderRadius: BorderRadius.circular(6),
                border: Border.all(color: cardBorder),
              ),
              child: ListView.separated(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                itemCount: _timetable.length,
                separatorBuilder: (_, _) => Divider(height: 1, color: cardBorder),
                itemBuilder: (_, i) {
                  final item = _timetable[i];
                  final shortDay = TimetableEntry.formatShortDay(item.dayOfWeek);
                  final startShort = item.startTime.split(' ').first;
                  return EditorialEntrance(
                    index: i,
                    slideOffsetY: 6,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          SizedBox(
                            width: 72,
                            child: Text(
                              '$shortDay\n$startShort',
                              style: TextStyle(
                                fontSize: 13,
                                height: 1.35,
                                color: textMuted,
                                fontFeatures: const [FontFeature.tabularFigures()],
                              ),
                            ),
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  item.subjectName,
                                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: textDark),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  item.room,
                                  style: TextStyle(fontSize: 13, color: textMuted),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
      ],
    );
  }

  // ---------------------------------------------------------------------------
  // VIEW 2: TEACHER PERFORMANCE DASHBOARD (STATS, BREAKDOWN, TIMELINE & LOG)
  // ---------------------------------------------------------------------------
  Widget _buildPerformanceDashboardView(
    bool isDark,
    Color textDark,
    Color textSub,
    Color textMuted,
  ) {
    final cardBg = isDark ? AppColors.darkCard : AppColors.lightCard;
    final cardBorder = isDark ? AppColors.darkBorder : AppColors.lightBorder;
    final brand = EditorialTokens.primary(isDark);
    final presentCol = isDark ? AppColors.presentDark : AppColors.present;
    final leaveCol = isDark ? AppColors.leaveDark : AppColors.leave;
    final absentCol = isDark ? AppColors.absentDark : AppColors.absent;
    final goldCol = EditorialTokens.gold(isDark);
    final now = _clockNow;
    final todayDay = DateTime(now.year, now.month, now.day);
    final cutoffDay = todayDay.subtract(Duration(days: _perfWindowDays - 1));

    String dateKey(DateTime d) =>
        '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

    // Combine historical class records with any today shift records without duplicating
    final Map<String, ClassAttendanceRecord> mergedClassMap = {};
    for (final c in _classHistory) {
      mergedClassMap['${c.timetableEntryId}::${dateKey(c.date)}'] = c;
    }
    for (final c in _todayClassesAttendance) {
      mergedClassMap['${c.timetableEntryId}::${dateKey(c.date)}'] = c;
    }
    final allClassRecords = mergedClassMap.values.toList();

    final windowedClasses = allClassRecords.where((c) {
      final d = DateTime(c.date.year, c.date.month, c.date.day);
      return !d.isBefore(cutoffDay) && !d.isAfter(todayDay);
    }).toList();

    final windowedDaily = _history.where((r) {
      final d = DateTime(r.date.year, r.date.month, r.date.day);
      return !d.isBefore(cutoffDay) && !d.isAfter(todayDay);
    }).toList();

    // Compute headline stats from shift records (with legacy daily fallback)
    int presentCount = 0;
    int onTimeCount = 0;
    int lateCount = 0;
    int leaveCount = 0;
    int missedCount = 0;
    int flaggedCount = 0;

    if (windowedClasses.isNotEmpty) {
      for (final c in windowedClasses) {
        if (c.isPresent || (c.isCheckedIn && !c.isFlaggedShift)) {
          presentCount++;
          if (c.arrivalStatus == ClassArrivalStatus.late) {
            lateCount++;
          } else {
            onTimeCount++;
          }
        } else if (c.isLeaveApproved) {
          leaveCount++;
        } else if (c.isFlaggedShift) {
          flaggedCount++;
          missedCount++;
        } else if (!c.isLeavePending) {
          missedCount++;
        }
      }
    } else if (windowedDaily.isNotEmpty) {
      for (final r in windowedDaily) {
        if (r.status == AttendanceStatus.present) {
          presentCount++;
          onTimeCount++;
        } else if (r.status == AttendanceStatus.leave) {
          leaveCount++;
        } else if (!r.isLeavePending) {
          missedCount++;
        }
      }
    }

    final int evaluatedDenom = presentCount + missedCount;
    final int completionPct = evaluatedDenom > 0
        ? ((presentCount * 100) / evaluatedDenom).round()
        : 0;
    final int punctualityPct = presentCount > 0
        ? ((onTimeCount * 100) / presentCount).round()
        : 0;

    // Calculate consecutive working days streak (chronological latest -> backward)
    final Map<String, bool> dayPresentMap = {};
    for (final c in allClassRecords) {
      final k = dateKey(c.date);
      final ok = c.isPresent || (c.isCheckedIn && !c.isFlaggedShift);
      dayPresentMap[k] = (dayPresentMap[k] ?? false) || ok;
    }
    for (final d in _history) {
      final k = dateKey(d.date);
      if (d.status == AttendanceStatus.present) {
        dayPresentMap[k] = true;
      } else if (d.status == AttendanceStatus.absent && !dayPresentMap.containsKey(k)) {
        dayPresentMap[k] = false;
      }
    }
    final sortedDays = dayPresentMap.keys.toList()..sort((a, b) => b.compareTo(a));
    int streakDays = 0;
    for (final dk in sortedDays) {
      if (dayPresentMap[dk] == true) {
        streakDays++;
      } else {
        break;
      }
    }

    // Group per-shift performance stats cleanly
    final Map<String, _PerfShiftBucket> shiftBuckets = {};
    for (final c in windowedClasses) {
      final preset = StandardShiftSpec.matchName(c.scheduledStart, c.scheduledEnd);
      final slotTag = preset != null
          ? '$preset · ${c.scheduledStart}–${c.scheduledEnd}'
          : '${c.scheduledStart}–${c.scheduledEnd}';
      final key = '${c.subjectName}|$slotTag';
      final b = shiftBuckets.putIfAbsent(
        key,
        () => _PerfShiftBucket(
          subject: c.subjectName,
          slotLabel: slotTag,
          startMinutes: c.scheduledStartMinutes,
        ),
      );
      if (c.isPresent || (c.isCheckedIn && !c.isFlaggedShift)) {
        b.present++;
        if (c.arrivalStatus == ClassArrivalStatus.late) {
          b.late++;
        } else {
          b.onTime++;
        }
      } else if (c.isLeaveApproved) {
        b.leave++;
      } else if (!c.isLeavePending) {
        b.missed++;
      }
    }
    final shiftStatsList = shiftBuckets.values.toList()
      ..sort((a, b) => a.startMinutes.compareTo(b.startMinutes));

    // Build daily summary timeline feed for AttendanceAnalyticsPanel when only classHistory exists
    final List<TeacherAttendanceRecord> chartRecords;
    if (_history.isNotEmpty) {
      chartRecords = _history;
    } else {
      final Map<String, List<ClassAttendanceRecord>> byDateCls = {};
      for (final c in allClassRecords) {
        byDateCls.putIfAbsent(dateKey(c.date), () => []).add(c);
      }
      chartRecords = byDateCls.entries.map((e) {
        final list = e.value;
        final d = DateTime(list.first.date.year, list.first.date.month, list.first.date.day);
        return SupabaseService.resolveDailyRecordWithShifts(
          teacherId: _currentTeacher.id,
          teacherName: _currentTeacher.fullName,
          teacherIssuedId: _currentTeacher.issuedId ?? '',
          assignedClasses: _currentTeacher.assignedClasses,
          date: d,
          teacherTimetable: _timetable,
          dayClassRecords: list,
        );
      }).toList();
    }

    // Combined activity timeline rows (for detailed shift & leave inspection)
    final shiftDateKeys = allClassRecords.map((c) => dateKey(c.date)).toSet();
    final combinedRows = <_HistoryTimelineItem>[
      ...allClassRecords.map((c) => _HistoryTimelineItem.shift(c)),
      ..._history
          .where((d) => !shiftDateKeys.contains(dateKey(d.date)))
          .map((d) => _HistoryTimelineItem.daily(d)),
    ]..sort((a, b) => b.date.compareTo(a.date));

    final filteredRows = combinedRows.where((item) {
      if (_perfActivityFilter == 'All') return true;
      final cls = item.shift;
      if (cls != null) {
        if (_perfActivityFilter == 'Present') {
          return cls.isPresent || (cls.isCheckedIn && !cls.isFlaggedShift);
        }
        if (_perfActivityFilter == 'Late') {
          return (cls.isPresent || cls.isCheckedIn) &&
              cls.arrivalStatus == ClassArrivalStatus.late;
        }
        if (_perfActivityFilter == 'Leave') return cls.hasActiveLeave;
        if (_perfActivityFilter == 'Missed') {
          return cls.isFlaggedShift ||
              (!cls.isPresent && !cls.isCheckedIn && !cls.hasActiveLeave);
        }
      } else if (item.daily != null) {
        final d = item.daily!;
        if (_perfActivityFilter == 'Present') return d.status == AttendanceStatus.present;
        if (_perfActivityFilter == 'Late') return false;
        if (_perfActivityFilter == 'Leave') {
          return d.status == AttendanceStatus.leave || d.isLeavePending;
        }
        if (_perfActivityFilter == 'Missed') {
          return d.status == AttendanceStatus.absent && !d.isLeavePending;
        }
      }
      return true;
    }).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 10, bottom: 12),
          child: Wrap(
            spacing: 12,
            runSpacing: 8,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Performance',
                    style: EditorialTokens.serifDisplay(
                      fontSize: 24,
                      color: textDark,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    'Last $_perfWindowDays days · Attendance & punctuality',
                    style: TextStyle(fontSize: 12.5, color: textMuted),
                  ),
                ],
              ),
              EditorialFilterTabs<int>(
                selected: _perfWindowDays,
                onChanged: (d) => setState(() => _perfWindowDays = d),
                isDark: isDark,
                options: const [
                  EditorialFilterOption(7, '7D'),
                  EditorialFilterOption(14, '14D'),
                  EditorialFilterOption(30, '30D'),
                ],
              ),
            ],
          ),
        ),

        // KPI Summary Strip
        EditorialEntrance(
          index: 0,
          child: EditorialSummaryMetric(
            isDark: isDark,
            items: [
              EditorialMetricItem(
                label: 'Completion',
                value: '$completionPct%',
                valueColor: completionPct >= 80 ? presentCol : (completionPct >= 50 ? goldCol : absentCol),
                icon: Icons.verified_outlined,
              ),
              EditorialMetricItem(
                label: 'On-Time',
                value: presentCount > 0 ? '$punctualityPct%' : '--',
                valueColor: presentCount > 0 ? brand : textDark,
                icon: Icons.schedule_rounded,
              ),
              EditorialMetricItem(
                label: 'Present',
                value: evaluatedDenom > 0 ? '$presentCount/$evaluatedDenom' : '$presentCount',
                valueColor: presentCol,
              ),
              EditorialMetricItem(
                label: 'Leaves',
                value: '$leaveCount',
                valueColor: leaveCount > 0 ? leaveCol : textDark,
              ),
              EditorialMetricItem(
                label: 'Streak',
                value: '${streakDays}d',
                valueColor: streakDays > 0 ? goldCol : textDark,
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),

        // Shift Attendance Glow Heatmap
        EditorialEntrance(
          index: 1,
          child: _buildShiftAttendanceHeatmap(
            isDark: isDark,
            cardBg: cardBg,
            cardBorder: cardBorder,
            textDark: textDark,
            textSub: textSub,
            textMuted: textMuted,
            brand: brand,
            presentCol: presentCol,
            leaveCol: leaveCol,
            absentCol: absentCol,
            todayDay: todayDay,
            cutoffDay: cutoffDay,
            allClassRecords: allClassRecords,
            dateKeyFn: dateKey,
          ),
        ),
        const SizedBox(height: 14),

        // Punctuality & Attendance Breakdown Strip (when shift data exists)
        if (presentCount > 0 || missedCount > 0 || leaveCount > 0) ...[
          EditorialEntrance(
            index: 1,
            child: Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: cardBg,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: cardBorder),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        'Arrival & Completion',
                        style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: textDark),
                      ),
                      Text(
                        '$onTimeCount on-time · $lateCount late${flaggedCount > 0 ? " · $flaggedCount flagged" : ""}',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: textSub,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: SizedBox(
                      height: 8,
                      child: Row(
                        children: [
                          if (onTimeCount > 0)
                            Expanded(flex: onTimeCount, child: ColoredBox(color: presentCol)),
                          if (lateCount > 0)
                            Expanded(flex: lateCount, child: ColoredBox(color: goldCol)),
                          if (leaveCount > 0)
                            Expanded(flex: leaveCount, child: ColoredBox(color: leaveCol)),
                          if (missedCount > 0)
                            Expanded(flex: missedCount, child: ColoredBox(color: absentCol)),
                          if (onTimeCount + lateCount + leaveCount + missedCount == 0)
                            Expanded(child: ColoredBox(color: cardBorder)),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 14,
                    runSpacing: 6,
                    children: [
                      _perfLegendChip('On-Time ($onTimeCount)', presentCol, textSub),
                      _perfLegendChip('Late ($lateCount)', goldCol, textSub),
                      _perfLegendChip('Leave ($leaveCount)', leaveCol, textSub),
                      _perfLegendChip('Missed ($missedCount)', absentCol, textSub),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),
        ],

        // Per-Shift Completion Breakdown
        if (shiftStatsList.isNotEmpty) ...[
          EditorialEntrance(
            index: 2,
            child: Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: cardBg,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: cardBorder),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'By Shift',
                    style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: textDark),
                  ),
                  const SizedBox(height: 12),
                  for (int i = 0; i < shiftStatsList.length; i++) ...[
                    if (i > 0) const SizedBox(height: 12),
                    Builder(
                      builder: (_) {
                        final s = shiftStatsList[i];
                        final denom = s.present + s.missed;
                        final pct = denom > 0 ? ((s.present * 100) / denom).round() : (s.leave > 0 ? 100 : 0);
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    '${s.subject} · ${s.slotLabel}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: textDark),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Text(
                                  denom > 0 ? '${s.present}/$denom ($pct%)' : '${s.leave} leave',
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                    color: pct >= 80 ? presentCol : (pct >= 50 ? goldCol : absentCol),
                                    fontFeatures: const [FontFeature.tabularFigures()],
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 5),
                            ClipRRect(
                              borderRadius: BorderRadius.circular(3),
                              child: LinearProgressIndicator(
                                minHeight: 6,
                                value: denom > 0 ? (s.present / denom).clamp(0.0, 1.0) : 1.0,
                                backgroundColor: cardBorder.withValues(alpha: 0.5),
                                valueColor: AlwaysStoppedAnimation<Color>(
                                  denom > 0 ? (pct >= 80 ? presentCol : (pct >= 50 ? goldCol : absentCol)) : leaveCol,
                                ),
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              '${s.onTime} on-time · ${s.late} late · ${s.leave} leave · ${s.missed} missed',
                              style: TextStyle(fontSize: 11.5, color: textMuted),
                            ),
                          ],
                        );
                      },
                    ),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),
        ],

        // Interactive Attendance Overview & Timeline Chart
        if (chartRecords.isNotEmpty) ...[
          EditorialEntrance(
            index: 3,
            child: AttendanceAnalyticsPanel(
              records: chartRecords,
              windowDays: _perfWindowDays,
              onWindowChanged: (d) => setState(() => _perfWindowDays = d),
              isDarkMode: isDark,
            ),
          ),
          const SizedBox(height: 16),
        ],

        // Recent Shift Activity Log
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  'Shift Log',
                  style: EditorialTokens.serifDisplay(fontSize: 18, color: textDark),
                ),
              ),
              if (combinedRows.isNotEmpty)
                Text(
                  '${filteredRows.length} / ${combinedRows.length}',
                  style: TextStyle(fontSize: 12, color: textMuted),
                ),
            ],
          ),
        ),
        if (combinedRows.isNotEmpty) ...[
          EditorialFilterTabs<String>(
            selected: _perfActivityFilter,
            onChanged: (v) => setState(() => _perfActivityFilter = v),
            isDark: isDark,
            options: const [
              EditorialFilterOption('All', 'All'),
              EditorialFilterOption('Present', 'Present'),
              EditorialFilterOption('Late', 'Late'),
              EditorialFilterOption('Leave', 'Leave'),
              EditorialFilterOption('Missed', 'Missed'),
            ],
          ),
          const SizedBox(height: 10),
        ],
        if (combinedRows.isEmpty)
          EditorialEntrance(
            index: 0,
            child: RepaintBoundary(
              child: CustomPaint(
                painter: _DashedBorderPainter(color: cardBorder, radius: 4),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                  child: Text(
                    'No attendance records yet.',
                    style: TextStyle(fontSize: 14, color: textMuted),
                  ),
                ),
              ),
            ),
          )
        else if (filteredRows.isEmpty)
          EditorialEmptyState(title: 'No matching shifts for $_perfActivityFilter', isDark: isDark)
        else
          EditorialEntrance(
            index: 4,
            child: Container(
              clipBehavior: Clip.antiAlias,
              decoration: BoxDecoration(
                color: cardBg,
                borderRadius: BorderRadius.circular(6),
                border: Border.all(color: cardBorder),
              ),
              child: ListView.separated(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                itemCount: filteredRows.length,
                separatorBuilder: (_, _) => Divider(height: 1, color: cardBorder),
                itemBuilder: (_, idx) {
                  final item = filteredRows[idx];
                  final isTodayRec = item.date.year == now.year &&
                      item.date.month == now.month &&
                      item.date.day == now.day;
                  return item.shift != null
                      ? _buildShiftHistoryRow(
                          item.shift!,
                          isDark,
                          textDark,
                          textSub,
                          textMuted,
                          highlight: isTodayRec,
                        )
                      : _buildHistoryRow(
                          item.daily!,
                          isDark,
                          textDark,
                          textMuted,
                          highlight: isTodayRec,
                        );
                },
              ),
            ),
          ),
      ],
    );
  }

  Widget _perfLegendChip(String label, Color dotCol, Color textCol) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 7,
          height: 7,
          decoration: BoxDecoration(color: dotCol, borderRadius: BorderRadius.circular(2)),
        ),
        const SizedBox(width: 5),
        Text(label, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: textCol)),
      ],
    );
  }

  Widget _buildShiftAttendanceHeatmap({
    required bool isDark,
    required Color cardBg,
    required Color cardBorder,
    required Color textDark,
    required Color textSub,
    required Color textMuted,
    required Color brand,
    required Color presentCol,
    required Color leaveCol,
    required Color absentCol,
    required DateTime todayDay,
    required DateTime cutoffDay,
    required List<ClassAttendanceRecord> allClassRecords,
    required String Function(DateTime d) dateKeyFn,
  }) {
    final Map<String, List<ClassAttendanceRecord>> clsByDate = {};
    for (final c in allClassRecords) {
      clsByDate.putIfAbsent(dateKeyFn(c.date), () => []).add(c);
    }
    final Map<String, TeacherAttendanceRecord> dailyByDate = {};
    for (final r in _history) {
      dailyByDate[dateKeyFn(r.date)] = r;
    }

    // Build calendar rows aligned Mon..Sun covering cutoffDay..todayDay
    final gridStart = cutoffDay.subtract(Duration(days: (cutoffDay.weekday - 1) % 7));
    final gridEnd = todayDay.add(Duration(days: 7 - todayDay.weekday));
    final totalCells = gridEnd.difference(gridStart).inDays + 1;
    final weekCount = (totalCells / 7).ceil().clamp(1, 6);

    final Color glowBase = isDark ? brand : presentCol;
    const weekdayHeaders = ['M', 'T', 'W', 'T', 'F', 'S', 'S'];
    const monthNames = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

    ({int assigned, int attended, int leave}) statsForDay(DateTime day) {
      final k = dateKeyFn(day);
      final dayCls = clsByDate[k] ?? const <ClassAttendanceRecord>[];
      final scheduled = _classesForWeekday(day.weekday).length;
      if (dayCls.isNotEmpty) {
        final attended = dayCls
            .where((c) => c.isPresent || (c.isCheckedIn && !c.isFlaggedShift))
            .length;
        final leave = dayCls.where((c) => c.isLeaveApproved).length;
        final assigned = math.max(scheduled, dayCls.length);
        return (assigned: assigned, attended: attended, leave: leave);
      }
      final daily = dailyByDate[k];
      if (daily != null) {
        final attended = daily.status == AttendanceStatus.present
            ? math.max(1, daily.shiftsMarked > 0 ? daily.shiftsMarked : scheduled)
            : 0;
        final leave = daily.status == AttendanceStatus.leave ? math.max(1, scheduled) : 0;
        final assigned = math.max(
          scheduled,
          daily.shiftsTotal > 0 ? daily.shiftsTotal : 1,
        );
        return (assigned: assigned, attended: attended, leave: leave);
      }
      return (assigned: scheduled, attended: 0, leave: 0);
    }

    final activeKey = _selectedHeatmapDateKey ?? dateKeyFn(todayDay);
    DateTime? selectedDay;
    for (int i = 0; i < totalCells; i++) {
      final d = gridStart.add(Duration(days: i));
      if (!d.isBefore(cutoffDay) && !d.isAfter(todayDay) && dateKeyFn(d) == activeKey) {
        selectedDay = d;
        break;
      }
    }
    selectedDay ??= todayDay;
    final selStats = statsForDay(selectedDay);
    final selLabel =
        '${selectedDay.day} ${monthNames[(selectedDay.month - 1).clamp(0, 11)]}: '
        '${selStats.assigned == 0 ? "No shifts scheduled" : selStats.attended > 0 ? "${selStats.attended}/${selStats.assigned} attended" : selStats.leave > 0 ? "On leave" : "0/${selStats.assigned} attended"}';

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: cardBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'Shift Heatmap',
                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: textDark),
                ),
              ),
              Text(
                'Brighter = more attended',
                style: TextStyle(fontSize: 11, color: textMuted),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: weekdayHeaders
                .map(
                  (h) => Expanded(
                    child: Center(
                      child: Text(
                        h,
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w700,
                          color: textMuted,
                        ),
                      ),
                    ),
                  ),
                )
                .toList(),
          ),
          const SizedBox(height: 6),
          for (int w = 0; w < weekCount; w++) ...[
            if (w > 0) const SizedBox(height: 5),
            Row(
              children: List.generate(7, (wd) {
                final d = gridStart.add(Duration(days: w * 7 + wd));
                final inRange = !d.isBefore(cutoffDay) && !d.isAfter(todayDay);
                if (!inRange) {
                  return const Expanded(child: SizedBox(height: 30));
                }

                final k = dateKeyFn(d);
                final st = statsForDay(d);
                final isSelected = k == dateKeyFn(selectedDay!);
                final double ratio = st.assigned > 0
                    ? (st.attended / st.assigned).clamp(0.0, 1.0)
                    : 0.0;

                Color fill;
                Color tileBorder;
                Color numCol;
                List<BoxShadow>? glow;

                if (st.attended > 0) {
                  final bool full = st.assigned <= 0 || st.attended >= st.assigned;
                  final double fillAlpha = full
                      ? (st.attended >= 2 ? 0.96 : 0.86)
                      : (0.36 + 0.42 * ratio).clamp(0.36, 0.78);
                  fill = glowBase.withValues(alpha: fillAlpha);
                  tileBorder = glowBase;
                  numCol = fillAlpha >= 0.6
                      ? EditorialTokens.ctaFg(isDark || !isDark && fillAlpha > 0.7)
                      : textDark;
                  if (!isDark && fillAlpha >= 0.65) {
                    numCol = Colors.white;
                  }
                  glow = [
                    BoxShadow(
                      color: glowBase.withValues(
                        alpha: full
                            ? (isDark ? 0.56 : 0.36)
                            : (isDark ? 0.28 : 0.18),
                      ),
                      blurRadius: full ? (st.attended >= 2 ? 12 : 8) : 5,
                      spreadRadius: full ? (st.attended >= 2 ? 1.5 : 0.5) : 0,
                    ),
                  ];
                } else if (st.leave > 0) {
                  fill = leaveCol.withValues(alpha: isDark ? 0.24 : 0.18);
                  tileBorder = leaveCol.withValues(alpha: 0.65);
                  numCol = textDark;
                } else if (st.assigned > 0) {
                  fill = absentCol.withValues(alpha: isDark ? 0.16 : 0.10);
                  tileBorder = absentCol.withValues(alpha: 0.42);
                  numCol = textSub;
                } else {
                  fill = EditorialTokens.surfaceMuted(isDark);
                  tileBorder = cardBorder.withValues(alpha: 0.55);
                  numCol = textMuted;
                }

                return Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 2.5),
                    child: GestureDetector(
                      onTap: () => setState(() => _selectedHeatmapDateKey = k),
                      child: AnimatedContainer(
                        duration: _reducedMotion
                            ? Duration.zero
                            : const Duration(milliseconds: 180),
                        height: 30,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: fill,
                          borderRadius: BorderRadius.circular(5),
                          border: Border.all(
                            color: isSelected ? textDark : tileBorder,
                            width: isSelected ? 1.8 : 1.0,
                          ),
                          boxShadow: glow,
                        ),
                        child: Text(
                          '${d.day}',
                          style: TextStyle(
                            fontSize: 10.5,
                            fontWeight: st.attended > 0 ? FontWeight.w800 : FontWeight.w600,
                            color: numCol,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              }),
            ),
          ],
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: Text(
                  selLabel,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: textSub,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('Less', style: TextStyle(fontSize: 10, color: textMuted)),
                  const SizedBox(width: 4),
                  for (final alpha in [0.14, 0.42, 0.72, 0.96])
                    Container(
                      width: 10,
                      height: 10,
                      margin: const EdgeInsets.only(right: 3),
                      decoration: BoxDecoration(
                        color: glowBase.withValues(alpha: alpha),
                        borderRadius: BorderRadius.circular(2.5),
                      ),
                    ),
                  const SizedBox(width: 2),
                  Text('Brighter', style: TextStyle(fontSize: 10, color: textMuted)),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildShiftHistoryRow(
    ClassAttendanceRecord rec,
    bool isDark,
    Color textDark,
    Color textSub,
    Color textMuted, {
    bool highlight = false,
  }) {
    const weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    final dd = weekdays[(rec.date.weekday - 1).clamp(0, 6)];
    final dm = '${rec.date.day} ${months[(rec.date.month - 1).clamp(0, 11)]}';

    final hasValidIn = rec.checkInTime != null &&
        CampusTime.isPlausibleOverrideClock(
          rec.checkInTime!,
          isAdminOverride: rec.isAdminOverride,
        );
    final hasValidOut = rec.checkOutTime != null &&
        CampusTime.isPlausibleOverrideClock(
          rec.checkOutTime!,
          isAdminOverride: rec.isAdminOverride,
        );
    final inStr = hasValidIn ? _format12Time(rec.checkInTime!) : (rec.isAdminOverride && rec.isPresent ? 'Admin' : '--');
    final outStr = hasValidOut ? _format12Time(rec.checkOutTime!) : null;

    final String statusWord;
    final Color statusColor;
    if (rec.isPresent || (rec.isCheckedIn && !rec.isFlaggedShift)) {
      statusWord = rec.arrivalStatus == ClassArrivalStatus.late ? 'Present · Late' : 'Present';
      statusColor = isDark ? AppColors.presentDark : AppColors.present;
    } else if (rec.isFlaggedShift) {
      statusWord = 'Flagged';
      statusColor = isDark ? AppColors.leaveDark : AppColors.leave;
    } else if (rec.isLeavePending) {
      statusWord = 'Leave Pending';
      statusColor = isDark ? AppColors.leaveDark : AppColors.leave;
    } else if (rec.isLeaveApproved) {
      statusWord = 'On Leave';
      statusColor = isDark ? AppColors.leaveDark : AppColors.leave;
    } else if (rec.isLeaveDeclined) {
      statusWord = 'Leave Declined';
      statusColor = isDark ? AppColors.absentDark : AppColors.absent;
    } else {
      statusWord = 'Absent';
      statusColor = isDark ? AppColors.absentDark : AppColors.absent;
    }

    final timeLine = (rec.hasActiveLeave || rec.isLeaveDeclined)
        ? (rec.leaveReason?.isNotEmpty == true
            ? rec.leaveReason!
            : (rec.isLeavePending
                ? 'Awaiting Super Admin approval'
                : (rec.isLeaveApproved ? 'Approved leave' : 'Leave declined')))
        : (outStr != null ? 'In $inStr · Out $outStr' : 'In $inStr');

    final highlightBg = isDark ? AppColors.darkEmeraldSoft : AppColors.emeraldSoft;

    return AnimatedContainer(
      duration: _reducedMotion ? Duration.zero : const Duration(milliseconds: 300),
      color: highlight ? highlightBg : Colors.transparent,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          SizedBox(
            width: 58,
            child: Text(
              '$dd\n$dm',
              style: TextStyle(
                fontSize: 12.5,
                height: 1.35,
                color: textMuted,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  rec.subjectName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: textDark),
                ),
                const SizedBox(height: 2),
                Text(
                  '${rec.scheduledStart} – ${rec.scheduledEnd}',
                  style: TextStyle(
                    fontSize: 12,
                    color: textSub,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  timeLine,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: rec.isFlaggedShift ? statusColor : textDark,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          IslamicStatusBadge(
            label: statusWord,
            textColor: statusColor,
            backgroundColor: statusColor.withValues(alpha: isDark ? 0.16 : 0.10),
            dotColor: statusColor,
            locked: rec.isLockedByAdmin,
          ),
        ],
      ),
    );
  }

  String _format12Time(DateTime dt) =>
      CampusTime.formatTime12(dt, padHour: false);

  Widget _buildHistoryRow(
    TeacherAttendanceRecord rec,
    bool isDark,
    Color textDark,
    Color textMuted, {
    bool highlight = false,
  }) {
    const weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    final dd = weekdays[(rec.date.weekday - 1).clamp(0, 6)];
    final dm = '${rec.date.day} ${months[(rec.date.month - 1).clamp(0, 11)]}';

    final String title;
    final String subtitle;
    final String statusWord;
    final Color statusColor;

    if (rec.status == AttendanceStatus.present) {
      title = rec.shiftFractionLabel != null
          ? 'Checked in · ${rec.shiftFractionLabel}'
          : 'Checked in';
      subtitle = rec.checkInTime != null &&
              CampusTime.isPlausibleOverrideClock(
                rec.checkInTime!,
                isAdminOverride: rec.isLockedByAdmin,
              )
          ? _format24Time(rec.checkInTime!)
          : (rec.overrideReasonText ?? '');
      statusWord = rec.shiftFractionLabel != null
          ? 'Present · ${rec.shiftFractionLabel}'
          : 'Present';
      statusColor = isDark ? AppColors.presentDark : AppColors.present;
    } else if (rec.isLeavePending) {
      title = 'Leave pending';
      subtitle = rec.leaveReason ?? '';
      statusWord = 'Leave';
      statusColor = isDark ? AppColors.leaveDark : AppColors.leave;
    } else if (rec.status == AttendanceStatus.leave) {
      title = 'Leave approved';
      subtitle = rec.leaveReason ?? '';
      statusWord = 'Leave';
      statusColor = isDark ? AppColors.leaveDark : AppColors.leave;
    } else {
      title = rec.shiftsTotal > 0 ? 'No check-in (0/${rec.shiftsTotal})' : 'No check-in';
      subtitle = rec.isLockedByAdmin ? (rec.overrideReasonText ?? '') : '';
      statusWord = rec.shiftsTotal > 0 ? 'Absent · 0/${rec.shiftsTotal}' : 'Absent';
      statusColor = isDark ? AppColors.absentDark : AppColors.absent;
    }

    final highlightBg = isDark ? AppColors.darkEmeraldSoft : AppColors.emeraldSoft;

    return AnimatedContainer(
      duration: _reducedMotion ? Duration.zero : const Duration(milliseconds: 300),
      color: highlight ? highlightBg : Colors.transparent,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          SizedBox(
            width: 64,
            child: Text(
              '$dd\n$dm',
              style: TextStyle(
                fontSize: 13,
                height: 1.35,
                color: textMuted,
              ),
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: textDark),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle.isEmpty ? ' ' : subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    color: textMuted,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Text(
            statusWord,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w700,
              color: statusColor,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDrawerStatusBadge(bool isDark, Color textMuted) {
    final evals = _todayClassEvaluations;
    final rec = _todayRecord;
    final status = rec?.status;
    final Color col;
    final String label;
    final IconData icon;
    if (rec?.isLeavePending == true) {
      col = AppColors.leave;
      label = 'Leave Pending Approval';
      icon = Icons.hourglass_top_rounded;
    } else if (status == AttendanceStatus.leave) {
      col = AppColors.leave;
      label = 'Leave Approved';
      icon = Icons.beach_access_rounded;
    } else if (evals.isNotEmpty) {
      final present = evals.where((e) => e.phase == ClassShiftPhase.present).length;
      col = present == evals.length ? EditorialTokens.primary(isDark) : textMuted;
      label = '$present / ${evals.length} Shifts Present';
      icon = present == evals.length ? Icons.check_circle_rounded : Icons.schedule_rounded;
    } else {
      col = textMuted;
      label = 'No Shifts Today';
      icon = Icons.calendar_today_outlined;
    }
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      decoration: BoxDecoration(
        color: col.withValues(alpha: isDark ? 0.16 : 0.10),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: col.withValues(alpha: 0.35)),
      ),
      child: Row(
        children: [
          Icon(icon, color: col, size: 16),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: col, fontSize: 13, fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
  }

  Widget _teacherDrawerBtn({
    required bool isDark,
    required IconData icon,
    required String label,
    required VoidCallback onTap,
    bool isDestructive = false,
  }) {
    final muted = EditorialTokens.subText(isDark);
    final fg = isDestructive ? AppColors.absent : muted;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(6),
      child: Container(
        constraints: const BoxConstraints(minHeight: 44),
        padding: const EdgeInsets.symmetric(vertical: 8),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(6),
          color: isDestructive
              ? Colors.red.withValues(alpha: isDark ? 0.16 : 0.08)
              : EditorialTokens.bg(isDark),
          border: Border.all(
            color: isDestructive
                ? Colors.red.withValues(alpha: 0.30)
                : EditorialTokens.border(isDark),
          ),
        ),
        child: Column(
          children: [
            Icon(icon, color: fg, size: 18),
            const SizedBox(height: 3),
            Text(
              label,
              style: TextStyle(
                color: fg,
                fontSize: 11,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _showNotificationsSheet() {
    _notifications.markAllRead();
    _refreshNotificationPermission();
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
              constraints: BoxConstraints(maxWidth: 440, maxHeight: maxSheetHeight),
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
                        Icon(Icons.notifications_outlined, color: brand, size: 19),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Notifications',
                            style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: textDark),
                          ),
                        ),
                        if (!_hasNotificationPermission || (kIsWeb && _notifications.isWebPushAvailable && !_hasWebPushSubscription))
                          TextButton(
                            onPressed: () async {
                              Navigator.pop(ctx);
                              await _handleEnableClosedAppAlerts();
                            },
                            child: Text(
                              'Enable',
                              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: brand),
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
                                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: textSub),
                              ),
                            );
                          },
                        ),
                      ],
                    ),
                  ),
                  Divider(height: 1, thickness: 1, color: border),
                  Flexible(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(20, 10, 20, 20),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (_isIosWeb && !_notifications.isWebStandalonePwa)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 10),
                              child: Container(
                                padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
                                decoration: BoxDecoration(
                                  color: isDark ? AppColors.darkEmeraldSoft : AppColors.emeraldSoft,
                                  borderRadius: BorderRadius.circular(4),
                                  border: Border.all(color: border),
                                ),
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        'Add ICDL to Home Screen for iOS closed-app alerts.',
                                        style: TextStyle(fontSize: 12, color: textDark),
                                      ),
                                    ),
                                    TextButton(
                                      onPressed: () {
                                        Navigator.pop(ctx);
                                        _showIosHomeScreenGuideDialog();
                                      },
                                      child: Text(
                                        'Setup',
                                        style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: brand),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          Container(
                            padding: const EdgeInsets.fromLTRB(12, 6, 6, 6),
                            decoration: BoxDecoration(
                              color: isDark ? AppColors.darkEmeraldSoft : AppColors.emeraldSoft,
                              borderRadius: BorderRadius.circular(4),
                              border: Border.all(color: border),
                            ),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    kIsWeb ? 'Closed-App Push' : 'Closed-App Alerts',
                                    style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: textDark),
                                  ),
                                ),
                                if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android)
                                  TextButton(
                                    style: TextButton.styleFrom(
                                      visualDensity: VisualDensity.compact,
                                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                    ),
                                    onPressed: () {
                                      Navigator.pop(ctx);
                                      _showAndroidPermissionsWizardDialog();
                                    },
                                    child: Text(
                                      'Permissions',
                                      style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: brand),
                                    ),
                                  ),
                                TextButton(
                                  style: TextButton.styleFrom(
                                    visualDensity: VisualDensity.compact,
                                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                  ),
                                  onPressed: () async {
                                    final messenger = ScaffoldMessenger.of(context);
                                    Navigator.pop(ctx);
                                    final testRes = await _notifications.sendTestClosedAppNotification();
                                    await _refreshNotificationPermission();
                                    if (!mounted) return;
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
                                    style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: brand),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 12),
                          ValueListenableBuilder<List<AppNotificationItem>>(
                            valueListenable: _notifications.inbox,
                            builder: (context, items, _) {
                              if (items.isEmpty) {
                                return Padding(
                                  padding: const EdgeInsets.symmetric(vertical: 16),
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
                                        'No alerts yet',
                                        style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: textDark),
                                      ),
                                      const SizedBox(height: 4),
                                      Text(
                                        'Shift & schedule alerts appear here.',
                                        textAlign: TextAlign.center,
                                        style: TextStyle(fontSize: 13, color: textSub),
                                      ),
                                    ],
                                  ),
                                );
                              }
                              return ListView.separated(
                                shrinkWrap: true,
                                physics: const NeverScrollableScrollPhysics(),
                                itemCount: items.length,
                                separatorBuilder: (_, _) => Divider(height: 12, color: border),
                            itemBuilder: (_, idx) {
                              final item = items[idx];
                              final itemIcon = item.kind == NotificationKind.classAssigned
                                  ? Icons.calendar_today_outlined
                                  : Icons.near_me_outlined;
                              return ListTile(
                                contentPadding: EdgeInsets.zero,
                                leading: Container(
                                  width: 36,
                                  height: 36,
                                  decoration: BoxDecoration(
                                    color: brand.withValues(alpha: 0.12),
                                    borderRadius: BorderRadius.circular(4),
                                  ),
                                  child: Icon(itemIcon, color: brand, size: 18),
                                ),
                                title: Text(
                                  item.title,
                                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: textDark),
                                ),
                                subtitle: Text(
                                  item.body,
                                  style: TextStyle(fontSize: 13, color: textSub),
                                ),
                                trailing: Text(
                                  _formatTime(item.timestamp),
                                  style: TextStyle(fontSize: 12, color: textSub),
                                ),
                              );
                            },
                          );
                        },
                      ),
                        ],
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

  void _showWebPushPromptDialog() {
    final isDark = widget.isDarkMode;
    final cardBg = isDark ? AppColors.darkCard : AppColors.lightCard;
    final textDark = isDark ? AppColors.darkTextPrimary : AppColors.lightTextPrimary;
    final textSub = isDark ? AppColors.darkTextSecondary : AppColors.lightTextSecondary;
    final brand = EditorialTokens.primary(isDark);
    final ctaFg = EditorialTokens.ctaFg(isDark);

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: cardBg,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
        title: Row(
          children: [
            Icon(Icons.notifications_active_outlined, color: brand, size: 20),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'Enable Closed-App Class Alerts',
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: textDark),
              ),
            ),
          ],
        ),
        content: Text(
          'Allow browser notifications so ICDL can send 15m pre-shift check-in reminders even when this tab is closed.',
          style: TextStyle(fontSize: 13.5, height: 1.45, color: textSub),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text('Later', style: TextStyle(color: textSub, fontWeight: FontWeight.w600)),
          ),
          ElevatedButton(
            onPressed: () async {
              Navigator.pop(ctx);
              await _handleEnableClosedAppAlerts();
            },
            style: ElevatedButton.styleFrom(
              backgroundColor: brand,
              foregroundColor: ctaFg,
              elevation: 0,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
            ),
            child: const Text('Allow Notifications'),
          ),
        ],
      ),
    );
  }

  void _showAndroidPermissionsWizardDialog() {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    final isDark = widget.isDarkMode;
    final cardBg = isDark ? AppColors.darkCard : AppColors.lightCard;
    final textDark = isDark ? AppColors.darkTextPrimary : AppColors.lightTextPrimary;
    final textSub = isDark ? AppColors.darkTextSecondary : AppColors.lightTextSecondary;
    final brand = EditorialTokens.primary(isDark);
    final border = isDark ? AppColors.darkBorder : AppColors.lightBorder;
    final ctaFg = EditorialTokens.ctaFg(isDark);

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          Future<void> reloadState() async {
            await _refreshNotificationPermission();
            if (ctx.mounted) setDialogState(() {});
          }

          Widget permRow({
            required String label,
            required String desc,
            required bool granted,
            required VoidCallback onGrant,
            String ctaText = 'Allow',
          }) {
            return Container(
              margin: const EdgeInsets.only(bottom: 10),
              padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
              decoration: BoxDecoration(
                color: isDark ? AppColors.darkEmeraldSoft : AppColors.emeraldSoft,
                borderRadius: BorderRadius.circular(6),
                border: Border.all(color: border),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Icon(
                    granted ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded,
                    size: 18,
                    color: granted ? brand : textSub,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          label,
                          style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: textDark),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          desc,
                          style: TextStyle(fontSize: 11.5, height: 1.3, color: textSub),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  granted
                      ? Text(
                          'Ready',
                          style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: brand),
                        )
                      : TextButton(
                          onPressed: onGrant,
                          child: Text(
                            ctaText,
                            style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: brand),
                          ),
                        ),
                ],
              ),
            );
          }

          return AlertDialog(
            backgroundColor: cardBg,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
            title: Row(
              children: [
                Icon(Icons.verified_user_outlined, color: brand, size: 20),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Closed-App Alert Permissions',
                    style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: textDark),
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
                    'Grant once so closed-app class alerts arrive reliably:',
                    style: TextStyle(fontSize: 13, height: 1.35, color: textSub),
                  ),
                  const SizedBox(height: 12),
                  permRow(
                    label: 'Notifications',
                    desc: '15m pre-shift check-in alerts',
                    granted: _hasNotificationPermission,
                    ctaText: 'Allow',
                    onGrant: () async {
                      await _notifications.requestPermission(openSettingsIfDenied: true);
                      await reloadState();
                    },
                  ),
                  permRow(
                    label: 'Display Over Other Apps',
                    desc: 'Show closed-app & lockscreen popups',
                    granted: _canDrawOverlays,
                    ctaText: 'Open',
                    onGrant: () async {
                      await _notifications.requestOverlayPermission();
                      await reloadState();
                    },
                  ),
                  permRow(
                    label: 'Alarms & Reminders',
                    desc: 'Fire exact class-minute alarms',
                    granted: _canScheduleExactAlarms,
                    ctaText: 'Open',
                    onGrant: () async {
                      await _notifications.requestExactAlarmPermission();
                      await reloadState();
                    },
                  ),
                  permRow(
                    label: 'Unrestricted Battery',
                    desc: 'Keep closed-app shift sync active',
                    granted: _ignoringBatteryOptimizations,
                    onGrant: () async {
                      await _notifications.requestIgnoreBatteryOptimizations();
                      await reloadState();
                    },
                  ),
                  if (_isHuaweiDevice)
                    permRow(
                      label: 'Huawei App Launch',
                      desc: 'Manual: Auto-launch, Secondary, Background',
                      granted: false,
                      ctaText: 'Setup',
                      onGrant: () async {
                        await _notifications.openHuaweiBackgroundSettings();
                        await reloadState();
                      },
                    ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: Text('Close', style: TextStyle(color: textSub, fontWeight: FontWeight.w600)),
              ),
              ElevatedButton(
                onPressed: () async {
                  await reloadState();
                  if (!ctx.mounted) return;
                  Navigator.pop(ctx);
                  final res = await _notifications.sendTestClosedAppNotification();
                  if (!mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(res.message),
                      behavior: SnackBarBehavior.floating,
                      duration: const Duration(seconds: 6),
                    ),
                  );
                },
                style: ElevatedButton.styleFrom(
                  backgroundColor: brand,
                  foregroundColor: ctaFg,
                  elevation: 0,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
                ),
                child: const Text('Test 10s'),
              ),
            ],
          );
        },
      ),
    );
  }

  void _showIosHomeScreenGuideDialog() {
    final isDark = widget.isDarkMode;
    final cardBg = isDark ? AppColors.darkCard : AppColors.lightCard;
    final textDark = isDark ? AppColors.darkTextPrimary : AppColors.lightTextPrimary;
    final textSub = isDark ? AppColors.darkTextSecondary : AppColors.lightTextSecondary;
    final brand = EditorialTokens.primary(isDark);

    Widget stepRow(String n, IconData icon, String text) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 24,
              height: 24,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: brand.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(4),
              ),
              child: Text(
                n,
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: brand),
              ),
            ),
            const SizedBox(width: 10),
            Icon(icon, color: brand, size: 18),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                text,
                style: TextStyle(fontSize: 13.5, height: 1.4, color: textSub),
              ),
            ),
          ],
        ),
      );
    }

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: cardBg,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
        title: Row(
          children: [
            Icon(Icons.notifications_active_outlined, color: brand, size: 20),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'Enable iPhone Closed-App Alerts',
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: textDark),
              ),
            ),
          ],
        ),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Apple iOS only delivers push alerts to Home Screen web apps:',
                style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: textDark),
              ),
              const SizedBox(height: 12),
              stepRow('1', Icons.ios_share_rounded, 'Tap the Share button in Safari at the bottom of your screen.'),
              stepRow('2', Icons.add_box_outlined, 'Scroll down and tap "Add to Home Screen", then tap Add.'),
              stepRow('3', Icons.notifications_active_outlined, 'Open ICDL from your Home Screen icon, sign in, and tap "Enable" on the alerts banner.'),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text('Got it', style: TextStyle(color: brand, fontWeight: FontWeight.w700)),
          ),
        ],
      ),
    );
  }

  Widget _buildCheckInErrorBanner(bool isDark) {
    final code = _checkInErrorCode ?? 'error';

    if (code == 'already_marked') {
      final neutralBg = isDark ? AppColors.darkCard : AppColors.lightCard;
      final border = isDark ? AppColors.darkBorder : AppColors.lightBorder;
      final textDark = isDark ? AppColors.darkTextPrimary : AppColors.lightTextPrimary;

      return Semantics(
        liveRegion: true,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          decoration: BoxDecoration(
            color: neutralBg,
            borderRadius: BorderRadius.circular(4),
            border: Border.all(color: border),
          ),
          child: Text(
            'Already marked today',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: textDark),
          ),
        ),
      );
    }

    final bg = isDark ? AppColors.darkRedSoft : AppColors.lightRedSoft;
    final redCol = isDark ? AppColors.absentDark : AppColors.absent;
    final textDark = isDark ? AppColors.darkTextPrimary : AppColors.lightTextPrimary;

    final String headline;
    final String body;
    final bool showTryAgain;
    final bool showOpenSettings;

    switch (code) {
      case 'not_on_campus':
        headline = "You're not at campus yet";
        body = "Go to the campus and tap again once you're there.";
        showTryAgain = true;
        showOpenSettings = false;
      case 'poor_accuracy':
        headline = 'GPS signal needs open sky';
        body = 'Move briefly near an open window or doorway and tap again.';
        showTryAgain = true;
        showOpenSettings = false;
      case 'outside_window':
        headline = 'Outside class window';
        body = 'Check-In opens 15m before start and Check-Out opens 10m before end.';
        showTryAgain = false;
        showOpenSettings = false;
      case 'window_closed':
        headline = 'Class window ended';
        body = 'This class window has closed. Ask Super Admin to update this slot.';
        showTryAgain = false;
        showOpenSettings = false;
      case 'not_checked_in':
        headline = 'Check In required first';
        body = 'Check in at campus for this class before checking out.';
        showTryAgain = false;
        showOpenSettings = false;
      case 'migration_required':
        headline = 'Server update required';
        body = 'Run the database migration script before recording per-class Check-In and Check-Out.';
        showTryAgain = false;
        showOpenSettings = false;
      case 'location_unavailable':
        headline = 'Location is turned off';
        body = 'Turn on location for this app, then tap again.';
        showTryAgain = true;
        showOpenSettings = true;
      case 'weak_signal':
        headline = "Couldn't confirm your location";
        body = 'Wait a moment and tap again.';
        showTryAgain = true;
        showOpenSettings = false;
      case 'network_error':
        headline = 'No connection';
        body = 'Check your internet and tap again.';
        showTryAgain = false;
        showOpenSettings = false;
      case 'locked':
        headline = 'Attendance locked';
        body = 'Your attendance for today was updated by your teacher.';
        showTryAgain = false;
        showOpenSettings = false;
      default:
        headline = "Couldn't confirm your location";
        body = 'Wait a moment and tap again.';
        showTryAgain = true;
        showOpenSettings = false;
    }

    return Semantics(
      liveRegion: true,
      child: _buildLeftAccentFrame(
        accentColor: redCol,
        backgroundColor: bg,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 14, 16, 14),
          child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              headline,
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: redCol),
            ),
            const SizedBox(height: 3),
            Text(
              body,
              style: TextStyle(fontSize: 14, color: textDark, height: 1.4),
            ),
            if (showTryAgain || showOpenSettings) ...[
              const SizedBox(height: 10),
              Row(
                children: [
                  if (showTryAgain)
                    TextButton(
                      onPressed: _activeClassActionId != null
                          ? null
                          : _retryLastAction,
                      style: TextButton.styleFrom(
                        foregroundColor: redCol,
                        minimumSize: const Size(40, 40),
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
                      ),
                      child: const Text(
                        'Try again',
                        style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
                      ),
                    ),
                  if (showOpenSettings) ...[
                    const SizedBox(width: 12),
                    TextButton(
                      onPressed: _openLocationSettingsHelper,
                      style: TextButton.styleFrom(
                        foregroundColor: redCol,
                        minimumSize: const Size(40, 40),
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
                      ),
                      child: const Text(
                        'Open settings',
                        style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
                      ),
                    ),
                  ],
                ],
              ),
            ],
          ],
          ),
        ),
      ),
    );
  }

  String _formatTime(DateTime dt) => CampusTime.formatTime12(dt);
}

class _PerfShiftBucket {
  final String subject;
  final String slotLabel;
  final int startMinutes;
  int present = 0;
  int onTime = 0;
  int late = 0;
  int leave = 0;
  int missed = 0;

  _PerfShiftBucket({
    required this.subject,
    required this.slotLabel,
    required this.startMinutes,
  });
}

class _HistoryTimelineItem {
  final DateTime date;
  final ClassAttendanceRecord? shift;
  final TeacherAttendanceRecord? daily;

  _HistoryTimelineItem.shift(ClassAttendanceRecord this.shift)
      : daily = null,
        date = shift.date;

  _HistoryTimelineItem.daily(TeacherAttendanceRecord this.daily)
      : shift = null,
        date = daily.date;
}

class _DashedBorderPainter extends CustomPainter {
  final Color color;
  final double radius;

  const _DashedBorderPainter({
    required this.color,
    required this.radius,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final rrect = RRect.fromRectAndRadius(
      Offset.zero & size,
      Radius.circular(radius),
    );
    final path = Path()..addRRect(rrect);
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0;

    const dashLength = 5.0;
    const gapLength = 4.0;

    for (final metric in path.computeMetrics()) {
      var distance = 0.0;
      while (distance < metric.length) {
        final next = math.min(distance + dashLength, metric.length);
        canvas.drawPath(metric.extractPath(distance, next), paint);
        distance = next + gapLength;
      }
    }
  }

  @override
  bool shouldRepaint(covariant _DashedBorderPainter oldDelegate) {
    return oldDelegate.color != color || oldDelegate.radius != radius;
  }
}
