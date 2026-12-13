// lib/features/wallet/presentation/widgets/edit_lightning_address_modal.dart
// Modal for editing/changing lightning address username

import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:sabi_wallet/core/constants/colors.dart';
import 'package:sabi_wallet/core/theme/app_theme.dart';
import 'package:sabi_wallet/core/widgets/sabi/sabi.dart';
import 'package:sabi_wallet/services/breez_spark_service.dart';
import 'package:sabi_wallet/services/lightning_address_manager.dart';

/// Shows a modal bottom sheet for editing the lightning address.
/// Returns true if the address was successfully updated.
Future<bool?> showEditLightningAddressModal({
  required BuildContext context,
  required String currentUsername,
  required bool hasExistingAddress,
}) {
  return showSabiBottomSheet<bool>(
    context: context,
    scrollable: true,
    builder:
        (context) => EditLightningAddressModal(
          currentUsername: currentUsername,
          hasExistingAddress: hasExistingAddress,
        ),
  );
}

/// Content of the Lightning address sheet. The sheet itself (background,
/// handle, safe area and keyboard inset) comes from [showSabiBottomSheet].
class EditLightningAddressModal extends StatefulWidget {
  final String currentUsername;
  final bool hasExistingAddress;

  const EditLightningAddressModal({
    super.key,
    required this.currentUsername,
    required this.hasExistingAddress,
  });

  @override
  State<EditLightningAddressModal> createState() =>
      _EditLightningAddressModalState();
}

class _EditLightningAddressModalState extends State<EditLightningAddressModal> {
  late TextEditingController _usernameController;
  String? _errorText;
  bool _isChecking = false;
  bool _isUpdating = false;

  @override
  void initState() {
    super.initState();
    _usernameController = TextEditingController(text: widget.currentUsername);
  }

  @override
  void dispose() {
    _usernameController.dispose();
    super.dispose();
  }

  Future<void> _saveUsername() async {
    final newUsername = _usernameController.text.trim().toLowerCase();

    // Validate format
    final validationError = LightningAddressManager.validateUsername(
      newUsername,
    );
    if (validationError != null) {
      setState(() => _errorText = validationError);
      return;
    }

    // Skip if username hasn't changed
    if (newUsername == widget.currentUsername.toLowerCase()) {
      Navigator.pop(context, false);
      return;
    }

    // Check availability
    setState(() {
      _isChecking = true;
      _errorText = null;
    });

    try {
      final available =
          await BreezSparkService.checkLightningAddressAvailability(
            newUsername,
          );

      if (!available) {
        setState(() {
          _errorText = 'Username "$newUsername" is already taken';
          _isChecking = false;
        });
        return;
      }

      // Update address
      setState(() {
        _isChecking = false;
        _isUpdating = true;
      });

      // Delete old address if exists
      if (widget.hasExistingAddress) {
        await BreezSparkService.deleteLightningAddress();
      }

      // Register new address
      await BreezSparkService.registerLightningAddress(
        username: newUsername,
        description: 'Receive sats via Sabi Wallet',
      );

      // Save to secure storage
      await LightningAddressManager.saveRegisteredAddress(
        username: newUsername,
        fullAddress: LightningAddressManager.formatAddress(newUsername),
      );

      if (mounted) {
        Navigator.pop(context, true);
      }
    } catch (e) {
      setState(() {
        _errorText =
            'Failed to update: ${e.toString().replaceAll('Exception: ', '')}';
        _isChecking = false;
        _isUpdating = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final isProcessing = _isChecking || _isUpdating;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          widget.hasExistingAddress
              ? 'Change Lightning Address'
              : 'Set Lightning Address',
          style: AppText.h2,
        ),
        SizedBox(height: 6.h),
        Text(
          'Choose a unique username for your Lightning address',
          style: AppText.body,
        ),
        SizedBox(height: 18.h),

        // Username input: surfaceElevated because the sheet is surfaceCard.
        Container(
          decoration: BoxDecoration(
            color: AppColors.surfaceElevated,
            borderRadius: BorderRadius.circular(AppRadius.nested),
            border: Border.all(
              color:
                  _errorText != null
                      ? AppColors.statusDanger.withValues(alpha: 0.7)
                      : Colors.transparent,
            ),
          ),
          child: TextField(
            controller: _usernameController,
            enabled: !isProcessing,
            style: AppText.title,
            cursorColor: AppColors.textPrimary,
            textInputAction: TextInputAction.done,
            autocorrect: false,
            onSubmitted: (_) => _saveUsername(),
            decoration: InputDecoration(
              isDense: true,
              filled: false,
              hintText: 'username',
              hintStyle: AppText.body.copyWith(color: AppColors.textTertiary),
              suffixText: '@${LightningAddressManager.domain}',
              suffixStyle: AppText.label,
              border: InputBorder.none,
              enabledBorder: InputBorder.none,
              focusedBorder: InputBorder.none,
              disabledBorder: InputBorder.none,
              contentPadding: EdgeInsets.symmetric(
                horizontal: 16.w,
                vertical: 16.h,
              ),
            ),
            onChanged: (_) {
              if (_errorText != null) {
                setState(() => _errorText = null);
              }
            },
          ),
        ),

        if (_errorText != null) ...[
          SizedBox(height: 8.h),
          Text(
            _errorText!,
            style: AppText.caption.copyWith(color: AppColors.statusDanger),
          ),
        ],

        SizedBox(height: 20.h),

        Row(
          children: [
            Expanded(
              child: SabiSecondaryButton(
                label: 'Cancel',
                onPressed:
                    isProcessing ? null : () => Navigator.pop(context, false),
              ),
            ),
            SizedBox(width: 12.w),
            Expanded(
              child: SabiPrimaryButton(
                key: const ValueKey('lightning_address_save'),
                label: 'Save',
                loading: isProcessing,
                onPressed: isProcessing ? null : _saveUsername,
              ),
            ),
          ],
        ),
      ],
    );
  }
}
