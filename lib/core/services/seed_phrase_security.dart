import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:local_auth/local_auth.dart';
import 'package:sabi_wallet/core/constants/colors.dart';
import 'package:sabi_wallet/core/services/secure_storage_service.dart';

/// Security helpers used wherever the wallet's recovery phrase is shown or
/// entered.
class SeedPhraseSecurity {
  SeedPhraseSecurity._();

  static const _channel = MethodChannel('com.sabi.app/background');

  /// Block screenshots, screen recording and the recent-apps preview while a
  /// recovery phrase is on screen (Android FLAG_SECURE). No-op elsewhere.
  static Future<void> enableSecureScreen() => _setSecure(true);

  /// Re-allow screenshots once the recovery phrase is no longer visible.
  static Future<void> disableSecureScreen() => _setSecure(false);

  static Future<void> _setSecure(bool secure) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    try {
      await _channel.invokeMethod('setSecureScreen', {'secure': secure});
    } catch (e) {
      debugPrint('SeedPhraseSecurity: could not set secure screen: $e');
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
      debugPrint('SeedPhraseSecurity: device auth unavailable: $e');
    }

    if (await storage.hasPinCode()) {
      if (!context.mounted) return false;
      return _promptForAppPin(context, storage);
    }

    // No device lock and no app PIN: nothing to verify against.
    return true;
  }

  static Future<bool> _promptForAppPin(
    BuildContext context,
    SecureStorageService storage,
  ) async {
    final controller = TextEditingController();
    String? error;
    final result = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setState) {
            Future<void> submit() async {
              final ok = await storage.verifyPinCode(controller.text.trim());
              if (!ctx.mounted) return;
              if (ok) {
                Navigator.pop(ctx, true);
              } else {
                setState(() => error = 'Incorrect PIN');
                controller.clear();
              }
            }

            return AlertDialog(
              backgroundColor: AppColors.surface,
              title: const Text(
                'Enter your PIN',
                style: TextStyle(color: AppColors.textPrimary),
              ),
              content: TextField(
                controller: controller,
                autofocus: true,
                obscureText: true,
                keyboardType: TextInputType.number,
                maxLength: 6,
                style: const TextStyle(color: AppColors.textPrimary),
                decoration: InputDecoration(
                  hintText: 'PIN',
                  errorText: error,
                  counterText: '',
                ),
                onSubmitted: (_) => submit(),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx, false),
                  child: const Text('Cancel'),
                ),
                TextButton(onPressed: submit, child: const Text('Confirm')),
              ],
            );
          },
        );
      },
    );
    controller.dispose();
    return result ?? false;
  }
}
