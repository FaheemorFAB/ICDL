// app_colors.dart — Curated 7-Theme Islamic Editorial Palette & 5 Bundled Font Pairings.
// Every Light and Dark palette enforces high-contrast readability (WCAG AA+ >= 4.5:1).

import 'dart:math' as math;
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Accessible color palette pair (Light + Dark) for ICDL themes.
class IcdlColorTheme {
  final String id;
  final String name;
  final String subtitle;

  // Light mode tokens
  final Color lightPrimary;
  final Color lightSecondary;
  final Color lightCtaFg;
  final Color lightBackground;
  final Color lightSurface;
  final Color lightCardMuted;
  final Color lightBorder;
  final Color lightBorderSubtle;
  final Color lightTextPrimary;
  final Color lightTextSecondary;
  final Color lightTextMuted;
  final Color lightSoftPrimary;
  final Color lightSoftBorder;
  final Color lightGold;
  final Color lightRingTrack;
  final Color lightHeroPanel;

  // Dark mode tokens
  final Color darkPrimary;
  final Color darkSecondary;
  final Color darkCtaFg;
  final Color darkBackground;
  final Color darkSurface;
  final Color darkCardMuted;
  final Color darkBorder;
  final Color darkBorderBright;
  final Color darkTextPrimary;
  final Color darkTextSecondary;
  final Color darkTextMuted;
  final Color darkSoftPrimary;
  final Color darkGold;
  final Color darkRingTrack;
  final Color darkArchBg;
  final Color darkHeroPanel;

  // Semantic status tokens (calibrated for surface contrast in both modes)
  final Color lightPresent;
  final Color darkPresent;
  final Color lightLeave;
  final Color darkLeave;
  final Color lightAbsent;
  final Color darkAbsent;

  const IcdlColorTheme({
    required this.id,
    required this.name,
    required this.subtitle,
    required this.lightPrimary,
    required this.lightSecondary,
    this.lightCtaFg = Colors.white,
    required this.lightBackground,
    required this.lightSurface,
    required this.lightCardMuted,
    required this.lightBorder,
    required this.lightBorderSubtle,
    required this.lightTextPrimary,
    required this.lightTextSecondary,
    required this.lightTextMuted,
    required this.lightSoftPrimary,
    required this.lightSoftBorder,
    required this.lightGold,
    required this.lightRingTrack,
    required this.lightHeroPanel,
    required this.darkPrimary,
    required this.darkSecondary,
    required this.darkCtaFg,
    required this.darkBackground,
    required this.darkSurface,
    required this.darkCardMuted,
    required this.darkBorder,
    required this.darkBorderBright,
    required this.darkTextPrimary,
    required this.darkTextSecondary,
    required this.darkTextMuted,
    required this.darkSoftPrimary,
    required this.darkGold,
    required this.darkRingTrack,
    required this.darkArchBg,
    required this.darkHeroPanel,
    this.lightPresent = const Color(0xFF0E6852),
    this.darkPresent = const Color(0xFF5CC9A0),
    this.lightLeave = const Color(0xFFA04E06),
    this.darkLeave = const Color(0xFFD9BC7D),
    this.lightAbsent = const Color(0xFFB3261E),
    this.darkAbsent = const Color(0xFFF87171),
  });

  /// Computes W3C WCAG contrast ratio between two opaque colors (1.0 .. 21.0).
  static double contrastRatio(Color fg, Color bg) {
    double linear(double c) =>
        c <= 0.03928 ? c / 12.92 : math.pow((c + 0.055) / 1.055, 2.4).toDouble();
    double lum(Color col) =>
        0.2126 * linear(col.r) + 0.7152 * linear(col.g) + 0.0722 * linear(col.b);
    final l1 = lum(fg);
    final l2 = lum(bg);
    final lighter = math.max(l1, l2);
    final darker = math.min(l1, l2);
    return (lighter + 0.05) / (darker + 0.05);
  }
}

/// Bundled font pairing (Display serif/heading + UI body sans/serif).
class IcdlFontPreset {
  final String id;
  final String name;
  final String subtitle;
  final String displayFont;
  final List<String> displayFallback;
  final String bodyFont;
  final List<String> bodyFallback;

  const IcdlFontPreset({
    required this.id,
    required this.name,
    required this.subtitle,
    required this.displayFont,
    required this.displayFallback,
    required this.bodyFont,
    required this.bodyFallback,
  });
}

class AppColors {
  AppColors._();

  static const String _kThemeIdPrefKey = 'icdl_theme_id';
  static const String _kFontIdPrefKey = 'icdl_font_id';

  // ---------------------------------------------------------------------------
  // 7 CURATED ISLAMIC EDITORIAL THEMES (ALL HIGH-CONTRAST LIGHT + DARK)
  // ---------------------------------------------------------------------------
  static const List<IcdlColorTheme> allThemes = [
    IcdlColorTheme(
      id: 'emerald',
      name: 'Sanctuary Emerald',
      subtitle: 'Crisp ivory, vivid emerald & illuminated gold',
      lightPrimary: Color(0xFF047857),
      lightSecondary: Color(0xFF064E3B),
      lightBackground: Color(0xFFF6F9F7),
      lightSurface: Color(0xFFFFFFFF),
      lightCardMuted: Color(0xFFE7F0EB),
      lightBorder: Color(0xFFC5D6CD),
      lightBorderSubtle: Color(0xFFD9E6DF),
      lightTextPrimary: Color(0xFF07130E),
      lightTextSecondary: Color(0xFF1E382E),
      lightTextMuted: Color(0xFF395248),
      lightSoftPrimary: Color(0xFFD7F0E5),
      lightSoftBorder: Color(0xFF9FD3BD),
      lightGold: Color(0xFF8A6208),
      lightRingTrack: Color(0xFFCBE0D5),
      lightHeroPanel: Color(0xFF063226),
      darkPrimary: Color(0xFF34D399),
      darkSecondary: Color(0xFF10B981),
      darkCtaFg: Color(0xFF041710),
      darkBackground: Color(0xFF050E0B),
      darkSurface: Color(0xFF0B1914),
      darkCardMuted: Color(0xFF12251E),
      darkBorder: Color(0xFF214235),
      darkBorderBright: Color(0xFF2E5C4A),
      darkTextPrimary: Color(0xFFF5FAF7),
      darkTextSecondary: Color(0xFFCDE2D8),
      darkTextMuted: Color(0xFFA2C0B3),
      darkSoftPrimary: Color(0xFF113528),
      darkGold: Color(0xFFF5C451),
      darkRingTrack: Color(0xFF163227),
      darkArchBg: Color(0xFF0C3A2B),
      darkHeroPanel: Color(0xFF07231A),
    ),
    IcdlColorTheme(
      id: 'sapphire',
      name: 'Al-Andalus Sapphire',
      subtitle: 'Cool mineral chalk, electric lapis & moon gold',
      lightPrimary: Color(0xFF1D4ED8),
      lightSecondary: Color(0xFF172554),
      lightBackground: Color(0xFFF4F7FC),
      lightSurface: Color(0xFFFFFFFF),
      lightCardMuted: Color(0xFFE5ECF9),
      lightBorder: Color(0xFFC2CEE6),
      lightBorderSubtle: Color(0xFFD7E0F1),
      lightTextPrimary: Color(0xFF080F1D),
      lightTextSecondary: Color(0xFF1F2D47),
      lightTextMuted: Color(0xFF384A69),
      lightSoftPrimary: Color(0xFFDBE6FD),
      lightSoftBorder: Color(0xFFA6BFF5),
      lightGold: Color(0xFF8A5F0A),
      lightRingTrack: Color(0xFFC8D6EE),
      lightHeroPanel: Color(0xFF0E2356),
      darkPrimary: Color(0xFF60A5FA),
      darkSecondary: Color(0xFF3B82F6),
      darkCtaFg: Color(0xFF061126),
      darkBackground: Color(0xFF050B16),
      darkSurface: Color(0xFF0B1526),
      darkCardMuted: Color(0xFF122139),
      darkBorder: Color(0xFF213A63),
      darkBorderBright: Color(0xFF30538C),
      darkTextPrimary: Color(0xFFF3F8FF),
      darkTextSecondary: Color(0xFFCADBF5),
      darkTextMuted: Color(0xFF9EB7DE),
      darkSoftPrimary: Color(0xFF13294D),
      darkGold: Color(0xFFF4CA64),
      darkRingTrack: Color(0xFF162A4A),
      darkArchBg: Color(0xFF10244A),
      darkHeroPanel: Color(0xFF091630),
    ),
    IcdlColorTheme(
      id: 'olive',
      name: 'Al-Quds Olive',
      subtitle: 'Limestone chalk, vibrant olive & warm brass',
      lightPrimary: Color(0xFF3F6212),
      lightSecondary: Color(0xFF1A2E05),
      lightBackground: Color(0xFFF7F9F2),
      lightSurface: Color(0xFFFFFFFF),
      lightCardMuted: Color(0xFFE9F0DD),
      lightBorder: Color(0xFFC9D4B5),
      lightBorderSubtle: Color(0xFFDCE4CD),
      lightTextPrimary: Color(0xFF0B1305),
      lightTextSecondary: Color(0xFF263616),
      lightTextMuted: Color(0xFF3F522B),
      lightSoftPrimary: Color(0xFFE2F1C7),
      lightSoftBorder: Color(0xFFB5D488),
      lightGold: Color(0xFF885F0A),
      lightRingTrack: Color(0xFFD0DCBA),
      lightHeroPanel: Color(0xFF22360A),
      darkPrimary: Color(0xFFA3E635),
      darkSecondary: Color(0xFF84CC16),
      darkCtaFg: Color(0xFF0E1703),
      darkBackground: Color(0xFF080D05),
      darkSurface: Color(0xFF10190A),
      darkCardMuted: Color(0xFF182510),
      darkBorder: Color(0xFF2E471D),
      darkBorderBright: Color(0xFF42652A),
      darkTextPrimary: Color(0xFFF6FAEE),
      darkTextSecondary: Color(0xFFD0E3B6),
      darkTextMuted: Color(0xFFA8C289),
      darkSoftPrimary: Color(0xFF1F3411),
      darkGold: Color(0xFFF2C85B),
      darkRingTrack: Color(0xFF1F3014),
      darkArchBg: Color(0xFF1E3210),
      darkHeroPanel: Color(0xFF101C08),
    ),
    IcdlColorTheme(
      id: 'terracotta',
      name: 'Marrakech Terracotta',
      subtitle: 'Desert plaster, vivid terracotta & saffron',
      lightPrimary: Color(0xFFB9380C),
      lightSecondary: Color(0xFF6C1E06),
      lightBackground: Color(0xFFFBF6F3),
      lightSurface: Color(0xFFFFFFFF),
      lightCardMuted: Color(0xFFF4E4DC),
      lightBorder: Color(0xFFDDC4B8),
      lightBorderSubtle: Color(0xFFEBDBD3),
      lightTextPrimary: Color(0xFF170905),
      lightTextSecondary: Color(0xFF40231A),
      lightTextMuted: Color(0xFF5A372C),
      lightSoftPrimary: Color(0xFFFCE2D5),
      lightSoftBorder: Color(0xFFF0B499),
      lightGold: Color(0xFF8F5408),
      lightRingTrack: Color(0xFFE6CFC4),
      lightHeroPanel: Color(0xFF5C1C08),
      darkPrimary: Color(0xFFFB923C),
      darkSecondary: Color(0xFFF97316),
      darkCtaFg: Color(0xFF1F0A02),
      darkBackground: Color(0xFF120805),
      darkSurface: Color(0xFF1C0E09),
      darkCardMuted: Color(0xFF28150E),
      darkBorder: Color(0xFF4F2B1D),
      darkBorderBright: Color(0xFF6E3B27),
      darkTextPrimary: Color(0xFFFCF4F0),
      darkTextSecondary: Color(0xFFEBCCC0),
      darkTextMuted: Color(0xFFCEA595),
      darkSoftPrimary: Color(0xFF3A1C10),
      darkGold: Color(0xFFF6C85E),
      darkRingTrack: Color(0xFF331C14),
      darkArchBg: Color(0xFF3B190D),
      darkHeroPanel: Color(0xFF220E07),
    ),
    IcdlColorTheme(
      id: 'pomegranate',
      name: 'Iznik Pomegranate',
      subtitle: 'Rosewater chalk, jewel crimson & gilded plum',
      lightPrimary: Color(0xFF9F1239),
      lightSecondary: Color(0xFF5E0A22),
      lightBackground: Color(0xFFFAF4F6),
      lightSurface: Color(0xFFFFFFFF),
      lightCardMuted: Color(0xFFF2E2E8),
      lightBorder: Color(0xFFD9C0CA),
      lightBorderSubtle: Color(0xFFE9D8DF),
      lightTextPrimary: Color(0xFF16070D),
      lightTextSecondary: Color(0xFF3E1F2C),
      lightTextMuted: Color(0xFF583342),
      lightSoftPrimary: Color(0xFFFCDCE6),
      lightSoftBorder: Color(0xFFECA8BF),
      lightGold: Color(0xFF875B10),
      lightRingTrack: Color(0xFFE4CAD4),
      lightHeroPanel: Color(0xFF530B20),
      darkPrimary: Color(0xFFFB7185),
      darkSecondary: Color(0xFFF43F5E),
      darkCtaFg: Color(0xFF21050C),
      darkBackground: Color(0xFF11070C),
      darkSurface: Color(0xFF1C0C13),
      darkCardMuted: Color(0xFF28121C),
      darkBorder: Color(0xFF4D2335),
      darkBorderBright: Color(0xFF6B314A),
      darkTextPrimary: Color(0xFFFDF2F6),
      darkTextSecondary: Color(0xFFE9C7D5),
      darkTextMuted: Color(0xFFC99EB0),
      darkSoftPrimary: Color(0xFF3B1525),
      darkGold: Color(0xFFF4CA64),
      darkRingTrack: Color(0xFF331824),
      darkArchBg: Color(0xFF3C1223),
      darkHeroPanel: Color(0xFF220914),
    ),
    IcdlColorTheme(
      id: 'samarkand',
      name: 'Samarkand Turquoise',
      subtitle: 'Ceramic mist, vibrant turquoise & Caspian cyan',
      lightPrimary: Color(0xFF0E7490),
      lightSecondary: Color(0xFF083E4F),
      lightBackground: Color(0xFFF2F9FA),
      lightSurface: Color(0xFFFFFFFF),
      lightCardMuted: Color(0xFFE0EFF2),
      lightBorder: Color(0xFFBCD5DA),
      lightBorderSubtle: Color(0xFFD4E6EA),
      lightTextPrimary: Color(0xFF061317),
      lightTextSecondary: Color(0xFF1C3840),
      lightTextMuted: Color(0xFF35545D),
      lightSoftPrimary: Color(0xFFD3F1F6),
      lightSoftBorder: Color(0xFF91D5E1),
      lightGold: Color(0xFF835E10),
      lightRingTrack: Color(0xFFC7E0E6),
      lightHeroPanel: Color(0xFF083845),
      darkPrimary: Color(0xFF22D3EE),
      darkSecondary: Color(0xFF06B6D4),
      darkCtaFg: Color(0xFF03171C),
      darkBackground: Color(0xFF040F12),
      darkSurface: Color(0xFF091B20),
      darkCardMuted: Color(0xFF10282F),
      darkBorder: Color(0xFF1D4954),
      darkBorderBright: Color(0xFF296675),
      darkTextPrimary: Color(0xFFF0FBFC),
      darkTextSecondary: Color(0xFFC2E3E8),
      darkTextMuted: Color(0xFF95C2CA),
      darkSoftPrimary: Color(0xFF0E3740),
      darkGold: Color(0xFFF2C85B),
      darkRingTrack: Color(0xFF14323A),
      darkArchBg: Color(0xFF0D3944),
      darkHeroPanel: Color(0xFF072128),
    ),
    IcdlColorTheme(
      id: 'onyx',
      name: 'Onyx & Illuminated Gold',
      subtitle: 'Pitch obsidian & vivid calligraphy gold',
      lightPrimary: Color(0xFF111827),
      lightSecondary: Color(0xFF030712),
      lightBackground: Color(0xFFF5F5F4),
      lightSurface: Color(0xFFFFFFFF),
      lightCardMuted: Color(0xFFE7E7E4),
      lightBorder: Color(0xFFC7C8C3),
      lightBorderSubtle: Color(0xFFDCDCD8),
      lightTextPrimary: Color(0xFF080A09),
      lightTextSecondary: Color(0xFF272A28),
      lightTextMuted: Color(0xFF424643),
      lightSoftPrimary: Color(0xFFE6E6E2),
      lightSoftBorder: Color(0xFFBDBDB8),
      lightGold: Color(0xFF8C6208),
      lightRingTrack: Color(0xFFD1D1CD),
      lightHeroPanel: Color(0xFF111312),
      darkPrimary: Color(0xFFFBBF24),
      darkSecondary: Color(0xFFF59E0B),
      darkCtaFg: Color(0xFF161002),
      darkBackground: Color(0xFF08080A),
      darkSurface: Color(0xFF111114),
      darkCardMuted: Color(0xFF1A1A1F),
      darkBorder: Color(0xFF33343B),
      darkBorderBright: Color(0xFF474952),
      darkTextPrimary: Color(0xFFF8F7F2),
      darkTextSecondary: Color(0xFFD6D5CF),
      darkTextMuted: Color(0xFFB2B2AB),
      darkSoftPrimary: Color(0xFF29220F),
      darkGold: Color(0xFFFBBF24),
      darkRingTrack: Color(0xFF222328),
      darkArchBg: Color(0xFF1D1B14),
      darkHeroPanel: Color(0xFF0F1012),
    ),
  ];

  // ---------------------------------------------------------------------------
  // 5 BUNDLED TYPOGRAPHY PAIRINGS
  // ---------------------------------------------------------------------------
  static const List<IcdlFontPreset> fontPresets = [
    IcdlFontPreset(
      id: 'amiri_jakarta',
      name: 'Amiri & Jakarta',
      subtitle: 'Crisp editorial serif headings, Amiri Arabic & Jakarta UI',
      displayFont: 'NotoSerif',
      displayFallback: ['Amiri', 'NotoNaskhArabic', 'Georgia', 'serif'],
      bodyFont: 'Plus Jakarta Sans',
      bodyFallback: ['NotoSans', 'system-ui', 'sans-serif'],
    ),
    IcdlFontPreset(
      id: 'noto_serif',
      name: 'Scholarly Serif',
      subtitle: 'Classic Noto Serif headings paired with clean Noto Sans UI',
      displayFont: 'NotoSerif',
      displayFallback: ['Amiri', 'Georgia', 'serif'],
      bodyFont: 'NotoSans',
      bodyFallback: ['Plus Jakarta Sans', 'sans-serif'],
    ),
    IcdlFontPreset(
      id: 'noto_sans',
      name: 'High-Legibility Sans',
      subtitle: 'Balanced Noto Sans throughout for maximum clarity',
      displayFont: 'NotoSans',
      displayFallback: ['Plus Jakarta Sans', 'sans-serif'],
      bodyFont: 'NotoSans',
      bodyFallback: ['Plus Jakarta Sans', 'sans-serif'],
    ),
    IcdlFontPreset(
      id: 'kufi_modern',
      name: 'Kufi Geometric',
      subtitle: 'Geometric Jakarta typography with Kufi Arabic support',
      displayFont: 'Plus Jakarta Sans',
      displayFallback: ['NotoKufiArabic', 'NotoSans', 'sans-serif'],
      bodyFont: 'Plus Jakarta Sans',
      bodyFallback: ['NotoKufiArabic', 'NotoSans', 'sans-serif'],
    ),
    IcdlFontPreset(
      id: 'naskh_classic',
      name: 'Classical Naskh',
      subtitle: 'Noto Serif headings, Naskh Arabic script & Noto Sans UI',
      displayFont: 'NotoSerif',
      displayFallback: ['Amiri', 'NotoNaskhArabic', 'serif'],
      bodyFont: 'NotoSans',
      bodyFallback: ['NotoNaskhArabic', 'sans-serif'],
    ),
  ];

  // Live reactive state for instant cross-app theming & typography updates
  static final ValueNotifier<IcdlColorTheme> themeNotifier =
      ValueNotifier<IcdlColorTheme>(allThemes.first);
  static final ValueNotifier<IcdlFontPreset> fontNotifier =
      ValueNotifier<IcdlFontPreset>(fontPresets.first);
  static final ChangeNotifier appearanceChanged = ChangeNotifier();

  static IcdlColorTheme get activeTheme => themeNotifier.value;
  static IcdlFontPreset get activeFont => fontNotifier.value;

  static IcdlColorTheme findThemeById(String? id) {
    final clean = (id ?? '').trim().toLowerCase();
    for (final t in allThemes) {
      if (t.id == clean) return t;
    }
    return allThemes.first;
  }

  static IcdlFontPreset findFontById(String? id) {
    final clean = (id ?? '').trim().toLowerCase();
    for (final f in fontPresets) {
      if (f.id == clean) return f;
    }
    return fontPresets.first;
  }

  static Future<void> loadSavedPreferences() async {
    try {
      final prefs = await SharedPreferences.getInstance().timeout(const Duration(seconds: 2));
      final tId = prefs.getString(_kThemeIdPrefKey);
      final fId = prefs.getString(_kFontIdPrefKey);
      if (tId != null) themeNotifier.value = findThemeById(tId);
      if (fId != null) fontNotifier.value = findFontById(fId);
    } catch (_) {}
  }

  static void setColorTheme(IcdlColorTheme theme, {bool persist = true}) {
    themeNotifier.value = theme;
    if (persist) {
      SharedPreferences.getInstance()
          .then((prefs) => prefs.setString(_kThemeIdPrefKey, theme.id))
          .catchError((_) => false);
    }
  }

  static void setFontPreset(IcdlFontPreset font, {bool persist = true}) {
    fontNotifier.value = font;
    if (persist) {
      SharedPreferences.getInstance()
          .then((prefs) => prefs.setString(_kFontIdPrefKey, font.id))
          .catchError((_) => false);
    }
  }

  static void resetDefaults() {
    themeNotifier.value = allThemes.first;
    fontNotifier.value = fontPresets.first;
  }

  // ---------------------------------------------------------------------------
  // BACKWARD-COMPATIBLE DYNAMIC GETTERS RESOLVED FROM ACTIVE THEME
  // ---------------------------------------------------------------------------
  static Color get emeraldDeep => activeTheme.lightHeroPanel;
  static Color get emeraldDark => activeTheme.lightPrimary;
  static Color get emerald => activeTheme.lightPrimary;
  static Color get emeraldLight => activeTheme.darkSecondary;
  static Color get darkAccentDeep => activeTheme.darkSoftPrimary;
  static Color get lighterGreen => activeTheme.lightPrimary;
  static Color get emeraldVibrant => activeTheme.darkSecondary;
  static Color get emeraldSoft => activeTheme.lightSoftPrimary;
  static Color get darkEmeraldSoft => activeTheme.darkSoftPrimary;
  static Color get mintSoft => activeTheme.lightSoftPrimary;
  static Color get mintBorder => activeTheme.lightSoftBorder;
  static Color get forestGreen => activeTheme.lightHeroPanel;
  static Color get goldAccent => activeTheme.darkGold;
  static Color get goldDarkText => activeTheme.darkCtaFg;
  static Color get goldSoft => activeTheme.lightGold;

  static Color get lightPrimary => activeTheme.lightPrimary;
  static Color get lightBackground => activeTheme.lightBackground;
  static Color get lightSurface => activeTheme.lightSurface;
  static Color get lightCard => activeTheme.lightSurface;
  static Color get lightCardMuted => activeTheme.lightCardMuted;
  static Color get lightCardGlass => activeTheme.lightSurface;
  static Color get lightBorder => activeTheme.lightBorder;
  static Color get lightBorderSubtle => activeTheme.lightBorderSubtle;
  static Color get lightTextPrimary => activeTheme.lightTextPrimary;
  static Color get lightTextSecondary => activeTheme.lightTextSecondary;
  static Color get lightTextMuted => activeTheme.lightTextMuted;
  static Color get lightRingTrack => activeTheme.lightRingTrack;
  static Color get lightTick => activeTheme.lightSoftBorder;
  static const Color lightAmberSoft = Color(0xFFFAF1DA);
  static const Color lightRedSoft = Color(0xFFFBEAEA);

  static Color get darkPrimary => activeTheme.darkPrimary;
  static Color get darkBackground => activeTheme.darkBackground;
  static Color get darkSurface => activeTheme.darkSurface;
  static Color get darkCard => activeTheme.darkSurface;
  static Color get darkCardMuted => activeTheme.darkCardMuted;
  static Color get darkCardGlass => activeTheme.darkSurface;
  static Color get darkBorder => activeTheme.darkBorder;
  static Color get darkBorderBright => activeTheme.darkBorderBright;
  static Color get darkTextPrimary => activeTheme.darkTextPrimary;
  static Color get darkTextSecondary => activeTheme.darkTextSecondary;
  static Color get darkTextMuted => activeTheme.darkTextMuted;
  static Color get darkRingTrack => activeTheme.darkRingTrack;
  static Color get darkTick => activeTheme.darkBorderBright;
  static const Color darkAmberSoft = Color(0xFF332B15);
  static const Color darkRedSoft = Color(0xFF3D2224);

  static Color get present => activeTheme.lightPresent;
  static Color get presentDark => activeTheme.darkPresent;
  static Color get absent => activeTheme.lightAbsent;
  static Color get absentDark => activeTheme.darkAbsent;
  static Color get leave => activeTheme.lightLeave;
  static Color get leaveDark => activeTheme.darkLeave;
  static Color get warning => activeTheme.lightLeave;

  static Color archSurface(bool isDark) =>
      isDark ? activeTheme.darkArchBg : activeTheme.lightSurface;
  static Color heroPanelBg(bool isDark) =>
      isDark ? activeTheme.darkHeroPanel : activeTheme.lightHeroPanel;

  static Color statusColor(String code, bool isDark) {
    switch (code.toUpperCase()) {
      case 'P':
        return isDark ? presentDark : present;
      case 'L':
        return isDark ? leaveDark : leave;
      default:
        return isDark ? absentDark : absent;
    }
  }

  static Color get primary => lightPrimary;
  static Color get secondary => forestGreen;
  static Color get background => lightBackground;
  static Color get surface => lightSurface;
  static Color get textPrimary => lightTextPrimary;
  static Color get textSecondary => lightTextSecondary;
  static Color get border => lightBorder;
}
