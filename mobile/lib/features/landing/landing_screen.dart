// landing_screen.dart — Sanctuary Emerald & Illuminated Gold Institutional Web Landing Page.

import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../core/constants/app_colors.dart';
import '../../core/widgets/editorial_ui.dart';

class LandingScreen extends StatefulWidget {
  final void Function({int initialTab}) onOpenLogin;
  final bool isDarkMode;
  final VoidCallback onToggleTheme;

  const LandingScreen({
    super.key,
    required this.onOpenLogin,
    required this.isDarkMode,
    required this.onToggleTheme,
  });

  @override
  State<LandingScreen> createState() => _LandingScreenState();
}

class _LandingScreenState extends State<LandingScreen> {
  final ScrollController _scrollController = ScrollController();
  final GlobalKey _capabilitiesKey = GlobalKey();
  final GlobalKey _downloadsKey = GlobalKey();

  static const String _portalOrigin = 'https://icdl-attendance-portal.netlify.app';
  static const String _supabaseV1ApkUrl =
      'https://jgmjlxwufolvrltaqqpe.supabase.co/storage/v1/object/public/downloads/ICDL%20v1.apk';
  static const String _supabaseV1HyphenApkUrl =
      'https://jgmjlxwufolvrltaqqpe.supabase.co/storage/v1/object/public/downloads/ICDL-v1.apk';
  static const String _supabaseApkUrl =
      'https://jgmjlxwufolvrltaqqpe.supabase.co/storage/v1/object/public/downloads/ICDL.apk';
  static const String _supabaseArm64ApkUrl =
      'https://jgmjlxwufolvrltaqqpe.supabase.co/storage/v1/object/public/downloads/ICDL-arm64.apk';

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  void _scrollToSection(GlobalKey key) {
    final ctx = key.currentContext;
    if (ctx != null) {
      Scrollable.ensureVisible(
        ctx,
        duration: const Duration(milliseconds: 420),
        curve: Curves.easeOutCubic,
        alignment: 0.04,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = widget.isDarkMode;
    final bg = isDark ? AppColors.darkBackground : AppColors.lightBackground;
    final surface = isDark ? AppColors.darkCard : AppColors.lightCard;
    final mutedSurface = isDark ? AppColors.darkCardMuted : AppColors.lightCardMuted;
    final border = isDark ? AppColors.darkBorder : AppColors.lightBorder;
    final textDark = isDark ? AppColors.darkTextPrimary : AppColors.lightTextPrimary;
    final textSub = isDark ? AppColors.darkTextSecondary : AppColors.lightTextSecondary;
    final textMuted = isDark ? AppColors.darkTextMuted : AppColors.lightTextMuted;
    final brand = isDark ? AppColors.darkPrimary : AppColors.lightPrimary;

    return Scaffold(
      backgroundColor: bg,
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final w = constraints.maxWidth;
            final isDesktop = w >= 960;
            final isTablet = w >= 640 && w < 960;
            final isCompact = w < 380;
            final hPad = isDesktop ? 48.0 : (isTablet ? 32.0 : (isCompact ? 14.0 : 20.0));
            final brandColumn = Text(
              'ICDL',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: EditorialTokens.serifDisplay(
                fontSize: 18,
                color: textDark,
                letterSpacing: 0.5,
              ),
            );

            return SingleChildScrollView(
              controller: _scrollController,
              physics: const AlwaysScrollableScrollPhysics(),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Container(
                    decoration: BoxDecoration(
                      color: bg,
                      border: Border(bottom: BorderSide(color: border)),
                    ),
                    padding: EdgeInsets.symmetric(
                      horizontal: isDesktop ? 24 : (isCompact ? 10 : 16),
                      vertical: 14,
                    ),
                    child: Row(
                      children: [
                        Expanded(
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
                              SizedBox(width: isCompact ? 8 : 12),
                              Flexible(child: brandColumn),
                              if (isDesktop) ...[
                                SizedBox(width: w >= 1080 ? 36 : 20),
                                _headerLink('Workflows', () => _scrollToSection(_capabilitiesKey), textSub),
                                SizedBox(width: w >= 1080 ? 20 : 12),
                                _headerLink('Mobile App', () => _scrollToSection(_downloadsKey), textSub),
                              ],
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(
                              icon: Icon(
                                Icons.palette_outlined,
                                color: textSub,
                                size: isCompact ? 19 : 20,
                              ),
                              tooltip: 'Themes & Fonts',
                              style: IconButton.styleFrom(
                                minimumSize: Size(isCompact ? 34 : 40, 38),
                                padding: EdgeInsets.zero,
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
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
                                color: textSub,
                                size: isCompact ? 19 : 20,
                              ),
                              tooltip: isDark ? 'Switch to Light Mode' : 'Switch to Dark Mode',
                              style: IconButton.styleFrom(
                                minimumSize: Size(isCompact ? 34 : 40, 38),
                                padding: EdgeInsets.zero,
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              ),
                              onPressed: widget.onToggleTheme,
                            ),
                            SizedBox(width: isCompact ? 4 : 8),
                            SizedBox(
                              height: 38,
                              child: ElevatedButton.icon(
                                onPressed: () => widget.onOpenLogin(initialTab: 0),
                                icon: const Text(
                                  'Sign In',
                                  style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700),
                                ),
                                label: const Icon(Icons.arrow_forward_rounded, size: 15),
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: brand,
                                  foregroundColor: EditorialTokens.ctaFg(isDark),
                                  elevation: 0,
                                  padding: EdgeInsets.symmetric(horizontal: isCompact ? 10 : 14),
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),

                  ClipRect(
                    child: Stack(
                      children: [
                        Positioned.fill(
                          child: Image.asset(
                            'assets/images/hero_sanctuary.jpg',
                            fit: BoxFit.cover,
                            alignment: Alignment.centerLeft,
                            errorBuilder: (_, _, _) => ColoredBox(color: bg),
                          ),
                        ),
                        Positioned.fill(
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.centerLeft,
                                end: Alignment.centerRight,
                                colors: isDark
                                    ? [
                                        bg.withValues(alpha: 0.42),
                                        bg.withValues(alpha: 0.78),
                                        bg.withValues(alpha: 0.90),
                                      ]
                                    : [
                                        bg.withValues(alpha: 0.84),
                                        bg.withValues(alpha: 0.92),
                                        bg.withValues(alpha: 0.96),
                                      ],
                                stops: const [0.0, 0.48, 1.0],
                              ),
                            ),
                          ),
                        ),
                        Positioned.fill(
                          child: CustomPaint(
                            painter: _SanctuaryHeroBackdropPainter(
                              isDark: isDark,
                              bg: bg,
                              primary: brand,
                              gold: EditorialTokens.gold(isDark),
                            ),
                          ),
                        ),
                        Container(
                          padding: EdgeInsets.fromLTRB(
                            hPad,
                            isDesktop ? 88 : (isTablet ? 52 : 28),
                            hPad,
                            isDesktop ? 92 : (isTablet ? 56 : 32),
                          ),
                          decoration: BoxDecoration(
                            border: Border(bottom: BorderSide(color: border)),
                          ),
                          child: Center(
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 740),
                              child: _buildCenteredSanctuaryHero(
                                isDesktop: isDesktop,
                                isTablet: isTablet,
                                isDark: isDark,
                                brand: brand,
                                mutedSurface: mutedSurface,
                                border: border,
                                textDark: textDark,
                                textSub: textSub,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),

                  Container(
                    key: _capabilitiesKey,
                    padding: EdgeInsets.symmetric(
                      horizontal: hPad,
                      vertical: isDesktop ? 56 : 28,
                    ),
                    decoration: BoxDecoration(
                      color: surface,
                      border: Border(bottom: BorderSide(color: border)),
                    ),
                    child: Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 1120),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Core Workflows',
                              style: EditorialTokens.serifDisplay(
                                fontSize: isDesktop ? 28 : 21,
                                color: textDark,
                                letterSpacing: -0.3,
                                height: 1.15,
                              ),
                            ),
                            SizedBox(height: isDesktop ? 24 : 16),
                            isDesktop
                                ? IntrinsicHeight(
                                    child: Row(
                                      crossAxisAlignment: CrossAxisAlignment.stretch,
                                      children: [
                                        Expanded(
                                          child: _buildCapabilityColumn(
                                            title: 'Campus GPS Check-In',
                                            body:
                                                'Verify campus presence for each assigned shift.',
                                            icon: Icons.my_location_outlined,
                                            brand: brand,
                                            textDark: textDark,
                                            textSub: textSub,
                                          ),
                                        ),
                                        Container(width: 1, color: border, margin: const EdgeInsets.symmetric(horizontal: 28)),
                                        Expanded(
                                          child: _buildCapabilityColumn(
                                            title: 'Shift Leave & Reminders',
                                            body:
                                                'Per-shift leaves and closed-app class alerts.',
                                            icon: Icons.notifications_active_outlined,
                                            brand: brand,
                                            textDark: textDark,
                                            textSub: textSub,
                                          ),
                                        ),
                                        Container(width: 1, color: border, margin: const EdgeInsets.symmetric(horizontal: 28)),
                                        Expanded(
                                          child: _buildCapabilityColumn(
                                            title: 'Excel (.xls) Reports',
                                            body:
                                                'Export formatted faculty attendance sheets anytime.',
                                            icon: Icons.table_chart_outlined,
                                            brand: brand,
                                            textDark: textDark,
                                            textSub: textSub,
                                          ),
                                        ),
                                      ],
                                    ),
                                  )
                                : Column(
                                    crossAxisAlignment: CrossAxisAlignment.stretch,
                                    children: [
                                      _buildCapabilityColumn(
                                        title: 'Campus GPS Check-In',
                                        body:
                                            'Verify campus presence for each assigned shift.',
                                        icon: Icons.my_location_outlined,
                                        brand: brand,
                                        textDark: textDark,
                                        textSub: textSub,
                                      ),
                                      Divider(height: 24, color: border),
                                      _buildCapabilityColumn(
                                        title: 'Shift Leave & Reminders',
                                        body:
                                            'Per-shift leaves and closed-app class alerts.',
                                        icon: Icons.notifications_active_outlined,
                                        brand: brand,
                                        textDark: textDark,
                                        textSub: textSub,
                                      ),
                                      Divider(height: 24, color: border),
                                      _buildCapabilityColumn(
                                        title: 'Excel (.xls) Reports',
                                        body:
                                            'Export formatted faculty attendance sheets anytime.',
                                        icon: Icons.table_chart_outlined,
                                        brand: brand,
                                        textDark: textDark,
                                        textSub: textSub,
                                      ),
                                    ],
                                  ),
                          ],
                        ),
                      ),
                    ),
                  ),

                  Container(
                    key: _downloadsKey,
                    padding: EdgeInsets.symmetric(
                      horizontal: hPad,
                      vertical: isDesktop ? 60 : 28,
                    ),
                    color: bg,
                    child: Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 1180),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Install App',
                              style: EditorialTokens.serifDisplay(
                                fontSize: isDesktop ? 28 : 21,
                                color: textDark,
                                letterSpacing: -0.35,
                              ),
                            ),
                            SizedBox(height: isDesktop ? 24 : 16),
                            isDesktop
                                ? IntrinsicHeight(
                                    child: Row(
                                      crossAxisAlignment: CrossAxisAlignment.stretch,
                                      children: [
                                        Expanded(
                                          child: _buildDistributionCard(
                                            icon: Icons.android_rounded,
                                            tag: 'ANDROID 7+',
                                            title: 'Download for Android',
                                            body:
                                                'Native APK with closed-app alerts and 10m GPS check-in.',
                                            buttonLabel: 'Download APK',
                                            isPrimary: true,
                                            brand: brand,
                                            surface: surface,
                                            border: border,
                                            textDark: textDark,
                                            textSub: textSub,
                                            onPressed: () => _handleAndroidDownload(context),
                                          ),
                                        ),
                                        const SizedBox(width: 24),
                                        Expanded(
                                          child: _buildDistributionCard(
                                            icon: Icons.apple_rounded,
                                            tag: 'IOS 16.4+ PWA',
                                            title: 'Web App for iOS',
                                            body:
                                                'Add to Home Screen in Safari for push reminders.',
                                            buttonLabel: 'iOS Web App Guide',
                                            isPrimary: false,
                                            brand: brand,
                                            surface: surface,
                                            border: border,
                                            textDark: textDark,
                                            textSub: textSub,
                                            onPressed: () => _showIosInstallModal(context),
                                          ),
                                        ),
                                      ],
                                    ),
                                  )
                                : Column(
                                    crossAxisAlignment: CrossAxisAlignment.stretch,
                                    children: [
                                      _buildDistributionCard(
                                        icon: Icons.android_rounded,
                                        tag: 'ANDROID 7+',
                                        title: 'Download for Android',
                                        body:
                                            'Native APK with closed-app alerts and 10m GPS check-in.',
                                        buttonLabel: 'Download APK',
                                        isPrimary: true,
                                        isCompact: true,
                                        brand: brand,
                                        surface: surface,
                                        border: border,
                                        textDark: textDark,
                                        textSub: textSub,
                                        onPressed: () => _handleAndroidDownload(context),
                                      ),
                                      const SizedBox(height: 12),
                                      _buildDistributionCard(
                                        icon: Icons.apple_rounded,
                                        tag: 'IOS 16.4+ PWA',
                                        title: 'Web App for iOS',
                                        body:
                                            'Add to Home Screen in Safari for push reminders.',
                                        buttonLabel: 'iOS Web App Guide',
                                        isPrimary: false,
                                        isCompact: true,
                                        brand: brand,
                                        surface: surface,
                                        border: border,
                                        textDark: textDark,
                                        textSub: textSub,
                                        onPressed: () => _showIosInstallModal(context),
                                      ),
                                    ],
                                  ),
                          ],
                        ),
                      ),
                    ),
                  ),

                  // ------------------------------------------------------------
                  // MINIMAL ARCHITECTURAL FOOTER
                  // ------------------------------------------------------------
                  Container(
                    padding: EdgeInsets.symmetric(horizontal: hPad, vertical: 24),
                    decoration: BoxDecoration(
                      color: surface,
                      border: Border(top: BorderSide(color: border)),
                    ),
                    child: Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 1180),
                        child: Wrap(
                          alignment: WrapAlignment.spaceBetween,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          spacing: 16,
                          runSpacing: 8,
                          children: [
                            Text(
                              'ICDL · Islamic Centre of Dawah & Learning',
                              style: TextStyle(fontSize: 12.5, color: textMuted),
                            ),
                            EditorialTextAction(
                              label: 'Portal Access',
                              trailingIcon: Icons.arrow_forward_rounded,
                              onPressed: () => widget.onOpenLogin(initialTab: 0),
                              color: brand,
                              isDark: isDark,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _headerLink(String label, VoidCallback onTap, Color textColor) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(4),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
        child: Text(
          label,
          style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: textColor),
        ),
      ),
    );
  }

  Widget _buildCenteredSanctuaryHero({
    required bool isDesktop,
    required bool isTablet,
    required bool isDark,
    required Color brand,
    required Color mutedSurface,
    required Color border,
    required Color textDark,
    required Color textSub,
  }) {
    final gold = EditorialTokens.gold(isDark);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        EditorialEntrance(
          index: 0,
          child: Text(
            'بِسْمِ ٱللَّٰهِ ٱلرَّحْمَٰنِ ٱلرَّحِيمِ',
            textDirection: TextDirection.rtl,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontFamily: 'Amiri',
              fontFamilyFallback: const ['NotoNaskhArabic', 'serif'],
              fontSize: isDesktop ? 30 : 21,
              fontWeight: FontWeight.w700,
              color: gold,
              height: 1.5,
            ),
          ),
        ),
        SizedBox(height: isDesktop ? 12 : 8),
        _buildOrnamentDivider(gold: gold, border: border),
        SizedBox(height: isDesktop ? 22 : 14),
        EditorialEntrance(
          index: 1,
          child: Text(
            'Faculty Attendance &\nAcademic Oversight',
            textAlign: TextAlign.center,
            style: EditorialTokens.serifDisplay(
              fontSize: isDesktop ? 50 : (isTablet ? 38 : 27),
              color: textDark,
              letterSpacing: -0.6,
              height: 1.1,
            ),
          ),
        ),
        SizedBox(height: isDesktop ? 16 : 10),
        EditorialEntrance(
          index: 2,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: Text(
              'Verified GPS shift check-ins, closed-app alerts, and Excel attendance reports.',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: isDesktop ? 16 : 13.5,
                height: 1.5,
                color: textSub,
              ),
            ),
          ),
        ),
        SizedBox(height: isDesktop ? 22 : 14),
        _buildOrnamentDivider(gold: gold, border: border),
        SizedBox(height: isDesktop ? 28 : 18),
        EditorialEntrance(
          index: 3,
          child: Wrap(
            alignment: WrapAlignment.center,
            spacing: 12,
            runSpacing: 12,
            children: [
              SizedBox(
                height: 46,
                child: ElevatedButton.icon(
                  onPressed: () => widget.onOpenLogin(initialTab: 0),
                  icon: const Text(
                    'Access Portal',
                    style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
                  ),
                  label: const Icon(Icons.arrow_forward_rounded, size: 16),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: brand,
                    foregroundColor: EditorialTokens.ctaFg(isDark),
                    elevation: 0,
                    padding: const EdgeInsets.symmetric(horizontal: 22),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                  ),
                ),
              ),
              SizedBox(
                height: 46,
                child: ElevatedButton.icon(
                  onPressed: () => _scrollToSection(_capabilitiesKey),
                  icon: Icon(Icons.arrow_downward_rounded, size: 15, color: textDark),
                  label: Text(
                    'Learn More',
                    style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: textDark),
                  ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: mutedSurface,
                    foregroundColor: textDark,
                    elevation: 0,
                    shadowColor: Colors.transparent,
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildOrnamentDivider({required Color gold, required Color border}) {
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 260),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Expanded(
            child: Container(
              height: 1,
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: [border.withValues(alpha: 0), gold.withValues(alpha: 0.45)],
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Transform.rotate(
              angle: math.pi / 4,
              child: Container(
                width: 6,
                height: 6,
                color: gold.withValues(alpha: 0.72),
              ),
            ),
          ),
          Expanded(
            child: Container(
              height: 1,
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: [gold.withValues(alpha: 0.45), border.withValues(alpha: 0)],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCapabilityColumn({
    required String title,
    required String body,
    required IconData icon,
    required Color brand,
    required Color textDark,
    required Color textSub,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 20, color: brand),
        const SizedBox(height: 12),
        Text(
          title,
          style: TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w700,
            letterSpacing: -0.2,
            color: textDark,
          ),
        ),
        const SizedBox(height: 8),
        Text(
          body,
          style: TextStyle(fontSize: 14, height: 1.55, color: textSub),
        ),
      ],
    );
  }

  Widget _buildDistributionCard({
    required IconData icon,
    required String tag,
    required String title,
    required String body,
    required String buttonLabel,
    required bool isPrimary,
    bool isCompact = false,
    required Color brand,
    required Color surface,
    required Color border,
    required Color textDark,
    required Color textSub,
    required VoidCallback onPressed,
  }) {
    return Container(
      padding: EdgeInsets.all(isCompact ? 16 : 24),
      decoration: BoxDecoration(
        color: surface,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 19, color: isPrimary ? brand : textDark),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  tag,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.9,
                    color: textSub,
                  ),
                ),
              ),
            ],
          ),
          SizedBox(height: isCompact ? 10 : 14),
          Text(
            title,
            style: TextStyle(
              fontSize: isCompact ? 17.5 : 20,
              fontWeight: FontWeight.w700,
              letterSpacing: -0.3,
              color: textDark,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            body,
            style: TextStyle(fontSize: isCompact ? 13 : 14, height: 1.45, color: textSub),
          ),
          SizedBox(height: isCompact ? 14 : 22),
          SizedBox(
            height: isCompact ? 40 : 44,
            child: isPrimary
                ? ElevatedButton.icon(
                    onPressed: onPressed,
                    icon: const Icon(Icons.download_rounded, size: 17),
                    label: Text(
                      buttonLabel,
                      style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700),
                    ),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: brand,
                      foregroundColor: EditorialTokens.ctaFg(widget.isDarkMode),
                      elevation: 0,
                      padding: const EdgeInsets.symmetric(horizontal: 18),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
                    ),
                  )
                : ElevatedButton.icon(
                    onPressed: onPressed,
                    icon: Icon(Icons.open_in_new_rounded, size: 16, color: textDark),
                    label: Text(
                      buttonLabel,
                      style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: textDark),
                    ),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: EditorialTokens.surfaceMuted(widget.isDarkMode),
                      foregroundColor: textDark,
                      elevation: 0,
                      shadowColor: Colors.transparent,
                      padding: const EdgeInsets.symmetric(horizontal: 18),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
                    ),
                  ),
          ),
        ],
      ),
    );
  }

  String _resolvedOrigin() {
    if (kIsWeb) {
      final base = Uri.base;
      if (base.hasScheme && base.host.isNotEmpty) {
        return base.origin;
      }
    }
    return _portalOrigin;
  }

  Future<void> _handleAndroidDownload(BuildContext context) async {
    final origin = _resolvedOrigin();
    final candidates = [
      Uri.parse('$origin/downloads/ICDL%20v1.apk'),
      Uri.parse('$origin/downloads/ICDL.apk'),
      Uri.parse(_supabaseV1ApkUrl),
      Uri.parse(_supabaseV1HyphenApkUrl),
      Uri.parse(_supabaseApkUrl),
      Uri.parse(_supabaseArm64ApkUrl),
    ];

    for (final uri in candidates) {
      try {
        final head = await http.head(uri).timeout(const Duration(seconds: 4));
        final contentType = (head.headers['content-type'] ?? '').toLowerCase();
        if (head.statusCode >= 200 &&
            head.statusCode < 300 &&
            !contentType.contains('text/html')) {
          await launchUrl(uri, mode: LaunchMode.externalApplication);
          return;
        }
      } catch (_) {}
    }

    if (!context.mounted) return;
    _showAndroidInstallModal(context, _supabaseV1ApkUrl);
  }

  void _showAndroidInstallModal(BuildContext context, String apkUrl) {
    final isDark = widget.isDarkMode;
    final textDark = isDark ? AppColors.darkTextPrimary : AppColors.lightTextPrimary;
    final textSub = isDark ? AppColors.darkTextSecondary : AppColors.lightTextSecondary;
    final brand = EditorialTokens.primary(isDark);

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: isDark ? AppColors.darkCard : AppColors.lightCard,
        title: Row(
          children: [
            Icon(Icons.android_rounded, color: brand, size: 22),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'Download for Android',
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold, color: textDark),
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
                'Choose either option on your Android device:',
                style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: textDark),
              ),
              const SizedBox(height: 12),
              _installStepRow(
                '1',
                'Instant Web App (Chrome): Open $_portalOrigin in Chrome -> tap menu -> Install app / Add to Home screen.',
                brand,
                textSub,
              ),
              const SizedBox(height: 10),
              _installStepRow(
                '2',
                'Standalone APK (ICDL v1.apk): Install directly from ICDL Administration or download from storage ($apkUrl).',
                brand,
                textSub,
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () {
              Clipboard.setData(const ClipboardData(text: _portalOrigin));
              Navigator.pop(ctx);
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('Portal link copied!')),
              );
            },
            child: Text('Copy Portal Link', style: TextStyle(color: brand, fontWeight: FontWeight.w700)),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx),
            style: ElevatedButton.styleFrom(
              backgroundColor: brand,
              foregroundColor: EditorialTokens.ctaFg(isDark),
            ),
            child: const Text('Done', style: TextStyle(fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );
  }

  void _showIosInstallModal(BuildContext context) {
    final isDark = widget.isDarkMode;
    final textDark = isDark ? AppColors.darkTextPrimary : AppColors.lightTextPrimary;
    final textSub = isDark ? AppColors.darkTextSecondary : AppColors.lightTextSecondary;
    final brand = EditorialTokens.primary(isDark);

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: isDark ? AppColors.darkCard : AppColors.lightCard,
        title: Row(
          children: [
            Icon(Icons.apple, color: textDark, size: 22),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'iOS Web App (iPhone & iPad)',
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold, color: textDark),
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
                'ICDL runs directly on Apple devices as a full-screen Safari Web App:',
                style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: textDark),
              ),
              const SizedBox(height: 12),
              _installStepRow('1', 'Open $_portalOrigin in Safari on your iPhone or iPad.', brand, textSub),
              const SizedBox(height: 8),
              _installStepRow('2', 'Tap the Share button in Safari\'s toolbar.', brand, textSub),
              const SizedBox(height: 8),
              _installStepRow('3', 'Tap "Add to Home Screen", then tap "Add" to launch full screen.', brand, textSub),
              const SizedBox(height: 8),
              _installStepRow(
                '4',
                'Alerts: open the Home Screen app, sign in once, and allow closed-app shift reminders.',
                brand,
                textSub,
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () {
              Clipboard.setData(const ClipboardData(text: _portalOrigin));
              Navigator.pop(ctx);
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('Portal link copied!')),
              );
            },
            child: Text('Copy Link', style: TextStyle(color: brand, fontWeight: FontWeight.w700)),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx),
            style: ElevatedButton.styleFrom(
              backgroundColor: brand,
              foregroundColor: EditorialTokens.ctaFg(widget.isDarkMode),
            ),
            child: const Text('Got it', style: TextStyle(fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );
  }

  Widget _installStepRow(String step, String text, Color brand, Color textSub) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 22,
          height: 22,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: brand.withValues(alpha: 0.14),
            borderRadius: BorderRadius.circular(4),
          ),
          child: Text(
            step,
            style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: brand),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Text(text, style: TextStyle(fontSize: 13, height: 1.45, color: textSub)),
        ),
      ],
    );
  }
}

/// Soft theme-reactive ambient lighting overlay for the Sanctuary hero canvas.
class _SanctuaryHeroBackdropPainter extends CustomPainter {
  final bool isDark;
  final Color bg;
  final Color primary;
  final Color gold;

  const _SanctuaryHeroBackdropPainter({
    required this.isDark,
    required this.bg,
    required this.primary,
    required this.gold,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final glowCenter = Offset(size.width * 0.16, size.height * 0.42);
    final glowRadius = math.max(size.width, size.height) * 0.55;
    canvas.drawRect(
      rect,
      Paint()
        ..shader = RadialGradient(
          center: Alignment(
            (glowCenter.dx / math.max(size.width, 1)) * 2 - 1,
            (glowCenter.dy / math.max(size.height, 1)) * 2 - 1,
          ),
          radius: glowRadius / math.max(size.width, 1),
          colors: [
            gold.withValues(alpha: isDark ? 0.12 : 0.05),
            primary.withValues(alpha: isDark ? 0.07 : 0.04),
            bg.withValues(alpha: 0),
          ],
          stops: const [0.0, 0.45, 1.0],
        ).createShader(rect),
    );
  }

  @override
  bool shouldRepaint(covariant _SanctuaryHeroBackdropPainter oldDelegate) {
    return oldDelegate.isDark != isDark ||
        oldDelegate.bg != bg ||
        oldDelegate.primary != primary ||
        oldDelegate.gold != gold;
  }
}
