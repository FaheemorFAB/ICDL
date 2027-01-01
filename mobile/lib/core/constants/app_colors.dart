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
      lightPrimary: Color(0xFF0B4A41),
      lightSecondary: Color(0xFF09231F),
      lightBackground: Color(0xFFF6F7F4),
      lightSurface: Color(0xFFFFFFFF),
      lightCardMuted: Color(0xFFEAECE7),
      lightBorder: Color(0xFFCBD2CA),
      lightBorderSubtle: Color(0xFFDCE1DA),
      lightTextPrimary: Color(0xFF0B1210),
      lightTextSecondary: Color(0xFF2A3733),
      lightTextMuted: Color(0xFF41504B),
      lightSoftPrimary: Color(0xFFE1ECE8),
      lightSoftBorder: Color(0xFFB7CCC4),
      lightGold: Color(0xFF7D5F24),
      lightRingTrack: Color(0xFFD5E0D6),
      lightHeroPanel: Color(0xFF0A2722),
      darkPrimary: Color(0xFFE2C584),
      darkSecondary: Color(0xFF34D399),
      darkCtaFg: Color(0xFF101815),
      darkBackground: Color(0xFF0A110F),
      darkSurface: Color(0xFF111B18),
      darkCardMuted: Color(0xFF192622),
      darkBorder: Color(0xFF2D423B),
      darkBorderBright: Color(0xFF3E584E),
      darkTextPrimary: Color(0xFFF7F8F5),
      darkTextSecondary: Color(0xFFCFDCD7),
      darkTextMuted: Color(0xFFACBDB6),
      darkSoftPrimary: Color(0xFF1B3830),
      darkGold: Color(0xFFE2C584),
      darkRingTrack: Color(0xFF1E2F2A),
      darkArchBg: Color(0xFF103E30),
      darkHeroPanel: Color(0xFF09261D),
    ),
    IcdlColorTheme(
      id: 'sapphire',
      name: 'Al-Andalus Sapphire',
      subtitle: 'Cool mineral chalk, royal lapis blue & moon gold',
      lightPrimary: Color(0xFF123B6D),
      lightSecondary: Color(0xFF0B2242),
      lightBackground: Color(0xFFF4F6FA),
      lightSurface: Color(0xFFFFFFFF),
      lightCardMuted: Color(0xFFE7ECF4),
      lightBorder: Color(0xFFC6D0DE),
      lightBorderSubtle: Color(0xFFD9E1EC),
      lightTextPrimary: Color(0xFF0A1019),
      lightTextSecondary: Color(0xFF283344),
      lightTextMuted: Color(0xFF404E61),
      lightSoftPrimary: Color(0xFFE2EAF5),
      lightSoftBorder: Color(0xFFB5C7DF),
      lightGold: Color(0xFF7D591B),
      lightRingTrack: Color(0xFFD1DCE9),
      lightHeroPanel: Color(0xFF0D2647),
      darkPrimary: Color(0xFF8EC2FF),
      darkSecondary: Color(0xFF60A5FA),
      darkCtaFg: Color(0xFF081220),
      darkBackground: Color(0xFF090F18),
      darkSurface: Color(0xFF101927),
      darkCardMuted: Color(0xFF182438),
      darkBorder: Color(0xFF2E425E),
      darkBorderBright: Color(0xFF3E587D),
      darkTextPrimary: Color(0xFFF4F8FD),
      darkTextSecondary: Color(0xFFCEDCEF),
      darkTextMuted: Color(0xFFABBDD4),
      darkSoftPrimary: Color(0xFF192B45),
      darkGold: Color(0xFFE8CA86),
      darkRingTrack: Color(0xFF1B2B42),
      darkArchBg: Color(0xFF122642),
      darkHeroPanel: Color(0xFF0A172B),
    ),
    IcdlColorTheme(
      id: 'olive',
      name: 'Al-Quds Olive',
      subtitle: 'Warm Jerusalem stone, olive branch & antique brass',
      lightPrimary: Color(0xFF394B1A),
      lightSecondary: Color(0xFF212D0E),
      lightBackground: Color(0xFFF7F6F0),
      lightSurface: Color(0xFFFFFFFF),
      lightCardMuted: Color(0xFFEAEAE0),
      lightBorder: Color(0xFFCFD0C1),
      lightBorderSubtle: Color(0xFFDFE0D3),
      lightTextPrimary: Color(0xFF0E1309),
      lightTextSecondary: Color(0xFF303825),
      lightTextMuted: Color(0xFF48513C),
      lightSoftPrimary: Color(0xFFE8ECDD),
      lightSoftBorder: Color(0xFFC2CBB0),
      lightGold: Color(0xFF7D5919),
      lightRingTrack: Color(0xFFD7DACB),
      lightHeroPanel: Color(0xFF243111),
      darkPrimary: Color(0xFFCFE38C),
      darkSecondary: Color(0xFFA3BE5E),
      darkCtaFg: Color(0xFF131908),
      darkBackground: Color(0xFF0C1008),
      darkSurface: Color(0xFF141B0F),
      darkCardMuted: Color(0xFF1C2515),
      darkBorder: Color(0xFF38482D),
      darkBorderBright: Color(0xFF4A5F3C),
      darkTextPrimary: Color(0xFFF7F8F1),
      darkTextSecondary: Color(0xFFD3DEC4),
      darkTextMuted: Color(0xFFB3C2A0),
      darkSoftPrimary: Color(0xFF232E19),
      darkGold: Color(0xFFE5C882),
      darkRingTrack: Color(0xFF232E1B),
      darkArchBg: Color(0xFF202D16),
      darkHeroPanel: Color(0xFF121A0B),
    ),
    IcdlColorTheme(
      id: 'terracotta',
      name: 'Marrakech Terracotta',
      subtitle: 'Desert plaster, burnt clay & warm saffron',
      lightPrimary: Color(0xFF81311B),
      lightSecondary: Color(0xFF4D1C0F),
      lightBackground: Color(0xFFF9F5F2),
      lightSurface: Color(0xFFFFFFFF),
      lightCardMuted: Color(0xFFEDE3DD),
      lightBorder: Color(0xFFD6C7BF),
      lightBorderSubtle: Color(0xFFE6DAD3),
      lightTextPrimary: Color(0xFF140B09),
      lightTextSecondary: Color(0xFF3B2B27),
      lightTextMuted: Color(0xFF53403B),
      lightSoftPrimary: Color(0xFFF3E5DF),
      lightSoftBorder: Color(0xFFD8BCB1),
      lightGold: Color(0xFF825314),
      lightRingTrack: Color(0xFFE1D2CA),
      lightHeroPanel: Color(0xFF4E1E11),
      darkPrimary: Color(0xFFF4B490),
      darkSecondary: Color(0xFFE28A5B),
      darkCtaFg: Color(0xFF1F0E08),
      darkBackground: Color(0xFF130B09),
      darkSurface: Color(0xFF1E120F),
      darkCardMuted: Color(0xFF281A16),
      darkBorder: Color(0xFF4B332C),
      darkBorderBright: Color(0xFF61433A),
      darkTextPrimary: Color(0xFFFAF4F1),
      darkTextSecondary: Color(0xFFE4CFC8),
      darkTextMuted: Color(0xFFC8B0A8),
      darkSoftPrimary: Color(0xFF361F19),
      darkGold: Color(0xFFEDC684),
      darkRingTrack: Color(0xFF32201C),
      darkArchBg: Color(0xFF351B14),
      darkHeroPanel: Color(0xFF20100B),
    ),
    IcdlColorTheme(
      id: 'pomegranate',
      name: 'Iznik Pomegranate',
      subtitle: 'Rosewater chalk, deep burgundy & gilded plum',
      lightPrimary: Color(0xFF661D39),
      lightSecondary: Color(0xFF3F1022),
      lightBackground: Color(0xFFF8F4F6),
      lightSurface: Color(0xFFFFFFFF),
      lightCardMuted: Color(0xFFECE2E7),
      lightBorder: Color(0xFFD4C4CC),
      lightBorderSubtle: Color(0xFFE4D8DF),
      lightTextPrimary: Color(0xFF130A0E),
      lightTextSecondary: Color(0xFF3A2730),
      lightTextMuted: Color(0xFF513C46),
      lightSoftPrimary: Color(0xFFF2E3E9),
      lightSoftBorder: Color(0xFFD7B7C4),
      lightGold: Color(0xFF7D5C20),
      lightRingTrack: Color(0xFFDFCFD7),
      lightHeroPanel: Color(0xFF431225),
      darkPrimary: Color(0xFFF2ACCB),
      darkSecondary: Color(0xFFDB7C9D),
      darkCtaFg: Color(0xFF1E0912),
      darkBackground: Color(0xFF120A0E),
      darkSurface: Color(0xFF1D1117),
      darkCardMuted: Color(0xFF271820),
      darkBorder: Color(0xFF48303C),
      darkBorderBright: Color(0xFF5E3F4E),
      darkTextPrimary: Color(0xFFFAF3F6),
      darkTextSecondary: Color(0xFFDFCCD5),
      darkTextMuted: Color(0xFFC5ADB8),
      darkSoftPrimary: Color(0xFF351B27),
      darkGold: Color(0xFFEAC784),
      darkRingTrack: Color(0xFF301E27),
      darkArchBg: Color(0xFF341624),
      darkHeroPanel: Color(0xFF1E0C15),
    ),
    IcdlColorTheme(
      id: 'samarkand',
      name: 'Samarkand Turquoise',
      subtitle: 'Ceramic mist, glazed teal & Caspian cyan',
      lightPrimary: Color(0xFF0A4E57),
      lightSecondary: Color(0xFF063137),
      lightBackground: Color(0xFFF3F8F8),
      lightSurface: Color(0xFFFFFFFF),
      lightCardMuted: Color(0xFFE2ECEE),
      lightBorder: Color(0xFFC1D4D7),
      lightBorderSubtle: Color(0xFFD7E5E7),
      lightTextPrimary: Color(0xFF081315),
      lightTextSecondary: Color(0xFF26393D),
      lightTextMuted: Color(0xFF3E5256),
      lightSoftPrimary: Color(0xFFDFEEF0),
      lightSoftBorder: Color(0xFFB1CFD4),
      lightGold: Color(0xFF7B5E24),
      lightRingTrack: Color(0xFFCDE0E3),
      lightHeroPanel: Color(0xFF073238),
      darkPrimary: Color(0xFF72E0E9),
      darkSecondary: Color(0xFF3EC4CF),
      darkCtaFg: Color(0xFF061619),
      darkBackground: Color(0xFF081214),
      darkSurface: Color(0xFF0F1D20),
      darkCardMuted: Color(0xFF16292D),
      darkBorder: Color(0xFF2B4B51),
      darkBorderBright: Color(0xFF3A626A),
      darkTextPrimary: Color(0xFFF2FAFB),
      darkTextSecondary: Color(0xFFC7E0E3),
      darkTextMuted: Color(0xFFA6C2C7),
      darkSoftPrimary: Color(0xFF16353A),
      darkGold: Color(0xFFE4C782),
      darkRingTrack: Color(0xFF1B3034),
      darkArchBg: Color(0xFF10363C),
      darkHeroPanel: Color(0xFF082024),
    ),
    IcdlColorTheme(
      id: 'onyx',
      name: 'Onyx & Illuminated Gold',
      subtitle: 'Alabaster monochrome charcoal & calligraphy gold',
      lightPrimary: Color(0xFF171C19),
      lightSecondary: Color(0xFF0D100F),
      lightBackground: Color(0xFFF5F5F4),
      lightSurface: Color(0xFFFFFFFF),
      lightCardMuted: Color(0xFFE7E7E5),
      lightBorder: Color(0xFFC8C9C6),
      lightBorderSubtle: Color(0xFFDCDDD9),
      lightTextPrimary: Color(0xFF090B0A),
      lightTextSecondary: Color(0xFF2B2E2C),
      lightTextMuted: Color(0xFF444845),
      lightSoftPrimary: Color(0xFFE6E6E3),
      lightSoftBorder: Color(0xFFC2C2BE),
      lightGold: Color(0xFF7A5B1C),
      lightRingTrack: Color(0xFFD2D2CE),
      lightHeroPanel: Color(0xFF151817),
      darkPrimary: Color(0xFFECCD7E),
      darkSecondary: Color(0xFFD4AF57),
      darkCtaFg: Color(0xFF12100A),
      darkBackground: Color(0xFF090A09),
      darkSurface: Color(0xFF131514),
      darkCardMuted: Color(0xFF1C1E1D),
      darkBorder: Color(0xFF383C39),
      darkBorderBright: Color(0xFF4B504C),
      darkTextPrimary: Color(0xFFF7F6F1),
      darkTextSecondary: Color(0xFFD4D5CF),
      darkTextMuted: Color(0xFFB4B6B0),
      darkSoftPrimary: Color(0xFF25241D),
      darkGold: Color(0xFFECCD7E),
      darkRingTrack: Color(0xFF232624),
      darkArchBg: Color(0xFF1B1D1B),
      darkHeroPanel: Color(0xFF101211),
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
