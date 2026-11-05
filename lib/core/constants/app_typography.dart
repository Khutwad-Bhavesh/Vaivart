import 'dart:io';
import 'package:flutter/material.dart';

class AppTypography {
  AppTypography._();

  static final String? _fontFamily = Platform.isWindows ? 'Segoe UI' : null;
  static const List<String> _fontFallback = ['Inter', 'Roboto', 'sans-serif'];

  static final TextTheme textTheme = applyTo(ThemeData.light().textTheme);

  static TextTheme applyTo(TextTheme base) => base.apply(
        fontFamily: _fontFamily,
        fontFamilyFallback: _fontFallback,
      );

  static final TextStyle label = TextStyle(
    fontFamily: _fontFamily,
    fontFamilyFallback: _fontFallback,
    fontSize: 12,
    fontWeight: FontWeight.w500,
    letterSpacing: 0.03,
  );

  static final TextStyle body = TextStyle(
    fontFamily: _fontFamily,
    fontFamilyFallback: _fontFallback,
    fontSize: 13,
  );

  static final TextStyle caption = TextStyle(
    fontFamily: _fontFamily,
    fontFamilyFallback: _fontFallback,
    fontSize: 11,
    letterSpacing: 0.02,
  );

  static final TextStyle sectionHeader = TextStyle(
    fontFamily: _fontFamily,
    fontFamilyFallback: _fontFallback,
    fontSize: 10,
    fontWeight: FontWeight.w500,
    letterSpacing: 0.08,
  );
}
