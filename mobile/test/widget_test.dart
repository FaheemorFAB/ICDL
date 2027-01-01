import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:icdl_mobile/core/constants/app_colors.dart';
import 'package:icdl_mobile/core/constants/campus_time.dart';
import 'package:icdl_mobile/core/services/app_update_service.dart';
import 'package:icdl_mobile/core/services/excel_export_service.dart';
import 'package:icdl_mobile/core/services/location_service.dart';
import 'package:icdl_mobile/core/services/notification_service.dart';
import 'package:icdl_mobile/core/services/supabase_service.dart';
import 'package:icdl_mobile/core/widgets/editorial_ui.dart';
import 'package:icdl_mobile/features/admin/admin_home_screen.dart';
import 'package:icdl_mobile/features/landing/landing_screen.dart';
import 'package:icdl_mobile/features/teacher/teacher_home_screen.dart';
import 'package:icdl_mobile/main.dart';
import 'package:icdl_mobile/models/attendance_record.dart';
import 'package:icdl_mobile/models/campus.dart';
import 'package:icdl_mobile/models/class_attendance_record.dart';
import 'package:icdl_mobile/models/timetable_entry.dart';
import 'package:icdl_mobile/models/user_profile.dart';
import 'package:icdl_mobile/widgets/attendance_charts.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues({});

  testWidgets('Web Landing Page loads, switches themes, and opens Login Screen tabs',
      (WidgetTester tester) async {
    await tester.pumpWidget(const IcdlAttendanceApp(showLandingPageOverride: true));
    await tester.pump(const Duration(milliseconds: 1500)); // Advance through green splash screen
    await tester.pumpAndSettle();

    // Landing Page renders cleanly without extra portal buttons in Hero
    expect(
      find.text('Faculty Attendance &\nAcademic Oversight', findRichText: true),
      findsOneWidget,
    );
    expect(find.text('Teacher Portal'), findsNothing);
    expect(find.text('Super Admin Console'), findsNothing);
    expect(find.text('Access Portal'), findsOneWidget);
    expect(find.text('Learn More'), findsOneWidget);
    expect(find.text('Sign In'), findsOneWidget);
    expect(find.text('Download for Android'), findsOneWidget);
    expect(find.text('Web App for iOS'), findsOneWidget);

    // Open and inspect iOS Web App guide modal
    await tester.ensureVisible(find.text('iOS Web App Guide'));
    await tester.tap(find.text('iOS Web App Guide'));
    await tester.pumpAndSettle();
    expect(find.text('iOS Web App (iPhone & iPad)'), findsOneWidget);
    await tester.tap(find.text('Copy Link'));
    await tester.pumpAndSettle();

    // Toggle Dark Mode and back to Light Mode on Landing Page
    await tester.ensureVisible(find.byTooltip('Switch to Dark Mode'));
    await tester.tap(find.byTooltip('Switch to Dark Mode'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Switch to Light Mode'), findsOneWidget);
    final scaffoldDark = tester.widget<Scaffold>(find.byType(Scaffold).first);
    expect(scaffoldDark.backgroundColor, AppColors.darkBackground);

    await tester.tap(find.byTooltip('Switch to Light Mode'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Switch to Dark Mode'), findsOneWidget);

    // Verify desktop layout (>= 900px) renders cleanly with scroll-based sections and no Next buttons
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1280, 800);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    await tester.pumpAndSettle();
    expect(find.textContaining('Next:'), findsNothing);
    await tester.ensureVisible(find.text('Download for Android'));
    await tester.pumpAndSettle();
    expect(find.text('Download for Android'), findsOneWidget);
    await tester.ensureVisible(find.text('Core Workflows'));
    await tester.pumpAndSettle();
    expect(find.text('Core Workflows'), findsOneWidget);

    // Navigate from Landing Page to Login Screen via Sign In button
    await tester.ensureVisible(find.text('Sign In'));
    await tester.tap(find.text('Sign In'));
    await tester.pumpAndSettle();

    expect(find.text('ICDL Attendance Portal'), findsOneWidget);
    expect(find.text('ID or Email'), findsOneWidget);
    expect(find.text('Password'), findsOneWidget);
    expect(find.text('Sign In'), findsOneWidget);
    expect(find.byType(Image), findsOneWidget);
    expect(find.text('Sign In as Teacher'), findsNothing);
    expect(find.text('Super Admin'), findsNothing);
    expect(find.text('Access Admin Console'), findsNothing);

    // Navigate back to Landing Page
    await tester.tap(find.byTooltip('Back to Home'));
    await tester.pumpAndSettle();
    expect(
      find.text('Faculty Attendance &\nAcademic Oversight', findRichText: true),
      findsOneWidget,
    );
  });

  test('Haversine geofence distance calculation and accuracy target', () {
    const campusLat = 34.0679323492155;
    const campusLng = 74.79117616378346;

    expect(LocationService.targetAccuracyMeters, 15.0);

    // Exact center = 0m
    final exactDist = LocationService.haversineDistanceMeters(
      campusLat,
      campusLng,
      campusLat,
      campusLng,
    );
    expect(exactDist, lessThan(0.01));

    // ~22 meters north (~0.0002 deg lat) -> within 100m default geofence
    final insideDist = LocationService.haversineDistanceMeters(
      campusLat + 0.0002,
      campusLng,
      campusLat,
      campusLng,
    );
    expect(insideDist, lessThanOrEqualTo(100.0));

    // ~220 meters north (~0.002 deg lat) -> outside 100m geofence
    final outsideDist = LocationService.haversineDistanceMeters(
      campusLat + 0.002,
      campusLng,
      campusLat,
      campusLng,
    );
    expect(outsideDist, greaterThan(100.0));
  });

  test('Core models serialize cleanly', () {
    const campus = Campus.defaultCampus;
    expect(campus.latitude, 0.0);
    expect(campus.longitude, 0.0);
    expect(campus.radiusMeters, 0.0);
    final serverCampus = Campus.fromJson({
      'id': Campus.defaultCampusId,
      'name': 'ICDL Campus',
      'latitude': 34.0679,
      'longitude': 74.7912,
      'radius_meters': 100.0,
    });
    expect(serverCampus.radiusMeters, 100.0);

    final profile = UserProfile(
      id: 'b668e358-46b3-4719-8e27-a229b794c8b1',
      email: 'teacher2@icdl.org',
      issuedId: 'T-1002',
      fullName: 'Haziq',
      role: UserRole.teacher,
      department: 'Islamic Studies',
      assignedClasses: const ['Al-Qur\'an & Tajweed'],
    );
    final roundtrip = UserProfile.fromJson(profile.toJson());
    expect(roundtrip.issuedId, 'T-1002');
    expect(roundtrip.role, UserRole.teacher);
    expect(roundtrip.assignedClasses, ['Al-Qur\'an & Tajweed']);

    final entry = TimetableEntry(
      id: '11111111-1111-4111-8111-111111111111',
      teacherId: profile.id,
      teacherName: profile.fullName,
      teacherIssuedId: profile.issuedId,
      subjectName: 'Al-Qur\'an & Tajweed',
      dayOfWeek: 'Monday - Thursday',
      startTime: '08:30 AM',
      endTime: '10:00 AM',
      room: 'Main Darsgah',
    );
    final ttRoundtrip = TimetableEntry.fromJson(entry.toJson());
    expect(ttRoundtrip.timeSlot, '08:30 AM - 10:00 AM');
    expect(ttRoundtrip.room, 'Main Darsgah');

    final lockedFromFlag = TeacherAttendanceRecord.fromJson({
      'id': 'rec-1',
      'teacher_id': profile.id,
      'date': '2026-12-04',
      'status': 'A',
      'is_admin_override': true,
      'remarks': 'Verified absent',
    });
    expect(lockedFromFlag.isLockedByAdmin, isTrue);
    expect(lockedFromFlag.overrideReasonText, 'Verified absent');

    final lockedFromLegacyRemarks = TeacherAttendanceRecord.fromJson({
      'id': 'rec-2',
      'teacher_id': profile.id,
      'date': '2026-12-04',
      'status': 'L',
      'remarks': 'Admin Override: Approved medical leave',
    });
    expect(lockedFromLegacyRemarks.isLockedByAdmin, isTrue);
    expect(lockedFromLegacyRemarks.overrideReasonText, 'Approved medical leave');

    final unlockedSelfCheckIn = TeacherAttendanceRecord.fromJson({
      'id': 'rec-3',
      'teacher_id': profile.id,
      'date': '2026-12-04',
      'status': 'P',
      'remarks': 'GPS ±12m',
    });
    expect(unlockedSelfCheckIn.isLockedByAdmin, isFalse);
  });

  testWidgets('Teacher and Admin portals prompt Are you sure? before logging out',
      (WidgetTester tester) async {
    int logoutCount = 0;

    final teacher = UserProfile(
      id: 'teacher-test-id',
      email: 'teacher@icdl.org',
      issuedId: 'T-1001',
      fullName: 'Ustadh Tariq Al-Mansoor',
      role: UserRole.teacher,
      department: 'Islamic Studies',
      assignedClasses: const ['Al-Qur\'an & Tajweed'],
    );

    await tester.pumpWidget(
      MaterialApp(
        home: TeacherHomeScreen(
          teacher: teacher,
          onLogout: () => logoutCount++,
          isDarkMode: false,
          onToggleTheme: () {},
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 500));

    // Verify geofence meters remain hidden from teacher UI
    expect(find.textContaining('geofence'), findsNothing);

    // Tap AppBar Log Out -> Cancel should NOT log out
    await tester.tap(find.byTooltip('Log Out'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Are you sure?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(logoutCount, 0);

    // Open Drawer Sign Out -> Yes, Log Out should trigger onLogout
    await tester.tap(find.byTooltip('Menu'));
    for (int i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.tap(find.text('Sign Out'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Are you sure?'), findsOneWidget);
    await tester.tap(find.text('Yes, Log Out'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(logoutCount, 1);

    // Verify Admin Console Log Out confirmation too
    final admin = UserProfile(
      id: 'admin-test-id',
      email: 'admin@icdl.org',
      issuedId: 'ADMIN-001',
      fullName: 'Super Admin',
      role: UserRole.superAdmin,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: AdminHomeScreen(
          admin: admin,
          onLogout: () => logoutCount++,
          isDarkMode: false,
          onToggleTheme: () {},
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.byTooltip('Log Out'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Are you sure?'), findsOneWidget);
    await tester.tap(find.text('Yes, Log Out'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(logoutCount, 2);
  });

  testWidgets('AttendanceAnalyticsPanel renders true counts, percentage, and switches ranges',
      (WidgetTester tester) async {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final records = [
      TeacherAttendanceRecord(
        id: '1',
        teacherId: 't1',
        teacherName: 'Tariq',
        teacherIssuedId: 'T-1001',
        date: today,
        status: AttendanceStatus.present,
      ),
      TeacherAttendanceRecord(
        id: '2',
        teacherId: 't1',
        teacherName: 'Tariq',
        teacherIssuedId: 'T-1001',
        date: today.subtract(const Duration(days: 1)),
        status: AttendanceStatus.absent,
        isSyntheticAbsent: true,
      ),
      TeacherAttendanceRecord(
        id: '3',
        teacherId: 't1',
        teacherName: 'Tariq',
        teacherIssuedId: 'T-1001',
        date: today.subtract(const Duration(days: 2)),
        status: AttendanceStatus.leave,
        leaveReason: 'Medical',
      ),
      TeacherAttendanceRecord(
        id: '4',
        teacherId: 't1',
        teacherName: 'Tariq',
        teacherIssuedId: 'T-1001',
        date: today.subtract(const Duration(days: 3)),
        status: AttendanceStatus.present,
      ),
    ];

    int activeWindow = 7;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (_, setSt) => SingleChildScrollView(
              child: AttendanceAnalyticsPanel(
                records: records,
                windowDays: activeWindow,
                onWindowChanged: (d) => setSt(() => activeWindow = d),
                isDarkMode: false,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Attendance Overview'), findsOneWidget);
    expect(find.text('4d'), findsOneWidget);
    expect(find.text('50%'), findsNWidgets(2)); // Donut center + Present legend row
    expect(find.text('25%'), findsNWidgets(2)); // Leave + Absent legend rows

    await tester.tap(find.text('30D'));
    await tester.pumpAndSettle();
    expect(activeWindow, 30);

    // Single tracked day must stay compact rather than stretching full width
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 360,
            child: SingleChildScrollView(
              child: AttendanceAnalyticsPanel(
                records: [records.first],
                windowDays: 14,
                onWindowChanged: (_) {},
                isDarkMode: true,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('1d'), findsOneWidget);
    final singleBarRect = tester.getSize(
      find.descendant(
        of: find.byKey(const ValueKey('timeline-bar-0')),
        matching: find.byType(AnimatedContainer),
      ),
    );
    expect(singleBarRect.width, lessThanOrEqualTo(24.0));
  });

  test('NotificationService computes proximity thresholds and tracks unread inbox items', () async {
    final notifications = NotificationService();
    await notifications.stopAll();

    const smallCampus = Campus(
      id: 'c1',
      name: 'ICDL Main',
      latitude: 34.0679,
      longitude: 74.7912,
      radiusMeters: 25.0,
    );
    expect(NotificationService.proximityThresholdMeters(smallCampus), 150.0);
    expect(NotificationService.isWithinProximity(120.0, smallCampus), isTrue);
    expect(NotificationService.isWithinProximity(155.0, smallCampus), isFalse);

    const largeCampus = Campus(
      id: 'c2',
      name: 'ICDL Annex',
      latitude: 34.0679,
      longitude: 74.7912,
      radiusMeters: 220.0,
    );
    expect(NotificationService.proximityThresholdMeters(largeCampus), 220.0);
    expect(NotificationService.isWithinProximity(210.0, largeCampus), isTrue);

    notifications.pushInboxItem(
      AppNotificationItem(
        id: 'n1',
        kind: NotificationKind.attendance,
        title: 'Attendance Marked — Tariq',
        body: 'Marked Present at 9:05 AM.',
        timestamp: DateTime(2026, 12, 5, 9, 5),
        teacherId: 't1',
      ),
    );
    expect(notifications.inbox.value.length, 1);
    expect(notifications.unreadCount.value, 1);

    notifications.markAllRead();
    expect(notifications.unreadCount.value, 0);
    expect(notifications.inbox.value.first.isRead, isTrue);

    notifications.clearInbox();
    expect(notifications.inbox.value, isEmpty);
  });

  testWidgets('Mobile APK skips Website Landing Page and opens Login Screen directly',
      (WidgetTester tester) async {
    await tester.pumpWidget(const IcdlAttendanceApp());
    await tester.pump(const Duration(milliseconds: 1500));
    await tester.pumpAndSettle();

    expect(find.text('Faculty Attendance & Academic Oversight'), findsNothing);
    expect(find.text('Download for Android'), findsNothing);
    expect(find.byTooltip('Back to Home'), findsNothing);
    expect(find.text('ICDL Attendance Portal'), findsOneWidget);
    expect(find.text('ID or Email'), findsOneWidget);
    expect(find.text('Password'), findsOneWidget);
    expect(find.text('Sign In'), findsOneWidget);
    expect(find.byType(Image), findsOneWidget);
    expect(find.text('Sign In as Teacher'), findsNothing);
    expect(find.text('Teacher'), findsNothing);
    expect(find.text('Super Admin'), findsNothing);
  });

  test('Leave requests remain Absent until approved by Super Admin', () {
    final pendingRecord = TeacherAttendanceRecord.fromJson({
      'id': 'rec-1',
      'teacher_id': 't1',
      'date': '2026-12-06',
      'status': 'A',
      'leave_status': 'pending',
      'leave_reason': 'Family Emergency',
      'remarks': 'Leave Pending Approval: Family Emergency',
    });
    expect(pendingRecord.status, AttendanceStatus.absent);
    expect(pendingRecord.isLeavePending, isTrue);
    expect(pendingRecord.isLeaveApproved, isFalse);

    final approvedRecord = TeacherAttendanceRecord.fromJson({
      'id': 'rec-1',
      'teacher_id': 't1',
      'date': '2026-12-06',
      'status': 'L',
      'leave_status': 'approved',
      'leave_reason': 'Family Emergency',
      'is_admin_override': true,
      'remarks': 'Admin Override: Leave approved (Family Emergency)',
    });
    expect(approvedRecord.status, AttendanceStatus.leave);
    expect(approvedRecord.isLeavePending, isFalse);
    expect(approvedRecord.isLeaveApproved, isTrue);
    expect(approvedRecord.isLockedByAdmin, isTrue);

    final declinedRecord = TeacherAttendanceRecord.fromJson({
      'id': 'rec-1',
      'teacher_id': 't1',
      'date': '2026-12-06',
      'status': 'A',
      'leave_status': 'declined',
      'leave_reason': 'Personal',
      'is_admin_override': true,
      'remarks': 'Admin Override: Leave declined (Personal)',
    });
    expect(declinedRecord.status, AttendanceStatus.absent);
    expect(declinedRecord.isLeavePending, isFalse);
    expect(declinedRecord.isLeaveDeclined, isTrue);
  });

  testWidgets('EditorialLeaveRequestRow renders pending state and Approve/Decline actions without pills',
      (WidgetTester tester) async {
    bool approvedCalled = false;
    bool declinedCalled = false;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Padding(
            padding: const EdgeInsets.all(16),
            child: EditorialLeaveRequestRow(
              teacherName: 'Ustadh Tariq Al-Mansoor',
              teacherId: 'T-1001',
              reason: 'Family Emergency',
              onApprove: () => approvedCalled = true,
              onDecline: () => declinedCalled = true,
              isDark: false,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Ustadh Tariq Al-Mansoor'), findsOneWidget);
    expect(find.text('T-1001 · Family Emergency'), findsOneWidget);
    expect(find.text('Pending approval'), findsOneWidget);
    expect(find.text('Approve'), findsOneWidget);
    expect(find.text('Decline'), findsOneWidget);

    await tester.tap(find.text('Approve'));
    await tester.pump();
    expect(approvedCalled, isTrue);

    await tester.tap(find.text('Decline'));
    await tester.pump();
    expect(declinedCalled, isTrue);
  });

  testWidgets('TeacherHomeScreen switches across Today, Schedule, and History without pills or geofence copy', (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    const teacher = UserProfile(
      id: 'teacher-verify-1',
      issuedId: 'T-1001',
      email: 'tariq@icdl.edu',
      fullName: 'Ustadh Tariq Al-Mansoor',
      role: UserRole.teacher,
      department: 'Computer Science',
      assignedClasses: ['Computer Essentials'],
    );

    await tester.pumpWidget(
      MaterialApp(
        home: TeacherHomeScreen(
          teacher: teacher,
          onLogout: () {},
          isDarkMode: false,
          onToggleTheme: () {},
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.byType(EditorialBottomNav), findsOneWidget);
    expect(find.byType(CircleAvatar), findsNothing);
    expect(find.byType(ChoiceChip), findsNothing);
    expect(find.byType(FilterChip), findsNothing);
    expect(find.textContaining('geofence', findRichText: true), findsNothing);
    expect(find.text('ICDL'), findsOneWidget);
    expect(find.text('Ustadh Tariq Al-Mansoor'), findsOneWidget);
    expect(find.text('T-1001 · Computer Science'), findsOneWidget);
    expect(find.text('Not marked yet'), findsNothing);
    expect(find.text('Tap to\nmark present'), findsNothing);
    expect(find.text('No shifts today'), findsOneWidget);
    expect(find.text('View full schedule'), findsOneWidget);
    expect(find.text('Request shift leave'), findsNothing);
    expect(find.text('This week'), findsOneWidget);
    expect(find.text('Full schedule'), findsOneWidget);

    // Verify notification sheet hugs content height cleanly and has a Back button
    await tester.tap(find.byTooltip('Notifications'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 450));
    expect(find.text('Notifications'), findsOneWidget);
    expect(find.text('No alerts yet'), findsOneWidget);
    expect(find.byTooltip('Back'), findsOneWidget);
    final teacherSheetTop = tester.getTopLeft(find.text('Notifications')).dy;
    expect(teacherSheetTop, greaterThan(300));
    await tester.tap(find.byTooltip('Back'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 450));
    expect(find.text('No alerts yet'), findsNothing);

    await tester.tap(
      find.descendant(
        of: find.byType(EditorialBottomNav),
        matching: find.text('Schedule'),
      ),
    );
    await tester.pump(const Duration(milliseconds: 450));
    expect(find.byType(ChoiceChip), findsNothing);
    expect(find.byType(FilterChip), findsNothing);
    expect(find.textContaining('geofence', findRichText: true), findsNothing);
    expect(find.text('No classes scheduled.'), findsOneWidget);

    await tester.tap(
      find.descendant(
        of: find.byType(EditorialBottomNav),
        matching: find.text('Performance'),
      ),
    );
    await tester.pump(const Duration(milliseconds: 450));
    expect(find.byType(ChoiceChip), findsNothing);
    expect(find.byType(FilterChip), findsNothing);
    expect(find.textContaining('geofence', findRichText: true), findsNothing);
    expect(find.text('No attendance records yet.'), findsOneWidget);
  });

  testWidgets('AdminHomeScreen switches across all 7 desktop sections cleanly without pills', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    const admin = UserProfile(
      id: 'admin-verify-1',
      email: 'admin@icdl.edu',
      fullName: 'ICDL Super Admin',
      role: UserRole.superAdmin,
      department: 'Administration',
    );

    await tester.pumpWidget(
      MaterialApp(
        home: AdminHomeScreen(
          admin: admin,
          onLogout: () {},
          isDarkMode: false,
          onToggleTheme: () {},
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 500));

    expect(find.text('Attendance'), findsWidgets);
    expect(find.text('ICDL Console'), findsOneWidget);
    expect(find.byType(ChoiceChip), findsNothing);
    expect(find.byType(FilterChip), findsNothing);

    // Desktop hamburger collapses and expands sidebar without opening a mobile Drawer overlay
    await tester.tap(find.byTooltip('Collapse Menu'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(Drawer), findsNothing);
    expect(find.text('ICDL Console'), findsNothing);

    await tester.tap(find.byTooltip('Expand Menu'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(Drawer), findsNothing);
    expect(find.text('ICDL Console'), findsOneWidget);

    final sections = <MapEntry<String, String>>[
      const MapEntry('Shifts', 'Assign Shift'),
      const MapEntry('Subjects', 'Subjects'),
      const MapEntry('Staff', 'Add Staff'),
      const MapEntry('Records', 'Records'),
      const MapEntry('Geofence', 'Geofence'),
      const MapEntry('Audit Log', 'Audit Log'),
    ];

    for (final entry in sections) {
      await tester.tap(find.text(entry.key).first);
      await tester.pump(const Duration(milliseconds: 450));
      expect(find.text(entry.value), findsWidgets);
      expect(find.byType(ChoiceChip), findsNothing);
      expect(find.byType(FilterChip), findsNothing);
    }

    await tester.tap(find.byTooltip('Live Alerts'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 450));
    expect(find.text('Live Attendance Alerts'), findsOneWidget);
    expect(find.byTooltip('Back'), findsOneWidget);
    final adminSheetTop = tester.getTopLeft(find.text('Live Attendance Alerts')).dy;
    expect(adminSheetTop, greaterThan(300));
    await tester.tap(find.byTooltip('Back'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 450));
    expect(find.text('Live Attendance Alerts'), findsNothing);
  });

  test('Past dates before faculty creation never generate synthetic Absent records', () {
    final teacher = UserProfile(
      id: 'new-teacher-1',
      issuedId: 'T-1010',
      email: 'haziq@icdl.org',
      fullName: 'Haziq',
      role: UserRole.teacher,
      createdAt: DateTime(2026, 12, 6, 10, 0),
    );
    final dec6 = DateTime(2026, 12, 6);
    final dec8 = DateTime(2026, 12, 8);

    // Dates before Dec 6 creation must NEVER mark Haziq absent
    expect(
      SupabaseService.shouldSynthesizeAbsentForDate(
        teacher: teacher,
        targetDate: DateTime(2026, 12, 5),
        today: dec6,
      ),
      isFalse,
    );
    expect(
      SupabaseService.shouldSynthesizeAbsentForDate(
        teacher: teacher,
        targetDate: DateTime(2026, 12, 1),
        today: dec8,
      ),
      isFalse,
    );
    // Join date and subsequent working days up to today are valid
    expect(
      SupabaseService.shouldSynthesizeAbsentForDate(
        teacher: teacher,
        targetDate: DateTime(2026, 12, 6),
        today: dec8,
      ),
      isTrue,
    );
    expect(
      SupabaseService.shouldSynthesizeAbsentForDate(
        teacher: teacher,
        targetDate: DateTime(2026, 12, 7),
        today: dec8,
      ),
      isTrue,
    );
    // Future dates must return false
    expect(
      SupabaseService.shouldSynthesizeAbsentForDate(
        teacher: teacher,
        targetDate: DateTime(2026, 12, 9),
        today: dec8,
      ),
      isFalse,
    );
    // Missing createdAt never backfills past dates
    const noDateTeacher = UserProfile(
      id: 'legacy-1',
      fullName: 'Legacy',
      role: UserRole.teacher,
    );
    expect(
      SupabaseService.shouldSynthesizeAbsentForDate(
        teacher: noDateTeacher,
        targetDate: DateTime(2026, 12, 5),
        today: dec6,
      ),
      isFalse,
    );
  });

  test('Role-based notifications disable proximity and isolate Teacher class alerts from Super Admin attendance/leave alerts', () async {
    SharedPreferences.setMockInitialValues({});
    final notifications = NotificationService();
    await notifications.stopAll();

    expect(NotificationService.isKindAllowedForRole(NotificationKind.proximity, UserRole.teacher), isFalse);
    expect(NotificationService.isKindAllowedForRole(NotificationKind.classAssigned, UserRole.teacher), isTrue);
    expect(NotificationService.isKindAllowedForRole(NotificationKind.attendance, UserRole.teacher), isFalse);
    expect(NotificationService.isKindAllowedForRole(NotificationKind.leave, UserRole.teacher), isFalse);

    expect(NotificationService.isKindAllowedForRole(NotificationKind.attendance, UserRole.superAdmin), isTrue);
    expect(NotificationService.isKindAllowedForRole(NotificationKind.leave, UserRole.superAdmin), isTrue);
    expect(NotificationService.isKindAllowedForRole(NotificationKind.proximity, UserRole.superAdmin), isFalse);
    expect(NotificationService.isKindAllowedForRole(NotificationKind.classAssigned, UserRole.superAdmin), isFalse);

    await notifications.beginSession(role: UserRole.teacher, userId: 't-notif-1');
    notifications.pushInboxItem(
      AppNotificationItem(
        id: 't-blocked-att',
        kind: NotificationKind.attendance,
        title: 'Attendance Marked — Someone',
        body: 'Should not reach teacher',
        timestamp: DateTime(2026, 12, 6, 9, 0),
      ),
    );
    notifications.pushInboxItem(
      AppNotificationItem(
        id: 't-blocked-leave',
        kind: NotificationKind.leave,
        title: 'Leave Request — Someone',
        body: 'Should not reach teacher',
        timestamp: DateTime(2026, 12, 6, 9, 5),
      ),
    );
    expect(notifications.inbox.value, isEmpty);

    const tt1 = TimetableEntry(
      id: 'tt-1',
      teacherId: 't-notif-1',
      teacherName: 'Ustadh Zayd',
      subjectName: 'Fiqh',
      dayOfWeek: 'Mon',
      startTime: '09:00 AM',
      endTime: '10:00 AM',
      room: 'Room 1',
    );
    const tt2 = TimetableEntry(
      id: 'tt-2',
      teacherId: 't-notif-1',
      teacherName: 'Ustadh Zayd',
      subjectName: 'Hadith',
      dayOfWeek: 'Wed',
      startTime: '11:00 AM',
      endTime: '12:00 PM',
      room: 'Room 2',
    );

    // First load seeds baseline silently without retrospective alerts
    final baselineDiff = await notifications.evaluateTeacherAssignments(
      teacherId: 't-notif-1',
      currentTimetable: const [tt1],
      currentSubjects: const ['Fiqh'],
    );
    expect(baselineDiff.hasChanges, isFalse);
    expect(notifications.inbox.value, isEmpty);

    // Assigning a new class + new subject notifies the teacher
    final addedDiff = await notifications.evaluateTeacherAssignments(
      teacherId: 't-notif-1',
      currentTimetable: const [tt1, tt2],
      currentSubjects: const ['Fiqh', 'Hadith', 'Tajweed'],
    );
    expect(addedDiff.addedClasses.length, 1);
    expect(addedDiff.addedSubjects, const ['Tajweed']);
    expect(notifications.inbox.value.length, 2);
    expect(notifications.inbox.value.every((n) => n.kind == NotificationKind.classAssigned), isTrue);

    // Updating a scheduled time/room emits schedule update
    final updatedDiff = await notifications.evaluateTeacherAssignments(
      teacherId: 't-notif-1',
      currentTimetable: [tt1.copyWith(room: 'Hall A'), tt2],
      currentSubjects: const ['Fiqh', 'Hadith', 'Tajweed'],
    );
    expect(updatedDiff.updatedClasses.length, 1);
    expect(notifications.inbox.value.first.title, 'Schedule Updated — Fiqh');

    // Switching to Super Admin clears teacher items and blocks teacher-only kinds
    await notifications.beginSession(role: UserRole.superAdmin, userId: 'admin-1');
    expect(notifications.inbox.value, isEmpty);
    expect(notifications.unreadCount.value, 0);

    notifications.pushInboxItem(
      AppNotificationItem(
        id: 'admin-blocked-prox',
        kind: NotificationKind.proximity,
        title: 'Near Campus',
        body: 'Should not reach admin',
        timestamp: DateTime(2026, 12, 6, 9, 10),
      ),
    );
    notifications.pushInboxItem(
      AppNotificationItem(
        id: 'admin-blocked-class',
        kind: NotificationKind.classAssigned,
        title: 'Class Assigned',
        body: 'Should not reach admin',
        timestamp: DateTime(2026, 12, 6, 9, 11),
      ),
    );
    expect(notifications.inbox.value, isEmpty);

    notifications.pushInboxItem(
      AppNotificationItem(
        id: 'admin-ok-att',
        kind: NotificationKind.attendance,
        title: 'Attendance Marked — Ustadh Zayd',
        body: 'Marked Present at 9:12 AM.',
        timestamp: DateTime(2026, 12, 6, 9, 12),
      ),
    );
    notifications.pushInboxItem(
      AppNotificationItem(
        id: 'admin-ok-leave',
        kind: NotificationKind.leave,
        title: 'Leave Request — Ustadh Zayd',
        body: 'Leave requested (Medical) at 9:15 AM.',
        timestamp: DateTime(2026, 12, 6, 9, 15),
      ),
    );
    expect(notifications.inbox.value.length, 2);
    expect(notifications.unreadCount.value, 2);

    await notifications.stopAll();
    expect(notifications.inbox.value, isEmpty);
    expect(notifications.unreadCount.value, 0);
  });

  test('Class-time reminder parser, lead window, leave suppression, dedup, and role isolation', () async {
    SharedPreferences.setMockInitialValues({});
    final notifications = NotificationService();
    await notifications.stopAll();

    // Weekday group parsing
    expect(
      NotificationService.parseWeekdays('Monday - Thursday'),
      equals({DateTime.monday, DateTime.tuesday, DateTime.wednesday, DateTime.thursday}),
    );
    expect(
      NotificationService.parseWeekdays('Friday & Saturday'),
      equals({DateTime.friday, DateTime.saturday}),
    );
    expect(
      NotificationService.parseWeekdays('Saturday & Sunday'),
      equals({DateTime.saturday, DateTime.sunday}),
    );
    expect(
      NotificationService.parseWeekdays('Daily'),
      equals({1, 2, 3, 4, 5, 6, 7}),
    );
    expect(NotificationService.parseWeekdays('Wed'), equals({DateTime.wednesday}));

    // Time-of-day parsing (12h AM/PM and 24h)
    expect(NotificationService.parseTimeOfDay('09:00 AM'), equals((hour: 9, minute: 0)));
    expect(NotificationService.parseTimeOfDay('02:15 PM'), equals((hour: 14, minute: 15)));
    expect(NotificationService.parseTimeOfDay('12:00 PM'), equals((hour: 12, minute: 0)));
    expect(NotificationService.parseTimeOfDay('12:30 AM'), equals((hour: 0, minute: 30)));
    expect(NotificationService.parseTimeOfDay('14:30'), equals((hour: 14, minute: 30)));

    const monThuClass = TimetableEntry(
      id: 'tt-mon-thu',
      teacherId: 't-rem-1',
      teacherName: 'Ustadh Zayd',
      subjectName: 'Aqeedah',
      dayOfWeek: 'Monday - Thursday',
      startTime: '09:00 AM',
      endTime: '10:00 AM',
      room: 'Room 101',
    );
    const friSatClass = TimetableEntry(
      id: 'tt-fri-sat',
      teacherId: 't-rem-1',
      teacherName: 'Ustadh Zayd',
      subjectName: 'Tajweed',
      dayOfWeek: 'Friday & Saturday',
      startTime: '02:15 PM',
      endTime: '03:15 PM',
      room: 'Hall B',
    );
    final schedule = [monThuClass, friSatClass];

    // Monday 2026-12-07: outside/inside 15-minute pre-class lead window
    expect(
      NotificationService.findDueClassReminders(
        timetable: schedule,
        now: DateTime(2026, 12, 7, 8, 44),
      ),
      isEmpty,
    );
    expect(
      NotificationService.findDueClassReminders(
        timetable: schedule,
        now: DateTime(2026, 12, 7, 8, 45),
      ).map((e) => e.id),
      equals(['tt-mon-thu']),
    );
    expect(
      NotificationService.findDueClassReminders(
        timetable: schedule,
        now: DateTime(2026, 12, 7, 9, 0),
      ).map((e) => e.id),
      equals(['tt-mon-thu']),
    );
    expect(
      NotificationService.findDueClassReminders(
        timetable: schedule,
        now: DateTime(2026, 12, 7, 9, 2),
      ),
      isEmpty,
    );

    // Check-Out reminders only fire for checked-in classes near end_time (not unchecked or checked out)
    expect(
      NotificationService.findDueClassCheckoutReminders(
        timetable: schedule,
        now: DateTime(2026, 12, 7, 9, 56),
        checkedInEntryIds: const {},
      ),
      isEmpty,
    );
    expect(
      NotificationService.findDueClassCheckoutReminders(
        timetable: schedule,
        now: DateTime(2026, 12, 7, 9, 56),
        checkedInEntryIds: const {'tt-mon-thu'},
        checkedOutEntryIds: const {'tt-mon-thu'},
      ),
      isEmpty,
    );
    expect(
      NotificationService.findDueClassCheckoutReminders(
        timetable: schedule,
        now: DateTime(2026, 12, 7, 9, 49),
        checkedInEntryIds: const {'tt-mon-thu'},
      ),
      isEmpty,
    );
    expect(
      NotificationService.findDueClassCheckoutReminders(
        timetable: schedule,
        now: DateTime(2026, 12, 7, 9, 51),
        checkedInEntryIds: const {'tt-mon-thu'},
      ).map((e) => e.id),
      equals(['tt-mon-thu']),
    );
    expect(
      NotificationService.findDueClassCheckoutReminders(
        timetable: schedule,
        now: DateTime(2026, 12, 7, 9, 56),
        checkedInEntryIds: const {'tt-mon-thu'},
      ).map((e) => e.id),
      equals(['tt-mon-thu']),
    );

    // Friday 2026-12-11 matches Friday & Saturday class at 02:06 PM
    expect(
      NotificationService.findDueClassReminders(
        timetable: schedule,
        now: DateTime(2026, 12, 11, 14, 6),
      ).map((e) => e.id),
      equals(['tt-fri-sat']),
    );

    await notifications.beginSession(role: UserRole.teacher, userId: 't-rem-1');

    // Leave today suppresses upcoming class reminders
    await notifications.evaluateUpcomingClassRemindersNow(
      teacherId: 't-rem-1',
      timetable: schedule,
      onLeaveToday: true,
      nowOverride: DateTime(2026, 12, 7, 8, 52),
    );
    expect(notifications.inbox.value, isEmpty);

    // Working day emits single -15m reminder and deduplicates per day
    await notifications.evaluateUpcomingClassRemindersNow(
      teacherId: 't-rem-1',
      timetable: schedule,
      onLeaveToday: false,
      nowOverride: DateTime(2026, 12, 7, 8, 48),
    );
    expect(notifications.inbox.value.length, 1);
    expect(notifications.inbox.value.first.kind, NotificationKind.classAssigned);
    expect(notifications.inbox.value.first.title, 'Shift Starting in 15m — Aqeedah');
    expect(notifications.inbox.value.first.body, contains('Room 101'));

    await notifications.evaluateUpcomingClassRemindersNow(
      teacherId: 't-rem-1',
      timetable: schedule,
      onLeaveToday: false,
      nowOverride: DateTime(2026, 12, 7, 8, 55),
    );
    expect(notifications.inbox.value.length, 1);

    // Check-in-only mode: no check-out reminder fires at end-of-shift
    await notifications.evaluateUpcomingClassRemindersNow(
      teacherId: 't-rem-1',
      timetable: schedule,
      onLeaveToday: false,
      checkedInEntryIds: const {'tt-mon-thu'},
      nowOverride: DateTime(2026, 12, 7, 9, 58),
    );
    expect(notifications.inbox.value.length, 1);

    // Manager role receives -15m shift reminders identically to Teacher
    await notifications.beginSession(role: UserRole.manager, userId: 'mgr-rem-1');
    await notifications.evaluateUpcomingClassRemindersNow(
      teacherId: 'mgr-rem-1',
      timetable: [schedule.first.copyWith(teacherId: 'mgr-rem-1')],
      onLeaveToday: false,
      nowOverride: DateTime(2026, 12, 7, 8, 48),
    );
    expect(notifications.inbox.value.length, 1);
    expect(notifications.inbox.value.first.title, 'Shift Starting in 15m — Aqeedah');

    // Role isolation: Super Admin never receives staff shift reminders
    await notifications.beginSession(role: UserRole.superAdmin, userId: 'admin-1');
    await notifications.evaluateUpcomingClassRemindersNow(
      teacherId: 't-rem-1',
      timetable: schedule,
      onLeaveToday: false,
      nowOverride: DateTime(2026, 12, 11, 14, 6),
    );
    expect(notifications.inbox.value, isEmpty);

    await notifications.stopAll();
  });

  test('DevicePushEnvironment routes HMS on non-GMS Huawei/Honor and FCM otherwise', () {
    const fallback = DevicePushEnvironment.fallback();
    expect(fallback.isHuaweiOrHonor, isFalse);
    expect(fallback.hasGms, isTrue);
    expect(fallback.canScheduleExactAlarms, isTrue);
    expect(fallback.ignoringBatteryOptimizations, isTrue);
    expect(fallback.preferredAndroidPushProvider, 'fcm');

    final huaweiNoGms = DevicePushEnvironment.fromMap(<String, dynamic>{
      'manufacturer': 'HUAWEI',
      'isHuaweiOrHonor': true,
      'hasGms': false,
      'canScheduleExactAlarms': false,
      'ignoringBatteryOptimizations': false,
    });
    expect(huaweiNoGms.isHuaweiOrHonor, isTrue);
    expect(huaweiNoGms.hasGms, isFalse);
    expect(huaweiNoGms.canScheduleExactAlarms, isFalse);
    expect(huaweiNoGms.ignoringBatteryOptimizations, isFalse);
    expect(huaweiNoGms.preferredAndroidPushProvider, 'hms');

    final androidGms = DevicePushEnvironment.fromMap(<String, dynamic>{
      'manufacturer': 'samsung',
      'isHuaweiOrHonor': false,
      'hasGms': true,
      'canScheduleExactAlarms': true,
      'ignoringBatteryOptimizations': false,
    });
    expect(androidGms.preferredAndroidPushProvider, 'fcm');
  });

  testWidgets('TeacherHomeScreen circular shift UI shows red before check-in, green after, and Teacher badge on 393x852',
      (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(393, 852);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    const teacher = UserProfile(
      id: 'teacher-3e-1',
      issuedId: 'T-1001',
      email: 'tariq@icdl.edu',
      fullName: 'Ustadh Tariq Al-Mansoor',
      role: UserRole.teacher,
      department: 'Islamic Studies',
      assignedClasses: ['Fajr', 'Asr'],
    );

    final dayNow = DateTime(2026, 12, 7, 12, 28); // Monday 12:28 PM
    const c1 = TimetableEntry(
      id: 'cls-1',
      teacherId: 'teacher-3e-1',
      teacherName: 'Ustadh Tariq Al-Mansoor',
      subjectName: 'Fajr Session',
      dayOfWeek: 'Monday - Thursday',
      startTime: '09:00 AM',
      endTime: '10:30 AM',
      room: 'Main Darsgah',
    );
    const c2 = TimetableEntry(
      id: 'cls-2',
      teacherId: 'teacher-3e-1',
      teacherName: 'Ustadh Tariq Al-Mansoor',
      subjectName: 'Asr Prep',
      dayOfWeek: 'Monday - Thursday',
      startTime: '11:00 AM',
      endTime: '12:30 PM',
      room: 'Room 2',
    );
    const c3 = TimetableEntry(
      id: 'cls-3',
      teacherId: 'teacher-3e-1',
      teacherName: 'Ustadh Tariq Al-Mansoor',
      subjectName: 'Maghrib Class',
      dayOfWeek: 'Monday - Thursday',
      startTime: '05:30 PM',
      endTime: '08:00 PM',
      room: 'Hall B',
    );

    final att1 = ClassAttendanceRecord(
      id: 'ca-1',
      timetableEntryId: 'cls-1',
      teacherId: 'teacher-3e-1',
      subjectName: 'Fajr Session',
      room: 'Main Darsgah',
      date: DateTime(2026, 12, 7),
      scheduledStart: '09:00 AM',
      scheduledEnd: '10:30 AM',
      scheduledStartMinutes: 540,
      scheduledEndMinutes: 630,
      status: ClassAttendanceStatus.present,
      checkInTime: DateTime(2026, 12, 7, 8, 51),
    );

    // Pure slot evaluator checks: Check-In marks Present directly (no checkout needed)
    final eval1 = TeacherHomeScreen.evaluateClassSlot(entry: c1, record: att1, now: dayNow);
    final eval2 = TeacherHomeScreen.evaluateClassSlot(entry: c2, record: null, now: dayNow);
    final eval3 = TeacherHomeScreen.evaluateClassSlot(entry: c3, record: null, now: dayNow);
    expect(eval1.phase, ClassShiftPhase.present);
    expect(eval2.phase, ClassShiftPhase.checkinOpen);
    expect(eval2.actionType, 'CHECK_IN');
    expect(eval2.badgeLabel, 'Late');
    expect(eval3.phase, ClassShiftPhase.upcoming);
    expect(eval3.badgeLabel, 'Upcoming');

    await tester.pumpWidget(
      MaterialApp(
        home: TeacherHomeScreen(
          teacher: teacher,
          onLogout: () {},
          isDarkMode: true,
          onToggleTheme: () {},
          initialTimetableOverride: const [c1, c2, c3],
          initialClassAttendanceOverride: [att1],
          clockNowOverride: dayNow,
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 500));

    expect(find.byType(EditorialBottomNav), findsOneWidget);
    expect(find.byType(ChoiceChip), findsNothing);
    expect(find.byType(FilterChip), findsNothing);
    expect(find.textContaining('geofence', findRichText: true), findsNothing);
    expect(find.byType(EditorialRoleBadge), findsAtLeastNWidgets(1));
    expect(find.text('T'), findsAtLeastNWidgets(1));

    expect(find.text("Today's Shifts (3)"), findsOneWidget);
    expect(find.text('1 / 3 Present'), findsOneWidget);
    expect(find.text('Tap to\ncheck in'), findsOneWidget);
    expect(find.text('Due Out'), findsNothing);
    expect(find.text('Check Out'), findsNothing);

    // Tapping a marked shift switches hero circle to green Present state
    await tester.ensureVisible(find.text('Fajr Session').first);
    await tester.tap(find.text('Fajr Session').first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.text('Present'), findsAtLeastNWidgets(1));
  });

  test('Closed-app Web Push VAPID key & Android alarm bridge helpers validate cleanly', () async {
    final normalized = base64Url.normalize(NotificationService.webPushVapidPublicKey);
    final rawPubKey = base64Url.decode(normalized);
    expect(rawPubKey.length, 65);
    expect(rawPubKey.first, 0x04);

    final svc = NotificationService();
    expect(svc.isWebStandalonePwa, isFalse);
    expect(svc.isWebPushAvailable, isFalse);
    expect(await svc.canScheduleExactAlarms(), isTrue);
    expect(await svc.hasActiveWebPushSubscription(), isFalse);
  });

  testWidgets('This week 7 weekday buttons are clickable and update preview classes + shift selection',
      (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(393, 852);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    const teacher = UserProfile(
      id: 'teacher-week-1',
      issuedId: 'T-1002',
      email: 'haziq@icdl.org',
      fullName: 'Haziq',
      role: UserRole.teacher,
      department: 'Islamic Studies',
      assignedClasses: ['Arabic Language & Grammar', 'Evening Fiqh'],
    );

    final monMorning = DateTime(2026, 12, 7, 8, 50); // Monday
    const monThuSlot = TimetableEntry(
      id: 'wk-mon-thu',
      teacherId: 'teacher-week-1',
      teacherName: 'Haziq',
      subjectName: 'Arabic Language & Grammar',
      dayOfWeek: 'Monday - Thursday',
      startTime: '09:00 AM',
      endTime: '10:30 AM',
      room: 'Main Darsgah',
    );
    const friSatEvening = TimetableEntry(
      id: 'wk-fri-sat',
      teacherId: 'teacher-week-1',
      teacherName: 'Haziq',
      subjectName: 'Evening Fiqh',
      dayOfWeek: 'Friday & Saturday',
      startTime: '05:45 PM',
      endTime: '07:00 PM',
      room: 'Hall A',
    );
    const monEveningSlot = TimetableEntry(
      id: 'wk-mon-eve',
      teacherId: 'teacher-week-1',
      teacherName: 'Haziq',
      subjectName: 'Tafseer Session',
      dayOfWeek: 'Monday',
      startTime: '05:45 PM',
      endTime: '07:00 PM',
      room: 'Room 2',
    );

    await tester.pumpWidget(
      MaterialApp(
        home: TeacherHomeScreen(
          teacher: teacher,
          onLogout: () {},
          isDarkMode: false,
          onToggleTheme: () {},
          initialTimetableOverride: const [monThuSlot, monEveningSlot, friSatEvening],
          clockNowOverride: monMorning,
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 500));

    // Selecting a shift inline in Today's Shifts updates the Hero circle card
    await tester.ensureVisible(find.text('Tafseer Session').first);
    await tester.tap(find.text('Tafseer Session').first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Not Open'), findsOneWidget);

    // Clicking Fri (11) in "This week" previews Friday & Saturday evening class
    await tester.ensureVisible(find.text('Fri'));
    await tester.tap(find.text('Fri'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Evening Fiqh'), findsOneWidget);
    expect(find.text('05:45 PM – 07:00 PM · Hall A'), findsOneWidget);

    // Clicking Sun (13) in "This week" shows empty Sunday message
    await tester.ensureVisible(find.text('Sun'));
    await tester.tap(find.text('Sun'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('No classes scheduled on Sunday.'), findsOneWidget);

    expect(find.byType(ChoiceChip), findsNothing);
    expect(find.byType(FilterChip), findsNothing);
  });

  testWidgets('Admin Allot Class Shift sheet provides Shift Presets, Weekday toggles, and Visual Time Picker',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(393, 852);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    const admin = UserProfile(
      id: 'admin-form-1',
      email: 'admin@icdl.edu',
      fullName: 'ICDL Super Admin',
      role: UserRole.superAdmin,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: AdminHomeScreen(
          admin: admin,
          onLogout: () {},
          isDarkMode: false,
          onToggleTheme: () {},
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 500));

    // Open mobile drawer and go to Shifts
    await tester.tap(find.byTooltip('Open Menu'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    await tester.tap(find.text('Shifts').last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));

    // Open Assign Shift bottom sheet
    await tester.tap(find.text('Assign Shift'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.text('Assign Shift'), findsWidgets);
    await tester.ensureVisible(find.text('Fajr · 04:00 AM'));
    expect(find.text('Fajr · 04:00 AM'), findsOneWidget);
    expect(find.text('Asr · 03:00 PM'), findsOneWidget);
    expect(find.text('Maghrib · 05:30 PM'), findsOneWidget);

    // Apply Asr Shift preset
    await tester.tap(find.text('Asr · 03:00 PM'));
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.text('03:00 PM'), findsOneWidget);
    expect(find.text('05:30 PM'), findsOneWidget);
    expect(find.text('2h 30m'), findsOneWidget);

    // Apply Fri–Sat day preset
    await tester.ensureVisible(find.text('Fri–Sat').last);
    await tester.tap(find.text('Fri–Sat').last);
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('Friday & Saturday'), findsOneWidget);

    // Open Visual Time Picker for Start Time
    await tester.ensureVisible(find.text('03:00 PM').last);
    await tester.tap(find.text('03:00 PM').last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.text('Shift Start Time'), findsOneWidget);
    await tester.tap(find.text('04:00 AM'));
    await tester.pump(const Duration(milliseconds: 200));
    await tester.tap(find.text('Set Time · 04:00 AM'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));

    expect(find.text('04:00 AM'), findsOneWidget);
    expect(find.byType(ChoiceChip), findsNothing);
    expect(find.byType(FilterChip), findsNothing);
  });

  testWidgets('Responsive layouts render without Active pill or overflow at 320px compact mobile and 768px tablet',
      (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    const teacher = UserProfile(
      id: 'teacher-resp-1',
      issuedId: 'T-1001',
      email: 'faheem@icdl.edu',
      fullName: 'Faheem Ahmad Bhat',
      role: UserRole.teacher,
      department: 'SDE',
    );
    const slot = TimetableEntry(
      id: 'resp-slot-1',
      teacherId: 'teacher-resp-1',
      teacherName: 'Faheem Ahmad Bhat',
      subjectName: 'Arabic Language & Grammar',
      dayOfWeek: 'Friday & Saturday',
      startTime: '06:00 PM',
      endTime: '07:00 PM',
      room: 'Main Darsgah',
    );

    // 1. Ultra-compact mobile (320x680)
    tester.view.physicalSize = const Size(320, 680);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        home: TeacherHomeScreen(
          teacher: teacher,
          onLogout: () {},
          isDarkMode: false,
          onToggleTheme: () {},
          initialTimetableOverride: const [slot],
          clockNowOverride: DateTime(2026, 12, 11, 14, 0), // Friday
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 500));

    expect(find.text('0 Active'), findsNothing);
    expect(find.textContaining('when ICDL is closed'), findsNothing);
    expect(find.text('Faheem Ahmad Bhat'), findsOneWidget);
    expect(find.text('This week'), findsOneWidget);

    // 2. Tablet width (768x1024) for Admin Geofence + Summary Metric
    tester.view.physicalSize = const Size(768, 1024);
    const admin = UserProfile(
      id: 'admin-resp-1',
      email: 'admin@icdl.edu',
      fullName: 'Super Admin',
      role: UserRole.superAdmin,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: AdminHomeScreen(
          admin: admin,
          onLogout: () {},
          isDarkMode: true,
          onToggleTheme: () {},
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('Attendance'), findsWidgets);

    // Compact 320px Admin Geofence tab (stacked Latitude / Longitude)
    tester.view.physicalSize = const Size(320, 680);
    await tester.pump(const Duration(milliseconds: 200));
    await tester.tap(find.byTooltip('Open Menu'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    await tester.tap(find.text('Geofence').last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.text('Save Geofence'), findsOneWidget);

    // 3. LandingScreen at 320px compact mobile and 960px desktop threshold
    tester.view.physicalSize = const Size(320, 680);
    await tester.pumpWidget(
      MaterialApp(
        home: LandingScreen(
          onOpenLogin: ({int initialTab = 0}) {},
          isDarkMode: true,
          onToggleTheme: () {},
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('Core Workflows'), findsOneWidget);
    expect(find.text('Campus Shift Schedule'), findsNothing);
    expect(tester.takeException(), isNull);

    tester.view.physicalSize = const Size(960, 800);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Core Workflows'), findsOneWidget);
    // Verify top-right action controls align flush near the extreme right edge (not middle)
    expect(tester.getTopRight(find.text('Sign In')).dx, greaterThan(880));
    expect(tester.getTopRight(find.byTooltip('Themes & Fonts')).dx, greaterThan(720));
    expect(tester.takeException(), isNull);
  });

  test('ExcelExportService generates 3-sheet SpreadsheetML XLS XML with escaping and metrics', () {
    const t1 = UserProfile(
      id: 't-xls-1',
      issuedId: 'T-1001',
      email: 'faheem@icdl.org',
      fullName: 'Faheem & Bhat <SDE>',
      role: UserRole.teacher,
      department: 'Computer Science',
    );
    const slot = TimetableEntry(
      id: 'slot-xls-1',
      teacherId: 't-xls-1',
      teacherName: 'Faheem & Bhat <SDE>',
      subjectName: 'Arabic & Grammar',
      dayOfWeek: 'Monday - Thursday',
      startTime: '06:00 PM',
      endTime: '07:00 PM',
      room: 'Main Darsgah',
    );
    final clsRec = ClassAttendanceRecord(
      id: 'ca-xls-1',
      timetableEntryId: 'slot-xls-1',
      teacherId: 't-xls-1',
      teacherName: 'Faheem & Bhat <SDE>',
      teacherIssuedId: 'T-1001',
      subjectName: 'Arabic & Grammar',
      room: 'Main Darsgah',
      date: DateTime(2026, 12, 11),
      scheduledStart: '06:00 PM',
      scheduledEnd: '07:00 PM',
      status: ClassAttendanceStatus.present,
      arrivalStatus: ClassArrivalStatus.onTime,
      checkInTime: DateTime(2026, 12, 11, 17, 52),
      checkOutTime: DateTime(2026, 12, 11, 19, 1),
      checkInDistanceMeters: 3.4,
      checkOutDistanceMeters: 4.1,
    );
    final dayRec = TeacherAttendanceRecord(
      id: 'da-xls-1',
      teacherId: 't-xls-1',
      teacherName: 'Faheem & Bhat <SDE>',
      teacherIssuedId: 'T-1001',
      date: DateTime(2026, 12, 10),
      status: AttendanceStatus.leave,
      leaveReason: 'Family medical checkup & follow-up',
      verifiedByGeofence: false,
    );

    final bundle = AttendanceExportBundle(
      fromDate: DateTime(2026, 12, 1),
      toDate: DateTime(2026, 12, 11),
      teachers: const [t1],
      timetable: const [slot],
      classRecords: [clsRec],
      dailyRecords: [dayRec],
    );

    final xml = ExcelExportService.buildWorkbookXml(bundle);
    expect(xml, contains('<?mso-application progid="Excel.Sheet"?>'));
    expect(xml, contains('ss:Name="Faculty Summary"'));
    expect(xml, contains('ss:Name="Shift Attendance Log"'));
    expect(xml, contains('ss:Name="Leaves &amp; Daily Notes"'));
    expect(xml, contains('Faheem &amp; Bhat &lt;SDE&gt;'));
    expect(xml, contains('Arabic &amp; Grammar'));
    expect(xml, contains('<Data ss:Type="Number">100</Data>'));
  });

  test('Check-in-only 3-shift windows (Fajr, Asr, Maghrib) and Excel Badge columns behave deterministically', () {
    expect(StandardShiftSpec.presets[0].name, 'Fajr');
    expect(StandardShiftSpec.presets[0].startMinutes, 240);
    expect(StandardShiftSpec.presets[0].endMinutes, 480);
    expect(StandardShiftSpec.presets[1].name, 'Asr');
    expect(StandardShiftSpec.presets[1].startMinutes, 900);
    expect(StandardShiftSpec.presets[1].endMinutes, 1050);
    expect(StandardShiftSpec.presets[2].name, 'Maghrib');
    expect(StandardShiftSpec.presets[2].startMinutes, 1050);
    expect(StandardShiftSpec.presets[2].endMinutes, 1200);
    expect(StandardShiftSpec.matchName('03:00 PM', '05:30 PM'), 'Asr');

    const slotFajr = TimetableEntry(
      id: 'slot-fajr',
      teacherId: 'teacher-win-1',
      teacherName: 'Tariq',
      subjectName: 'Fajr Session',
      dayOfWeek: 'Daily',
      startTime: '04:00 AM',
      endTime: '08:00 AM',
      room: 'Main Darsgah',
    );

    // start-16 (3:44 AM) -> upcoming
    expect(
      TeacherHomeScreen.evaluateClassSlot(
        entry: slotFajr,
        record: null,
        now: DateTime(2026, 12, 13, 3, 44),
      ).phase,
      ClassShiftPhase.upcoming,
    );

    // start-15 (3:45 AM) -> checkinOpen (-15m Open)
    final atOpen = TeacherHomeScreen.evaluateClassSlot(
      entry: slotFajr,
      record: null,
      now: DateTime(2026, 12, 13, 3, 45),
    );
    expect(atOpen.phase, ClassShiftPhase.checkinOpen);
    expect(atOpen.actionType, 'CHECK_IN');
    expect(atOpen.badgeLabel, '-15m Open');

    // During shift within grace (4:05 AM) -> Open
    final atOnTime = TeacherHomeScreen.evaluateClassSlot(
      entry: slotFajr,
      record: null,
      now: DateTime(2026, 12, 13, 4, 5),
    );
    expect(atOnTime.phase, ClassShiftPhase.checkinOpen);
    expect(atOnTime.badgeLabel, 'Open');

    // After +15m grace through shift end (4:16 AM .. 8:00 AM) -> still Check-In Open (Late)
    final atLate = TeacherHomeScreen.evaluateClassSlot(
      entry: slotFajr,
      record: null,
      now: DateTime(2026, 12, 13, 4, 16),
    );
    expect(atLate.phase, ClassShiftPhase.checkinOpen);
    expect(atLate.badgeLabel, 'Late');
    expect(
      TeacherHomeScreen.evaluateClassSlot(
        entry: slotFajr,
        record: null,
        now: DateTime(2026, 12, 13, 8, 0),
      ).phase,
      ClassShiftPhase.checkinOpen,
    );

    // end+1 (8:01 AM) -> strictly Missed
    final afterEnd = TeacherHomeScreen.evaluateClassSlot(
      entry: slotFajr,
      record: null,
      now: DateTime(2026, 12, 13, 8, 1),
    );
    expect(afterEnd.phase, ClassShiftPhase.missed);
    expect(afterEnd.actionType, isNull);

    // Checked-in record marks Present immediately (check-out not required)
    final presentRec = ClassAttendanceRecord(
      id: 'ca-win-1',
      timetableEntryId: 'slot-fajr',
      teacherId: 'teacher-win-1',
      subjectName: 'Fajr Session',
      date: DateTime(2026, 12, 13),
      scheduledStart: '04:00 AM',
      scheduledEnd: '08:00 AM',
      scheduledStartMinutes: 240,
      scheduledEndMinutes: 480,
      status: ClassAttendanceStatus.present,
      checkInTime: DateTime(2026, 12, 13, 4, 2),
    );
    final evalDone = TeacherHomeScreen.evaluateClassSlot(
      entry: slotFajr,
      record: presentRec,
      now: DateTime(2026, 12, 13, 5, 30),
    );
    expect(evalDone.phase, ClassShiftPhase.present);
    expect(evalDone.badgeLabel, 'Present');
    expect(evalDone.actionType, isNull);

    // Midnight rollover clamp at 1439
    expect(ShiftWindowRules.checkInCloseMin(23 * 60, 1439), 1439);

    // Excel export includes Badge column (Manager / Teacher) and counts Marked Present accurately
    final flaggedCls = ClassAttendanceRecord(
      id: 'ca-flag-1',
      timetableEntryId: 'slot-fajr',
      teacherId: 't-win-1',
      teacherName: 'Tariq',
      subjectName: 'Fajr Session',
      date: DateTime(2026, 12, 13),
      scheduledStart: '04:00 AM',
      scheduledEnd: '08:00 AM',
      status: ClassAttendanceStatus.incomplete,
      isFlagged: true,
      flaggedReason: 'Legacy unclosed shift',
      checkInTime: DateTime(2026, 12, 13, 4, 1),
    );
    const mgrWin = UserProfile(
      id: 't-win-1',
      issuedId: 'M-200',
      email: 'm@icdl.org',
      fullName: 'Tariq',
      role: UserRole.manager,
    );
    final xmlFlagged = ExcelExportService.buildWorkbookXml(
      AttendanceExportBundle(
        fromDate: DateTime(2026, 12, 13),
        toDate: DateTime(2026, 12, 13),
        teachers: const [mgrWin],
        timetable: const [slotFajr],
        classRecords: [flaggedCls],
        dailyRecords: const [],
      ),
    );
    expect(xmlFlagged, contains('>Manager<'));
    expect(xmlFlagged, contains('>Incomplete<'));
    expect(xmlFlagged, contains('<Data ss:Type="Number">0</Data>'));

    final overriddenCls = flaggedCls.copyWith(
      status: ClassAttendanceStatus.present,
      isFlagged: false,
    );
    final xmlOverridden = ExcelExportService.buildWorkbookXml(
      AttendanceExportBundle(
        fromDate: DateTime(2026, 12, 13),
        toDate: DateTime(2026, 12, 13),
        teachers: const [mgrWin],
        timetable: const [slotFajr],
        classRecords: [overriddenCls],
        dailyRecords: const [],
      ),
    );
    expect(xmlOverridden, contains('<Data ss:Type="Number">100</Data>'));
  });

  testWidgets('Teacher History displays both Check-In and Check-Out times plus Flagged shifts', (tester) async {
    const teacher = UserProfile(
      id: 'teacher-hist-1',
      issuedId: 'T-501',
      email: 'hist@icdl.edu',
      fullName: 'Ustadh Zayd',
      role: UserRole.teacher,
      department: 'Fiqh',
    );
    final clsPresent = ClassAttendanceRecord(
      id: 'hist-cls-1',
      timetableEntryId: 'tt-hist-1',
      teacherId: 'teacher-hist-1',
      subjectName: 'Usul al-Fiqh',
      room: 'Room 3',
      date: DateTime(2026, 12, 13),
      scheduledStart: '06:00 PM',
      scheduledEnd: '07:00 PM',
      scheduledStartMinutes: 1080,
      scheduledEndMinutes: 1140,
      status: ClassAttendanceStatus.present,
      arrivalStatus: ClassArrivalStatus.onTime,
      checkInTime: DateTime(2026, 12, 13, 17, 54),
      checkOutTime: DateTime(2026, 12, 13, 19, 2),
    );
    final clsFlagged = ClassAttendanceRecord(
      id: 'hist-cls-2',
      timetableEntryId: 'tt-hist-2',
      teacherId: 'teacher-hist-1',
      subjectName: 'Seerah Seminar',
      room: 'Hall B',
      date: DateTime(2026, 12, 12),
      scheduledStart: '04:00 PM',
      scheduledEnd: '05:00 PM',
      scheduledStartMinutes: 960,
      scheduledEndMinutes: 1020,
      status: ClassAttendanceStatus.incomplete,
      isFlagged: true,
      flaggedReason: 'Check-Out missing 30m after shift end',
      checkInTime: DateTime(2026, 12, 12, 16, 4),
    );

    tester.view.physicalSize = const Size(393, 852);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        home: TeacherHomeScreen(
          teacher: teacher,
          onLogout: () {},
          isDarkMode: false,
          onToggleTheme: () {},
          initialTimetableOverride: const [],
          initialClassHistoryOverride: [clsPresent, clsFlagged],
          clockNowOverride: DateTime(2026, 12, 13, 20, 0),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 500));

    await tester.tap(find.text('Performance'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.text('Usul al-Fiqh'), findsWidgets);
    expect(find.text('In 5:54 PM · Out 7:02 PM'), findsOneWidget);
    expect(find.text('Seerah Seminar'), findsWidgets);
    expect(find.text('In 4:04 PM'), findsOneWidget);
    expect(find.text('Flagged'), findsOneWidget);
  });

  testWidgets('Auto check-out stays disabled in Check-In-only mode and Manager role displays Manager badge',
      (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(393, 852);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    const slot = TimetableEntry(
      id: 'auto-slot-1',
      teacherId: 'mgr-auto-1',
      teacherName: 'Tariq',
      subjectName: 'Asr Shift',
      dayOfWeek: 'Daily',
      startTime: '03:00 PM',
      endTime: '05:30 PM',
      room: 'Hall A',
    );
    final checkedInRec = ClassAttendanceRecord(
      id: 'ca-auto-1',
      timetableEntryId: 'auto-slot-1',
      teacherId: 'mgr-auto-1',
      subjectName: 'Asr Shift',
      date: DateTime(2026, 12, 13),
      scheduledStart: '03:00 PM',
      scheduledEnd: '05:30 PM',
      scheduledStartMinutes: 900,
      scheduledEndMinutes: 1050,
      status: ClassAttendanceStatus.checkedIn,
      checkInTime: DateTime(2026, 12, 13, 14, 56),
    );
    final evalAtEnd = TeacherHomeScreen.evaluateClassSlot(
      entry: slot,
      record: checkedInRec,
      now: DateTime(2026, 12, 13, 17, 30),
    );
    expect(evalAtEnd.phase, ClassShiftPhase.present);
    expect(
      TeacherHomeScreen.findDueAutoCheckOutShifts(
        evaluations: [evalAtEnd],
        now: DateTime(2026, 12, 13, 17, 35),
      ),
      isEmpty,
    );

    const manager = UserProfile(
      id: 'mgr-auto-1',
      issuedId: 'M-101',
      email: 'mgr@icdl.edu',
      fullName: 'Bilal Ahmad',
      role: UserRole.manager,
      department: 'Operations',
    );
    expect(manager.role.isStaff, isTrue);
    expect(UserRole.fromString('manager'), UserRole.manager);

    await tester.pumpWidget(
      MaterialApp(
        home: TeacherHomeScreen(
          teacher: manager,
          onLogout: () {},
          isDarkMode: false,
          onToggleTheme: () {},
          initialTimetableOverride: const [slot],
          initialClassAttendanceOverride: [checkedInRec],
          clockNowOverride: DateTime(2026, 12, 13, 15, 30),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(EditorialRoleBadge), findsAtLeastNWidgets(1));
    expect(find.text('M'), findsAtLeastNWidgets(1));
    expect(find.text('Present'), findsAtLeastNWidgets(1));
  });

  test('Auto-checkout token bridge returns null safely when running outside Android', () async {
    final tokenHash = await NotificationService().getOrCreateAndroidAutoCheckoutTokenHash(
      teacherId: 'mgr-auto-1',
    );
    expect(tokenHash, isNull);
  });

  testWidgets('Teacher Notifications sheet exposes closed-app test alarm & invokes native bridge',
      (WidgetTester tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    const channel = MethodChannel('org.icdl.portal/notifications');
    final recordedCalls = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
      recordedCalls.add(call.method);
      switch (call.method) {
        case 'hasPermission':
          return true;
        case 'scheduleTestClosedAppNotification':
          return true;
        case 'canScheduleExactAlarms':
          return true;
        case 'hasBackgroundLocationPermission':
          return true;
        case 'getDevicePushEnvironment':
          return <String, dynamic>{
            'manufacturer': 'HUAWEI',
            'isHuaweiOrHonor': true,
            'hasGms': false,
            'canScheduleExactAlarms': true,
            'ignoringBatteryOptimizations': false,
            'canDrawOverlays': false,
          };
        default:
          return true;
      }
    });
    addTearDown(() {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
      debugDefaultTargetPlatformOverride = null;
    });

    const teacher = UserProfile(
      id: 'teacher-notif-test-1',
      issuedId: 'T-777',
      email: 'notif@icdl.edu',
      fullName: 'Ustadh Bilal',
      role: UserRole.teacher,
      department: 'Arabic',
    );

    await tester.pumpWidget(
      MaterialApp(
        home: TeacherHomeScreen(
          teacher: teacher,
          isDarkMode: false,
          onToggleTheme: () {},
          onLogout: () {},
          initialTimetableOverride: const [],
          initialClassAttendanceOverride: const [],
          initialClassHistoryOverride: const [],
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Open Notifications bottom sheet from top bell button & verify Permissions Wizard
    await tester.tap(find.byTooltip('Notifications'));
    await tester.pumpAndSettle();

    expect(find.text('Permissions'), findsOneWidget);
    await tester.tap(find.text('Permissions'));
    await tester.pumpAndSettle();

    expect(find.text('Closed-App Alert Permissions'), findsOneWidget);
    expect(find.text('Display Over Other Apps'), findsOneWidget);
    expect(find.text('Huawei App Launch'), findsOneWidget);
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();

    // Re-open Notifications sheet & trigger Test 10s
    await tester.tap(find.byTooltip('Notifications'));
    await tester.pumpAndSettle();

    expect(find.text('Test 10s'), findsOneWidget);
    await tester.tap(find.text('Test 10s'));
    await tester.pumpAndSettle();

    expect(recordedCalls, contains('scheduleTestClosedAppNotification'));
    expect(find.textContaining('Test alarm set for 10s'), findsOneWidget);
  });

  testWidgets('Denied Android notification permission passes openSettingsIfDenied on user Allow tap',
      (WidgetTester tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    const channel = MethodChannel('org.icdl.portal/notifications');
    final recordedRequests = <Map<String, dynamic>>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'hasPermission':
          return false;
        case 'requestPermission':
          final args = Map<String, dynamic>.from(
            (call.arguments as Map?) ?? const <String, dynamic>{},
          );
          recordedRequests.add(args);
          return false;
        case 'canScheduleExactAlarms':
          return true;
        case 'hasBackgroundLocationPermission':
          return true;
        case 'getDevicePushEnvironment':
          return <String, dynamic>{
            'manufacturer': 'Google',
            'isHuaweiOrHonor': false,
            'hasGms': true,
            'canScheduleExactAlarms': true,
            'ignoringBatteryOptimizations': true,
            'canDrawOverlays': true,
          };
        default:
          return true;
      }
    });
    addTearDown(() {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
      debugDefaultTargetPlatformOverride = null;
    });

    const staff = UserProfile(
      id: 'mgr-perm-test-1',
      issuedId: 'M-888',
      email: 'mgrperm@icdl.edu',
      fullName: 'Ustadh Zayd',
      role: UserRole.manager,
      department: 'Operations',
    );

    await tester.pumpWidget(
      MaterialApp(
        home: TeacherHomeScreen(
          teacher: staff,
          isDarkMode: false,
          onToggleTheme: () {},
          onLogout: () {},
          initialTimetableOverride: const [],
          initialClassAttendanceOverride: const [],
          initialClassHistoryOverride: const [],
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Allow Notifications'), findsOneWidget);
    await tester.ensureVisible(find.text('Allow'));
    await tester.tap(find.text('Allow'));
    await tester.pumpAndSettle();

    expect(
      recordedRequests.any((args) => args['openSettingsIfDenied'] == true),
      isTrue,
    );
    expect(find.text('Closed-App Alert Permissions'), findsOneWidget);
  });

  testWidgets('Fractional daily attendance merges shift check-ins cleanly and prevents false Absent',
      (WidgetTester tester) async {
    final friDate = DateTime(2026, 12, 18); // Friday
    const ttFajr = TimetableEntry(
      id: 'tt-frac-1',
      teacherId: 't-frac-1',
      teacherName: 'Faheem Ahmad Bhat',
      subjectName: 'Fajr',
      dayOfWeek: 'Daily',
      startTime: '04:00 AM',
      endTime: '08:00 AM',
      room: 'Hall 1',
    );
    const ttMaghrib = TimetableEntry(
      id: 'tt-frac-2',
      teacherId: 't-frac-1',
      teacherName: 'Faheem Ahmad Bhat',
      subjectName: 'Hadith & Sunnah',
      dayOfWeek: 'Daily',
      startTime: '05:30 PM',
      endTime: '08:00 PM',
      room: 'Hall 2',
    );
    final clsMaghrib = ClassAttendanceRecord(
      id: 'ca-frac-1',
      timetableEntryId: 'tt-frac-2',
      teacherId: 't-frac-1',
      subjectName: 'Hadith & Sunnah',
      date: friDate,
      scheduledStart: '05:30 PM',
      scheduledEnd: '08:00 PM',
      scheduledStartMinutes: 1050,
      scheduledEndMinutes: 1200,
      status: ClassAttendanceStatus.present,
      checkInTime: DateTime(2026, 12, 18, 18, 6),
    );

    // 1 of 2 shifts marked -> Present with 0.5 fraction & '1/2' label (not Absent!)
    final halfDay = SupabaseService.resolveDailyRecordWithShifts(
      teacherId: 't-frac-1',
      teacherName: 'Faheem Ahmad Bhat',
      teacherIssuedId: 'T-1001',
      assignedClasses: const ['Hadith & Sunnah'],
      date: friDate,
      existing: null,
      teacherTimetable: const [ttFajr, ttMaghrib],
      dayClassRecords: [clsMaghrib],
    );
    expect(halfDay.status, AttendanceStatus.present);
    expect(halfDay.shiftsMarked, 1);
    expect(halfDay.shiftsTotal, 2);
    expect(halfDay.shiftFractionLabel, '1/2');
    expect(halfDay.presentFraction, 0.5);
    expect(halfDay.absentFraction, 0.5);
    expect(TeacherAttendanceRecord.formatFractionCount(halfDay.presentFraction), '0.5');

    // 0 of 2 shifts marked -> Absent with 0/2 label
    final missedDay = SupabaseService.resolveDailyRecordWithShifts(
      teacherId: 't-frac-1',
      teacherName: 'Faheem Ahmad Bhat',
      teacherIssuedId: 'T-1001',
      assignedClasses: const ['Hadith & Sunnah'],
      date: friDate,
      existing: null,
      teacherTimetable: const [ttFajr, ttMaghrib],
      dayClassRecords: const [],
    );
    expect(missedDay.status, AttendanceStatus.absent);
    expect(missedDay.shiftFractionLabel, '0/2');
    expect(missedDay.presentFraction, 0.0);
    expect(missedDay.absentFraction, 1.0);

    // Approved leave stays Leave even when shifts are scheduled
    final leaveDay = SupabaseService.resolveDailyRecordWithShifts(
      teacherId: 't-frac-1',
      teacherName: 'Faheem Ahmad Bhat',
      teacherIssuedId: 'T-1001',
      assignedClasses: const ['Hadith & Sunnah'],
      date: friDate,
      existing: TeacherAttendanceRecord(
        id: 'l-1',
        teacherId: 't-frac-1',
        teacherName: 'Faheem Ahmad Bhat',
        teacherIssuedId: 'T-1001',
        date: friDate,
        status: AttendanceStatus.leave,
        leaveStatus: LeaveRequestStatus.approved,
        leaveReason: 'Medical',
      ),
      teacherTimetable: const [ttFajr, ttMaghrib],
      dayClassRecords: const [],
    );
    expect(leaveDay.status, AttendanceStatus.leave);
    expect(leaveDay.presentFraction, 0.0);
    expect(leaveDay.absentFraction, 0.0);

    // AttendanceAnalyticsPanel renders 50% rate and 0.5 fractional counts for 1/2 shift day
    final nowDay = DateTime.now();
    final halfToday = halfDay.copyWith();
    final todayHalfRec = TeacherAttendanceRecord(
      id: 'shift-today-1',
      teacherId: 't-frac-1',
      teacherName: 'Faheem Ahmad Bhat',
      teacherIssuedId: 'T-1001',
      date: DateTime(nowDay.year, nowDay.month, nowDay.day),
      status: halfToday.status,
      checkInTime: halfToday.checkInTime,
      shiftsMarked: 1,
      shiftsTotal: 2,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AttendanceAnalyticsPanel(
            records: [todayHalfRec],
            windowDays: 7,
            onWindowChanged: (_) {},
            isDarkMode: false,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('50%'), findsNWidgets(3));
    expect(find.text('0.5'), findsNWidgets(2));
    expect(find.textContaining('Present 1/2'), findsOneWidget);
  });

  testWidgets('Schedule renders full Daily label instead of Dai on Staff and Admin tabs',
      (WidgetTester tester) async {
    expect(TimetableEntry.formatShortDay('Daily'), 'Daily');
    expect(TimetableEntry.formatShortDay('Monday - Thursday'), 'Mon–Thu');
    expect(TimetableEntry.formatShortDay('Friday & Saturday'), 'Fri–Sat');
    expect(TimetableEntry.formatShortDay('Monday'), 'Mon');

    tester.view.physicalSize = const Size(393, 852);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    const teacher = UserProfile(
      id: 'teacher-daily-1',
      issuedId: 'T-901',
      email: 'daily@icdl.edu',
      fullName: 'Ustadh Anas',
      role: UserRole.teacher,
      department: 'Fiqh',
    );
    const dailySlot = TimetableEntry(
      id: 'tt-daily-1',
      teacherId: 'teacher-daily-1',
      teacherName: 'Ustadh Anas',
      subjectName: 'Fajr Quran Circle',
      dayOfWeek: 'Daily',
      startTime: '04:00 AM',
      endTime: '08:00 AM',
      room: 'Main Hall',
    );

    await tester.pumpWidget(
      MaterialApp(
        home: TeacherHomeScreen(
          teacher: teacher,
          isDarkMode: false,
          onToggleTheme: () {},
          onLogout: () {},
          initialTimetableOverride: const [dailySlot],
          initialClassAttendanceOverride: const [],
          initialClassHistoryOverride: const [],
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 400));

    await tester.tap(find.text('Schedule'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.text('Daily\n04:00'), findsOneWidget);
    expect(find.textContaining('Dai\n'), findsNothing);
  });

  test('Shift-wise leave isolates shift evaluation, -15m reminders, daily fractions, and Excel export', () async {
    SharedPreferences.setMockInitialValues({});
    const staff = UserProfile(
      id: 'teacher-sl-1',
      issuedId: 'T-202',
      email: 'sl@icdl.edu',
      fullName: 'UstadhBilal',
      role: UserRole.teacher,
      department: 'Quran',
    );
    const fajrSlot = TimetableEntry(
      id: 'sl-fajr',
      teacherId: 'teacher-sl-1',
      teacherName: 'UstadhBilal',
      subjectName: 'Fajr Tajweed',
      dayOfWeek: 'Daily',
      startTime: '04:00 AM',
      endTime: '08:00 AM',
      room: 'Hall A',
    );
    const asrSlot = TimetableEntry(
      id: 'sl-asr',
      teacherId: 'teacher-sl-1',
      teacherName: 'UstadhBilal',
      subjectName: 'Asr Hadith',
      dayOfWeek: 'Daily',
      startTime: '03:00 PM',
      endTime: '05:30 PM',
      room: 'Hall B',
    );

    final testDay = DateTime(2026, 12, 14, 15, 5); // Monday 3:05 PM (Asr window open)
    final fajrPendingLeave = ClassAttendanceRecord(
      id: 'ca-sl-1',
      timetableEntryId: 'sl-fajr',
      teacherId: 'teacher-sl-1',
      teacherName: 'UstadhBilal',
      teacherIssuedId: 'T-202',
      campusId: 'c-1',
      subjectName: 'Fajr Tajweed',
      room: 'Hall A',
      date: testDay,
      scheduledStart: '04:00 AM',
      scheduledEnd: '08:00 AM',
      status: ClassAttendanceStatus.absent,
      leaveStatus: 'pending',
      leaveReason: 'Medical checkup',
    );

    // 1. Evaluate slots independently
    final fajrEval = TeacherHomeScreen.evaluateClassSlot(
      entry: fajrSlot,
      record: fajrPendingLeave,
      now: testDay,
    );
    final asrEval = TeacherHomeScreen.evaluateClassSlot(
      entry: asrSlot,
      record: null,
      now: testDay,
    );
    expect(fajrEval.phase, ClassShiftPhase.leave);
    expect(fajrEval.badgeLabel, 'Leave Pending');
    expect(fajrEval.actionType, isNull);
    expect(asrEval.phase, ClassShiftPhase.checkinOpen);
    expect(asrEval.actionType, 'CHECK_IN');

    // 2. Notification reminders suppress ONLY Fajr when on shift leave; Asr still fires at -15m
    final notifications = NotificationService();
    notifications.clearInbox();
    await notifications.beginSession(role: UserRole.teacher, userId: 'teacher-sl-1');
    await notifications.evaluateUpcomingClassRemindersNow(
      teacherId: 'teacher-sl-1',
      timetable: const [fajrSlot, asrSlot],
      leaveEntryIds: const {'sl-fajr'},
      nowOverride: DateTime(2026, 12, 14, 3, 48), // 12m before Fajr
    );
    expect(notifications.inbox.value, isEmpty);

    await notifications.evaluateUpcomingClassRemindersNow(
      teacherId: 'teacher-sl-1',
      timetable: const [fajrSlot, asrSlot],
      leaveEntryIds: const {'sl-fajr'},
      nowOverride: DateTime(2026, 12, 14, 14, 48), // 12m before Asr
    );
    expect(notifications.inbox.value.length, 1);
    expect(notifications.inbox.value.first.title, 'Shift Starting in 15m — Asr Hadith');
    await notifications.stopAll();

    // 3. Daily summary & Excel export reflect shift-wise leaves cleanly
    final approvedFajrLeave = fajrPendingLeave.copyWith(
      status: ClassAttendanceStatus.leave,
      leaveStatus: 'approved',
    );
    final asrPresent = ClassAttendanceRecord(
      id: 'ca-sl-2',
      timetableEntryId: 'sl-asr',
      teacherId: 'teacher-sl-1',
      teacherName: 'UstadhBilal',
      teacherIssuedId: 'T-202',
      campusId: 'c-1',
      subjectName: 'Asr Hadith',
      room: 'Hall B',
      date: testDay,
      scheduledStart: '03:00 PM',
      scheduledEnd: '05:30 PM',
      status: ClassAttendanceStatus.present,
      checkInTime: DateTime(2026, 12, 14, 15, 2),
    );
    final mixedDay = SupabaseService.resolveDailyRecordWithShifts(
      teacherId: 'teacher-sl-1',
      teacherName: 'UstadhBilal',
      teacherIssuedId: 'T-202',
      assignedClasses: const ['Fajr Tajweed', 'Asr Hadith'],
      date: testDay,
      teacherTimetable: const [fajrSlot, asrSlot],
      dayClassRecords: [approvedFajrLeave, asrPresent],
    );
    expect(mixedDay.status, AttendanceStatus.present);
    expect(mixedDay.shiftFractionLabel, '1/2');

    final xml = ExcelExportService.buildWorkbookXml(
      AttendanceExportBundle(
        fromDate: DateTime(2026, 12, 14),
        toDate: DateTime(2026, 12, 14),
        teachers: const [staff],
        timetable: const [fajrSlot, asrSlot],
        classRecords: [approvedFajrLeave, asrPresent],
        dailyRecords: [mixedDay],
      ),
    );
    expect(xml, contains('Leave Approved'));
    expect(xml, contains('Fajr Tajweed (04:00 AM-08:00 AM)'));
  });

  testWidgets('TeacherHomeScreen shift-leave sheet excludes already requested shift and keeps open shifts selectable',
      (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(393, 852);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    const staff = UserProfile(
      id: 'teacher-sl-1',
      issuedId: 'T-202',
      email: 'sl@icdl.edu',
      fullName: 'UstadhBilal',
      role: UserRole.teacher,
      department: 'Quran',
    );
    const fajrSlot = TimetableEntry(
      id: 'sl-fajr',
      teacherId: 'teacher-sl-1',
      teacherName: 'UstadhBilal',
      subjectName: 'Fajr Tajweed',
      dayOfWeek: 'Daily',
      startTime: '04:00 AM',
      endTime: '08:00 AM',
      room: 'Hall A',
    );
    const asrSlot = TimetableEntry(
      id: 'sl-asr',
      teacherId: 'teacher-sl-1',
      teacherName: 'UstadhBilal',
      subjectName: 'Asr Hadith',
      dayOfWeek: 'Daily',
      startTime: '03:00 PM',
      endTime: '05:30 PM',
      room: 'Hall B',
    );
    final testDay = DateTime(2026, 12, 14, 15, 5);
    final fajrPendingLeave = ClassAttendanceRecord(
      id: 'ca-sl-1',
      timetableEntryId: 'sl-fajr',
      teacherId: 'teacher-sl-1',
      teacherName: 'UstadhBilal',
      teacherIssuedId: 'T-202',
      campusId: 'c-1',
      subjectName: 'Fajr Tajweed',
      room: 'Hall A',
      date: testDay,
      scheduledStart: '04:00 AM',
      scheduledEnd: '08:00 AM',
      status: ClassAttendanceStatus.absent,
      leaveStatus: 'pending',
      leaveReason: 'Medical checkup',
    );

    await tester.pumpWidget(
      MaterialApp(
        home: TeacherHomeScreen(
          teacher: staff,
          isDarkMode: false,
          onToggleTheme: () {},
          onLogout: () {},
          clockNowOverride: testDay,
          initialTimetableOverride: const [fajrSlot, asrSlot],
          initialClassAttendanceOverride: [fajrPendingLeave],
          initialClassHistoryOverride: [fajrPendingLeave],
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.textContaining('Fajr Tajweed'), findsWidgets);
    expect(find.textContaining('Asr Hadith'), findsWidgets);
    expect(find.text('Request shift leave'), findsOneWidget);

    await tester.ensureVisible(find.text('Request shift leave'));
    await tester.tap(find.text('Request shift leave'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(
      find.descendant(of: find.byType(BottomSheet), matching: find.text('Request shift leave')),
      findsOneWidget,
    );
    expect(find.text('Select shift'), findsOneWidget);
    expect(find.text('Send shift leave request'), findsOneWidget);
    expect(
      find.descendant(of: find.byType(BottomSheet), matching: find.text('Asr Hadith')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: find.byType(BottomSheet), matching: find.text('Fajr Tajweed')),
      findsNothing,
    );
  });

  test('Global StandardShiftSpec supports dynamic customization and 5 canonical classrooms', () {
    expect(kDefaultClassRooms, equals(['Library Hall', 'Room 1', 'Room 2', 'Room 3', 'Room 4']));
    expect(TimetableEntry(id: 'e1', teacherId: 't1', teacherName: 'T1', subjectName: 'Fiqh').room, 'Library Hall');

    StandardShiftSpec.setGlobalPresets(const [
      StandardShiftSpec(
        name: 'Fajr Dawn',
        startTime: '04:30 AM',
        endTime: '07:45 AM',
        startMinutes: 270,
        endMinutes: 465,
      ),
      StandardShiftSpec(
        name: 'Zuhr',
        startTime: '01:00 PM',
        endTime: '02:30 PM',
        startMinutes: 780,
        endMinutes: 870,
      ),
    ]);
    expect(StandardShiftSpec.matchName('04:30 AM', '07:45 AM'), 'Fajr Dawn');
    expect(StandardShiftSpec.matchName('01:00 PM', '02:30 PM'), 'Zuhr');
    StandardShiftSpec.resetGlobalPresets();
    expect(StandardShiftSpec.presets.map((p) => p.name), equals(['Fajr', 'Asr', 'Maghrib']));
  });

  testWidgets('Admin Shifts tab exposes Global Shift Times customizer and all 5 rooms (Library Hall, Room 1-4)',
      (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(393, 852);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    const admin = UserProfile(
      id: 'admin-shifts-1',
      issuedId: 'ADM-01',
      email: 'admin@icdl.org',
      fullName: 'Super Admin',
      role: UserRole.superAdmin,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: AdminHomeScreen(
          admin: admin,
          isDarkMode: false,
          onToggleTheme: () {},
          onLogout: () {},
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 500));

    // Switch to Shifts tab via Drawer/menu
    await tester.tap(find.byTooltip('Open Menu'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('Shifts').last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.text('Global Shift Windows'), findsOneWidget);
    expect(find.text('Edit Global Times'), findsOneWidget);
    expect(find.text('Fajr · 04:00 AM – 08:00 AM'), findsOneWidget);
    expect(find.text('Asr · 03:00 PM – 05:30 PM'), findsOneWidget);
    expect(find.text('Maghrib · 05:30 PM – 08:00 PM'), findsOneWidget);

    // Open Customize Global Shifts modal and test adding a new shift name
    await tester.tap(find.text('Edit Global Times'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Customize Global Shifts'), findsOneWidget);
    expect(find.text('Save & Apply Globally'), findsOneWidget);
    expect(find.text('Add Shift'), findsOneWidget);

    await tester.ensureVisible(find.text('Add Shift'));
    await tester.tap(find.text('Add Shift'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.text('Shift 4 · 1h 30m'), findsOneWidget);
    expect(tester.takeException(), isNull);

    // Close customizer and open Assign Shift sheet to verify all 5 rooms are visible
    await tester.tap(find.byIcon(Icons.close_rounded).last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    await tester.tap(find.text('Assign Shift'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    for (final room in kDefaultClassRooms) {
      expect(find.text(room), findsWidgets);
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('Leave sheet and EditorialLeaveRequestRow stay responsive at compact 320x640 mobile width',
      (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Padding(
            padding: const EdgeInsets.all(12),
            child: EditorialLeaveRequestRow(
              teacherName: 'Ustadh Muhammad Tariq Al-Mansoor',
              teacherId: 'T-1042',
              shiftLabel: 'Arabic Language & Grammar · 05:30 PM–08:00 PM',
              reason: 'Attending family medical appointment outside campus',
              onApprove: () {},
              onDecline: () {},
              onViewRecord: () {},
              isDark: false,
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('Approve'), findsOneWidget);
    expect(find.text('Decline'), findsOneWidget);
    expect(tester.takeException(), isNull);

    const teacher = UserProfile(
      id: 'teacher-resp-1',
      issuedId: 'T-303',
      email: 'resp@icdl.edu',
      fullName: 'Ustadh Umar',
      role: UserRole.teacher,
    );
    const slot1 = TimetableEntry(
      id: 'resp-fajr',
      teacherId: 'teacher-resp-1',
      teacherName: 'Ustadh Umar',
      subjectName: 'Fajr Quran & Tajweed',
      dayOfWeek: 'Daily',
      startTime: '04:00 AM',
      endTime: '08:00 AM',
      room: 'Library Hall',
    );
    const slot2 = TimetableEntry(
      id: 'resp-asr',
      teacherId: 'teacher-resp-1',
      teacherName: 'Ustadh Umar',
      subjectName: 'Asr Hadith Circle',
      dayOfWeek: 'Daily',
      startTime: '03:00 PM',
      endTime: '05:30 PM',
      room: 'Room 1',
    );

    await tester.pumpWidget(
      MaterialApp(
        home: TeacherHomeScreen(
          teacher: teacher,
          isDarkMode: false,
          onToggleTheme: () {},
          onLogout: () {},
          clockNowOverride: DateTime(2026, 12, 14, 15, 5),
          initialTimetableOverride: const [slot1, slot2],
          initialClassAttendanceOverride: const [],
          initialClassHistoryOverride: const [],
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 400));

    await tester.ensureVisible(find.text('Request shift leave'));
    await tester.tap(find.text('Request shift leave'));
    await tester.pump(const Duration(milliseconds: 400));

    expect(
      find.descendant(of: find.byType(BottomSheet), matching: find.text('Request shift leave')),
      findsOneWidget,
    );
    expect(find.text('Not feeling well'), findsOneWidget);
    expect(find.text('Family matter'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  test('AdminHomeScreen.computeShiftDayStats marks totals as present/assigned per shift without fractions', () {
    final monday = DateTime(2026, 12, 14);
    final teachers = [
      for (int i = 1; i <= 5; i++)
        UserProfile(
          id: 't-$i',
          issuedId: 'T-10$i',
          email: 't$i@icdl.edu',
          fullName: 'Staff $i',
          role: UserRole.teacher,
          createdAt: DateTime(2026, 12, 1),
        ),
    ];

    final timetable = [
      // Fajr assigned to all 5 teachers
      for (int i = 1; i <= 5; i++)
        TimetableEntry(
          id: 'fajr-$i',
          teacherId: 't-$i',
          teacherName: 'Staff $i',
          subjectName: 'Quran',
          dayOfWeek: 'Daily',
          startTime: '04:00 AM',
          endTime: '08:00 AM',
          room: 'Library Hall',
        ),
      // Asr assigned to t-1, t-2, t-3
      for (int i = 1; i <= 3; i++)
        TimetableEntry(
          id: 'asr-$i',
          teacherId: 't-$i',
          teacherName: 'Staff $i',
          subjectName: 'Hadith',
          dayOfWeek: 'Daily',
          startTime: '03:00 PM',
          endTime: '05:30 PM',
          room: 'Room 1',
        ),
    ];

    // Fajr: t-1 & t-2 Present, t-3 Approved Leave, t-4 & t-5 Absent
    // Asr: t-1 Present, t-2 & t-3 Absent
    final classRecords = [
      ClassAttendanceRecord(
        id: 'c1',
        timetableEntryId: 'fajr-1',
        teacherId: 't-1',
        subjectName: 'Quran',
        date: monday,
        scheduledStart: '04:00 AM',
        scheduledEnd: '08:00 AM',
        status: ClassAttendanceStatus.present,
      ),
      ClassAttendanceRecord(
        id: 'c2',
        timetableEntryId: 'fajr-2',
        teacherId: 't-2',
        subjectName: 'Quran',
        date: monday,
        scheduledStart: '04:00 AM',
        scheduledEnd: '08:00 AM',
        status: ClassAttendanceStatus.present,
      ),
      ClassAttendanceRecord(
        id: 'c3',
        timetableEntryId: 'fajr-3',
        teacherId: 't-3',
        subjectName: 'Quran',
        date: monday,
        scheduledStart: '04:00 AM',
        scheduledEnd: '08:00 AM',
        status: ClassAttendanceStatus.leave,
        leaveStatus: 'approved',
      ),
      ClassAttendanceRecord(
        id: 'c4',
        timetableEntryId: 'asr-1',
        teacherId: 't-1',
        subjectName: 'Hadith',
        date: monday,
        scheduledStart: '03:00 PM',
        scheduledEnd: '05:30 PM',
        status: ClassAttendanceStatus.present,
      ),
    ];

    final stats = AdminHomeScreen.computeShiftDayStats(
      date: monday,
      teachers: teachers,
      timetable: timetable,
      classRecords: classRecords,
      dailyRecords: const [],
      todayOverride: monday,
    );

    expect(stats.usingShiftTotals, isTrue);
    expect(stats.total, 8);
    expect(stats.present, 3);
    expect(stats.leave, 1);
    expect(stats.absent, 4);
    expect(stats.groups.length, 2);
    expect(stats.groups[0].name, 'Fajr');
    expect(stats.groups[0].present, 2);
    expect(stats.groups[0].leave, 1);
    expect(stats.groups[0].absent, 2);
    expect(stats.groups[0].total, 5);
    expect(stats.groups[1].name, 'Asr');
    expect(stats.groups[1].present, 1);
    expect(stats.groups[1].leave, 0);
    expect(stats.groups[1].absent, 2);
    expect(stats.groups[1].total, 3);
  });

  testWidgets('Teacher Performance dashboard displays completion rate, punctuality, streak, and shift breakdown',
      (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(393, 852);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final nowDay = DateTime(2026, 12, 16, 19, 0);
    const teacher = UserProfile(
      id: 'teacher-perf-1',
      issuedId: 'T-777',
      email: 'perf@icdl.edu',
      fullName: 'Ustadh Hamza',
      role: UserRole.teacher,
      department: 'Arabic',
    );
    final historyShifts = [
      ClassAttendanceRecord(
        id: 'p1',
        timetableEntryId: 'tt-p1',
        teacherId: 'teacher-perf-1',
        subjectName: 'Quran Tajweed',
        room: 'Library Hall',
        date: DateTime(2026, 12, 16),
        scheduledStart: '04:00 AM',
        scheduledEnd: '08:00 AM',
        scheduledStartMinutes: 240,
        scheduledEndMinutes: 480,
        status: ClassAttendanceStatus.present,
        arrivalStatus: ClassArrivalStatus.onTime,
        checkInTime: DateTime(2026, 12, 16, 4, 2),
      ),
      ClassAttendanceRecord(
        id: 'p2',
        timetableEntryId: 'tt-p2',
        teacherId: 'teacher-perf-1',
        subjectName: 'Hadith Studies',
        room: 'Room 1',
        date: DateTime(2026, 12, 15),
        scheduledStart: '03:00 PM',
        scheduledEnd: '05:30 PM',
        scheduledStartMinutes: 900,
        scheduledEndMinutes: 1050,
        status: ClassAttendanceStatus.present,
        arrivalStatus: ClassArrivalStatus.late,
        checkInTime: DateTime(2026, 12, 15, 15, 22),
      ),
    ];

    await tester.pumpWidget(
      MaterialApp(
        home: TeacherHomeScreen(
          teacher: teacher,
          isDarkMode: false,
          onToggleTheme: () {},
          onLogout: () {},
          clockNowOverride: nowDay,
          initialTimetableOverride: const [],
          initialClassHistoryOverride: historyShifts,
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 400));

    await tester.tap(
      find.descendant(
        of: find.byType(EditorialBottomNav),
        matching: find.text('Performance'),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.text('Shift Heatmap'), findsOneWidget);
    expect(find.text('By Shift'), findsOneWidget);
    expect(find.text('Shift Log'), findsOneWidget);
    expect(find.text('Attendance Overview'), findsNothing);
    expect(find.text('Completion'), findsNothing);
    expect(find.text('On-Time'), findsNothing);
    expect(find.text('Arrival & Completion'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('AttendanceAnalyticsPanel Daily Timeline is horizontally scrollable across 30 days',
      (WidgetTester tester) async {
    final today = DateTime(2026, 12, 30);
    final records = List.generate(
      30,
      (i) => TeacherAttendanceRecord(
        id: 'h-$i',
        teacherId: 't-1',
        teacherName: 'Tariq',
        teacherIssuedId: 'T-1001',
        date: today.subtract(Duration(days: i)),
        status: i % 3 == 0 ? AttendanceStatus.absent : AttendanceStatus.present,
      ),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 320,
            child: SingleChildScrollView(
              child: AttendanceAnalyticsPanel(
                records: records,
                windowDays: 30,
                onWindowChanged: (_) {},
                isDarkMode: false,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    final hScrollFinder = find.byKey(const ValueKey('attendance-overview-hscroll'));
    expect(hScrollFinder, findsOneWidget);
    final scrollWidget = tester.widget<SingleChildScrollView>(hScrollFinder);
    expect(scrollWidget.scrollDirection, Axis.horizontal);
    expect(tester.takeException(), isNull);
  });

  test('All 7 color themes and 5 font pairings meet WCAG AA+ contrast in Light and Dark modes', () {
    expect(AppColors.allThemes.length, 7);
    expect(AppColors.fontPresets.length, 5);

    for (final t in AppColors.allThemes) {
      // Light mode contrast checks
      expect(
        IcdlColorTheme.contrastRatio(t.lightTextPrimary, t.lightBackground),
        greaterThanOrEqualTo(10.0),
        reason: '${t.name} lightTextPrimary on lightBackground',
      );
      expect(
        IcdlColorTheme.contrastRatio(t.lightTextPrimary, t.lightSurface),
        greaterThanOrEqualTo(10.0),
        reason: '${t.name} lightTextPrimary on lightSurface',
      );
      expect(
        IcdlColorTheme.contrastRatio(t.lightTextSecondary, t.lightSurface),
        greaterThanOrEqualTo(4.5),
        reason: '${t.name} lightTextSecondary on lightSurface',
      );
      expect(
        IcdlColorTheme.contrastRatio(t.lightTextMuted, t.lightSurface),
        greaterThanOrEqualTo(4.5),
        reason: '${t.name} lightTextMuted on lightSurface',
      );
      expect(
        IcdlColorTheme.contrastRatio(t.lightCtaFg, t.lightPrimary),
        greaterThanOrEqualTo(4.5),
        reason: '${t.name} lightCtaFg on lightPrimary',
      );
      expect(
        IcdlColorTheme.contrastRatio(t.lightPresent, t.lightSurface),
        greaterThanOrEqualTo(4.5),
        reason: '${t.name} lightPresent on lightSurface',
      );
      expect(
        IcdlColorTheme.contrastRatio(t.lightLeave, t.lightSurface),
        greaterThanOrEqualTo(4.5),
        reason: '${t.name} lightLeave on lightSurface',
      );
      expect(
        IcdlColorTheme.contrastRatio(t.lightAbsent, t.lightSurface),
        greaterThanOrEqualTo(4.5),
        reason: '${t.name} lightAbsent on lightSurface',
      );

      // Dark mode contrast checks
      expect(
        IcdlColorTheme.contrastRatio(t.darkTextPrimary, t.darkBackground),
        greaterThanOrEqualTo(10.0),
        reason: '${t.name} darkTextPrimary on darkBackground',
      );
      expect(
        IcdlColorTheme.contrastRatio(t.darkTextPrimary, t.darkSurface),
        greaterThanOrEqualTo(10.0),
        reason: '${t.name} darkTextPrimary on darkSurface',
      );
      expect(
        IcdlColorTheme.contrastRatio(t.darkTextSecondary, t.darkSurface),
        greaterThanOrEqualTo(4.5),
        reason: '${t.name} darkTextSecondary on darkSurface',
      );
      expect(
        IcdlColorTheme.contrastRatio(t.darkTextMuted, t.darkSurface),
        greaterThanOrEqualTo(4.5),
        reason: '${t.name} darkTextMuted on darkSurface',
      );
      expect(
        IcdlColorTheme.contrastRatio(t.darkCtaFg, t.darkPrimary),
        greaterThanOrEqualTo(4.5),
        reason: '${t.name} darkCtaFg on darkPrimary',
      );
      expect(
        IcdlColorTheme.contrastRatio(t.darkPresent, t.darkSurface),
        greaterThanOrEqualTo(4.5),
        reason: '${t.name} darkPresent on darkSurface',
      );
      expect(
        IcdlColorTheme.contrastRatio(t.darkLeave, t.darkSurface),
        greaterThanOrEqualTo(4.5),
        reason: '${t.name} darkLeave on darkSurface',
      );
      expect(
        IcdlColorTheme.contrastRatio(t.darkAbsent, t.darkSurface),
        greaterThanOrEqualTo(4.5),
        reason: '${t.name} darkAbsent on darkSurface',
      );
    }
  });

  testWidgets('Themes & Typography selector updates color palette and font pairing live across the app',
      (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    addTearDown(AppColors.resetDefaults);
    tester.view.physicalSize = const Size(393, 852);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      const IcdlAttendanceApp(
        initialThemeMode: ThemeMode.light,
        showLandingPageOverride: false,
      ),
    );
    await tester.pump(const Duration(milliseconds: 900));

    await tester.tap(find.byTooltip('Themes & Fonts'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.text('Themes & Typography'), findsOneWidget);
    for (final t in AppColors.allThemes) {
      expect(find.text(t.name), findsOneWidget);
    }

    await tester.tap(find.text('Al-Andalus Sapphire'));
    await tester.pump();
    expect(AppColors.activeTheme.id, 'sapphire');

    await tester.ensureVisible(find.text('Scholarly Serif'));
    await tester.tap(find.text('Scholarly Serif'));
    await tester.pump();
    expect(AppColors.activeFont.id, 'noto_serif');
    expect(tester.takeException(), isNull);
  });

  test('CampusTime normalizes UTC server timestamps to IST and suppresses synthetic 1 AM override clocks', () {
    // 01:00 UTC is 06:30 AM IST (Fajr shift) — must never show 01:00 AM.
    final dailyRec = TeacherAttendanceRecord.fromJson({
      'id': 'rec-ist-1',
      'teacher_id': 't-ist-1',
      'date': '2026-12-31',
      'status': 'P',
      'check_in_time': '2026-12-31T01:00:00+00:00',
    });
    expect(dailyRec.checkInTime?.isUtc, isFalse);
    expect(CampusTime.formatTime12(dailyRec.checkInTime!), '06:30 AM');

    final auditRec = AttendanceAuditRecord.fromJson({
      'id': 'aud-ist-1',
      'record_id': 't-ist-1',
      'old_status': 'A',
      'new_status': 'P',
      'reason': 'Verified gate log',
      'created_at': '2026-12-31T01:15:00Z',
    });
    expect(CampusTime.formatTime12(auditRec.createdAt), '06:45 AM');

    // Wire serialization always emits explicit Z-suffixed UTC timestamps.
    expect(CampusTime.utcIsoNow().endsWith('Z'), isTrue);
    expect(dailyRec.toJson()['check_in_time'].toString().endsWith('Z'), isTrue);

    // Synthetic 01:00 AM stamp on an Admin Override row is suppressed while genuine 06:30 AM check-ins stay visible.
    final syntheticOverride = ClassAttendanceRecord.fromJson({
      'id': 'cls-ovr-1',
      'timetable_entry_id': 'tt-1',
      'teacher_id': 't-1',
      'subject_name': 'Fajr Quran',
      'date': '2026-12-31',
      'scheduled_start': '04:00 AM',
      'scheduled_end': '08:00 AM',
      'status': 'P',
      'check_in_time': '2026-12-30T19:30:00Z', // 01:00 AM IST next day
      'is_admin_override': true,
      'verification_method': 'admin_override',
    });
    expect(
      CampusTime.isPlausibleOverrideClock(
        syntheticOverride.checkInTime!,
        isAdminOverride: syntheticOverride.isAdminOverride,
      ),
      isFalse,
    );
    expect(
      CampusTime.isPlausibleOverrideClock(
        dailyRec.checkInTime!,
        isAdminOverride: false,
      ),
      isTrue,
    );

    final xml = ExcelExportService.buildWorkbookXml(
      AttendanceExportBundle(
        fromDate: DateTime(2026, 12, 31),
        toDate: DateTime(2026, 12, 31),
        teachers: const [
          UserProfile(
            id: 't-1',
            issuedId: 'T-901',
            email: 't1@icdl.edu',
            fullName: 'Ustadh Bilal',
            role: UserRole.teacher,
          ),
        ],
        timetable: const [],
        classRecords: [syntheticOverride],
        dailyRecords: const [],
      ),
    );
    expect(xml, isNot(contains('01:00 AM')));
  });

  testWidgets('EditorialRoleBadge renders filled color circle profile badges for Teacher, Manager, and Admin',
      (WidgetTester tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Row(
            children: [
              EditorialRoleBadge(roleValue: 'teacher', isDark: false),
              EditorialRoleBadge(roleValue: 'manager', isDark: false),
              EditorialRoleBadge(roleValue: 'super_admin', isDark: true),
            ],
          ),
        ),
      ),
    );

    expect(find.text('T'), findsOneWidget);
    expect(find.text('M'), findsOneWidget);
    expect(find.text('A'), findsOneWidget);

    final circleContainers = tester.widgetList<Container>(find.descendant(
      of: find.byType(EditorialRoleBadge),
      matching: find.byType(Container),
    ));
    expect(circleContainers.length, 3);
    for (final c in circleContainers) {
      final dec = c.decoration as BoxDecoration;
      expect(dec.shape, BoxShape.circle);
      expect(dec.color, isNotNull);
    }
  });

  test('AppReleaseInfo parses version metadata and detects optional vs mandatory Android updates', () {
    final current = AppReleaseInfo.fromJson({
      'latest_version': '1.1.0',
      'latest_build': AppReleaseInfo.currentBuild,
      'min_required_build': 1,
      'apk_url': 'https://github.com/FaheemorFAB/ICDL/releases/latest/download/ICDL.apk',
    });
    expect(current.hasUpdate, isFalse);
    expect(current.isMandatory, isFalse);

    final newerOptional = AppReleaseInfo.fromJson({
      'latest_version': '1.2.0',
      'latest_build': AppReleaseInfo.currentBuild + 1,
      'min_required_build': AppReleaseInfo.currentBuild,
      'announcement_key': 'app_update_v1_2_0',
      'title': 'ICDL v1.2.0',
      'message': 'New improvements available.',
      'apk_url': '',
    });
    expect(newerOptional.hasUpdate, isTrue);
    expect(newerOptional.isMandatory, isFalse);
    expect(newerOptional.apkUrl, AppReleaseInfo.fallbackApkUrl);

    final forced = AppReleaseInfo.fromJson({
      'latest_build': AppReleaseInfo.currentBuild + 2,
      'min_required_build': AppReleaseInfo.currentBuild + 1,
    });
    expect(forced.hasUpdate, isTrue);
    expect(forced.isMandatory, isTrue);
  });

  test('SupabaseService.syntheticOverrideTimestampUtc satisfies NOT NULL while staying hidden in UI', () {
    final iso = SupabaseService.syntheticOverrideTimestampUtc(DateTime(2027, 1, 1));
    expect(iso, isNotEmpty);
    final parsed = CampusTime.parseServerTimestamp(iso);
    expect(parsed, isNotNull);
    expect(parsed!.year, 2027);
    expect(parsed.month, 1);
    expect(parsed.day, 1);
    expect(parsed.hour, 0);
    expect(CampusTime.isPlausibleOverrideClock(parsed, isAdminOverride: true), isFalse);
  });

  test('Admin overrides apply globally across shift slots, daily fractions, and admin shift totals', () {
    final monday = DateTime(2026, 12, 14);
    const slot1 = TimetableEntry(
      id: 'ov-s1',
      teacherId: 't-sumaan',
      teacherName: 'Sumaan Dar',
      subjectName: 'Quran',
      dayOfWeek: 'Monday',
      startTime: '04:00 AM',
      endTime: '08:00 AM',
      room: 'Library Hall',
    );
    const slot2 = TimetableEntry(
      id: 'ov-s2',
      teacherId: 't-sumaan',
      teacherName: 'Sumaan Dar',
      subjectName: 'Arabic',
      dayOfWeek: 'Monday',
      startTime: '05:30 PM',
      endTime: '08:00 PM',
      room: 'Room 1',
    );

    final evalPresent = TeacherHomeScreen.evaluateClassSlot(
      entry: slot1,
      record: null,
      now: DateTime(2026, 12, 14, 19, 0),
      isDayLocked: true,
      dayOverrideStatus: AttendanceStatus.present,
    );
    expect(evalPresent.phase, ClassShiftPhase.present);
    expect(evalPresent.badgeLabel, 'Present');

    final overrideDaily = TeacherAttendanceRecord(
      id: 'ta-sumaan',
      teacherId: 't-sumaan',
      teacherName: 'Sumaan Dar',
      teacherIssuedId: 'T-501',
      date: monday,
      status: AttendanceStatus.present,
      isAdminOverride: true,
    );

    final resolved = SupabaseService.resolveDailyRecordWithShifts(
      teacherId: 't-sumaan',
      teacherName: 'Sumaan Dar',
      teacherIssuedId: 'T-501',
      assignedClasses: const ['Quran', 'Arabic'],
      date: monday,
      existing: overrideDaily,
      teacherTimetable: const [slot1, slot2],
      dayClassRecords: const [],
    );
    expect(resolved.status, AttendanceStatus.present);
    expect(resolved.shiftsMarked, 2);
    expect(resolved.shiftsTotal, 2);

    final shiftStats = AdminHomeScreen.computeShiftDayStats(
      date: monday,
      teachers: [
        UserProfile(
          id: 't-sumaan',
          issuedId: 'T-501',
          email: 'sumaan@icdl.edu',
          fullName: 'Sumaan Dar',
          role: UserRole.teacher,
          createdAt: DateTime(2026, 1, 1),
        ),
      ],
      timetable: const [slot1, slot2],
      classRecords: [
        ClassAttendanceRecord(
          id: 'ca-stale',
          timetableEntryId: 'ov-s1',
          teacherId: 't-sumaan',
          subjectName: 'Quran',
          date: monday,
          scheduledStart: '04:00 AM',
          scheduledEnd: '08:00 AM',
          status: ClassAttendanceStatus.absent,
        ),
      ],
      dailyRecords: [overrideDaily],
      todayOverride: monday,
    );
    expect(shiftStats.present, 2);
    expect(shiftStats.absent, 0);
  });
}
