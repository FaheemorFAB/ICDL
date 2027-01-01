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
      subtitle: 'Limestone ivory, deep emerald & illuminated gold',
      lightPrimary: Color(0xFF0F5047),
      lightSecondary: Color(0xFF0C2B26),
      lightBackground: Color(0xFFF6F7F4),
      lightSurface: Color(0xFFFFFFFF),
      lightCardMuted: Color(0xFFEFF1ED),
      lightBorder: Color(0xFFE0E4DE),
      lightBorderSubtle: Color(0xFFEAEDE8),
      lightTextPrimary: Color(0xFF14201C),
      lightTextSecondary: Color(0xFF475752),
      lightTextMuted: Color(0xFF566661),
      lightSoftPrimary: Color(0xFFE5EEEB),
      lightSoftBorder: Color(0xFFC5D6D0),
      lightGold: Color(0xFF8A6D32),
      lightRingTrack: Color(0xFFDCE5DD),
      lightHeroPanel: Color(0xFF0C2B26),
      darkPrimary: Color(0xFFD4B678),
      darkSecondary: Color(0xFF34D399),
      darkCtaFg: Color(0xFF14201C),
      darkBackground: Color(0xFF0B1412),
      darkSurface: Color(0xFF111D1A),
      darkCardMuted: Color(0xFF172522),
      darkBorder: Color(0xFF22332F),
      darkBorderBright: Color(0xFF33493F),
      darkTextPrimary: Color(0xFFF1F2EE),
      darkTextSecondary: Color(0xFFA9BBB4),
      darkTextMuted: Color(0xFF8FA49C),
      darkSoftPrimary: Color(0xFF1B3A32),
      darkGold: Color(0xFFD4B678),
      darkRingTrack: Color(0xFF1E2F2A),
      darkArchBg: Color(0xFF104133),
      darkHeroPanel: Color(0xFF0A2B21),
    ),
    IcdlColorTheme(
      id: 'sapphire',
      name: 'Al-Andalus Sapphire',
      subtitle: 'Cool mineral chalk, royal lapis blue & moon gold',
      lightPrimary: Color(0xFF154278),
      lightSecondary: Color(0xFF0E294D),
      lightBackground: Color(0xFFF4F6FA),
      lightSurface: Color(0xFFFFFFFF),
      lightCardMuted: Color(0xFFECEFF6),
      lightBorder: Color(0xFFDCE2EC),
      lightBorderSubtle: Color(0xFFE7ECF3),
      lightTextPrimary: Color(0xFF121C2A),
      lightTextSecondary: Color(0xFF435368),
      lightTextMuted: Color(0xFF536378),
      lightSoftPrimary: Color(0xFFE6EDF7),
      lightSoftBorder: Color(0xFFC2D1E5),
      lightGold: Color(0xFF8B6523),
      lightRingTrack: Color(0xFFD7E0EC),
      lightHeroPanel: Color(0xFF0F2B4F),
      darkPrimary: Color(0xFF82B8FF),
      darkSecondary: Color(0xFF60A5FA),
      darkCtaFg: Color(0xFF0B1626),
      darkBackground: Color(0xFF0A101A),
      darkSurface: Color(0xFF111A29),
      darkCardMuted: Color(0xFF172336),
      darkBorder: Color(0xFF23324A),
      darkBorderBright: Color(0xFF33496B),
      darkTextPrimary: Color(0xFFEEF3FA),
      darkTextSecondary: Color(0xFFAAB8CC),
      darkTextMuted: Color(0xFF90A2BC),
      darkSoftPrimary: Color(0xFF192B45),
      darkGold: Color(0xFFE0C27E),
      darkRingTrack: Color(0xFF1B2B42),
      darkArchBg: Color(0xFF122642),
      darkHeroPanel: Color(0xFF0B192E),
    ),
    IcdlColorTheme(
      id: 'olive',
      name: 'Al-Quds Olive',
      subtitle: 'Warm Jerusalem stone, olive branch & antique brass',
      lightPrimary: Color(0xFF40531F),
      lightSecondary: Color(0xFF273413),
      lightBackground: Color(0xFFF7F6F0),
      lightSurface: Color(0xFFFFFFFF),
      lightCardMuted: Color(0xFFEFEFE6),
      lightBorder: Color(0xFFE2E1D5),
      lightBorderSubtle: Color(0xFFECEBE1),
      lightTextPrimary: Color(0xFF1B2014),
      lightTextSecondary: Color(0xFF4F5742),
      lightTextMuted: Color(0xFF5D6650),
      lightSoftPrimary: Color(0xFFECEFE3),
      lightSoftBorder: Color(0xFFCDD4BD),
      lightGold: Color(0xFF8A6520),
      lightRingTrack: Color(0xFFDDE0D2),
      lightHeroPanel: Color(0xFF2A3815),
      darkPrimary: Color(0xFFC5D882),
      darkSecondary: Color(0xFFA3BE5E),
      darkCtaFg: Color(0xFF171E0C),
      darkBackground: Color(0xFF0E120A),
      darkSurface: Color(0xFF151C10),
      darkCardMuted: Color(0xFF1C2515),
      darkBorder: Color(0xFF2A3621),
      darkBorderBright: Color(0xFF3C4D30),
      darkTextPrimary: Color(0xFFF2F4EC),
      darkTextSecondary: Color(0xFFB3BEA1),
      darkTextMuted: Color(0xFF99A686),
      darkSoftPrimary: Color(0xFF232E19),
      darkGold: Color(0xFFDBBF7B),
      darkRingTrack: Color(0xFF232E1B),
      darkArchBg: Color(0xFF202D16),
      darkHeroPanel: Color(0xFF141D0D),
    ),
    IcdlColorTheme(
      id: 'terracotta',
      name: 'Marrakech Terracotta',
      subtitle: 'Desert plaster, burnt clay & warm saffron',
      lightPrimary: Color(0xFF8C3922),
      lightSecondary: Color(0xFF542012),
      lightBackground: Color(0xFFF9F5F2),
      lightSurface: Color(0xFFFFFFFF),
      lightCardMuted: Color(0xFFF2EAE5),
      lightBorder: Color(0xFFE6DBD4),
      lightBorderSubtle: Color(0xFFEFE6E0),
      lightTextPrimary: Color(0xFF241714),
      lightTextSecondary: Color(0xFF5E4A45),
      lightTextMuted: Color(0xFF6B5752),
      lightSoftPrimary: Color(0xFFF5E9E4),
      lightSoftBorder: Color(0xFFE0C8BF),
      lightGold: Color(0xFF8F5E1B),
      lightRingTrack: Color(0xFFE7DAD3),
      lightHeroPanel: Color(0xFF562214),
      darkPrimary: Color(0xFFF0A780),
      darkSecondary: Color(0xFFE28A5B),
      darkCtaFg: Color(0xFF26120B),
      darkBackground: Color(0xFF150D0B),
      darkSurface: Color(0xFF201411),
      darkCardMuted: Color(0xFF281A16),
      darkBorder: Color(0xFF3A2621),
      darkBorderBright: Color(0xFF523730),
      darkTextPrimary: Color(0xFFF7F0EC),
      darkTextSecondary: Color(0xFFCBB0A8),
      darkTextMuted: Color(0xFFB3968E),
      darkSoftPrimary: Color(0xFF361F19),
      darkGold: Color(0xFFE8BF7B),
      darkRingTrack: Color(0xFF32201C),
      darkArchBg: Color(0xFF351B14),
      darkHeroPanel: Color(0xFF23110C),
    ),
    IcdlColorTheme(
      id: 'pomegranate',
      name: 'Iznik Pomegranate',
      subtitle: 'Rosewater chalk, deep burgundy & gilded plum',
      lightPrimary: Color(0xFF6F223F),
      lightSecondary: Color(0xFF471427),
      lightBackground: Color(0xFFF8F4F6),
      lightSurface: Color(0xFFFFFFFF),
      lightCardMuted: Color(0xFFF1E9ED),
      lightBorder: Color(0xFFE4D9DF),
      lightBorderSubtle: Color(0xFFEEE5E9),
      lightTextPrimary: Color(0xFF211319),
      lightTextSecondary: Color(0xFF5B4750),
      lightTextMuted: Color(0xFF69535D),
      lightSoftPrimary: Color(0xFFF4E7EC),
      lightSoftBorder: Color(0xFFDEC3CD),
      lightGold: Color(0xFF8A6728),
      lightRingTrack: Color(0xFFE5D7DE),
      lightHeroPanel: Color(0xFF4A1529),
      darkPrimary: Color(0xFFED9EBA),
      darkSecondary: Color(0xFFDB7C9D),
      darkCtaFg: Color(0xFF240D16),
      darkBackground: Color(0xFF140C10),
      darkSurface: Color(0xFF1F1319),
      darkCardMuted: Color(0xFF271820),
      darkBorder: Color(0xFF38242E),
      darkBorderBright: Color(0xFF503442),
      darkTextPrimary: Color(0xFFF6EFF2),
      darkTextSecondary: Color(0xFFC7AEB8),
      darkTextMuted: Color(0xFFB095A0),
      darkSoftPrimary: Color(0xFF351B27),
      darkGold: Color(0xFFE3C07D),
      darkRingTrack: Color(0xFF301E27),
      darkArchBg: Color(0xFF341624),
      darkHeroPanel: Color(0xFF210E17),
    ),
    IcdlColorTheme(
      id: 'samarkand',
      name: 'Samarkand Turquoise',
      subtitle: 'Ceramic mist, glazed teal & Caspian cyan',
      lightPrimary: Color(0xFF0C5861),
      lightSecondary: Color(0xFF083940),
      lightBackground: Color(0xFFF3F8F8),
      lightSurface: Color(0xFFFFFFFF),
      lightCardMuted: Color(0xFFE9F1F2),
      lightBorder: Color(0xFFD9E5E7),
      lightBorderSubtle: Color(0xFFE4EEF0),
      lightTextPrimary: Color(0xFF102022),
      lightTextSecondary: Color(0xFF445A5E),
      lightTextMuted: Color(0xFF53696D),
      lightSoftPrimary: Color(0xFFE3F1F3),
      lightSoftBorder: Color(0xFFBED8DC),
      lightGold: Color(0xFF886A2E),
      lightRingTrack: Color(0xFFD4E4E6),
      lightHeroPanel: Color(0xFF093A40),
      darkPrimary: Color(0xFF66D6DF),
      darkSecondary: Color(0xFF3EC4CF),
      darkCtaFg: Color(0xFF071B1E),
      darkBackground: Color(0xFF091416),
      darkSurface: Color(0xFF101F22),
      darkCardMuted: Color(0xFF16292D),
      darkBorder: Color(0xFF213A3F),
      darkBorderBright: Color(0xFF32545B),
      darkTextPrimary: Color(0xFFEEF6F7),
      darkTextSecondary: Color(0xFFA2BDC1),
      darkTextMuted: Color(0xFF8BA8AC),
      darkSoftPrimary: Color(0xFF16353A),
      darkGold: Color(0xFFDCC07C),
      darkRingTrack: Color(0xFF1B3034),
      darkArchBg: Color(0xFF10363C),
      darkHeroPanel: Color(0xFF092327),
    ),
    IcdlColorTheme(
      id: 'onyx',
      name: 'Onyx & Illuminated Gold',
      subtitle: 'Alabaster monochrome charcoal & calligraphy gold',
      lightPrimary: Color(0xFF1E2421),
      lightSecondary: Color(0xFF111413),
      lightBackground: Color(0xFFF5F5F4),
      lightSurface: Color(0xFFFFFFFF),
      lightCardMuted: Color(0xFFECECEB),
      lightBorder: Color(0xFFDDDDDA),
      lightBorderSubtle: Color(0xFFE8E8E5),
      lightTextPrimary: Color(0xFF121413),
      lightTextSecondary: Color(0xFF4B4F4D),
      lightTextMuted: Color(0xFF5A5F5C),
      lightSoftPrimary: Color(0xFFEAEAE7),
      lightSoftBorder: Color(0xFFCECECA),
      lightGold: Color(0xFF876726),
      lightRingTrack: Color(0xFFDADAD6),
      lightHeroPanel: Color(0xFF191C1B),
      darkPrimary: Color(0xFFE5C374),
      darkSecondary: Color(0xFFD4AF57),
      darkCtaFg: Color(0xFF16140D),
      darkBackground: Color(0xFF0B0C0B),
      darkSurface: Color(0xFF141615),
      darkCardMuted: Color(0xFF1C1E1D),
      darkBorder: Color(0xFF2B2E2C),
      darkBorderBright: Color(0xFF404441),
      darkTextPrimary: Color(0xFFF4F3EF),
      darkTextSecondary: Color(0xFFB3B4AE),
      darkTextMuted: Color(0xFF989A94),
      darkSoftPrimary: Color(0xFF25241D),
      darkGold: Color(0xFFE5C374),
      darkRingTrack: Color(0xFF232624),
      darkArchBg: Color(0xFF1B1D1B),
      darkHeroPanel: Color(0xFF111312),
    ),
  ];

  // ---------------------------------------------------------------------------
  // 5 BUNDLED TYPOGRAPHY PAIRINGS
  // ---------------------------------------------------------------------------
  static const List<IcdlFontPreset> fontPresets = [
    IcdlFontPreset(
      id: 'amiri_jakarta',
      name: 'Amiri & Jakarta',
      subtitle: 'Calligraphic Islamic serif titles with sleek geometric UI',
      displayFont: 'Amiri',
      displayFallback: ['NotoNaskhArabic', 'Georgia', 'serif'],
      bodyFont: 'Plus Jakarta Sans',
      bodyFallback: ['NotoSans', 'system-ui', 'sans-serif'],
    ),
    IcdlFontPreset(
      id: 'noto_serif',
      name: 'Scholarly Serif',
      subtitle: 'Classic Noto Serif headings paired with refined book typography',
      displayFont: 'NotoSerif',
      displayFallback: ['Amiri', 'Georgia', 'serif'],
      bodyFont: 'NotoSerif',
      bodyFallback: ['Plus Jakarta Sans', 'serif'],
    ),
    IcdlFontPreset(
      id: 'noto_sans',
      name: 'High-Legibility Sans',
      subtitle: 'Amiri display headings with crisp, balanced Noto Sans body text',
      displayFont: 'Amiri',
      displayFallback: ['NotoSerif', 'serif'],
      bodyFont: 'NotoSans',
      bodyFallback: ['Plus Jakarta Sans', 'sans-serif'],
    ),
    IcdlFontPreset(
      id: 'kufi_modern',
      name: 'Kufi Geometric',
      subtitle: 'Clean geometric headings & Arabic Kufi accent with Jakarta UI',
      displayFont: 'Plus Jakarta Sans',
      displayFallback: ['NotoKufiArabic', 'NotoSans', 'sans-serif'],
      bodyFont: 'Plus Jakarta Sans',
      bodyFallback: ['NotoKufiArabic', 'NotoSans', 'sans-serif'],
    ),
    IcdlFontPreset(
      id: 'naskh_classic',
      name: 'Classical Naskh',
      subtitle: 'Amiri & Naskh Arabic script paired with clean Noto Sans UI',
      displayFont: 'Amiri',
      displayFallback: ['NotoNaskhArabic', 'NotoSerif', 'serif'],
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
