// excel_export_service.dart — Generates multi-sheet Excel (.xls SpreadsheetML XML)
// attendance reports for all faculty and delivers them natively on Web and Android.

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter/services.dart';

import '../../models/attendance_record.dart';
import '../../models/class_attendance_record.dart';
import '../../models/user_profile.dart';
import '../constants/campus_time.dart';
import 'file_download_stub.dart'
    if (dart.library.js_interop) 'file_download_web.dart' as web_dl;
import 'supabase_service.dart';

class ExcelExportResult {
  final bool success;
  final String fileName;
  final String message;

  const ExcelExportResult({
    required this.success,
    required this.fileName,
    required this.message,
  });
}

class ExcelExportService {
  static const MethodChannel _channel = MethodChannel('org.icdl.portal/notifications');

  /// Generates a styled 3-sheet Microsoft Excel 2003 SpreadsheetML (.xls) XML workbook
  /// containing:
  ///   1. Faculty Summary (per-teacher aggregate shift metrics + totals)
  ///   2. Shift Attendance Log (every class shift check-in/out row)
  ///   3. Leaves & Daily Notes (approved/pending/declined leaves & overrides)
  static String buildWorkbookXml(AttendanceExportBundle bundle) {
    final buf = StringBuffer();
    final periodLabel = '${_fmtIso(bundle.fromDate)} to ${_fmtIso(bundle.toDate)}';
    final generatedLabel = _fmtDateTime(DateTime.now());

    buf.writeln('<?xml version="1.0" encoding="UTF-8"?>');
    buf.writeln('<?mso-application progid="Excel.Sheet"?>');
    buf.writeln(
      '<Workbook xmlns="urn:schemas-microsoft-com:office:spreadsheet" '
      'xmlns:o="urn:schemas-microsoft-com:office:office" '
      'xmlns:x="urn:schemas-microsoft-com:office:excel" '
      'xmlns:ss="urn:schemas-microsoft-com:office:spreadsheet">',
    );

    // Document Properties
    buf.writeln('<DocumentProperties xmlns="urn:schemas-microsoft-com:office:office">');
    buf.writeln('<Title>ICDL Faculty Shift Attendance Report ($periodLabel)</Title>');
    buf.writeln('<Author>ICDL Attendance Portal</Author>');
    buf.writeln('<Created>${_xmlEsc(DateTime.now().toUtc().toIso8601String())}</Created>');
    buf.writeln('</DocumentProperties>');

    // Styles matching ICDL Emerald Editorial branding
    buf.writeln('''<Styles>
  <Style ss:ID="Default" ss:Name="Normal">
    <Alignment ss:Vertical="Center"/>
    <Font ss:FontName="Calibri" ss:Size="11" ss:Color="#14201A"/>
    <Interior/>
  </Style>
  <Style ss:ID="TitleBanner">
    <Font ss:FontName="Calibri" ss:Size="14" ss:Bold="1" ss:Color="#0F5047"/>
    <Alignment ss:Vertical="Center"/>
  </Style>
  <Style ss:ID="MetaLine">
    <Font ss:FontName="Calibri" ss:Size="10" ss:Color="#5D6B63"/>
    <Alignment ss:Vertical="Center"/>
  </Style>
  <Style ss:ID="Header">
    <Font ss:FontName="Calibri" ss:Size="11" ss:Bold="1" ss:Color="#FFFFFF"/>
    <Interior ss:Color="#0F5047" ss:Pattern="Solid"/>
    <Alignment ss:Vertical="Center" ss:WrapText="1"/>
    <Borders>
      <Border ss:Position="Bottom" ss:LineStyle="Continuous" ss:Weight="1" ss:Color="#03543F"/>
    </Borders>
  </Style>
  <Style ss:ID="Cell">
    <Font ss:FontName="Calibri" ss:Size="10.5" ss:Color="#14201A"/>
    <Borders>
      <Border ss:Position="Bottom" ss:LineStyle="Continuous" ss:Weight="1" ss:Color="#E2E8E3"/>
    </Borders>
  </Style>
  <Style ss:ID="CellNum">
    <Font ss:FontName="Calibri" ss:Size="10.5" ss:Color="#14201A"/>
    <Alignment ss:Horizontal="Right" ss:Vertical="Center"/>
    <Borders>
      <Border ss:Position="Bottom" ss:LineStyle="Continuous" ss:Weight="1" ss:Color="#E2E8E3"/>
    </Borders>
  </Style>
  <Style ss:ID="TotalLabel">
    <Font ss:FontName="Calibri" ss:Size="11" ss:Bold="1" ss:Color="#14201A"/>
    <Interior ss:Color="#E2F1EA" ss:Pattern="Solid"/>
    <Borders>
      <Border ss:Position="Top" ss:LineStyle="Continuous" ss:Weight="1" ss:Color="#0F5047"/>
      <Border ss:Position="Bottom" ss:LineStyle="Continuous" ss:Weight="1" ss:Color="#0F5047"/>
    </Borders>
  </Style>
  <Style ss:ID="TotalNum">
    <Font ss:FontName="Calibri" ss:Size="11" ss:Bold="1" ss:Color="#0F5047"/>
    <Interior ss:Color="#E2F1EA" ss:Pattern="Solid"/>
    <Alignment ss:Horizontal="Right" ss:Vertical="Center"/>
    <Borders>
      <Border ss:Position="Top" ss:LineStyle="Continuous" ss:Weight="1" ss:Color="#0F5047"/>
      <Border ss:Position="Bottom" ss:LineStyle="Continuous" ss:Weight="1" ss:Color="#0F5047"/>
    </Borders>
  </Style>
</Styles>''');

    final teacherById = {for (final t in bundle.teachers) t.id: t};

    // -------------------------------------------------------------------------
    // WORKSHEET 1: FACULTY SUMMARY
    // -------------------------------------------------------------------------
    _writeSummarySheet(buf, bundle, periodLabel, generatedLabel);

    // -------------------------------------------------------------------------
    // WORKSHEET 2: SHIFT ATTENDANCE LOG
    // -------------------------------------------------------------------------
    _writeShiftLogSheet(buf, bundle, teacherById, periodLabel, generatedLabel);

    // -------------------------------------------------------------------------
    // WORKSHEET 3: LEAVES & DAILY NOTES
    // -------------------------------------------------------------------------
    _writeLeavesSheet(buf, bundle, teacherById, periodLabel, generatedLabel);

    buf.writeln('</Workbook>');
    return buf.toString();
  }

  static void _writeSummarySheet(
    StringBuffer buf,
    AttendanceExportBundle bundle,
    String periodLabel,
    String generatedLabel,
  ) {
    buf.writeln('<Worksheet ss:Name="Faculty Summary">');
    buf.writeln('<Table>');
    for (final w in [85, 170, 90, 120, 95, 105, 95, 85, 110, 95, 110]) {
      buf.writeln('<Column ss:AutoFitWidth="0" ss:Width="$w"/>');
    }

    buf.writeln('<Row ss:Height="24">');
    _strCell(buf, 'ICDL Faculty Attendance Summary ($periodLabel)', style: 'TitleBanner');
    buf.writeln('</Row>');
    buf.writeln('<Row ss:Height="18">');
    _strCell(buf, 'Generated $generatedLabel · Shift-Based Attendance Report', style: 'MetaLine');
    buf.writeln('</Row>');
    buf.writeln('<Row ss:Height="8"/>');

    const headers = [
      'Faculty ID',
      'Full Name',
      'Badge',
      'Department',
      'Weekly Shifts',
      'Shifts Marked',
      'On-Time',
      'Late',
      'Missed / Flagged',
      'Approved Leaves',
      'Completion %',
    ];
    buf.writeln('<Row ss:Height="26">');
    for (final h in headers) {
      _strCell(buf, h, style: 'Header');
    }
    buf.writeln('</Row>');

    int totWeekly = 0;
    int totPresent = 0;
    int totOnTime = 0;
    int totLate = 0;
    int totMissed = 0;
    int totLeaves = 0;

    final sortedTeachers = [...bundle.teachers]
      ..sort((a, b) => a.fullName.toLowerCase().compareTo(b.fullName.toLowerCase()));

    for (final UserProfile teacher in sortedTeachers) {
      final weeklySlots =
          bundle.timetable.where((t) => t.teacherId == teacher.id).length;
      final tClasses =
          bundle.classRecords.where((c) => c.teacherId == teacher.id).toList();
      final tDaily =
          bundle.dailyRecords.where((d) => d.teacherId == teacher.id).toList();

      final shiftCompleted = tClasses
          .where((c) =>
              c.status == ClassAttendanceStatus.present ||
              c.status == ClassAttendanceStatus.checkedIn)
          .length;
      final legacyDayPresent = tDaily.where((d) {
        if (!d.isLockedByAdmin || d.status != AttendanceStatus.present) return false;
        return !tClasses.any(
          (c) =>
              c.date.year == d.date.year &&
              c.date.month == d.date.month &&
              c.date.day == d.date.day,
        );
      }).length;
      final completed = shiftCompleted + legacyDayPresent;
      final onTime = tClasses
          .where((c) => c.arrivalStatus == ClassArrivalStatus.onTime)
          .length;
      final late = tClasses
          .where((c) => c.arrivalStatus == ClassArrivalStatus.late)
          .length;
      final incomplete = tClasses
          .where((c) =>
              c.isFlaggedShift ||
              c.status == ClassAttendanceStatus.absent)
          .length;
      final shiftLeaves = tClasses.where((c) => c.isLeaveApproved).length;
      final legacyDayLeaves = tDaily.where((d) {
        if (d.status != AttendanceStatus.leave) return false;
        return !tClasses.any(
          (c) =>
              c.date.year == d.date.year &&
              c.date.month == d.date.month &&
              c.date.day == d.date.day &&
              c.isLeaveApproved,
        );
      }).length;
      final leaves = shiftLeaves + legacyDayLeaves;

      final denom = completed + incomplete;
      final ratePct = denom > 0 ? ((completed / denom) * 100).round() : 0;

      totWeekly += weeklySlots;
      totPresent += completed;
      totOnTime += onTime;
      totLate += late;
      totMissed += incomplete;
      totLeaves += leaves;

      buf.writeln('<Row ss:Height="20">');
      _strCell(buf, teacher.issuedId ?? '-', style: 'Cell');
      _strCell(buf, teacher.fullName, style: 'Cell');
      _strCell(buf, teacher.role.label, style: 'Cell');
      _strCell(buf, teacher.department ?? 'Academic', style: 'Cell');
      _numCell(buf, weeklySlots, style: 'CellNum');
      _numCell(buf, completed, style: 'CellNum');
      _numCell(buf, onTime, style: 'CellNum');
      _numCell(buf, late, style: 'CellNum');
      _numCell(buf, incomplete, style: 'CellNum');
      _numCell(buf, leaves, style: 'CellNum');
      _numCell(buf, ratePct, style: 'CellNum');
      buf.writeln('</Row>');
    }

    final totalDenom = totPresent + totMissed;
    final overallPct = totalDenom > 0 ? ((totPresent / totalDenom) * 100).round() : 0;
    buf.writeln('<Row ss:Height="22">');
    _strCell(buf, 'TOTAL', style: 'TotalLabel');
    _strCell(buf, '${sortedTeachers.length} Staff', style: 'TotalLabel');
    _strCell(buf, '', style: 'TotalLabel');
    _strCell(buf, '', style: 'TotalLabel');
    _numCell(buf, totWeekly, style: 'TotalNum');
    _numCell(buf, totPresent, style: 'TotalNum');
    _numCell(buf, totOnTime, style: 'TotalNum');
    _numCell(buf, totLate, style: 'TotalNum');
    _numCell(buf, totMissed, style: 'TotalNum');
    _numCell(buf, totLeaves, style: 'TotalNum');
    _numCell(buf, overallPct, style: 'TotalNum');
    buf.writeln('</Row>');

    buf.writeln('</Table>');
    buf.writeln('<WorksheetOptions xmlns="urn:schemas-microsoft-com:office:excel">');
    buf.writeln('<FreezePanes/><FrozenNoSplit/><SplitHorizontal>4</SplitHorizontal><TopRowBottomPane>4</TopRowBottomPane>');
    buf.writeln('</WorksheetOptions>');
    buf.writeln('</Worksheet>');
  }

  static void _writeShiftLogSheet(
    StringBuffer buf,
    AttendanceExportBundle bundle,
    Map<String, UserProfile> teacherById,
    String periodLabel,
    String generatedLabel,
  ) {
    buf.writeln('<Worksheet ss:Name="Shift Attendance Log">');
    buf.writeln('<Table>');
    for (final w in [85, 80, 155, 85, 110, 165, 100, 125, 95, 80, 85, 78, 175]) {
      buf.writeln('<Column ss:AutoFitWidth="0" ss:Width="$w"/>');
    }

    buf.writeln('<Row ss:Height="24">');
    _strCell(buf, 'ICDL Shift Attendance Log ($periodLabel)', style: 'TitleBanner');
    buf.writeln('</Row>');
    buf.writeln('<Row ss:Height="18">');
    _strCell(buf, 'Generated $generatedLabel · Verified shift check-in records', style: 'MetaLine');
    buf.writeln('</Row>');
    buf.writeln('<Row ss:Height="8"/>');

    const headers = [
      'Date',
      'Faculty ID',
      'Faculty Name',
      'Badge',
      'Department',
      'Subject',
      'Room',
      'Scheduled Slot',
      'Status',
      'Arrival',
      'Check-In',
      'Dist (m)',
      'Override Note',
    ];
    buf.writeln('<Row ss:Height="26">');
    for (final h in headers) {
      _strCell(buf, h, style: 'Header');
    }
    buf.writeln('</Row>');

    for (final ClassAttendanceRecord rec in bundle.classRecords) {
      final t = teacherById[rec.teacherId];
      final facultyName = rec.teacherName.isNotEmpty
          ? rec.teacherName
          : (t?.fullName ?? 'Staff');
      final facultyId = rec.teacherIssuedId.isNotEmpty
          ? rec.teacherIssuedId
          : (t?.issuedId ?? '-');
      final roleBadge = t?.role.label ?? 'Teacher';
      final dept = t?.department ?? 'Academic';

      buf.writeln('<Row ss:Height="20">');
      _strCell(buf, _fmtIso(rec.date), style: 'Cell');
      _strCell(buf, facultyId, style: 'Cell');
      _strCell(buf, facultyName, style: 'Cell');
      _strCell(buf, roleBadge, style: 'Cell');
      _strCell(buf, dept, style: 'Cell');
      _strCell(buf, rec.subjectName, style: 'Cell');
      _strCell(buf, rec.room ?? '-', style: 'Cell');
      _strCell(buf, '${rec.scheduledStart} - ${rec.scheduledEnd}', style: 'Cell');
      _strCell(
        buf,
        (rec.isPresent || rec.isCheckedIn)
            ? 'Present'
            : (rec.isLeavePending
                ? 'Leave Pending'
                : (rec.isLeaveApproved
                    ? 'Leave Approved'
                    : (rec.isLeaveDeclined ? 'Leave Declined' : rec.status.label))),
        style: 'Cell',
      );
      _strCell(buf, _arrivalLabel(rec.arrivalStatus), style: 'Cell');
      _strCell(
        buf,
        rec.checkInTime != null &&
                CampusTime.isPlausibleOverrideClock(
                  rec.checkInTime!,
                  isAdminOverride: rec.isAdminOverride,
                )
            ? _fmtTime12(rec.checkInTime!)
            : '-',
        style: 'Cell',
      );
      if (rec.checkInDistanceMeters != null) {
        _numCell(buf, rec.checkInDistanceMeters!.round(), style: 'CellNum');
      } else {
        _strCell(buf, '-', style: 'CellNum');
      }
      _strCell(
        buf,
        rec.remarks ?? rec.leaveReason ?? rec.flaggedReason ?? '-',
        style: 'Cell',
      );
      buf.writeln('</Row>');
    }

    buf.writeln('</Table>');
    buf.writeln('<WorksheetOptions xmlns="urn:schemas-microsoft-com:office:excel">');
    buf.writeln('<FreezePanes/><FrozenNoSplit/><SplitHorizontal>4</SplitHorizontal><TopRowBottomPane>4</TopRowBottomPane>');
    buf.writeln('</WorksheetOptions>');
    buf.writeln('</Worksheet>');
  }

  static void _writeLeavesSheet(
    StringBuffer buf,
    AttendanceExportBundle bundle,
    Map<String, UserProfile> teacherById,
    String periodLabel,
    String generatedLabel,
  ) {
    buf.writeln('<Worksheet ss:Name="Leaves &amp; Daily Notes">');
    buf.writeln('<Table>');
    for (final w in [85, 80, 155, 110, 150, 115, 210, 90, 180]) {
      buf.writeln('<Column ss:AutoFitWidth="0" ss:Width="$w"/>');
    }

    buf.writeln('<Row ss:Height="24">');
    _strCell(buf, 'ICDL Leaves & Administrative Notes ($periodLabel)', style: 'TitleBanner');
    buf.writeln('</Row>');
    buf.writeln('<Row ss:Height="18">');
    _strCell(buf, 'Generated $generatedLabel', style: 'MetaLine');
    buf.writeln('</Row>');
    buf.writeln('<Row ss:Height="8"/>');

    const headers = [
      'Date',
      'Faculty ID',
      'Faculty Name',
      'Department',
      'Shift',
      'Status',
      'Leave Reason',
      'Logged Time',
      'Override Note',
    ];
    buf.writeln('<Row ss:Height="26">');
    for (final h in headers) {
      _strCell(buf, h, style: 'Header');
    }
    buf.writeln('</Row>');

    for (final ClassAttendanceRecord rec in bundle.classRecords.where(
      (c) => c.hasActiveLeave || c.isLeaveDeclined || c.isAdminOverride,
    )) {
      final t = teacherById[rec.teacherId];
      final facultyName = rec.teacherName.isNotEmpty
          ? rec.teacherName
          : (t?.fullName ?? 'Faculty');
      final facultyId = rec.teacherIssuedId.isNotEmpty
          ? rec.teacherIssuedId
          : (t?.issuedId ?? '-');
      final dept = t?.department ?? 'Academic';
      final shiftLabel = '${rec.subjectName} (${rec.scheduledStart}-${rec.scheduledEnd})';
      final statusLabel = rec.isLeavePending
          ? 'Leave Pending'
          : (rec.isLeaveApproved
              ? 'Leave Approved'
              : (rec.isLeaveDeclined ? 'Leave Declined' : rec.status.label));

      buf.writeln('<Row ss:Height="20">');
      _strCell(buf, _fmtIso(rec.date), style: 'Cell');
      _strCell(buf, facultyId, style: 'Cell');
      _strCell(buf, facultyName, style: 'Cell');
      _strCell(buf, dept, style: 'Cell');
      _strCell(buf, shiftLabel, style: 'Cell');
      _strCell(buf, statusLabel, style: 'Cell');
      _strCell(buf, rec.leaveReason ?? '-', style: 'Cell');
      _strCell(
        buf,
        rec.checkInTime != null &&
                CampusTime.isPlausibleOverrideClock(
                  rec.checkInTime!,
                  isAdminOverride: rec.isAdminOverride,
                )
            ? _fmtTime12(rec.checkInTime!)
            : '-',
        style: 'Cell',
      );
      _strCell(buf, rec.remarks ?? rec.flaggedReason ?? '-', style: 'Cell');
      buf.writeln('</Row>');
    }

    for (final TeacherAttendanceRecord rec in bundle.dailyRecords) {
      final t = teacherById[rec.teacherId];
      final facultyName = rec.teacherName.isNotEmpty
          ? rec.teacherName
          : (t?.fullName ?? 'Faculty');
      final facultyId = rec.teacherIssuedId.isNotEmpty
          ? rec.teacherIssuedId
          : (t?.issuedId ?? '-');
      final dept = t?.department ?? 'Academic';
      final statusLabel = rec.isLeavePending
          ? 'Leave Pending'
          : (rec.isLeaveDeclined ? 'Leave Declined' : rec.status.label);

      buf.writeln('<Row ss:Height="20">');
      _strCell(buf, _fmtIso(rec.date), style: 'Cell');
      _strCell(buf, facultyId, style: 'Cell');
      _strCell(buf, facultyName, style: 'Cell');
      _strCell(buf, dept, style: 'Cell');
      _strCell(buf, 'Full Day Summary', style: 'Cell');
      _strCell(buf, statusLabel, style: 'Cell');
      _strCell(buf, rec.leaveReason ?? '-', style: 'Cell');
      _strCell(
        buf,
        rec.checkInTime != null &&
                CampusTime.isPlausibleOverrideClock(
                  rec.checkInTime!,
                  isAdminOverride: rec.isLockedByAdmin,
                )
            ? _fmtTime12(rec.checkInTime!)
            : '-',
        style: 'Cell',
      );
      _strCell(buf, rec.overrideReasonText ?? '-', style: 'Cell');
      buf.writeln('</Row>');
    }

    buf.writeln('</Table>');
    buf.writeln('<WorksheetOptions xmlns="urn:schemas-microsoft-com:office:excel">');
    buf.writeln('<FreezePanes/><FrozenNoSplit/><SplitHorizontal>4</SplitHorizontal><TopRowBottomPane>4</TopRowBottomPane>');
    buf.writeln('</WorksheetOptions>');
    buf.writeln('</Worksheet>');
  }

  /// Generates and delivers the `.xls` workbook on Web or Android APK.
  static Future<ExcelExportResult> exportBundle(AttendanceExportBundle bundle) async {
    final xml = buildWorkbookXml(bundle);
    final fileName =
        'ICDL_Attendance_${_fmtIso(bundle.fromDate)}_to_${_fmtIso(bundle.toDate)}.xls';

    if (kIsWeb) {
      final ok = web_dl.downloadBrowserTextFile(
        fileName: fileName,
        content: xml,
        mimeType: 'application/vnd.ms-excel',
      );
      return ExcelExportResult(
        success: ok,
        fileName: fileName,
        message: ok
            ? 'Downloaded $fileName (${bundle.teachers.length} faculty, ${bundle.classRecords.length} shift records).'
            : 'Unable to trigger browser download.',
      );
    }

    if (defaultTargetPlatform == TargetPlatform.android) {
      try {
        final ok = await _channel.invokeMethod<bool>(
          'exportExcelFile',
          <String, dynamic>{
            'fileName': fileName,
            'content': xml,
          },
        );
        final saved = ok == true;
        return ExcelExportResult(
          success: saved,
          fileName: fileName,
          message: saved
              ? 'Exported $fileName to Downloads & Share sheet.'
              : 'Could not save Excel workbook on this device.',
        );
      } catch (e) {
        return ExcelExportResult(
          success: false,
          fileName: fileName,
          message: 'Export error: $e',
        );
      }
    }

    return ExcelExportResult(
      success: false,
      fileName: fileName,
      message: 'Excel export is supported on Web and Android.',
    );
  }

  static String _arrivalLabel(ClassArrivalStatus s) {
    switch (s) {
      case ClassArrivalStatus.onTime:
        return 'On Time';
      case ClassArrivalStatus.late:
        return 'Late';
      case ClassArrivalStatus.none:
        return '-';
    }
  }

  static void _strCell(StringBuffer buf, String value, {required String style}) {
    buf.writeln(
      '<Cell ss:StyleID="$style"><Data ss:Type="String">${_xmlEsc(value)}</Data></Cell>',
    );
  }

  static void _numCell(StringBuffer buf, num value, {required String style}) {
    buf.writeln(
      '<Cell ss:StyleID="$style"><Data ss:Type="Number">$value</Data></Cell>',
    );
  }

  static String _xmlEsc(String input) {
    return input
        .replaceAll('&', '&amp;')
        .replaceAll('<', '&lt;')
        .replaceAll('>', '&gt;')
        .replaceAll('"', '&quot;')
        .replaceAll("'", '&apos;');
  }

  static String _fmtIso(DateTime d) {
    final l = CampusTime.toCampusIst(d);
    return '${l.year}-${l.month.toString().padLeft(2, '0')}-${l.day.toString().padLeft(2, '0')}';
  }

  static String _fmtDateTime(DateTime d) {
    final l = CampusTime.toCampusIst(d);
    return '${_fmtIso(l)} ${l.hour.toString().padLeft(2, '0')}:${l.minute.toString().padLeft(2, '0')}';
  }

  static String _fmtTime12(DateTime d) => CampusTime.formatTime12(d);
}
