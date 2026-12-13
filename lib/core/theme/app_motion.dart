import 'package:flutter/material.dart';

/// One motion spec for the whole app. Every duration collapses to zero when
/// the system "reduce motion" / "remove animations" setting is on
/// ([reduced]).
class AppMotion {
  AppMotion._();

  /// Bottom sheets slide up with a slight spring.
  static const Duration sheet = Duration(milliseconds: 300);
  static const Duration sheetReverse = Duration(milliseconds: 220);
  static const Curve sheetCurve = Cubic(0.2, 0.9, 0.3, 1.04);

  /// Pushed screens slide in from the right.
  static const Duration page = Duration(milliseconds: 250);
  static const Curve pageCurve = Curves.easeOutCubic;

  /// Buttons scale to [pressScale] and dim to [pressOpacity] while held.
  static const Duration press = Duration(milliseconds: 110);
  static const double pressScale = 0.97;
  static const double pressOpacity = 0.82;

  /// Short state changes (success check, shake, fades).
  static const Duration short = Duration(milliseconds: 200);

  /// True when the user asked the system to reduce motion.
  static bool reduced(BuildContext context) =>
      MediaQuery.maybeDisableAnimationsOf(context) ?? false;

  /// [d], or zero when motion is reduced.
  static Duration of(BuildContext context, Duration d) =>
      reduced(context) ? Duration.zero : d;

  /// Bottom-sheet animation for [showModalBottomSheet].
  static AnimationStyle sheetStyle(BuildContext context) =>
      reduced(context)
          ? AnimationStyle.noAnimation
          : const AnimationStyle(
            duration: sheet,
            reverseDuration: sheetReverse,
            curve: sheetCurve,
          );
}

/// Pushed screens slide in from the right ([AppMotion.page], ease-out) over
/// a slightly dimmed previous screen; no animation with reduce motion.
class SabiPageTransitionsBuilder extends PageTransitionsBuilder {
  const SabiPageTransitionsBuilder();

  @override
  Duration get transitionDuration => AppMotion.page;

  @override
  Duration get reverseTransitionDuration => AppMotion.page;

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    if (AppMotion.reduced(context)) return child;
    final curved = CurvedAnimation(
      parent: animation,
      curve: AppMotion.pageCurve,
      reverseCurve: Curves.easeInCubic,
    );
    final outgoing = CurvedAnimation(
      parent: secondaryAnimation,
      curve: AppMotion.pageCurve,
    );
    return SlideTransition(
      position: Tween(
        begin: Offset.zero,
        end: const Offset(-0.25, 0),
      ).animate(outgoing),
      child: SlideTransition(
        position: Tween(
          begin: const Offset(1, 0),
          end: Offset.zero,
        ).animate(curved),
        child: child,
      ),
    );
  }
}
