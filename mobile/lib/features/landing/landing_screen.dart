// landing_screen.dart — Sanctuary Emerald & Illuminated Gold Institutional Web Landing Page.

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
    final softBrand = isDark ? AppColors.darkEmeraldSoft : AppColors.emeraldSoft;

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
            final brandColumn = Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'ICDL',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: EditorialTokens.serifDisplay(
                    fontSize: 16,
                    color: textDark,
                    letterSpacing: 0.6,
                  ),
                ),
                Text(
                  'FACULTY OPERATIONS',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 9.5,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 1.0,
                    color: textMuted,
                  ),
                ),
              ],
            );

            return SingleChildScrollView(
              controller: _scrollController,
              physics: const AlwaysScrollableScrollPhysics(),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // ------------------------------------------------------------
                  // TOP STUDIO BAR
                  // ------------------------------------------------------------
                  Container(
                    decoration: BoxDecoration(
                      color: bg,
                      border: Border(bottom: BorderSide(color: border)),
                    ),
                    padding: EdgeInsets.symmetric(horizontal: hPad, vertical: 14),
                    child: Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 1180),
                        child: Row(
                          children: [
                            Container(
                              width: 36,
                              height: 36,
                              padding: const EdgeInsets.all(2),
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(6),
                                color: EditorialTokens.gold(isDark),
                                border: Border.all(
                                  color: EditorialTokens.gold(isDark).withValues(alpha: 0.7),
                                ),
                              ),
                              child: Container(
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(6),
                                  color: Colors.white,
                                ),
                                clipBehavior: Clip.antiAlias,
                                child: Image.asset('assets/images/logo.png', fit: BoxFit.cover),
                              ),
                            ),
                            SizedBox(width: isCompact ? 8 : 12),
                            if (!isDesktop)
                              Expanded(child: brandColumn)
                            else ...[
                              Flexible(child: brandColumn),
                              SizedBox(width: w >= 1080 ? 44 : 20),
                              _headerLink('Capabilities', () => _scrollToSection(_capabilitiesKey), textSub),
                              SizedBox(width: w >= 1080 ? 24 : 12),
                              _headerLink('Mobile App', () => _scrollToSection(_downloadsKey), textSub),
                              const Spacer(),
                            ],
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
                      ),
                    ),
                  ),

                  // ------------------------------------------------------------
                  // SECTION 1: ASYMMETRIC STUDIO HERO + PRODUCT BENTO
                  // ------------------------------------------------------------
                  IslamicLatticeBackground(
                    isDark: isDark,
                    child: Container(
                      padding: EdgeInsets.fromLTRB(
                        hPad,
                        isDesktop ? 76 : 44,
                        hPad,
                        isDesktop ? 84 : 48,
                      ),
                      decoration: BoxDecoration(
                        border: Border(bottom: BorderSide(color: border)),
                      ),
                      child: Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 1180),
                          child: isDesktop
                              ? Row(
                                  crossAxisAlignment: CrossAxisAlignment.center,
                                  children: [
                                    Expanded(
                                      flex: 7,
                                      child: _buildHeroCopy(
                                        isDesktop: true,
                                        isDark: isDark,
                                        brand: brand,
                                        border: border,
                                        surface: surface,
                                        textDark: textDark,
                                        textSub: textSub,
                                        textMuted: textMuted,
                                      ),
                                    ),
                                    const SizedBox(width: 56),
                                    Expanded(
                                      flex: 6,
                                      child: _buildProductBentoPreview(
                                        isDark: isDark,
                                        surface: surface,
                                        mutedSurface: mutedSurface,
                                        softBrand: softBrand,
                                        border: border,
                                        brand: brand,
                                        textDark: textDark,
                                        textSub: textSub,
                                        textMuted: textMuted,
                                      ),
                                    ),
                                  ],
                                )
                              : Column(
                                  crossAxisAlignment: CrossAxisAlignment.stretch,
                                  children: [
                                    _buildHeroCopy(
                                      isDesktop: false,
                                      isDark: isDark,
                                      brand: brand,
                                      border: border,
                                      surface: surface,
                                      textDark: textDark,
                                      textSub: textSub,
                                      textMuted: textMuted,
                                    ),
                                    const SizedBox(height: 36),
                                    _buildProductBentoPreview(
                                      isDark: isDark,
                                      surface: surface,
                                      mutedSurface: mutedSurface,
                                      softBrand: softBrand,
                                      border: border,
                                      brand: brand,
                                      textDark: textDark,
                                      textSub: textSub,
                                      textMuted: textMuted,
                                    ),
                                  ],
                                ),
                        ),
                      ),
                    ),
                  ),

                  // ------------------------------------------------------------
                  // SECTION 2: PORTAL CAPABILITIES (NUMBERED 01 / 02 / 03 GRID)
                  // ------------------------------------------------------------
                  Container(
                    key: _capabilitiesKey,
                    padding: EdgeInsets.symmetric(
                      horizontal: hPad,
                      vertical: isDesktop ? 76 : 48,
                    ),
                    decoration: BoxDecoration(
                      color: surface,
                      border: Border(bottom: BorderSide(color: border)),
                    ),
                    child: Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 1180),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'PORTAL CAPABILITIES',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                letterSpacing: 1.4,
                                color: brand,
                              ),
                            ),
                            const SizedBox(height: 10),
                            Text(
                              'Designed for Academic Reliability',
                              style: EditorialTokens.serifDisplay(
                                fontSize: isDesktop ? 32 : 24,
                                color: textDark,
                                letterSpacing: -0.4,
                                height: 1.14,
                              ),
                            ),
                            const SizedBox(height: 36),
                            isDesktop
                                ? IntrinsicHeight(
                                    child: Row(
                                      crossAxisAlignment: CrossAxisAlignment.stretch,
                                      children: [
                                        Expanded(
                                          child: _buildCapabilityColumn(
                                            numLabel: '01',
                                            eyebrow: 'SHIFT-BASED CHECK-IN',
                                            title: 'Campus Perimeter & Dual Stamp',
                                            body:
                                                'Strictly tied to assigned timetable shifts with 10-meter campus verification on both class check-in and check-out.',
                                            icon: Icons.my_location_outlined,
                                            brand: brand,
                                            textDark: textDark,
                                            textSub: textSub,
                                          ),
                                        ),
                                        Container(width: 1, color: border, margin: const EdgeInsets.symmetric(horizontal: 28)),
                                        Expanded(
                                          child: _buildCapabilityColumn(
                                            numLabel: '02',
                                            eyebrow: 'CLOSED-APP DELIVERY',
                                            title: 'Three-Layer Class Alerts',
                                            body:
                                                'Server-scheduled Web Push and native Android, Huawei, and iOS notifications arrive at -15m before start and -10m before checkout.',
                                            icon: Icons.notifications_active_outlined,
                                            brand: brand,
                                            textDark: textDark,
                                            textSub: textSub,
                                          ),
                                        ),
                                        Container(width: 1, color: border, margin: const EdgeInsets.symmetric(horizontal: 28)),
                                        Expanded(
                                          child: _buildCapabilityColumn(
                                            numLabel: '03',
                                            eyebrow: 'ADMINISTRATION LEDGER',
                                            title: 'Multi-Sheet Excel (.xls) Export',
                                            body:
                                                'Export consolidated faculty summaries, timestamped shift logs, and approved leaves directly to Excel across Web and Android.',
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
                                        numLabel: '01',
                                        eyebrow: 'SHIFT-BASED CHECK-IN',
                                        title: 'Campus Perimeter & Dual Stamp',
                                        body:
                                            'Strictly tied to assigned timetable shifts with 10-meter campus verification on both class check-in and check-out.',
                                        icon: Icons.my_location_outlined,
                                        brand: brand,
                                        textDark: textDark,
                                        textSub: textSub,
                                      ),
                                      Divider(height: 40, color: border),
                                      _buildCapabilityColumn(
                                        numLabel: '02',
                                        eyebrow: 'CLOSED-APP DELIVERY',
                                        title: 'Three-Layer Class Alerts',
                                        body:
                                            'Server-scheduled Web Push and native Android, Huawei, and iOS notifications arrive at -15m before start and -10m before checkout.',
                                        icon: Icons.notifications_active_outlined,
                                        brand: brand,
                                        textDark: textDark,
                                        textSub: textSub,
                                      ),
                                      Divider(height: 40, color: border),
                                      _buildCapabilityColumn(
                                        numLabel: '03',
                                        eyebrow: 'ADMINISTRATION LEDGER',
                                        title: 'Multi-Sheet Excel (.xls) Export',
                                        body:
                                            'Export consolidated faculty summaries, timestamped shift logs, and approved leaves directly to Excel across Web and Android.',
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

                  // ------------------------------------------------------------
                  // SECTION 3: MOBILE DISTRIBUTION (ANDROID APK & IOS PWA)
                  // ------------------------------------------------------------
                  Container(
                    key: _downloadsKey,
                    padding: EdgeInsets.symmetric(
                      horizontal: hPad,
                      vertical: isDesktop ? 76 : 48,
                    ),
                    color: bg,
                    child: Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 1180),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'MOBILE ACCESS',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                letterSpacing: 1.4,
                                color: brand,
                              ),
                            ),
                            const SizedBox(height: 10),
                            Text(
                              'Install on Your Device',
                              style: EditorialTokens.serifDisplay(
                                fontSize: isDesktop ? 30 : 24,
                                color: textDark,
                                letterSpacing: -0.35,
                              ),
                            ),
                            const SizedBox(height: 28),
                            isDesktop
                                ? IntrinsicHeight(
                                    child: Row(
                                      crossAxisAlignment: CrossAxisAlignment.stretch,
                                      children: [
                                        Expanded(
                                          child: _buildDistributionCard(
                                            icon: Icons.android_rounded,
                                            tag: 'NATIVE APK · ANDROID 7+',
                                            title: 'Download for Android',
                                            body:
                                                'Install ICDL v1.apk for native background alarms, Huawei/Honor setup support, and 10m GPS shift check-in.',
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
                                            tag: 'SAFARI PWA · IOS 16.4+',
                                            title: 'Web App for iOS',
                                            body:
                                                'Add ICDL directly to your iPhone or iPad Home Screen for full-screen launch and Safari Web Push class reminders.',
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
                                        tag: 'NATIVE APK · ANDROID 7+',
                                        title: 'Download for Android',
                                        body:
                                            'Install ICDL v1.apk for native background alarms, Huawei/Honor setup support, and 10m GPS shift check-in.',
                                        buttonLabel: 'Download APK',
                                        isPrimary: true,
                                        brand: brand,
                                        surface: surface,
                                        border: border,
                                        textDark: textDark,
                                        textSub: textSub,
                                        onPressed: () => _handleAndroidDownload(context),
                                      ),
                                      const SizedBox(height: 16),
                                      _buildDistributionCard(
                                        icon: Icons.apple_rounded,
                                        tag: 'SAFARI PWA · IOS 16.4+',
                                        title: 'Web App for iOS',
                                        body:
                                            'Add ICDL directly to your iPhone or iPad Home Screen for full-screen launch and Safari Web Push class reminders.',
                                        buttonLabel: 'iOS Web App Guide',
                                        isPrimary: false,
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

  Widget _buildHeroCopy({
    required bool isDesktop,
    required bool isDark,
    required Color brand,
    required Color border,
    required Color surface,
    required Color textDark,
    required Color textSub,
    required Color textMuted,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        EditorialEntrance(
          index: 0,
          child: Text(
            'بِسْمِ ٱللَّٰهِ ٱلرَّحْمَٰنِ ٱلرَّحِيمِ',
            textDirection: TextDirection.rtl,
            style: EditorialTokens.serifDisplay(
              fontSize: 24,
              color: EditorialTokens.gold(isDark),
              height: 1.6,
            ),
          ),
        ),
        const SizedBox(height: 18),
        EditorialEntrance(
          index: 1,
          child: Text(
            'Faculty Attendance &\nAcademic Oversight',
            style: EditorialTokens.serifDisplay(
              fontSize: isDesktop ? 48 : 34,
              color: textDark,
              letterSpacing: -0.6,
              height: 1.08,
            ),
          ),
        ),
        const SizedBox(height: 18),
        EditorialEntrance(
          index: 2,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 500),
            child: Text(
              'Verified campus check-in and check-out per class shift, reliable closed-app reminders, and unified Excel reporting for faculty and administration.',
              style: TextStyle(
                fontSize: isDesktop ? 16 : 15,
                height: 1.55,
                color: textSub,
              ),
            ),
          ),
        ),
        const SizedBox(height: 28),
        EditorialEntrance(
          index: 3,
          child: Wrap(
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
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
                  ),
                ),
              ),
              SizedBox(
                height: 46,
                child: OutlinedButton.icon(
                  onPressed: () => _scrollToSection(_capabilitiesKey),
                  icon: Icon(Icons.arrow_downward_rounded, size: 15, color: textDark),
                  label: Text(
                    'Learn More',
                    style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: textDark),
                  ),
                  style: OutlinedButton.styleFrom(
                    backgroundColor: surface,
                    side: BorderSide(color: border),
                    padding: const EdgeInsets.symmetric(horizontal: 18),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildProductBentoPreview({
    required bool isDark,
    required Color surface,
    required Color mutedSurface,
    required Color softBrand,
    required Color border,
    required Color brand,
    required Color textDark,
    required Color textSub,
    required Color textMuted,
  }) {
    return EditorialEntrance(
      index: 2,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Primary live shift preview specimen wrapped in Mihrab Sanctuary Arch
          IslamicArchCard(
            isDark: isDark,
            backgroundColor: surface,
            borderColor: border,
            archHeight: 22.0,
            padding: const EdgeInsets.fromLTRB(22, 36, 22, 22),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 7,
                      height: 7,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: EditorialTokens.present(isDark),
                      ),
                    ),
                    const SizedBox(width: 7),
                    Expanded(
                      child: Text(
                        'SHIFT VERIFIED · MAIN DARSGAH',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.9,
                          color: brand,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      '3.4m',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: textMuted,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Text(
                  'Arabic Language & Grammar',
                  style: EditorialTokens.serifDisplay(
                    fontSize: 20,
                    color: textDark,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  '06:00 PM – 07:00 PM · Evening Shift',
                  style: TextStyle(
                    fontSize: 13,
                    color: textSub,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                const SizedBox(height: 16),
                Divider(height: 1, color: border),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('CHECK-IN', style: TextStyle(fontSize: 10, fontWeight: FontWeight.w700, letterSpacing: 0.8, color: textMuted)),
                          const SizedBox(height: 2),
                          Text('05:51 PM', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: textDark, fontFeatures: const [FontFeature.tabularFigures()])),
                        ],
                      ),
                    ),
                    Container(width: 1, height: 26, color: border),
                    const SizedBox(width: 16),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('CHECK-OUT', style: TextStyle(fontSize: 10, fontWeight: FontWeight.w700, letterSpacing: 0.8, color: textMuted)),
                          const SizedBox(height: 2),
                          Text('07:01 PM', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: brand, fontFeatures: const [FontFeature.tabularFigures()])),
                        ],
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          // Secondary mini Bento row (intrinsic equal height)
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: surface,
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(color: border),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(Icons.notifications_active_outlined, size: 17, color: brand),
                        const SizedBox(height: 10),
                        Text(
                          'Closed-App Push',
                          style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: textDark),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '-15m start · -10m out',
                          style: TextStyle(fontSize: 11.5, color: textMuted),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: mutedSurface,
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(color: border),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(Icons.table_chart_outlined, size: 17, color: brand),
                        const SizedBox(height: 10),
                        Text(
                          'Excel (.xls) Export',
                          style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: textDark),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '3 structured sheets',
                          style: TextStyle(fontSize: 11.5, color: textMuted),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCapabilityColumn({
    required String numLabel,
    required String eyebrow,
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
        Row(
          children: [
            Text(
              numLabel,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: brand,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                eyebrow,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.9,
                  color: textSub,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Icon(icon, size: 17, color: brand),
          ],
        ),
        const SizedBox(height: 14),
        Text(
          title,
          style: TextStyle(
            fontSize: 18,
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
    required Color brand,
    required Color surface,
    required Color border,
    required Color textDark,
    required Color textSub,
    required VoidCallback onPressed,
  }) {
    return Container(
      padding: const EdgeInsets.all(24),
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
              Icon(icon, size: 20, color: isPrimary ? brand : textDark),
              const SizedBox(width: 10),
              Flexible(
                child: Text(
                  tag,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 1.0,
                    color: textSub,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Text(
            title,
            style: TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.w700,
              letterSpacing: -0.3,
              color: textDark,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            body,
            style: TextStyle(fontSize: 14, height: 1.55, color: textSub),
          ),
          const SizedBox(height: 22),
          SizedBox(
            height: 44,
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
                : OutlinedButton.icon(
                    onPressed: onPressed,
                    icon: Icon(Icons.open_in_new_rounded, size: 16, color: textDark),
                    label: Text(
                      buttonLabel,
                      style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: textDark),
                    ),
                    style: OutlinedButton.styleFrom(
                      side: BorderSide(color: border),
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
