// app_colors.dart — Quiet Islamic minimalism Tokens (Light) + Obsidian (Dark).

import 'package:material_ui/material_ui.dart';

class AppColors {
  // ---------------------------------------------------------------------------
  // BRAND — ICDL Sanctuary Emerald & Illuminated Gold Palette
  // ---------------------------------------------------------------------------
  static const Color emeraldDeep    = Color(0xFF0B211D);
  static const Color emeraldDark    = Color(0xFF0F5047); // Light mode primary
  static const Color emerald        = Color(0xFF0F5047);
  static const Color emeraldLight   = Color(0xFF34D399); // Verified vibrant green
  static const Color darkAccentDeep = Color(0xFF1D473D);
  static const Color lighterGreen   = Color(0xFF0F5047);
  static const Color emeraldVibrant = Color(0xFF34D399);
  static const Color emeraldSoft    = Color(0xFFE5EEEB);
  static const Color darkEmeraldSoft = Color(0xFF1B3A32);
  static const Color mintSoft       = Color(0xFFE5EEEB);
  static const Color mintBorder     = Color(0xFFC5D6D0);
  static const Color forestGreen    = Color(0xFF0C2B26);
  static const Color goldAccent     = Color(0xFFD4B678); // Parchment Illuminated Gold
  static const Color goldDarkText   = Color(0xFF14201C); // Dark emerald ink on Gold
  static const Color goldSoft       = Color(0xFF8A6D32); // Antique brass for Light Mode

  // ---------------------------------------------------------------------------
  // LIGHT MODE — Warm Limestone Ivory, Chalk & Emerald
  // ---------------------------------------------------------------------------
  static const Color lightPrimary        = Color(0xFF0F5047);
  static const Color lightBackground     = Color(0xFFF6F7F4);
  static const Color lightSurface        = Color(0xFFFFFFFF);
  static const Color lightCard           = Color(0xFFFFFFFF);
  static const Color lightCardMuted      = Color(0xFFEFF1ED);
  static const Color lightCardGlass      = Color(0xFFFCFDF9);
  static const Color lightBorder         = Color(0xFFE0E4DE);
  static const Color lightBorderSubtle   = Color(0xFFEAEDE8);
  static const Color lightTextPrimary    = Color(0xFF14201C);
  static const Color lightTextSecondary  = Color(0xFF4D5C57);
  static const Color lightTextMuted      = Color(0xFF66746F);
  static const Color lightRingTrack      = Color(0xFFDCE5DD);
  static const Color lightTick           = Color(0xFFC7D0C9);
  static const Color lightAmberSoft      = Color(0xFFFAF1DA);
  static const Color lightRedSoft        = Color(0xFFFBEAEA);

  // ---------------------------------------------------------------------------
  // DARK MODE — Deep Sanctuary Emerald & Parchment Gold
  // ---------------------------------------------------------------------------
  static const Color darkPrimary         = Color(0xFFD4B678);
  static const Color darkBackground      = Color(0xFF0B1412);
  static const Color darkSurface         = Color(0xFF111D1A);
  static const Color darkCard            = Color(0xFF111D1A);
  static const Color darkCardMuted       = Color(0xFF172522);
  static const Color darkCardGlass       = Color(0xFF14211E);
  static const Color darkBorder          = Color(0xFF22332F);
  static const Color darkBorderBright    = Color(0xFF33493F);
  static const Color darkTextPrimary     = Color(0xFFF1F2EE);
  static const Color darkTextSecondary   = Color(0xFFA3B5AE);
  static const Color darkTextMuted       = Color(0xFF859A92);
  static const Color darkRingTrack       = Color(0xFF1E2F2A);
  static const Color darkTick            = Color(0xFF2C423B);
  static const Color darkAmberSoft       = Color(0xFF332B15);
  static const Color darkRedSoft         = Color(0xFF3D2224);

  // ---------------------------------------------------------------------------
  // SEMANTIC STATUS COLOURS — Meaning-only, balanced contrast
  // ---------------------------------------------------------------------------
  static const Color present      = Color(0xFF0F6B55);
  static const Color presentDark  = Color(0xFF5CC9A0);
  static const Color absent       = Color(0xFFB3261E);
  static const Color absentDark   = Color(0xFFF87171);
  static const Color leave        = Color(0xFFB45309);
  static const Color leaveDark    = Color(0xFFD4B678);
  static const Color warning      = Color(0xFFB45309);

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

  // Legacy aliases
  static const Color primary       = lightPrimary;
  static const Color secondary     = forestGreen;
  static const Color background    = lightBackground;
  static const Color surface       = lightSurface;
  static const Color textPrimary   = lightTextPrimary;
  static const Color textSecondary = lightTextSecondary;
  static const Color border        = lightBorder;
}
