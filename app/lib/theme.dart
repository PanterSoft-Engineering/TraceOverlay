import 'package:flutter/material.dart';

/// Dark theme: near-black instrument panel, one warm accent.
final darkAppTheme = _build(Brightness.dark);

/// The same design in light, for the Erscheinungsbild preference.
final lightAppTheme = _build(Brightness.light);

ThemeData themeFor(String name) =>
    name == 'light' ? lightAppTheme : darkAppTheme;

ThemeData _build(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  return ThemeData(
    useMaterial3: true,
    brightness: brightness,
    colorScheme: ColorScheme.fromSeed(
      seedColor: const Color(0xFFFF6B1A),
      brightness: brightness,
      surface: dark ? const Color(0xFF121316) : const Color(0xFFF6F6F8),
    ),
    scaffoldBackgroundColor:
        dark ? const Color(0xFF0E0F11) : const Color(0xFFFFFFFF),
    dividerColor: dark ? const Color(0xFF26282D) : const Color(0xFFDDDEE3),
    inputDecorationTheme: const InputDecorationTheme(
      filled: true,
      border: OutlineInputBorder(borderSide: BorderSide.none),
    ),
  );
}

/// Stable per-signal colour: same channel keeps its colour across sessions
/// without anyone having to store a palette assignment.
Color traceColor(String name) =>
    HSLColor.fromAHSL(1, (name.hashCode.abs() % 360).toDouble(), .68, .62)
        .toColor();
