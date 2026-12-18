import 'package:flutter/material.dart';

class MicdropColors {
  static const Color bg = Color(0xFF101211);
  static const Color side = Color(0xFF141716);
  static const Color panel = Color(0xFF1A1D1C);
  static const Color hover = Color(0xFF222625);
  static const Color line = Color(0xFF2A2F2D);
  static const Color fg = Color(0xFFEEF1EF);
  static const Color sub = Color(0xFF949E9A);
  static const Color accent = Color(0xFFB7FA63);
  static const Color ink = Color(0xFF131611);
  static const Color tint = Color(0xFF1F2A19);
  static const Color danger = Color(0xFFFF8A7A);
  static const Color dangerTint = Color(0x22FF8A7A);
}

ThemeData buildMicdropTheme() {
  const colorScheme = ColorScheme.dark(
    primary: MicdropColors.accent,
    onPrimary: MicdropColors.ink,
    surface: MicdropColors.panel,
    onSurface: MicdropColors.fg,
    error: MicdropColors.danger,
    onError: MicdropColors.ink,
    outline: MicdropColors.line,
  );

  return ThemeData(
    useMaterial3: true,
    brightness: Brightness.dark,
    colorScheme: colorScheme,
    scaffoldBackgroundColor: MicdropColors.bg,
    fontFamily: 'sans-serif',
    appBarTheme: const AppBarTheme(
      backgroundColor: MicdropColors.bg,
      foregroundColor: MicdropColors.fg,
      elevation: 0,
      scrolledUnderElevation: 0,
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: MicdropColors.panel,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: MicdropColors.line),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: MicdropColors.side,
      hintStyle: const TextStyle(color: MicdropColors.sub),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: const BorderSide(color: MicdropColors.line),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: const BorderSide(color: MicdropColors.line),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: const BorderSide(color: MicdropColors.accent, width: 1.5),
      ),
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
    ),
  );
}
