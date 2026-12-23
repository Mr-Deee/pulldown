import 'package:flutter/material.dart';

/// Amber marks movement only: the line that sweeps down a thumbnail as it downloads.
const pullLine = Color(0xFFF0A202);

ThemeData pulldownTheme(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  final ground = dark ? const Color(0xFF0C1513) : const Color(0xFFEEF2F0);
  final card = dark ? const Color(0xFF15221F) : Colors.white;
  final scheme = ColorScheme.fromSeed(
    seedColor: const Color(0xFF0E5A50),
    brightness: brightness,
  ).copyWith(
    primary: dark ? const Color(0xFF7AD3C3) : const Color(0xFF0E5A50),
    onPrimary: dark ? const Color(0xFF00312A) : Colors.white,
    surface: ground,
    onSurface: dark ? const Color(0xFFE2EBE8) : const Color(0xFF10201C),
    onSurfaceVariant: dark ? const Color(0xFFA3B5B0) : const Color(0xFF4C5F5A),
    surfaceContainer: card,
    surfaceContainerLow: card,
    outlineVariant: dark ? const Color(0xFF2A3A36) : const Color(0xFFD3DCD9),
  );
  final base = ThemeData(colorScheme: scheme, useMaterial3: true);
  return base.copyWith(
    scaffoldBackgroundColor: ground,
    textTheme: base.textTheme.copyWith(
      headlineMedium: base.textTheme.headlineMedium?.copyWith(
        fontWeight: FontWeight.w800,
        letterSpacing: -0.8,
      ),
      titleMedium: base.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(64, 52),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
    ),
    snackBarTheme: const SnackBarThemeData(behavior: SnackBarBehavior.floating),
  );
}
