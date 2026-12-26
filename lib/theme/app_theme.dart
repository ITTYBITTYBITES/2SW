// Phase 2: visual tokens from docs/05_TECH_ARCHITECTURE.md §1.
// Editorial dark-slate sci-fi: open canvas, hairline dividers, Inter
// 500/700/800, 4pt spacing grid. No heavy bordered boxes around
// every label/metric — whitespace and type hierarchy do the work.

import 'package:flutter/material.dart';

Color hexColor(String hex) {
  final value = int.parse(hex.replaceFirst('#', ''), radix: 16);
  return Color(0xFF000000 | value);
}

abstract final class AppColors {
  static final canvas = hexColor('#05070A');
  static final surface = hexColor('#0D1320');
  static final hairline = Colors.white.withValues(alpha: 0.12);
  static final textPrimary = hexColor('#F2F7FA');
  static final textSecondary = hexColor('#8A9BA8');
  static final volt = hexColor('#CCFF00');
  static final cyan = hexColor('#00E5FF');
  static final gold = hexColor('#FFB703');
  static final crimson = hexColor('#FF2A55');
  static final violet = hexColor('#9D4EDD');
  static final solaris = hexColor('#FF8C42');
  static final chronos = hexColor('#E03A8A');
  static final ice = hexColor('#E8F6FF');
  static final red = hexColor('#FF3B5C');
  static final green = hexColor('#3DDC84');
}

abstract final class AppSpacing {
  static const double s4 = 4;
  static const double s8 = 8;
  static const double s12 = 12;
  static const double s16 = 16;
  static const double s24 = 24;
  static const double s32 = 32;
  static const double s48 = 48;
  static const double s64 = 64;
}

class OpticTheme {
  final String id;
  final String name;
  final Color color;
  final Color secondary;
  final int unlockXp; // rank unlock (docs/03); season themes use 0 + gate below
  final bool seasonOnly;

  const OpticTheme({
    required this.id,
    required this.name,
    required this.color,
    required this.secondary,
    required this.unlockXp,
    this.seasonOnly = false,
  });
}

/// Optic themes from docs/01 §9 / docs/03. Unlock XP is the clearance
/// threshold (single source: state.xp). Season themes are gated by
/// isSeasonPassActive in the UI via AppController, not by XP.
final List<OpticTheme> opticThemes = [
  OpticTheme(
      id: 'volt',
      name: 'VOLT',
      color: AppColors.volt,
      secondary: AppColors.cyan,
      unlockXp: 0),
  OpticTheme(
      id: 'cyan',
      name: 'CYAN',
      color: AppColors.cyan,
      secondary: AppColors.violet,
      unlockXp: 500),
  OpticTheme(
      id: 'gold',
      name: 'GOLD',
      color: AppColors.gold,
      secondary: AppColors.volt,
      unlockXp: 1000),
  OpticTheme(
      id: 'violet',
      name: 'VIOLET',
      color: AppColors.violet,
      secondary: AppColors.cyan,
      unlockXp: 2500),
  OpticTheme(
      id: 'crimson',
      name: 'CRIMSON',
      color: AppColors.crimson,
      secondary: AppColors.gold,
      unlockXp: 5000),
  OpticTheme(
      id: 'solaris',
      name: 'SOLARIS',
      color: AppColors.solaris,
      secondary: AppColors.gold,
      unlockXp: 0,
      seasonOnly: true),
  OpticTheme(
      id: 'chronos',
      name: 'CHRONOS',
      color: AppColors.chronos,
      secondary: AppColors.violet,
      unlockXp: 0,
      seasonOnly: true),
  OpticTheme(
      id: 'ice',
      name: 'ICE',
      color: AppColors.ice,
      secondary: AppColors.cyan,
      unlockXp: 0,
      seasonOnly: true),
];

OpticTheme opticById(String id) =>
    opticThemes.firstWhere((t) => t.id == id, orElse: () => opticThemes.first);

/// Pure presentation label only — districts have zero game logic.
String districtForDepth(int depth) {
  if (depth <= 5) return 'NEON GRID';
  if (depth <= 10) return 'QUANTUM VAULT';
  if (depth <= 15) return 'SYNTH CITY';
  if (depth <= 20) return 'STELLAR FORGE';
  if (depth <= 25) return 'SOLARIS AIRLOCK';
  if (depth <= 30) return 'CHRONOS RIFT';
  return 'EVENT HORIZON';
}

class AppTheme {
  static ThemeData get dark {
    final scheme = ColorScheme.dark(
      primary: AppColors.cyan,
      secondary: AppColors.volt,
      surface: AppColors.surface,
      onSurface: AppColors.textPrimary,
      error: AppColors.crimson,
    );
    return ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      scaffoldBackgroundColor: AppColors.canvas,
      dividerColor: AppColors.hairline,
      fontFamily: 'Inter',
      textTheme: TextTheme(
        displayLarge: TextStyle(
            fontSize: 44,
            fontWeight: FontWeight.w800,
            height: 1.05,
            color: AppColors.textPrimary),
        headlineLarge: TextStyle(
            fontSize: 28,
            fontWeight: FontWeight.w800,
            height: 1.1,
            color: AppColors.textPrimary),
        titleLarge: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w700,
            height: 1.2,
            color: AppColors.textPrimary),
        bodyLarge: TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w500,
            height: 1.4,
            color: AppColors.textPrimary),
        bodyMedium: TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w500,
            height: 1.4,
            color: AppColors.textSecondary),
        labelLarge: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w700,
            letterSpacing: 1.2,
            color: AppColors.textSecondary),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: AppColors.cyan,
          foregroundColor: AppColors.canvas,
          textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: AppColors.textPrimary,
          side: BorderSide(color: AppColors.hairline),
          textStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
        ),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: AppColors.surface,
        side: BorderSide(color: AppColors.hairline),
        labelStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: AppColors.canvas,
        indicatorColor: AppColors.surface,
        labelTextStyle: WidgetStateProperty.resolveWith(
          (states) => TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w700,
            letterSpacing: 1.0,
            color: states.contains(WidgetState.selected)
                ? AppColors.volt
                : AppColors.textSecondary,
          ),
        ),
      ),
    );
  }
}
