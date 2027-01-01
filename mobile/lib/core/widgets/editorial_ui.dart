// editorial_ui.dart — Shared Swiss-Inspired Editorial Minimalist Component Library.
// Non-negotiable rules: No pill buttons, no capsule filters, no rounded pill badges,
// square/subtly rounded controls (6-10px), flat surfaces with 1px hairline dividers.

import 'dart:math' as math;
import 'package:material_ui/material_ui.dart';
import '../constants/app_colors.dart';

class EditorialTokens {
  static const double controlRadius = 6.0;
  static const double cardRadius = 8.0;
  static const double mobileGutter = 20.0;
  static const double desktopGutter = 32.0;
  static List<String> get serifFallback => AppColors.activeFont.displayFallback;

  static Color bg(bool isDark) => isDark ? AppColors.darkBackground : AppColors.lightBackground;
  static Color surface(bool isDark) => isDark ? AppColors.darkCard : AppColors.lightSurface;
  static Color surfaceMuted(bool isDark) => isDark ? AppColors.darkCardMuted : AppColors.lightCardMuted;
  static Color border(bool isDark) => isDark ? AppColors.darkBorder : AppColors.lightBorder;
  static Color text(bool isDark) => isDark ? AppColors.darkTextPrimary : AppColors.lightTextPrimary;
  static Color subText(bool isDark) => isDark ? AppColors.darkTextSecondary : AppColors.lightTextSecondary;
  static Color muted(bool isDark) => isDark ? AppColors.darkTextMuted : AppColors.lightTextMuted;
  static Color primary(bool isDark) => isDark ? AppColors.darkPrimary : AppColors.lightPrimary;
  static Color ctaFg(bool isDark) => isDark ? AppColors.goldDarkText : Colors.white;
  static Color gold(bool isDark) => isDark ? AppColors.goldAccent : AppColors.goldSoft;
  static Color present(bool isDark) => isDark ? AppColors.presentDark : AppColors.present;
  static Color warning(bool isDark) => isDark ? AppColors.leaveDark : AppColors.leave;
  static Color danger(bool isDark) => isDark ? AppColors.absentDark : AppColors.absent;

  static TextStyle serifDisplay({
    required double fontSize,
    required Color color,
    FontWeight fontWeight = FontWeight.w400,
    double letterSpacing = 0,
    double height = 1.25,
  }) {
    final font = AppColors.activeFont;
    return TextStyle(
      fontFamily: font.displayFont,
      fontFamilyFallback: font.displayFallback,
      fontSize: fontSize,
      height: height,
      fontWeight: fontWeight,
      letterSpacing: letterSpacing,
      color: color,
    );
  }
}

class EditorialPageHeading extends StatelessWidget {
  final String title;
  final String? subtitle;
  final Widget? trailing;
  final bool isDark;

  const EditorialPageHeading({
    super.key,
    required this.title,
    this.subtitle,
    this.trailing,
    required this.isDark,
  });

  @override
  Widget build(BuildContext context) {
    final textCol = EditorialTokens.text(isDark);
    final mutedCol = EditorialTokens.muted(isDark);

    return LayoutBuilder(
      builder: (context, constraints) {
        final isCompact = constraints.maxWidth < 400;

        final headingColumn = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: EditorialTokens.serifDisplay(
                fontSize: isCompact ? 26.0 : 31.0,
                color: textCol,
                letterSpacing: -0.4,
              ),
            ),
            if (subtitle != null && subtitle!.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(
                subtitle!,
                style: TextStyle(
                  fontSize: isCompact ? 12.5 : 13.5,
                  height: 1.35,
                  fontWeight: FontWeight.w400,
                  color: mutedCol,
                ),
              ),
            ],
          ],
        );

        if (trailing != null && constraints.maxWidth < 330) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              headingColumn,
              const SizedBox(height: 10),
              trailing!,
            ],
          );
        }

        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: headingColumn),
            if (trailing != null) ...[
              const SizedBox(width: 12),
              trailing!,
            ],
          ],
        );
      },
    );
  }
}

class EditorialSectionHeading extends StatelessWidget {
  final String title;
  final Widget? trailing;
  final bool isDark;

  const EditorialSectionHeading({
    super.key,
    required this.title,
    this.trailing,
    required this.isDark,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: Text(
            title,
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w700,
              letterSpacing: -0.2,
              color: EditorialTokens.text(isDark),
            ),
          ),
        ),
        ?trailing,
      ],
    );
  }
}

class EditorialTextAction extends StatelessWidget {
  final String label;
  final VoidCallback? onPressed;
  final Color? color;
  final IconData? trailingIcon;
  final IconData? leadingIcon;
  final bool isDark;

  const EditorialTextAction({
    super.key,
    required this.label,
    required this.onPressed,
    required this.isDark,
    this.color,
    this.trailingIcon,
    this.leadingIcon,
  });

  @override
  Widget build(BuildContext context) {
    final col = color ?? EditorialTokens.primary(isDark);
    return InkWell(
      onTap: onPressed,
      borderRadius: BorderRadius.circular(6),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 36, minWidth: 44),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (leadingIcon != null) ...[
                Icon(leadingIcon, size: 15, color: col),
                const SizedBox(width: 4),
              ],
              Text(
                label,
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                  color: onPressed == null ? col.withValues(alpha: 0.45) : col,
                ),
              ),
              if (trailingIcon != null) ...[
                const SizedBox(width: 3),
                Icon(trailingIcon, size: 15, color: col),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class EditorialPrimaryButton extends StatelessWidget {
  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final bool isLoading;
  final bool isDark;
  final Color? backgroundColor;

  const EditorialPrimaryButton({
    super.key,
    required this.label,
    required this.onPressed,
    required this.isDark,
    this.icon,
    this.isLoading = false,
    this.backgroundColor,
  });

  @override
  Widget build(BuildContext context) {
    final bg = backgroundColor ?? EditorialTokens.primary(isDark);
    final fg = backgroundColor != null
        ? (bg.computeLuminance() > 0.45 ? AppColors.goldDarkText : Colors.white)
        : EditorialTokens.ctaFg(isDark);
    return SizedBox(
      height: 46,
      child: ElevatedButton(
        onPressed: isLoading ? null : onPressed,
        style: ElevatedButton.styleFrom(
          backgroundColor: bg,
          foregroundColor: fg,
          elevation: 0,
          padding: const EdgeInsets.symmetric(horizontal: 18),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(EditorialTokens.controlRadius),
          ),
        ),
        child: isLoading
            ? SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2, color: fg),
              )
            : Row(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  if (icon != null) ...[
                    Icon(icon, size: 17),
                    const SizedBox(width: 8),
                  ],
                  Flexible(
                    child: Text(
                      label,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
                    ),
                  ),
                ],
              ),
      ),
    );
  }
}

class EditorialSecondaryButton extends StatelessWidget {
  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final bool isDark;
  final Color? foregroundColor;

  const EditorialSecondaryButton({
    super.key,
    required this.label,
    required this.onPressed,
    required this.isDark,
    this.icon,
    this.foregroundColor,
  });

  @override
  Widget build(BuildContext context) {
    final fg = foregroundColor ?? EditorialTokens.text(isDark);
    return SizedBox(
      height: 46,
      child: ElevatedButton(
        onPressed: onPressed,
        style: ElevatedButton.styleFrom(
          foregroundColor: fg,
          backgroundColor: EditorialTokens.surfaceMuted(isDark),
          elevation: 0,
          shadowColor: Colors.transparent,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(EditorialTokens.controlRadius),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (icon != null) ...[
              Icon(icon, size: 17, color: fg),
              const SizedBox(width: 8),
            ],
            Flexible(
              child: Text(
                label,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: fg),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class EditorialDateNavigator extends StatelessWidget {
  final String dateLabel;
  final VoidCallback onPrevious;
  final VoidCallback? onNext;
  final VoidCallback onPickDate;
  final VoidCallback? onToday;
  final bool isDark;

  const EditorialDateNavigator({
    super.key,
    required this.dateLabel,
    required this.onPrevious,
    required this.onNext,
    required this.onPickDate,
    this.onToday,
    required this.isDark,
  });

  @override
  Widget build(BuildContext context) {
    final textCol = EditorialTokens.text(isDark);
    final mutedCol = EditorialTokens.muted(isDark);

    return Row(
      children: [
        IconButton(
          onPressed: onPrevious,
          constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
          icon: Icon(Icons.chevron_left_rounded, size: 22, color: mutedCol),
          tooltip: 'Previous day',
        ),
        Expanded(
          child: InkWell(
            onTap: onPickDate,
            borderRadius: BorderRadius.circular(EditorialTokens.controlRadius),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 44),
              child: Center(
                child: Text(
                  dateLabel,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: textCol,
                  ),
                ),
              ),
            ),
          ),
        ),
        IconButton(
          onPressed: onNext,
          constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
          icon: Icon(
            Icons.chevron_right_rounded,
            size: 22,
            color: onNext == null ? mutedCol.withValues(alpha: 0.35) : mutedCol,
          ),
          tooltip: 'Next day',
        ),
        if (onToday != null) ...[
          const SizedBox(width: 4),
          EditorialTextAction(
            label: 'Today',
            onPressed: onToday,
            isDark: isDark,
          ),
        ],
      ],
    );
  }
}

class EditorialMetricItem {
  final String label;
  final String value;
  final Color? valueColor;
  final IconData? icon;

  const EditorialMetricItem({
    required this.label,
    required this.value,
    this.valueColor,
    this.icon,
  });
}

class EditorialSummaryMetric extends StatelessWidget {
  final List<EditorialMetricItem> items;
  final bool isDark;

  const EditorialSummaryMetric({
    super.key,
    required this.items,
    required this.isDark,
  });

  @override
  Widget build(BuildContext context) {
    final border = EditorialTokens.border(isDark);
    final text = EditorialTokens.text(isDark);
    final muted = EditorialTokens.muted(isDark);

    Widget cell(EditorialMetricItem item, bool divided) {
      return Container(
        decoration: BoxDecoration(
          border: divided
              ? BorderDirectional(start: BorderSide(color: border))
              : null,
        ),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                item.value,
                style: EditorialTokens.serifDisplay(
                  fontSize: 26,
                  color: item.valueColor ?? text,
                ),
              ),
            ),
            Text(item.label, style: TextStyle(fontSize: 12, color: muted)),
          ],
        ),
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final perRow = constraints.maxWidth < 430 && items.length == 4
            ? 2
            : items.length;
        return Container(
          decoration: BoxDecoration(
            border: Border.symmetric(horizontal: BorderSide(color: border)),
          ),
          child: Column(
            children: [
              for (var i = 0; i < items.length; i += perRow)
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (var j = i; j < i + perRow && j < items.length; j++)
                      Expanded(child: cell(items[j], j > i)),
                  ],
                ),
            ],
          ),
        );
      },
    );
  }
}

class EditorialFilterOption<T> {
  final T value;
  final String label;

  const EditorialFilterOption(this.value, this.label);
}

class EditorialFilterTabs<T> extends StatelessWidget {
  final List<EditorialFilterOption<T>> options;
  final T selected;
  final ValueChanged<T> onChanged;
  final bool isDark;

  const EditorialFilterTabs({
    super.key,
    required this.options,
    required this.selected,
    required this.onChanged,
    required this.isDark,
  });

  @override
  Widget build(BuildContext context) {
    final border = EditorialTokens.border(isDark);
    final primary = EditorialTokens.primary(isDark);
    final text = EditorialTokens.text(isDark);
    final muted = EditorialTokens.muted(isDark);

    return Container(
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: border)),
      ),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: options.map((opt) {
            final isSel = opt.value == selected;
            return InkWell(
              onTap: () => onChanged(opt.value),
              child: Container(
                constraints: const BoxConstraints(minHeight: 42),
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                decoration: BoxDecoration(
                  border: Border(
                    bottom: BorderSide(
                      color: isSel ? primary : Colors.transparent,
                      width: 2,
                    ),
                  ),
                ),
                child: Text(
                  opt.label,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: isSel ? FontWeight.w700 : FontWeight.w500,
                    color: isSel ? text : muted,
                  ),
                ),
              ),
            );
          }).toList(),
        ),
      ),
    );
  }
}

class EditorialStatusText extends StatelessWidget {
  final String label;
  final Color color;
  final bool locked;

  const EditorialStatusText({
    super.key,
    required this.label,
    required this.color,
    this.locked = false,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 7,
          height: 7,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: color,
          ),
        ),
        const SizedBox(width: 6),
        Flexible(
          child: Text(
            label,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
              color: color,
            ),
          ),
        ),
        if (locked) ...[
          const SizedBox(width: 4),
          Icon(Icons.lock_outline_rounded, size: 12, color: color),
        ],
      ],
    );
  }
}

class EditorialLeaveRequestRow extends StatelessWidget {
  final String teacherName;
  final String teacherId;
  final String? shiftLabel;
  final String reason;
  final VoidCallback onApprove;
  final VoidCallback onDecline;
  final VoidCallback? onViewRecord;
  final bool isDark;

  const EditorialLeaveRequestRow({
    super.key,
    required this.teacherName,
    required this.teacherId,
    this.shiftLabel,
    required this.reason,
    required this.onApprove,
    required this.onDecline,
    this.onViewRecord,
    required this.isDark,
  });

  @override
  Widget build(BuildContext context) {
    final text = EditorialTokens.text(isDark);
    final sub = EditorialTokens.subText(isDark);
    final primary = EditorialTokens.primary(isDark);
    final danger = EditorialTokens.danger(isDark);
    final warning = EditorialTokens.warning(isDark);
    final border = EditorialTokens.border(isDark);

    return LayoutBuilder(
      builder: (context, constraints) {
        final isNarrow = constraints.maxWidth < 520;
        final metaLine = teacherId.isNotEmpty ? '$teacherId · $reason' : reason;

        final infoBlock = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              teacherName,
              softWrap: true,
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w700,
                color: text,
              ),
            ),
            if ((shiftLabel ?? '').trim().isNotEmpty) ...[
              const SizedBox(height: 3),
              Text(
                shiftLabel!,
                softWrap: true,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: primary,
                ),
              ),
            ],
            const SizedBox(height: 3),
            Text(
              metaLine,
              softWrap: true,
              style: TextStyle(
                fontSize: 13,
                color: sub,
              ),
            ),
            const SizedBox(height: 6),
            EditorialStatusText(
              label: 'Pending approval',
              color: warning,
            ),
          ],
        );

        final actionRow = Wrap(
          spacing: 10,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            SizedBox(
              height: 38,
              child: ElevatedButton(
                onPressed: onApprove,
                style: ElevatedButton.styleFrom(
                  backgroundColor: primary,
                  foregroundColor: Colors.white,
                  elevation: 0,
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(EditorialTokens.controlRadius),
                  ),
                ),
                child: const Text(
                  'Approve',
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                ),
              ),
            ),
            EditorialTextAction(
              label: 'Decline',
              onPressed: onDecline,
              color: danger,
              isDark: isDark,
            ),
            if (onViewRecord != null)
              EditorialTextAction(
                label: 'View record',
                onPressed: onViewRecord,
                color: sub,
                isDark: isDark,
              ),
          ],
        );

        if (isNarrow) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              infoBlock,
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: Divider(height: 1, color: border),
              ),
              actionRow,
            ],
          );
        }

        return Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(child: infoBlock),
            const SizedBox(width: 16),
            actionRow,
          ],
        );
      },
    );
  }
}

class EditorialNavDestination {
  final IconData icon;
  final String label;

  const EditorialNavDestination({
    required this.icon,
    required this.label,
  });
}

class EditorialBottomNav extends StatelessWidget {
  final List<EditorialNavDestination> destinations;
  final int currentIndex;
  final ValueChanged<int> onTap;
  final bool isDark;

  const EditorialBottomNav({
    super.key,
    required this.destinations,
    required this.currentIndex,
    required this.onTap,
    required this.isDark,
  });

  @override
  Widget build(BuildContext context) {
    final surface = EditorialTokens.surface(isDark);
    final border = EditorialTokens.border(isDark);
    final primary = EditorialTokens.primary(isDark);
    final muted = EditorialTokens.muted(isDark);

    return Container(
      decoration: BoxDecoration(
        color: surface,
        border: Border(top: BorderSide(color: border)),
      ),
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: 64,
          child: Row(
            children: List.generate(destinations.length, (i) {
              final d = destinations[i];
              final sel = i == currentIndex;
              final col = sel ? primary : muted;
              return Expanded(
                child: Semantics(
                  button: true,
                  selected: sel,
                  label: d.label,
                  child: InkWell(
                    onTap: () => onTap(i),
                    focusColor: primary.withValues(alpha: 0.14),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 180),
                      constraints: const BoxConstraints(minHeight: 56),
                      padding: const EdgeInsets.only(top: 7, bottom: 7),
                      decoration: BoxDecoration(
                        border: Border(
                          top: BorderSide(
                            color: sel ? primary : Colors.transparent,
                            width: 3,
                          ),
                        ),
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(d.icon, size: 20, color: col),
                          const SizedBox(height: 3),
                          Text(
                            d.label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12.5,
                              height: 1.15,
                              fontWeight: sel ? FontWeight.w700 : FontWeight.w500,
                              color: col,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            }),
          ),
        ),
      ),
    );
  }
}

class EditorialEmptyState extends StatelessWidget {
  final String title;
  final String? subtitle;
  final Widget? action;
  final bool isDark;

  const EditorialEmptyState({
    super.key,
    required this.title,
    this.subtitle,
    this.action,
    required this.isDark,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 32),
      decoration: BoxDecoration(
        color: EditorialTokens.surface(isDark),
        borderRadius: BorderRadius.circular(EditorialTokens.cardRadius),
        border: Border.all(color: EditorialTokens.border(isDark)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            title,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 14.5,
              fontWeight: FontWeight.w600,
              color: EditorialTokens.text(isDark),
            ),
          ),
          if (subtitle != null) ...[
            const SizedBox(height: 4),
            Text(
              subtitle!,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 12.5,
                color: EditorialTokens.muted(isDark),
              ),
            ),
          ],
          if (action != null) ...[
            const SizedBox(height: 12),
            action!,
          ],
        ],
      ),
    );
  }
}

class EditorialPageTransitionSwitcher extends StatelessWidget {
  final Widget child;
  final Duration duration;

  const EditorialPageTransitionSwitcher({
    super.key,
    required this.child,
    this.duration = const Duration(milliseconds: 160),
  });

  @override
  Widget build(BuildContext context) {
    final reducedMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final effectiveDuration = reducedMotion ? Duration.zero : duration;

    return AnimatedSwitcher(
      duration: effectiveDuration,
      reverseDuration: reducedMotion ? Duration.zero : const Duration(milliseconds: 100),
      switchInCurve: Curves.easeOutCubic,
      switchOutCurve: Curves.easeInCubic,
      layoutBuilder: (currentChild, previousChildren) {
        return Stack(
          alignment: Alignment.topCenter,
          children: [
            ...previousChildren,
            if (currentChild != null) RepaintBoundary(child: currentChild),
          ],
        );
      },
      transitionBuilder: (child, animation) {
        if (reducedMotion) return child;
        final slide = Tween<Offset>(
          begin: const Offset(0, 0.012),
          end: Offset.zero,
        ).animate(animation);
        return FadeTransition(
          opacity: animation,
          child: SlideTransition(
            position: slide,
            child: child,
          ),
        );
      },
      child: child,
    );
  }
}

class EditorialEntrance extends StatelessWidget {
  final Widget child;
  final int index;
  final Duration baseDuration;
  final double slideOffsetY;

  const EditorialEntrance({
    super.key,
    required this.child,
    this.index = 0,
    this.baseDuration = const Duration(milliseconds: 360),
    this.slideOffsetY = 12,
  });

  @override
  Widget build(BuildContext context) {
    final reducedMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (reducedMotion) return child;

    final staggerMs = (index.clamp(0, 6)) * 55;
    final totalMs = baseDuration.inMilliseconds + staggerMs;
    final startFrac = totalMs > 0 ? (staggerMs / totalMs).clamp(0.0, 0.7) : 0.0;

    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0.0, end: 1.0),
      duration: Duration(milliseconds: totalMs),
      curve: Interval(startFrac, 1.0, curve: Curves.easeOutCubic),
      child: child,
      builder: (context, t, builtChild) {
        return Opacity(
          opacity: t.clamp(0.0, 1.0),
          child: Transform.translate(
            offset: Offset(0, (1.0 - t) * slideOffsetY),
            child: builtChild,
          ),
        );
      },
    );
  }
}

class EditorialPressScale extends StatefulWidget {
  final Widget child;
  final VoidCallback? onTap;
  final double pressedScale;

  const EditorialPressScale({
    super.key,
    required this.child,
    this.onTap,
    this.pressedScale = 0.985,
  });

  @override
  State<EditorialPressScale> createState() => _EditorialPressScaleState();
}

class _EditorialPressScaleState extends State<EditorialPressScale> {
  bool _pressed = false;
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final reducedMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final scale = reducedMotion
        ? 1.0
        : (_pressed ? widget.pressedScale : (_hovered ? 1.005 : 1.0));

    return MouseRegion(
      cursor: widget.onTap != null ? SystemMouseCursors.click : MouseCursor.defer,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: Listener(
        onPointerDown: widget.onTap != null ? (_) => setState(() => _pressed = true) : null,
        onPointerUp: (_) => setState(() => _pressed = false),
        onPointerCancel: (_) => setState(() => _pressed = false),
        child: AnimatedScale(
          scale: scale,
          duration: reducedMotion ? Duration.zero : const Duration(milliseconds: 140),
          curve: Curves.easeOutCubic,
          child: widget.child,
        ),
      ),
    );
  }
}

class EditorialSkeletonBox extends StatelessWidget {
  final double? width;
  final double height;
  final double borderRadius;
  final bool isDark;

  const EditorialSkeletonBox({
    super.key,
    this.width,
    required this.height,
    this.borderRadius = 6,
    required this.isDark,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF1B2721) : const Color(0xFFE4E9E4),
        borderRadius: BorderRadius.circular(borderRadius),
      ),
    );
  }
}

class EditorialTeacherTodaySkeleton extends StatelessWidget {
  final bool isDark;
  const EditorialTeacherTodaySkeleton({super.key, required this.isDark});

  @override
  Widget build(BuildContext context) {
    final border = EditorialTokens.border(isDark);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                EditorialSkeletonBox(width: 148, height: 34, isDark: isDark),
                const SizedBox(height: 8),
                EditorialSkeletonBox(width: 196, height: 14, isDark: isDark),
              ],
            ),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                EditorialSkeletonBox(width: 34, height: 12, isDark: isDark),
                const SizedBox(height: 6),
                EditorialSkeletonBox(width: 58, height: 20, isDark: isDark),
              ],
            ),
          ],
        ),
        const SizedBox(height: 26),
        Center(
          child: Column(
            children: [
              EditorialSkeletonBox(width: 118, height: 14, isDark: isDark),
              const SizedBox(height: 14),
              Container(
                width: double.infinity,
                height: 210,
                decoration: BoxDecoration(
                  borderRadius: const BorderRadius.vertical(
                    top: Radius.circular(140),
                    bottom: Radius.circular(14),
                  ),
                  color: isDark ? const Color(0xFF111D1A) : const Color(0xFFEAF3EC),
                  border: Border.all(color: border, width: 1.5),
                ),
              ),
              const SizedBox(height: 14),
              EditorialSkeletonBox(width: 96, height: 14, isDark: isDark),
            ],
          ),
        ),
        const SizedBox(height: 18),
        EditorialSkeletonBox(height: 68, borderRadius: 4, isDark: isDark),
        const SizedBox(height: 26),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            EditorialSkeletonBox(width: 90, height: 16, isDark: isDark),
            EditorialSkeletonBox(width: 95, height: 14, isDark: isDark),
          ],
        ),
        const SizedBox(height: 10),
        Row(
          children: List.generate(
            7,
            (i) => Expanded(
              child: Padding(
                padding: EdgeInsets.only(right: i == 6 ? 0 : 4),
                child: EditorialSkeletonBox(height: 54, borderRadius: 4, isDark: isDark),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// ISLAMIC ARCHITECTURAL GEOMETRY, MIHRAB ARCH & HIJRI CALENDAR HELPERS
// ---------------------------------------------------------------------------

class HijriCalendarHelper {
  static const List<String> months = [
    'Muharram',
    'Safar',
    'Rabi\' al-Awwal',
    'Rabi\' al-Thani',
    'Jumada al-Ula',
    'Jumada al-Akhirah',
    'Rajab',
    'Sha\'ban',
    'Ramadan',
    'Shawwal',
    'Dhu al-Qi\'dah',
    'Dhu al-Hijjah',
  ];

  static ({int day, String monthName, int year}) fromDate(DateTime date) {
    final g = date.toLocal();
    final jd = _gregorianToJulian(g.year, g.month, g.day);
    final l0 = jd - 1948440 + 10632;
    final n = ((l0 - 1) / 10631).floor();
    var l = l0 - 10631 * n + 354;
    final j = (((10985 - l) / 5316).floor()) * (((50 * l) / 17719).floor()) +
        ((l / 5670).floor()) * (((43 * l) / 15238).floor());
    l = l - (((30 - j) / 15).floor()) * (((17719 * j) / 50).floor()) -
        ((j / 16).floor()) * (((15238 * j) / 43).floor()) + 29;
    final month = ((24 * l) / 709).floor();
    final day = l - ((709 * month) / 24).floor();
    final year = 30 * n + j - 30;
    final mIdx = (month - 1).clamp(0, 11);
    return (day: day, monthName: months[mIdx], year: year);
  }

  static int _gregorianToJulian(int y, int m, int d) {
    final a = ((14 - m) / 12).floor();
    final y2 = y + 4800 - a;
    final m2 = m + 12 * a - 3;
    return d +
        ((153 * m2 + 2) / 5).floor() +
        365 * y2 +
        (y2 / 4).floor() -
        (y2 / 100).floor() +
        (y2 / 400).floor() -
        32045;
  }

  static String formatMonthYear(DateTime dt) {
    final h = fromDate(dt);
    return '${h.monthName} ${h.year}';
  }

  static String formatDayMonthYear(DateTime dt) {
    final h = fromDate(dt);
    return '${h.day} ${h.monthName} ${h.year}';
  }
}

/// Subtle tiled 8-point Khatam geometric star pattern behind Sanctuary Emerald & Ivory canvases.
class IslamicLatticeBackground extends StatelessWidget {
  final bool isDark;
  final Widget child;

  const IslamicLatticeBackground({
    super.key,
    required this.isDark,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    final color = AppColors.goldAccent.withValues(alpha: isDark ? 0.09 : 0.0);
    final lightColor = AppColors.goldSoft.withValues(alpha: 0.11);

    return Stack(
      children: [
        Positioned.fill(
          child: IgnorePointer(
            child: RepaintBoundary(
              child: CustomPaint(
                painter: _IslamicStarLatticePainter(lineColor: isDark ? color : lightColor),
              ),
            ),
          ),
        ),
        child,
      ],
    );
  }
}

class _IslamicStarLatticePainter extends CustomPainter {
  final Color lineColor;
  const _IslamicStarLatticePainter({required this.lineColor});

  @override
  void paint(Canvas canvas, Size size) {
    // Khatam tiling: eight-point stars (two overlaid squares) whose tips
    // touch, leaving crosses between them. It fades out below the header.
    const cell = 64.0;
    const r = cell / 2;
    const h = r * 0.7071;
    final fade = size.height < 360 ? size.height : 360.0;
    if (fade <= 0) return;
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.8
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [lineColor, lineColor.withValues(alpha: 0)],
      ).createShader(Rect.fromLTWH(0, 0, size.width, fade));

    final path = Path();
    for (double y = 0; y < fade + cell; y += cell) {
      for (double x = 0; x < size.width + cell; x += cell) {
        final c = Offset(x, y);
        path.addRect(Rect.fromCenter(center: c, width: h * 2, height: h * 2));
        path.addPolygon([
          c.translate(0, -r),
          c.translate(r, 0),
          c.translate(0, r),
          c.translate(-r, 0),
        ], true);
      }
    }
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(covariant _IslamicStarLatticePainter oldDelegate) {
    return oldDelegate.lineColor != lineColor;
  }
}

/// Architectural Mihrab Arch container matching Islamic pointed-dome symmetry
/// with a 1px crisp border and safe internal top padding below the arch dome.
class IslamicArchCard extends StatelessWidget {
  final Widget child;
  final bool isDark;
  final Color? backgroundColor;
  final Color? borderColor;
  final double borderWidth;
  final double archHeight;
  final EdgeInsetsGeometry padding;

  const IslamicArchCard({
    super.key,
    required this.child,
    required this.isDark,
    this.backgroundColor,
    this.borderColor,
    this.borderWidth = 1.1,
    this.archHeight = 22.0,
    this.padding = const EdgeInsets.fromLTRB(22, 36, 22, 22),
  });

  @override
  Widget build(BuildContext context) {
    final bg = backgroundColor ?? EditorialTokens.surface(isDark);
    final bColor = borderColor ?? EditorialTokens.border(isDark);
    final resolved = padding.resolve(Directionality.of(context));
    final safePadding = resolved.copyWith(
      top: math.max(resolved.top, archHeight + 12.0),
    );

    return ClipPath(
      clipper: _MihrabArchClipper(archHeight: archHeight),
      child: CustomPaint(
        painter: _MihrabArchPainter(
          fillColor: bg,
          borderColor: bColor,
          strokeWidth: borderWidth,
          archHeight: archHeight,
        ),
        child: Padding(
          padding: safePadding,
          child: child,
        ),
      ),
    );
  }
}

Path _buildMihrabArchPath(Size size, double archHeight) {
  final w = size.width;
  final h = size.height;
  final archShoulder = math.min(archHeight, math.min(w * 0.28, h * 0.30));
  const bottomR = 12.0;

  return Path()
    ..moveTo(0, archShoulder)
    ..cubicTo(
      0,
      archShoulder * 0.32,
      w * 0.26,
      0,
      w * 0.5,
      0,
    )
    ..cubicTo(
      w * 0.74,
      0,
      w,
      archShoulder * 0.32,
      w,
      archShoulder,
    )
    ..lineTo(w, h - bottomR)
    ..quadraticBezierTo(w, h, w - bottomR, h)
    ..lineTo(bottomR, h)
    ..quadraticBezierTo(0, h, 0, h - bottomR)
    ..close();
}

class _MihrabArchClipper extends CustomClipper<Path> {
  final double archHeight;

  const _MihrabArchClipper({required this.archHeight});

  @override
  Path getClip(Size size) => _buildMihrabArchPath(size, archHeight);

  @override
  bool shouldReclip(covariant _MihrabArchClipper oldClipper) =>
      oldClipper.archHeight != archHeight;
}

class _MihrabArchPainter extends CustomPainter {
  final Color fillColor;
  final Color borderColor;
  final double strokeWidth;
  final double archHeight;

  const _MihrabArchPainter({
    required this.fillColor,
    required this.borderColor,
    required this.strokeWidth,
    required this.archHeight,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final path = _buildMihrabArchPath(size, archHeight);

    canvas.drawPath(
      path,
      Paint()
        ..color = fillColor
        ..style = PaintingStyle.fill,
    );
    canvas.drawPath(
      path,
      Paint()
        ..color = borderColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidth,
    );
  }

  @override
  bool shouldRepaint(covariant _MihrabArchPainter oldDelegate) {
    return oldDelegate.fillColor != fillColor ||
        oldDelegate.borderColor != borderColor ||
        oldDelegate.strokeWidth != strokeWidth ||
        oldDelegate.archHeight != archHeight;
  }
}

/// Compact architectural status indicator (dot + label, rounded 6px frame, zero Material pills).
class IslamicStatusBadge extends StatelessWidget {
  final String label;
  final Color textColor;
  final Color backgroundColor;
  final Color? dotColor;
  final bool locked;

  const IslamicStatusBadge({
    super.key,
    required this.label,
    required this.textColor,
    required this.backgroundColor,
    this.dotColor,
    this.locked = false,
  });

  @override
  Widget build(BuildContext context) {
    return EditorialStatusText(
      label: label,
      color: dotColor ?? textColor,
      locked: locked,
    );
  }
}

/// Profile-style filled color circle role badge: T (Teacher), M (Manager), A (Admin).
class EditorialRoleBadge extends StatelessWidget {
  final String roleValue; // 'teacher' | 'manager' | 'super_admin'
  final bool isDark;
  final bool compact;

  const EditorialRoleBadge({
    super.key,
    required this.roleValue,
    required this.isDark,
    this.compact = false,
  });

  @override
  Widget build(BuildContext context) {
    final normalized = roleValue.trim().toLowerCase();
    final isManager = normalized == 'manager' || normalized == 'supervisor';
    final isAdmin = normalized == 'super_admin' || normalized == 'admin';

    final String code = isManager ? 'M' : (isAdmin ? 'A' : 'T');
    final String semanticTitle = isManager ? 'Manager' : (isAdmin ? 'Admin' : 'Teacher');

    final Color fillColor;
    final Color fgColor;
    if (isManager) {
      fillColor = isDark ? const Color(0xFF2563EB) : const Color(0xFF1D4ED8);
      fgColor = Colors.white;
    } else if (isAdmin) {
      fillColor = isDark ? const Color(0xFF475569) : const Color(0xFF334155);
      fgColor = Colors.white;
    } else {
      fillColor = EditorialTokens.primary(isDark);
      fgColor = EditorialTokens.ctaFg(isDark);
    }

    final double diameter = compact ? 22.0 : 28.0;

    return Tooltip(
      message: semanticTitle,
      child: Semantics(
        label: semanticTitle,
        child: Container(
          width: diameter,
          height: diameter,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: fillColor,
          ),
          child: Text(
            code,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: compact ? 11.5 : 13.5,
              fontWeight: FontWeight.w700,
              height: 1.0,
              color: fgColor,
            ),
          ),
        ),
      ),
    );
  }
}

/// Interactive bottom sheet allowing staff, teachers, managers, and admins to
/// switch between Light/Dark mode, 7 accessible themes, and 5 font pairings.
Future<void> openAppearanceCustomizerSheet(
  BuildContext context, {
  required bool isDarkMode,
  required VoidCallback onToggleLightDark,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (ctx) => AnimatedBuilder(
      animation: Listenable.merge([
        AppColors.themeNotifier,
        AppColors.fontNotifier,
      ]),
      builder: (sheetCtx, _) {
        final isDark = Theme.of(sheetCtx).brightness == Brightness.dark || isDarkMode;
        final activeTheme = AppColors.activeTheme;
        final activeFont = AppColors.activeFont;
        final sheetBg = EditorialTokens.surface(isDark);
        final mutedBg = EditorialTokens.surfaceMuted(isDark);
        final border = EditorialTokens.border(isDark);
        final textDark = EditorialTokens.text(isDark);
        final textSub = EditorialTokens.subText(isDark);
        final primary = EditorialTokens.primary(isDark);
        final mq = MediaQuery.of(sheetCtx);
        final maxHeight = (mq.size.height * 0.88).clamp(360.0, 820.0);

        return Container(
          decoration: BoxDecoration(
            color: sheetBg,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(18)),
            border: Border(top: BorderSide(color: border)),
          ),
          child: SafeArea(
            top: false,
            child: ConstrainedBox(
              constraints: BoxConstraints(maxHeight: maxHeight),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 10, 12, 8),
                    child: Column(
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
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Themes & Typography',
                                    style: EditorialTokens.serifDisplay(
                                      fontSize: 21,
                                      fontWeight: FontWeight.w700,
                                      color: textDark,
                                    ),
                                  ),
                                  Text(
                                    '7 accessible palettes · 5 curated font pairings',
                                    style: TextStyle(fontSize: 12.5, color: textSub),
                                  ),
                                ],
                              ),
                            ),
                            IconButton(
                              onPressed: () => Navigator.pop(sheetCtx),
                              icon: Icon(Icons.close_rounded, color: textSub, size: 20),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  Flexible(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(20, 4, 20, 22),
                      child: Center(
                        heightFactor: 1.0,
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 520),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              // Brightness toggle
                              Container(
                                padding: const EdgeInsets.all(12),
                                decoration: BoxDecoration(
                                  color: mutedBg,
                                  borderRadius: BorderRadius.circular(8),
                                  border: Border.all(color: border),
                                ),
                                child: Row(
                                  children: [
                                    Icon(
                                      isDark ? Icons.dark_mode_outlined : Icons.light_mode_outlined,
                                      color: primary,
                                      size: 20,
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            isDark ? 'Dark Mode Active' : 'Light Mode Active',
                                            style: TextStyle(
                                              fontSize: 13.5,
                                              fontWeight: FontWeight.w700,
                                              color: textDark,
                                            ),
                                          ),
                                          Text(
                                            'All 7 palettes calibrate contrast automatically',
                                            style: TextStyle(fontSize: 11.5, color: textSub),
                                          ),
                                        ],
                                      ),
                                    ),
                                    ElevatedButton(
                                      onPressed: () {
                                        onToggleLightDark();
                                      },
                                      style: ElevatedButton.styleFrom(
                                        backgroundColor: sheetBg,
                                        foregroundColor: textDark,
                                        elevation: 0,
                                        shadowColor: Colors.transparent,
                                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                                        shape: RoundedRectangleBorder(
                                          borderRadius: BorderRadius.circular(6),
                                        ),
                                      ),
                                      child: Text(
                                        isDark ? 'Switch Light' : 'Switch Dark',
                                        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(height: 18),
                              Text(
                                'Color Theme (7 Palettes)',
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w700,
                                  color: textDark,
                                ),
                              ),
                              const SizedBox(height: 8),
                              for (final theme in AppColors.allThemes) ...[
                                Padding(
                                  padding: const EdgeInsets.only(bottom: 8),
                                  child: InkWell(
                                    onTap: () => AppColors.setColorTheme(theme),
                                    borderRadius: BorderRadius.circular(8),
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
                                      decoration: BoxDecoration(
                                        color: activeTheme.id == theme.id ? mutedBg : sheetBg,
                                        borderRadius: BorderRadius.circular(8),
                                        border: Border.all(
                                          color: activeTheme.id == theme.id
                                              ? primary.withValues(alpha: isDark ? 0.36 : 0.32)
                                              : border,
                                          width: 1.0,
                                        ),
                                      ),
                                      child: Row(
                                        children: [
                                          // Preview swatch box showing background + accent contrast
                                          Container(
                                            width: 44,
                                            height: 36,
                                            decoration: BoxDecoration(
                                              color: isDark ? theme.darkBackground : theme.lightBackground,
                                              borderRadius: BorderRadius.circular(6),
                                              border: Border.all(
                                                color: isDark ? theme.darkBorderBright : theme.lightBorder,
                                              ),
                                            ),
                                            child: Row(
                                              mainAxisAlignment: MainAxisAlignment.center,
                                              children: [
                                                Text(
                                                  'Aa',
                                                  style: TextStyle(
                                                    fontSize: 13,
                                                    fontWeight: FontWeight.w800,
                                                    color: isDark ? theme.darkTextPrimary : theme.lightTextPrimary,
                                                  ),
                                                ),
                                                const SizedBox(width: 3),
                                                Container(
                                                  width: 8,
                                                  height: 16,
                                                  decoration: BoxDecoration(
                                                    color: isDark ? theme.darkPrimary : theme.lightPrimary,
                                                    borderRadius: BorderRadius.circular(2),
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                          const SizedBox(width: 12),
                                          Expanded(
                                            child: Column(
                                              crossAxisAlignment: CrossAxisAlignment.start,
                                              children: [
                                                Text(
                                                  theme.name,
                                                  style: TextStyle(
                                                    fontSize: 14,
                                                    fontWeight: FontWeight.w700,
                                                    color: textDark,
                                                  ),
                                                ),
                                                const SizedBox(height: 1),
                                                Text(
                                                  theme.subtitle,
                                                  maxLines: 2,
                                                  overflow: TextOverflow.ellipsis,
                                                  style: TextStyle(fontSize: 11.5, color: textSub),
                                                ),
                                              ],
                                            ),
                                          ),
                                          const SizedBox(width: 8),
                                          Icon(
                                            activeTheme.id == theme.id
                                                ? Icons.check_circle_rounded
                                                : Icons.radio_button_unchecked_rounded,
                                            color: activeTheme.id == theme.id ? primary : textSub,
                                            size: 20,
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                              const SizedBox(height: 12),
                              Text(
                                'Font Pairing (5 Styles)',
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w700,
                                  color: textDark,
                                ),
                              ),
                              const SizedBox(height: 8),
                              for (final fp in AppColors.fontPresets) ...[
                                Padding(
                                  padding: const EdgeInsets.only(bottom: 8),
                                  child: InkWell(
                                    onTap: () => AppColors.setFontPreset(fp),
                                    borderRadius: BorderRadius.circular(8),
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
                                      decoration: BoxDecoration(
                                        color: activeFont.id == fp.id ? mutedBg : sheetBg,
                                        borderRadius: BorderRadius.circular(8),
                                        border: Border.all(
                                          color: activeFont.id == fp.id
                                              ? primary.withValues(alpha: isDark ? 0.36 : 0.32)
                                              : border,
                                          width: 1.0,
                                        ),
                                      ),
                                      child: Row(
                                        children: [
                                          Expanded(
                                            child: Column(
                                              crossAxisAlignment: CrossAxisAlignment.start,
                                              children: [
                                                Text(
                                                  fp.name,
                                                  style: TextStyle(
                                                    fontFamily: fp.displayFont,
                                                    fontFamilyFallback: fp.displayFallback,
                                                    fontSize: 16,
                                                    fontWeight: FontWeight.w700,
                                                    color: textDark,
                                                  ),
                                                ),
                                                const SizedBox(height: 2),
                                                Text(
                                                  fp.subtitle,
                                                  style: TextStyle(
                                                    fontFamily: fp.bodyFont,
                                                    fontFamilyFallback: fp.bodyFallback,
                                                    fontSize: 12,
                                                    color: textSub,
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                          const SizedBox(width: 8),
                                          Icon(
                                            activeFont.id == fp.id
                                                ? Icons.check_circle_rounded
                                                : Icons.radio_button_unchecked_rounded,
                                            color: activeFont.id == fp.id ? primary : textSub,
                                            size: 20,
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              ],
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
  );
}
