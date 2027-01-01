// attendance_charts.dart — Shared Mobbin-inspired Donut & Timeline Graph Components for True Attendance Records.

import 'dart:math' as math;
import 'package:material_ui/material_ui.dart';
import '../core/constants/app_colors.dart';
import '../core/widgets/editorial_ui.dart';
import '../models/attendance_record.dart';

class AttendanceAnalyticsPanel extends StatefulWidget {
  final List<TeacherAttendanceRecord> records;
  final int windowDays;
  final ValueChanged<int> onWindowChanged;
  final bool isDarkMode;
  final ValueChanged<TeacherAttendanceRecord>? onTapRecordAction;

  const AttendanceAnalyticsPanel({
    super.key,
    required this.records,
    required this.windowDays,
    required this.onWindowChanged,
    required this.isDarkMode,
    this.onTapRecordAction,
  });

  @override
  State<AttendanceAnalyticsPanel> createState() => _AttendanceAnalyticsPanelState();
}

class _AttendanceAnalyticsPanelState extends State<AttendanceAnalyticsPanel> {
  int? _selectedBarIndex;

  List<TeacherAttendanceRecord> get _windowRecords {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final cutoff = today.subtract(Duration(days: widget.windowDays - 1));

    final list = widget.records.where((r) {
      final d = DateTime(r.date.year, r.date.month, r.date.day);
      return !d.isBefore(cutoff) && !d.isAfter(today);
    }).toList();

    list.sort((a, b) => a.date.compareTo(b.date)); // chronological oldest -> newest
    return list;
  }

  @override
  void didUpdateWidget(covariant AttendanceAnalyticsPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.windowDays != widget.windowDays || oldWidget.records != widget.records) {
      _selectedBarIndex = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = widget.isDarkMode;
    final cardBg = isDark ? AppColors.darkCard : AppColors.lightCard;
    final subBg = isDark ? AppColors.darkBackground : AppColors.lightBackground;
    final border = isDark ? AppColors.darkBorder : AppColors.lightBorder;
    final textDark = isDark ? AppColors.darkTextPrimary : AppColors.lightTextPrimary;
    final textSub = isDark ? AppColors.darkTextSecondary : AppColors.lightTextSecondary;
    final textMuted = isDark ? AppColors.darkTextMuted : AppColors.lightTextMuted;
    final brandColor = isDark ? AppColors.presentDark : AppColors.present;
    final leaveColor = isDark ? AppColors.leaveDark : AppColors.leave;
    final absentColor = isDark ? AppColors.absentDark : AppColors.absent;

    final items = _windowRecords;
    final double presentSum = items.fold(0.0, (s, r) => s + r.presentFraction);
    final double leaveSum = items.where((r) => r.status == AttendanceStatus.leave).length.toDouble();
    final double absentSum = items.fold(0.0, (s, r) => s + r.absentFraction);
    final total = items.length;
    final ratePct = total > 0 ? ((presentSum / total) * 100).round() : 0;

    final clampedSelected = (_selectedBarIndex != null && _selectedBarIndex! < items.length)
        ? _selectedBarIndex!
        : (items.isNotEmpty ? items.length - 1 : null);
    final selectedRec = clampedSelected != null ? items[clampedSelected] : null;

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Header & Window Range Switcher (7D / 14D / 30D)
          SizedBox(
            width: double.infinity,
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 12,
              runSpacing: 6,
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Attendance Overview',
                      style: EditorialTokens.serifDisplay(
                        fontSize: 17,
                        color: textDark,
                      ),
                    ),
                    Text(
                      total == 0
                          ? 'No working days in range'
                          : total == 1
                              ? '1 working day tracked'
                              : '$total working days tracked',
                      style: TextStyle(fontSize: 11.5, color: textMuted),
                    ),
                  ],
                ),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [7, 14, 30].map((d) {
                    final sel = widget.windowDays == d;
                    return InkWell(
                      onTap: () => widget.onWindowChanged(d),
                      borderRadius: BorderRadius.circular(6),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                        decoration: BoxDecoration(
                          border: Border(
                            bottom: BorderSide(
                              color: sel ? brandColor : Colors.transparent,
                              width: 2,
                            ),
                          ),
                        ),
                        child: Text(
                          '${d}D',
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: sel ? FontWeight.w700 : FontWeight.w500,
                            color: sel ? textDark : textMuted,
                          ),
                        ),
                      ),
                    );
                  }).toList(),
                ),
              ],
            ),
          ),
          const SizedBox(height: 18),

          // Top Row: Radial Donut Chart + True Breakdown Legend
          LayoutBuilder(
            builder: (context, constraints) {
              final compactChart = constraints.maxWidth < 310;
              final donutSize = compactChart ? 78.0 : 96.0;
              return Row(
                children: [
                  SizedBox(
                    width: donutSize,
                    height: donutSize,
                    child: RepaintBoundary(
                      child: CustomPaint(
                        painter: _AttendanceDonutPainter(
                          present: presentSum,
                          leave: leaveSum,
                          absent: absentSum,
                          presentColor: brandColor,
                          leaveColor: leaveColor,
                          absentColor: absentColor,
                          trackColor: border.withValues(alpha: 0.45),
                        ),
                        child: Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                '$ratePct%',
                                style: EditorialTokens.serifDisplay(
                                  fontSize: compactChart ? 18 : 22,
                                  color: textDark,
                                ).copyWith(fontFeatures: const [FontFeature.tabularFigures()]),
                              ),
                              Text(
                                'Rate',
                                style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w600, color: textMuted),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                  SizedBox(width: compactChart ? 12 : 18),
                  Expanded(
                    child: Column(
                      children: [
                        _legendRow('Present', presentSum, total, brandColor, textDark, textMuted),
                        const SizedBox(height: 8),
                        _legendRow('Leave', leaveSum, total, leaveColor, textDark, textMuted),
                        const SizedBox(height: 8),
                        _legendRow('Absent', absentSum, total, absentColor, textDark, textMuted),
                      ],
                    ),
                  ),
                ],
              );
            },
          ),

          const SizedBox(height: 18),
          Divider(height: 1, color: border),
          const SizedBox(height: 14),

          // Daily Bar Chart Timeline
          Row(
            children: [
              Expanded(
                child: Text(
                  'Daily Timeline',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: textSub),
                ),
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  'Tap bar to inspect',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11, color: textMuted),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),

          if (items.isEmpty)
            Container(
              height: 84,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: subBg,
                borderRadius: BorderRadius.circular(6),
                border: Border.all(color: border),
              ),
              child: Text('No attendance activity recorded yet', style: TextStyle(fontSize: 12.5, color: textMuted)),
            )
          else ...[
            Container(
              height: 126,
              padding: const EdgeInsets.fromLTRB(12, 14, 12, 8),
              decoration: BoxDecoration(
                color: subBg,
                borderRadius: BorderRadius.circular(6),
                border: Border.all(color: border),
              ),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  const double axisBottomPad = 20.0;
                  final plotHeight = math.max(40.0, constraints.maxHeight - axisBottomPad);
                  final double barWidth = items.length <= 7
                      ? 20.0
                      : (items.length <= 14 ? 14.0 : 8.5);
                  final bool useFixedCompactSlots = items.length < 7;
                  final double compactSlotWidth = math.min(
                    44.0,
                    math.max(32.0, constraints.maxWidth / 7),
                  );

                  Widget buildBarItem(int i) {
                    final rec = items[i];
                    final isSel = clampedSelected == i;
                    final barCol = AppColors.statusColor(rec.status.code, isDark);
                    final heightFactor = rec.status == AttendanceStatus.leave
                        ? 0.64
                        : (rec.presentFraction > 0
                            ? 0.34 + (0.66 * rec.presentFraction)
                            : 0.34);
                    final barHeight = math.max(12.0, (plotHeight - 10) * heightFactor);
                    final showDay = useFixedCompactSlots ||
                        items.length <= 14 ||
                        i == 0 ||
                        i == items.length - 1 ||
                        i % 5 == 0;

                    return GestureDetector(
                      key: ValueKey('timeline-bar-$i'),
                      behavior: HitTestBehavior.opaque,
                      onTap: () => setState(() => _selectedBarIndex = i),
                      child: SizedBox(
                        width: useFixedCompactSlots ? compactSlotWidth : null,
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            if (rec.isLockedByAdmin)
                              Container(
                                width: 5,
                                height: 5,
                                margin: const EdgeInsets.only(bottom: 3),
                                decoration: BoxDecoration(
                                  color: AppColors.goldAccent,
                                  borderRadius: BorderRadius.circular(1.5),
                                ),
                              ),
                            AnimatedContainer(
                              duration: const Duration(milliseconds: 180),
                              width: barWidth,
                              height: barHeight,
                              decoration: BoxDecoration(
                                color: isSel ? barCol : barCol.withValues(alpha: 0.72),
                                borderRadius: const BorderRadius.vertical(
                                  top: Radius.circular(4),
                                  bottom: Radius.circular(2),
                                ),
                                border: isSel ? Border.all(color: textDark, width: 1.4) : null,
                              ),
                            ),
                            const SizedBox(height: 6),
                            SizedBox(
                              height: 14,
                              child: Text(
                                showDay ? '${rec.date.day}' : '',
                                maxLines: 1,
                                style: TextStyle(
                                  fontSize: 10,
                                  fontWeight: isSel ? FontWeight.w800 : FontWeight.w500,
                                  color: isSel ? textDark : textMuted,
                                  fontFeatures: const [FontFeature.tabularFigures()],
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  }

                  return Stack(
                    children: [
                      // Subtle chart guidelines and baseline anchored above day labels
                      Positioned.fill(
                        bottom: axisBottomPad,
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Container(height: 1, color: border.withValues(alpha: 0.35)),
                            Container(height: 1, color: border.withValues(alpha: 0.35)),
                            Container(height: 1, color: border.withValues(alpha: 0.85)),
                          ],
                        ),
                      ),
                      if (useFixedCompactSlots)
                        SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: ConstrainedBox(
                            constraints: BoxConstraints(minWidth: constraints.maxWidth),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.start,
                              crossAxisAlignment: CrossAxisAlignment.end,
                              children: List.generate(items.length, buildBarItem),
                            ),
                          ),
                        )
                      else
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: List.generate(
                            items.length,
                            (i) => Expanded(child: buildBarItem(i)),
                          ),
                        ),
                    ],
                  );
                },
              ),
            ),
            if (selectedRec != null) ...[
              const SizedBox(height: 10),
              _buildInspectorChip(selectedRec, isDark, subBg, border, textDark, textSub, textMuted),
            ],
          ],
        ],
      ),
    );
  }

  Widget _legendRow(String label, num count, int total, Color col, Color textDark, Color textMuted) {
    final val = count.toDouble();
    final pct = total > 0 ? ((val / total) * 100).round() : 0;
    final countText = TeacherAttendanceRecord.formatFractionCount(val);
    return Row(
      children: [
        Container(
          width: 9,
          height: 9,
          decoration: BoxDecoration(color: col, borderRadius: BorderRadius.circular(3)),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(label, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: textDark)),
        ),
        Text(
          countText,
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w800,
            color: textDark,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
        const SizedBox(width: 6),
        SizedBox(
          width: 36,
          child: Text(
            '$pct%',
            textAlign: TextAlign.right,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
              color: textMuted,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildInspectorChip(
    TeacherAttendanceRecord rec,
    bool isDark,
    Color bg,
    Color border,
    Color textDark,
    Color textSub,
    Color textMuted,
  ) {
    final sc = AppColors.statusColor(rec.status.code, isDark);
    const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    const days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    final dateStr = '${days[(rec.date.weekday - 1).clamp(0, 6)]}, ${rec.date.day} ${months[(rec.date.month - 1).clamp(0, 11)]}';

    String detail;
    if (rec.status == AttendanceStatus.present && rec.checkInTime != null) {
      final h = rec.checkInTime!.hour > 12
          ? rec.checkInTime!.hour - 12
          : (rec.checkInTime!.hour == 0 ? 12 : rec.checkInTime!.hour);
      final p = rec.checkInTime!.hour >= 12 ? 'PM' : 'AM';
      final t = '${h.toString().padLeft(2, '0')}:${rec.checkInTime!.minute.toString().padLeft(2, '0')} $p';
      detail = t;
    } else if (rec.isLeavePending) {
      detail = rec.leaveReason != null ? 'Pending approval · "${rec.leaveReason!}"' : 'Pending approval';
    } else if (rec.status == AttendanceStatus.leave && rec.leaveReason != null) {
      detail = '"${rec.leaveReason!}"';
    } else if (rec.overrideReasonText != null) {
      detail = rec.overrideReasonText!;
    } else if (rec.isSyntheticAbsent) {
      detail = 'No check-in';
    } else {
      detail = rec.status.label;
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: border),
      ),
      child: Row(
        children: [
          Container(
            width: 7,
            height: 7,
            decoration: BoxDecoration(
              color: sc,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Text(
              rec.shiftFractionLabel != null
                  ? '$dateStr · ${rec.status.label} ${rec.shiftFractionLabel} ($detail)'
                  : '$dateStr · ${rec.status.label} ($detail)',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: textDark),
            ),
          ),
          if (rec.isLockedByAdmin) ...[
            const SizedBox(width: 6),
            Icon(Icons.lock_outline_rounded, size: 13, color: sc),
          ],
          if (widget.onTapRecordAction != null) ...[
            const SizedBox(width: 8),
            GestureDetector(
              onTap: () => widget.onTapRecordAction!(rec),
              child: Text(
                'Edit',
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: sc),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _AttendanceDonutPainter extends CustomPainter {
  final num present;
  final num leave;
  final num absent;
  final Color presentColor;
  final Color leaveColor;
  final Color absentColor;
  final Color trackColor;
  final double strokeWidth;

  const _AttendanceDonutPainter({
    required this.present,
    required this.leave,
    required this.absent,
    required this.presentColor,
    required this.leaveColor,
    required this.absentColor,
    required this.trackColor,
    this.strokeWidth = 10.5,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final pVal = present.toDouble();
    final lVal = leave.toDouble();
    final aVal = absent.toDouble();
    final total = pVal + lVal + aVal;
    final center = Offset(size.width / 2, size.height / 2);
    final radius = (math.min(size.width, size.height) - strokeWidth) / 2;
    final rect = Rect.fromCircle(center: center, radius: radius);

    final trackPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..color = trackColor;
    canvas.drawCircle(center, radius, trackPaint);

    if (total <= 0) return;

    double startAngle = -math.pi / 2;
    final segments = <(double, Color)>[
      (pVal, presentColor),
      (lVal, leaveColor),
      (aVal, absentColor),
    ].where((s) => s.$1 > 0).toList();

    final hasGap = segments.length > 1;
    final gapRadians = hasGap ? 0.08 : 0.0;
    final usableCircle = 2 * math.pi - (gapRadians * segments.length);

    for (final seg in segments) {
      final sweep = (seg.$1 / total) * usableCircle;
      final paint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeWidth = strokeWidth
        ..color = seg.$2;
      canvas.drawArc(rect, startAngle, sweep, false, paint);
      startAngle += sweep + gapRadians;
    }
  }

  @override
  bool shouldRepaint(covariant _AttendanceDonutPainter old) =>
      old.present != present ||
      old.leave != leave ||
      old.absent != absent ||
      old.presentColor != presentColor ||
      old.leaveColor != leaveColor ||
      old.absentColor != absentColor ||
      old.trackColor != trackColor ||
      old.strokeWidth != strokeWidth;
}

/// Sanctuary Mihrab-Arch Donut Widget for the Admin Daily Overview panel.
class IslamicDonutArchCard extends StatelessWidget {
  final num present;
  final num leave;
  final num absent;
  final int averagePct;
  final String countNoun;
  final bool isDarkMode;

  const IslamicDonutArchCard({
    super.key,
    required this.present,
    required this.leave,
    required this.absent,
    required this.averagePct,
    this.countNoun = 'staff',
    required this.isDarkMode,
  });

  @override
  Widget build(BuildContext context) {
    final presentColor = isDarkMode ? AppColors.presentDark : AppColors.present;
    final leaveColor = isDarkMode ? AppColors.leaveDark : AppColors.leave;
    final absentColor = isDarkMode ? AppColors.absentDark : AppColors.absent;
    final trackColor = isDarkMode ? AppColors.darkRingTrack : AppColors.lightRingTrack;
    final textDark = EditorialTokens.text(isDarkMode);
    final textSub = EditorialTokens.subText(isDarkMode);
    final pVal = present.toDouble();
    final lVal = leave.toDouble();
    final aVal = absent.toDouble();
    final total = pVal + lVal + aVal;
    final totalCount = total.round();
    final dayPct = total > 0 ? ((pVal / total) * 100).round() : 0;

    return Container(
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        color: EditorialTokens.surface(isDarkMode),
        borderRadius: BorderRadius.circular(EditorialTokens.cardRadius),
        border: Border.all(color: EditorialTokens.border(isDarkMode)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: 146,
            height: 146,
            child: RepaintBoundary(
              child: CustomPaint(
                painter: _AttendanceDonutPainter(
                  present: present,
                  leave: leave,
                  absent: absent,
                  presentColor: presentColor,
                  leaveColor: leaveColor,
                  absentColor: absentColor,
                  trackColor: trackColor,
                  strokeWidth: 16,
                ),
                child: Center(
                  child: Text(
                    '$dayPct%',
                    style: EditorialTokens.serifDisplay(
                      fontSize: 30,
                      color: textDark,
                    ).copyWith(fontFeatures: const [FontFeature.tabularFigures()]),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 22),
          Text(
            '$dayPct% present on selected day',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w500,
              color: textSub,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            '$averagePct% across $totalCount $countNoun',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w600,
              color: textDark,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}
