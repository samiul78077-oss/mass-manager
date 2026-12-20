import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

const kPrimary = Color(0xFF1B8A5A);
const kAccent = Color(0xFFF59E0B);
const kDue = Color(0xFFDC2626);

ThemeData buildTheme(Brightness b, String lang) {
  final scheme = ColorScheme.fromSeed(
    seedColor: kPrimary,
    secondary: kAccent,
    error: kDue,
    brightness: b,
    surface: b == Brightness.dark ? const Color(0xFF0F1A15) : const Color(0xFFF8FAF9),
  );
  final base = ThemeData(colorScheme: scheme, useMaterial3: true, brightness: b);
  final text = lang == 'bn'
      ? GoogleFonts.hindSiliguriTextTheme(base.textTheme)
      : GoogleFonts.interTextTheme(base.textTheme);
  return base.copyWith(
    textTheme: text,
    scaffoldBackgroundColor: scheme.surface,
    cardTheme: CardTheme(
      elevation: 0,
      margin: EdgeInsets.zero,
      color: b == Brightness.dark ? const Color(0xFF16251E) : Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
    ),
    inputDecorationTheme: InputDecorationTheme(
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size.fromHeight(52), // বড় tap target
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
    ),
  );
}
