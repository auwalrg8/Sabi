import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:local_auth/local_auth.dart';
import 'package:sabi_wallet/core/services/secure_storage_service.dart';
import 'package:sabi_wallet/core/widgets/sabi/sabi_pin_sheet.dart';
import 'package:sabi_wallet/core/services/logger_service.dart';

/// Security helpers used wherever the wallet's recovery phrase is shown or
/// entered.
class SeedPhraseSecurity {
  SeedPhraseSecurity._();

  static const _channel = MethodChannel('com.sabiwallet.app/background');

  /// Block screenshots, screen recording and the recent-apps preview while a
  /// recovery phrase is on screen. Android: FLAG_SECURE (MainActivity.kt).
  /// iOS: a blur shield while the screen is recorded/mirrored or the app is
  /// not active (AppDelegate.swift `SecureScreenShield`; iOS cannot block a
  /// screenshot itself). No-op on other platforms and safe if the native
  /// side is missing.
  static Future<void> enableSecureScreen() => _setSecure(true);

  /// Re-allow screenshots once the recovery phrase is no longer visible.
  static Future<void> disableSecureScreen() => _setSecure(false);

  /// Platforms with a native `setSecureScreen` handler.
  @visibleForTesting
  static bool supportsSecureScreen(
    TargetPlatform platform, {
    bool web = kIsWeb,
  }) =>
      !web &&
      (platform == TargetPlatform.android || platform == TargetPlatform.iOS);

  static Future<void> _setSecure(bool secure) async {
    if (!supportsSecureScreen(defaultTargetPlatform)) return;
    try {
      await _channel.invokeMethod('setSecureScreen', {'secure': secure});
    } catch (e) {
      LoggerService.warn('SeedPhraseSecurity: could not set secure screen: $e');
    }
  }

  /// Ask the user to prove they own the device before revealing an existing
  /// recovery phrase. Uses the device lock (biometric, PIN, pattern or
  /// password) and falls back to the in-app PIN when the device has no lock.
  ///
  /// Returns true when access is granted.
  static Future<bool> authenticate(
    BuildContext context,
    SecureStorageService storage,
  ) async {
    final localAuth = LocalAuthentication();
    try {
      if (await localAuth.isDeviceSupported()) {
        return await localAuth.authenticate(
          localizedReason: 'Confirm it is you to view your recovery phrase',
          options: const AuthenticationOptions(
            biometricOnly: false,
            stickyAuth: true,
          ),
        );
      }
    } on PlatformException catch (e) {
      LoggerService.warn('SeedPhraseSecurity: device auth unavailable: $e');
    }

    // No device lock: fall back to the app PIN (true when none is set).
    if (!context.mounted) return false;
    return sabiConfirmPin(
      context,
      storage,
      message: 'Enter your PIN to view your recovery phrase.',
    );
  }
}
