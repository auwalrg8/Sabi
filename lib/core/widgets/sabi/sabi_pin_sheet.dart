import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:iconsax/iconsax.dart';
import 'package:sabi_wallet/core/constants/colors.dart';
import 'package:sabi_wallet/core/services/secure_storage_service.dart';
import 'package:sabi_wallet/core/theme/app_theme.dart';
import 'package:sabi_wallet/core/widgets/amount_keypad.dart';

import 'sabi_pin_pad.dart';
import 'sabi_sheet.dart';

/// Asks for the app PIN before a sensitive action. Returns true when it
/// matches, or when no app PIN is set (there is nothing to check against).
/// Wrong entries count towards the PIN lockout.
Future<bool> sabiConfirmPin(
  BuildContext context,
  SecureStorageService storage, {
  required String message,
}) async {
  if (!await storage.hasPinCode()) return true;
  if (!context.mounted) return false;
  final ok = await showSabiBottomSheet<bool>(
    context: context,
    scrollable: true,
    builder: (_) => SabiPinSheet(message: message, attempt: storage.attemptPin),
  );
  return ok ?? false;
}

/// PIN sheet with the same dots and dark keypad as the PIN screen. Checks
/// the PIN as soon as the fourth digit is entered. Pops `true` once
/// [attempt] accepts it, `false` on cancel.
class SabiPinSheet extends StatefulWidget {
  const SabiPinSheet({super.key, required this.message, required this.attempt});

  /// Why the PIN is needed, e.g. "Payments above ₦10,000 need your app PIN."
  final String message;
  final Future<PinAttempt> Function(String pin) attempt;

  @override
  State<SabiPinSheet> createState() => _SabiPinSheetState();
}

class _SabiPinSheetState extends State<SabiPinSheet> {
  String _pin = '';
  String? _error;
  bool _checking = false;

  void _onDigit(String digit) {
    if (_checking || _pin.length >= sabiPinLength) return;
    setState(() {
      _pin += digit;
      if (_pin.length == 1) _error = null;
    });
    if (_pin.length == sabiPinLength) _submit();
  }

  void _onDelete() {
    if (_checking || _pin.isEmpty) return;
    setState(() => _pin = _pin.substring(0, _pin.length - 1));
  }

  Future<void> _submit() async {
    setState(() => _checking = true);
    final result = await widget.attempt(_pin);
    if (!mounted) return;
    if (result.ok) {
      Navigator.pop(context, true);
      return;
    }
    HapticFeedback.heavyImpact();
    setState(() {
      _pin = '';
      _checking = false;
      _error = result.message;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(height: 8.h),
        Container(
          width: 52.w,
          height: 52.w,
          decoration: const BoxDecoration(
            color: AppColors.surfaceElevated,
            shape: BoxShape.circle,
          ),
          child: Icon(Iconsax.lock_1, size: 24.sp, color: AppColors.textPrimary),
        ),
        SizedBox(height: 14.h),
        Text('Enter your PIN', style: AppText.h2),
        SizedBox(height: 6.h),
        Text(widget.message, textAlign: TextAlign.center, style: AppText.body),
        SizedBox(height: 22.h),
        SabiShake(
          trigger: _error,
          child: SabiPinDots(entered: _pin.length, error: _error != null),
        ),
        SizedBox(
          height: 36.h,
          child: Center(
            child:
                _error == null
                    ? null
                    : Text(
                      _error!,
                      textAlign: TextAlign.center,
                      style: AppText.label.copyWith(
                        color: AppColors.statusDanger,
                      ),
                    ),
          ),
        ),
        IgnorePointer(
          ignoring: _checking,
          child: AnimatedOpacity(
            duration: const Duration(milliseconds: 200),
            opacity: _checking ? 0.35 : 1,
            child: AmountKeypad(
              showDecimal: false,
              keyColor: AppColors.surfaceElevated,
              onDigit: _onDigit,
              onDelete: _onDelete,
            ),
          ),
        ),
        SizedBox(height: 4.h),
        TextButton(
          key: const ValueKey('pin_sheet_cancel'),
          onPressed: () => Navigator.pop(context, false),
          child: Text('Cancel', style: AppText.label),
        ),
      ],
    );
  }
}
