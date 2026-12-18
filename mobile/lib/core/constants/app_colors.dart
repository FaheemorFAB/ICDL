// app_colors.dart — Swiss-Inspired Editorial Minimalism Tokens (Light) + Obsidian (Dark).

import 'package:material_ui/material_ui.dart';

class AppColors {
  // ---------------------------------------------------------------------------
  // BRAND — ICDL Sanctuary Emerald & Illuminated Gold Palette
  // ---------------------------------------------------------------------------
  static const Color emeraldDeep    = Color(0xFF0A2E24);
  static const Color emeraldDark    = Color(0xFF047857); // Light mode primary
  static const Color emerald        = Color(0xFF047857);
  static const Color emeraldLight   = Color(0xFF34D399); // Verified vibrant green
  static const Color darkAccentDeep = Color(0xFF1C5C47);
  static const Color lighterGreen   = Color(0xFF047857);
  static const Color emeraldVibrant = Color(0xFF34D399);
  static const Color emeraldSoft    = Color(0xFFE6F4EE);
  static const Color darkEmeraldSoft = Color(0xFF17513F);
  static const Color mintSoft       = Color(0xFFE6F4EE);
  static const Color mintBorder     = Color(0xFFC2DED1);
  static const Color forestGreen    = Color(0xFF0D372B);
  static const Color goldAccent     = Color(0xFFE5C56F); // Parchment Illuminated Gold
  static const Color goldDarkText   = Color(0xFF0D372B); // Dark emerald ink on Gold
  static const Color goldSoft       = Color(0xFFB48A28); // Antique brass for Light Mode

  // ---------------------------------------------------------------------------
  // LIGHT MODE — Warm Limestone Ivory, Chalk & Emerald
  // ---------------------------------------------------------------------------
  static const Color lightPrimary        = Color(0xFF047857);
  static const Color lightBackground     = Color(0xFFF7F8F3);
  static const Color lightSurface        = Color(0xFFFFFFFF);
  static const Color lightCard           = Color(0xFFFFFFFF);
  static const Color lightCardMuted      = Color(0xFFEEF2EC);
  static const Color lightCardGlass      = Color(0xFFFCFDF9);
  static const Color lightBorder         = Color(0xFFD8E2D9);
  static const Color lightBorderSubtle   = Color(0xFFE7EDE7);
  static const Color lightTextPrimary    = Color(0xFF0D1B15);
  static const Color lightTextSecondary  = Color(0xFF4F6359);
  static const Color lightTextMuted      = Color(0xFF63786E);
  static const Color lightRingTrack      = Color(0xFFDCE5DD);
  static const Color lightTick           = Color(0xFFC7D0C9);
  static const Color lightAmberSoft      = Color(0xFFFAF1DA);
  static const Color lightRedSoft        = Color(0xFFFBEAEA);

  // ---------------------------------------------------------------------------
  // DARK MODE — Deep Sanctuary Emerald & Parchment Gold
  // ---------------------------------------------------------------------------
  static const Color darkPrimary         = Color(0xFFE5C56F);
  static const Color darkBackground      = Color(0xFF0D372B);
  static const Color darkSurface         = Color(0xFF134737);
  static const Color darkCard            = Color(0xFF134737);
  static const Color darkCardMuted       = Color(0xFF185341);
  static const Color darkCardGlass       = Color(0xFF154C3C);
  static const Color darkBorder          = Color(0xFF246652);
  static const Color darkBorderBright    = Color(0xFF317B64);
  static const Color darkTextPrimary     = Color(0xFFF4F5F0);
  static const Color darkTextSecondary   = Color(0xFF9FC0B2);
  static const Color darkTextMuted       = Color(0xFF83AB9B);
  static const Color darkRingTrack       = Color(0xFF1F5D4A);
  static const Color darkTick            = Color(0xFF2B6F5A);
  static const Color darkAmberSoft       = Color(0xFF332B15);
  static const Color darkRedSoft         = Color(0xFF3D2224);

  // ---------------------------------------------------------------------------
  // SEMANTIC STATUS COLOURS — Meaning-only, balanced contrast
  // ---------------------------------------------------------------------------
  static const Color present      = Color(0xFF047857);
  static const Color presentDark  = Color(0xFF34D399);
  static const Color absent       = Color(0xFFB3261E);
  static const Color absentDark   = Color(0xFFF87171);
  static const Color leave        = Color(0xFFB45309);
  static const Color leaveDark    = Color(0xFFE5C56F);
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
