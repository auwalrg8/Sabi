import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:iconsax/iconsax.dart';
import 'package:sabi_wallet/core/constants/colors.dart';
import 'package:sabi_wallet/core/services/secure_storage_service.dart';
import 'package:sabi_wallet/core/theme/app_theme.dart';

import 'sabi_controls.dart';
import 'sabi_surfaces.dart';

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
  final ok = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    builder: (_) => SabiPinSheet(message: message, attempt: storage.attemptPin),
  );
  return ok ?? false;
}

/// Bottom sheet with a 4-digit PIN field. Pops `true` once [attempt] accepts
/// the PIN, `false` on cancel.
class SabiPinSheet extends StatefulWidget {
  const SabiPinSheet({super.key, required this.message, required this.attempt});

  /// Why the PIN is needed, e.g. "Payments above ₦10,000 need your app PIN."
  final String message;
  final Future<PinAttempt> Function(String pin) attempt;

  @override
  State<SabiPinSheet> createState() => _SabiPinSheetState();
}

class _SabiPinSheetState extends State<SabiPinSheet> {
  final _controller = TextEditingController();
  String? _error;
  bool _checking = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_checking) return;
    final pin = _controller.text.trim();
    if (pin.length != 4) {
      setState(() => _error = 'Enter your 4-digit PIN');
      return;
    }
    setState(() {
      _checking = true;
      _error = null;
    });
    final result = await widget.attempt(pin);
    if (!mounted) return;
    if (result.ok) {
      Navigator.pop(context, true);
    } else {
      HapticFeedback.heavyImpact();
      _controller.clear();
      setState(() {
        _checking = false;
        _error = result.message;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    OutlineInputBorder border(Color color) => OutlineInputBorder(
      borderRadius: BorderRadius.circular(AppRadius.md),
      borderSide: BorderSide(color: color),
    );
    return Padding(
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).viewInsets.bottom,
      ),
      child: SafeArea(
        child: Padding(
          padding: EdgeInsets.fromLTRB(24.w, 28.h, 24.w, 20.h),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SabiToneIcon(icon: Iconsax.lock_1, size: 56.w),
              SizedBox(height: 16.h),
              Text('Enter your PIN', style: AppText.h2),
              SizedBox(height: 6.h),
              Text(
                widget.message,
                textAlign: TextAlign.center,
                style: AppText.body,
              ),
              SizedBox(height: 20.h),
              SizedBox(
                width: 200.w,
                child: TextField(
                  controller: _controller,
                  autofocus: true,
                  obscureText: true,
                  maxLength: 4,
                  textAlign: TextAlign.center,
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  onChanged: (v) {
                    if (v.length == 4) _submit();
                  },
                  onSubmitted: (_) => _submit(),
                  cursorColor: AppColors.primary,
                  style: TextStyle(
                    color: AppColors.textPrimary,
                    fontSize: 26.sp,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 18,
                  ),
                  decoration: InputDecoration(
                    counterText: '',
                    filled: true,
                    fillColor: AppColors.surfaceSoft,
                    errorText: _error,
                    contentPadding: EdgeInsets.symmetric(vertical: 14.h),
                    enabledBorder: border(AppColors.lineStrong),
                    focusedBorder: border(AppColors.primary),
                    errorBorder: border(AppColors.accentRed),
                    focusedErrorBorder: border(AppColors.accentRed),
                  ),
                ),
              ),
              SizedBox(height: 20.h),
              SabiButton(
                label: 'Confirm',
                loading: _checking,
                onPressed: _submit,
              ),
              SizedBox(height: 8.h),
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: Text('Cancel', style: AppText.label),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
