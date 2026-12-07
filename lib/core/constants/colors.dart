import 'package:flutter/material.dart';

/// Sabi colour tokens. Shared with the website (sabiwallet.online) so the app
/// and the marketing mockups look the same.
class AppColors {
  // Brand
  static const primary = Color(0xFFF7931A);
  static const primaryHover = Color(0xFFFFA63D);

  /// Text/icon colour placed on top of [primary].
  static const onPrimary = Color(0xFF120A00);

  // Surfaces, darkest to lightest
  static const background = Color(0xFF0B0B16);
  static const surfaceSoft = Color(0xFF11111F);
  static const surface = Color(0xFF17172B);
  static const surfaceElevated = Color(0xFF1E1E36);

  // Hairlines
  static const line = Color(0x12FFFFFF); // white 7%
  static const lineStrong = Color(0x24FFFFFF); // white 14%

  // Text
  static const textPrimary = Colors.white;
  static const textSecondary = Color(0xFFA7A7BA);
  static const textTertiary = Color(0xFF8B8BA3);
  static const textMuted = Color(0xFF6D6D84);

  // Status
  static const accentGreen = Color(0xFF2FD39A);
  static const accentRed = Color(0xFFFF5C5C);
  static const accentYellow = Color(0xFFEAB308);
  static const accentPurple = Color(0xFFA77BFF);

  static const disabled = Color(0xFF814F1A);
  static const borderColor = Color(0xFF6B7280);
}
