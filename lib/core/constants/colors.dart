import 'package:flutter/material.dart';

/// Sabi colour tokens (Phase 1 design system: calm near-black canvas, soft
/// grey surfaces, white primary actions, orange used sparingly).
///
/// The named tokens below ([bgCanvas], [surfaceCard], ...) are the source of
/// truth; the older names ([background], [surface], ...) alias them so every
/// existing screen picks up the new palette.
class AppColors {
  // ---------------------------------------------------------------------------
  // Design tokens
  // ---------------------------------------------------------------------------

  /// Main scaffold background across the app.
  static const bgCanvas = Color(0xFF0F0F0F);

  /// Primary cards, bottom sheets, transaction rows, settings groups.
  static const surfaceCard = Color(0xFF1E1F24);

  /// Secondary pills, inputs, inactive chips, keypad keys, active nav pill.
  static const surfaceElevated = Color(0xFF2A2B30);

  /// Subtle tap / pressed feedback.
  static const surfacePressed = Color(0xFF2D2E33);

  /// Primary CTA: crisp white pill with near-black text.
  static const ctaPrimaryBg = Color(0xFFFFFFFF);
  static const ctaPrimaryFg = Color(0xFF0F0F0F);

  /// Bitcoin orange. Use sparingly: Bitcoin / Lightning icons, sats
  /// indicators, the BTC wallet badge and small brand highlights. Not for
  /// buttons or tabs.
  static const accentOrange = Color(0xFFF7931A);

  static const textPrimary = Color(0xFFFFFFFF);
  static const textSecondary = Color(0xFF8E8E93);

  static const statusSuccess = Color(0xFF22C55E);
  static const statusDanger = Color(0xFFEF4444);

  /// Wallet card fills (Home card stack and Wallet tab). Bitcoin uses
  /// [surfaceCard]; the other rails get a deep tint so the peeking edges of
  /// the stack read as different wallets.
  static const railUsdb = Color(0xFF262F3F); // cool slate
  static const railEcash = Color(0xFF25352D); // emerald slate
  static const railUsdt = Color(0xFF223A38); // teal slate

  // ---------------------------------------------------------------------------
  // Existing names (kept so current screens keep compiling)
  // ---------------------------------------------------------------------------

  /// Brand orange (same as [accentOrange]).
  static const primary = accentOrange;
  static const primaryHover = Color(0xFFFFA63D);

  /// Text/icon colour placed on top of [primary].
  static const onPrimary = Color(0xFF120A00);

  // Surfaces, darkest to lightest
  static const background = bgCanvas;
  static const surfaceSoft = Color(0xFF17181C);
  static const surface = surfaceCard;

  // Hairlines. Dividers are transparent in the theme; these remain for the
  // few outlines that still need them (e.g. a card inside a same-colour
  // bubble).
  static const line = Color(0x12FFFFFF); // white 7%
  static const lineStrong = Color(0x24FFFFFF); // white 14%

  // Text
  static const textTertiary = Color(0xFF7C7C82);
  static const textMuted = Color(0xFF636366);

  // Status
  static const accentGreen = statusSuccess;
  static const accentRed = statusDanger;
  static const accentYellow = Color(0xFFEAB308);
  static const accentPurple = Color(0xFFA77BFF);

  static const disabled = Color(0xFF814F1A);
  static const borderColor = Color(0xFF6B7280);
}

