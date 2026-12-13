import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:sabi_wallet/core/constants/colors.dart';
import 'package:sabi_wallet/core/theme/app_motion.dart';

export 'app_motion.dart';

/// Font families bundled in pubspec.yaml.
class AppFonts {
  /// Body and UI text.
  static const body = 'Inter';

  /// Headlines and large amounts (tight, heavy display face).
  static const display = 'InterTight';
}

/// Corner radii used across the design system.
class AppRadius {
  static double get sm => 12.r;
  static double get md => 16.r;
  static double get lg => 20.r;
  static double get xl => 24.r;

  /// Primary cards and modal bottom sheets.
  static const double card = 24;

  /// Cards nested in a card, inputs, list tiles inside sheets.
  static const double nested = 18;

  /// Compact grid tiles (marketplace listing cards).
  static const double tile = 20;

  /// Stadium: primary / secondary buttons and filter chips.
  static const double pill = 999;
}

/// Text styles. Getters so ScreenUtil sizes resolve after init.
class AppText {
  /// Large balance / amount display.
  static TextStyle display(double size, {Color color = AppColors.textPrimary}) =>
      TextStyle(
        fontFamily: AppFonts.display,
        fontSize: size,
        fontWeight: FontWeight.w800,
        letterSpacing: -0.035 * size,
        height: 1.05,
        color: color,
      );

  /// Screen titles ("Utilities", "Activity").
  static TextStyle get h1 => TextStyle(
    fontFamily: AppFonts.display,
    fontSize: 26.sp,
    fontWeight: FontWeight.w700,
    letterSpacing: -0.6,
    height: 1.15,
    color: AppColors.textPrimary,
  );

  /// Section and card headings.
  static TextStyle get h2 => TextStyle(
    fontFamily: AppFonts.display,
    fontSize: 20.sp,
    fontWeight: FontWeight.w700,
    letterSpacing: -0.4,
    height: 1.2,
    color: AppColors.textPrimary,
  );

  static TextStyle get title => TextStyle(
    fontSize: 15.sp,
    fontWeight: FontWeight.w600,
    color: AppColors.textPrimary,
  );

  static TextStyle get body => TextStyle(
    fontSize: 14.sp,
    fontWeight: FontWeight.w400,
    height: 1.5,
    color: AppColors.textSecondary,
  );

  static TextStyle get label => TextStyle(
    fontSize: 13.sp,
    fontWeight: FontWeight.w500,
    color: AppColors.textSecondary,
  );

  static TextStyle get caption => TextStyle(
    fontSize: 12.sp,
    fontWeight: FontWeight.w400,
    color: AppColors.textTertiary,
  );

  /// Small uppercase tag, e.g. "COMING SOON".
  static TextStyle get overline => TextStyle(
    fontSize: 11.sp,
    fontWeight: FontWeight.w700,
    letterSpacing: 1.2,
    color: AppColors.primary,
  );
}

class AppTheme {
  static ThemeData get dark {
    const scheme = ColorScheme.dark(
      // Material's "primary" drives default buttons, switches, focus and
      // selection: white in the calm dark style. Bitcoin orange stays the
      // brand accent ([AppColors.accentOrange]) and is used sparingly.
      primary: AppColors.ctaPrimaryBg,
      onPrimary: AppColors.ctaPrimaryFg,
      secondary: AppColors.accentOrange,
      onSecondary: AppColors.onPrimary,
      surface: AppColors.surfaceCard,
      onSurface: AppColors.textPrimary,
      surfaceContainerHighest: AppColors.surfaceElevated,
      error: AppColors.statusDanger,
      outline: AppColors.lineStrong,
      outlineVariant: Colors.transparent,
    );

    const pillShape = StadiumBorder();
    const buttonText = TextStyle(
      fontFamily: AppFonts.body,
      fontWeight: FontWeight.w700,
    );

    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      fontFamily: AppFonts.body,
      colorScheme: scheme,
      scaffoldBackgroundColor: AppColors.bgCanvas,
      canvasColor: AppColors.bgCanvas,
      // Shared motion spec: screens slide in from the right on every
      // platform (see AppMotion).
      pageTransitionsTheme: const PageTransitionsTheme(
        builders: {
          TargetPlatform.android: SabiPageTransitionsBuilder(),
          TargetPlatform.iOS: SabiPageTransitionsBuilder(),
          TargetPlatform.macOS: SabiPageTransitionsBuilder(),
          TargetPlatform.windows: SabiPageTransitionsBuilder(),
          TargetPlatform.linux: SabiPageTransitionsBuilder(),
        },
      ),
      // No divider lines: sections are separated by spacing and the
      // canvas / card contrast.
      dividerColor: Colors.transparent,
      dividerTheme: const DividerThemeData(
        color: Colors.transparent,
        thickness: 0,
      ),
      splashFactory: InkSparkle.splashFactory,
      highlightColor: AppColors.surfacePressed.withValues(alpha: 0.5),
      appBarTheme: const AppBarTheme(
        backgroundColor: AppColors.bgCanvas,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        foregroundColor: AppColors.textPrimary,
        titleTextStyle: TextStyle(
          fontFamily: AppFonts.display,
          fontSize: 20,
          fontWeight: FontWeight.w700,
          letterSpacing: -0.4,
          color: AppColors.textPrimary,
        ),
      ),
      cardTheme: const CardThemeData(
        color: AppColors.surfaceCard,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(AppRadius.card)),
        ),
      ),
      bottomSheetTheme: const BottomSheetThemeData(
        backgroundColor: AppColors.surfaceCard,
        modalBackgroundColor: AppColors.surfaceCard,
        surfaceTintColor: Colors.transparent,
        dragHandleColor: AppColors.surfacePressed,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(
            top: Radius.circular(AppRadius.card),
          ),
        ),
      ),
      dialogTheme: const DialogThemeData(
        backgroundColor: AppColors.surfaceCard,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(AppRadius.card)),
        ),
      ),
      snackBarTheme: const SnackBarThemeData(
        backgroundColor: AppColors.surfaceElevated,
        contentTextStyle: TextStyle(color: AppColors.textPrimary),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(AppRadius.nested)),
        ),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: AppColors.ctaPrimaryBg,
          foregroundColor: AppColors.ctaPrimaryFg,
          disabledBackgroundColor: AppColors.surfaceElevated,
          disabledForegroundColor: AppColors.textMuted,
          elevation: 0,
          shape: pillShape,
          textStyle: buttonText,
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: AppColors.ctaPrimaryBg,
          foregroundColor: AppColors.ctaPrimaryFg,
          disabledBackgroundColor: AppColors.surfaceElevated,
          disabledForegroundColor: AppColors.textMuted,
          shape: pillShape,
          textStyle: buttonText,
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: AppColors.textPrimary,
          backgroundColor: AppColors.surfaceElevated,
          side: BorderSide.none,
          shape: pillShape,
          textStyle: buttonText,
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: AppColors.textPrimary,
          shape: pillShape,
          textStyle: buttonText,
        ),
      ),
      chipTheme: const ChipThemeData(
        backgroundColor: AppColors.surfaceElevated,
        selectedColor: AppColors.ctaPrimaryBg,
        side: BorderSide.none,
        shape: StadiumBorder(),
        labelStyle: TextStyle(color: AppColors.textPrimary),
        secondaryLabelStyle: TextStyle(color: AppColors.ctaPrimaryFg),
      ),
      // No global inputDecorationTheme yet: many older screens wrap a
      // borderless TextField in their own box and would get a double fill.
      // Add it once those screens move to the new components.
      progressIndicatorTheme: const ProgressIndicatorThemeData(
        color: AppColors.textPrimary,
      ),
    );
  }
}
