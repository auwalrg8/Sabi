import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:iconsax/iconsax.dart';
import 'package:sabi_wallet/core/constants/colors.dart';
import 'package:sabi_wallet/core/theme/app_theme.dart';
import 'package:sabi_wallet/core/widgets/sabi/sabi.dart';
import 'package:sabi_wallet/features/trade/domain/phone_number.dart';
import 'package:sabi_wallet/features/trade/presentation/providers/contact_providers.dart';
import 'package:sabi_wallet/features/trade/presentation/providers/marketplace_providers.dart';

/// Hint used by every phone field.
const String kPhoneHint = 'e.g. 0803 123 4567 or +44 7700 900123';

/// Error shown for a number [PhoneNumber.normalise] rejects.
const String kPhoneInvalid =
    'Enter a valid number, e.g. 0803 123 4567, or +<country code> for '
    'numbers outside Nigeria';

/// Characters allowed in phone fields.
final List<TextInputFormatter> kPhoneInputFormatters = [
  FilteringTextInputFormatter.allow(RegExp(r'[0-9+\s\-().]')),
  LengthLimitingTextInputFormatter(24),
];

/// "WhatsApp" and "Call" buttons for a valid [phone]. [whatsAppMessage] is
/// prefilled in WhatsApp. Renders nothing for an invalid number.
class PhoneContactButtons extends ConsumerWidget {
  const PhoneContactButtons({
    super.key,
    required this.phone,
    this.whatsAppMessage,
    this.whatsAppLabel = 'WhatsApp',
  });

  final String phone;
  final String? whatsAppMessage;
  final String whatsAppLabel;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!PhoneNumber.isValid(phone)) return const SizedBox.shrink();
    // Stacked full-width: SabiButton labels do not shrink, so two
    // half-width buttons overflow on small phones.
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SabiButton(
          key: const ValueKey('phone_whatsapp'),
          label: whatsAppLabel,
          icon: Iconsax.message_text,
          secondary: true,
          onPressed:
              () => openExternal(
                context,
                ref,
                PhoneNumber.whatsAppUri(phone, message: whatsAppMessage),
                failure: 'Could not open WhatsApp. Is it installed?',
              ),
        ),
        SizedBox(height: 10.h),
        SabiButton(
          key: const ValueKey('phone_call'),
          label: 'Call',
          icon: Iconsax.call,
          secondary: true,
          onPressed:
              () => openExternal(
                context,
                ref,
                PhoneNumber.telUri(phone),
                failure: 'Could not open the phone app',
              ),
        ),
      ],
    );
  }
}

/// Saves [e164] (or clears it with null) as the default number and refreshes
/// [savedPhoneNumberProvider].
Future<void> saveDefaultPhone(WidgetRef ref, String? e164) async {
  await ref.read(marketplacePrefsProvider).setPhoneNumber(e164);
  ref.invalidate(savedPhoneNumberProvider);
}

/// Small settings row: "Phone / WhatsApp number" with the saved value.
/// Tapping opens [showPhoneSettingsSheet].
class PhoneSettingsTile extends ConsumerWidget {
  const PhoneSettingsTile({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final saved = ref.watch(savedPhoneNumberProvider).valueOrNull;
    return SabiCard(
      key: const ValueKey('phone_settings_tile'),
      padding: EdgeInsets.symmetric(horizontal: 14.w, vertical: 12.h),
      onTap: () => showPhoneSettingsSheet(context),
      child: Row(
        children: [
          Icon(Iconsax.call, size: 20.sp, color: AppColors.primary),
          SizedBox(width: 12.w),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Phone / WhatsApp number', style: AppText.title),
                Text(
                  saved == null ? 'Not set' : PhoneNumber.display(saved),
                  style: AppText.caption,
                ),
              ],
            ),
          ),
          Icon(Iconsax.edit_2, size: 16.sp, color: AppColors.textTertiary),
        ],
      ),
    );
  }
}

/// Bottom sheet to set or remove the default phone / WhatsApp number.
Future<void> showPhoneSettingsSheet(BuildContext context) =>
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (_) => const _PhoneSettingsSheet(),
    );

class _PhoneSettingsSheet extends ConsumerStatefulWidget {
  const _PhoneSettingsSheet();

  @override
  ConsumerState<_PhoneSettingsSheet> createState() =>
      _PhoneSettingsSheetState();
}

class _PhoneSettingsSheetState extends ConsumerState<_PhoneSettingsSheet> {
  final _controller = TextEditingController();
  String? _error;
  bool _hadSaved = false;

  @override
  void initState() {
    super.initState();
    ref.read(marketplacePrefsProvider).phoneNumber().then((saved) {
      if (!mounted || saved == null) return;
      setState(() {
        _hadSaved = true;
        _controller.text = PhoneNumber.display(saved);
      });
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final e164 = PhoneNumber.normalise(_controller.text);
    if (e164 == null) {
      setState(() => _error = kPhoneInvalid);
      return;
    }
    await saveDefaultPhone(ref, e164);
    if (mounted) Navigator.of(context).pop();
  }

  Future<void> _remove() async {
    await saveDefaultPhone(ref, null);
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
          20.w,
          24.h,
          20.w,
          16.h + MediaQuery.of(context).viewInsets.bottom,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Phone / WhatsApp number', style: AppText.h2),
            SizedBox(height: 8.h),
            Text(
              'Saved only on this phone. It is used to prefill the Sell form '
              'and "Share my phone number" in chats. It is published only on '
              'listings where you switch on "Show my number".',
              style: AppText.body,
            ),
            SizedBox(height: 14.h),
            SabiTextField(
              key: const ValueKey('phone_settings_field'),
              controller: _controller,
              hint: kPhoneHint,
              icon: Iconsax.call,
              keyboardType: TextInputType.phone,
              inputFormatters: kPhoneInputFormatters,
              error: _error != null,
              onChanged: (_) {
                if (_error != null) setState(() => _error = null);
              },
            ),
            if (_error != null)
              Padding(
                padding: EdgeInsets.only(top: 6.h),
                child: Text(
                  _error!,
                  style: AppText.caption.copyWith(color: AppColors.accentRed),
                ),
              ),
            SizedBox(height: 16.h),
            SabiButton(
              key: const ValueKey('phone_settings_save'),
              label: 'Save',
              icon: Iconsax.tick_circle,
              onPressed: _save,
            ),
            if (_hadSaved) ...[
              SizedBox(height: 6.h),
              Center(
                child: TextButton(
                  key: const ValueKey('phone_settings_remove'),
                  onPressed: _remove,
                  child: Text(
                    'Remove saved number',
                    style: AppText.label.copyWith(color: AppColors.accentRed),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Asks for a phone number (used when none is saved). Returns the E.164
/// number, or null when cancelled. Saves it as the default when the user
/// keeps "Remember this number" checked.
Future<String?> promptForPhoneNumber(
  BuildContext context,
  WidgetRef ref,
) async {
  final result = await showDialog<(String, bool)>(
    context: context,
    builder: (_) => const _PhonePromptDialog(),
  );
  if (result == null) return null;
  final (e164, remember) = result;
  if (remember) await saveDefaultPhone(ref, e164);
  return e164;
}

class _PhonePromptDialog extends StatefulWidget {
  const _PhonePromptDialog();

  @override
  State<_PhonePromptDialog> createState() => _PhonePromptDialogState();
}

class _PhonePromptDialogState extends State<_PhonePromptDialog> {
  final _controller = TextEditingController();
  bool _remember = true;
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final e164 = PhoneNumber.normalise(_controller.text);
    if (e164 == null) {
      setState(() => _error = kPhoneInvalid);
    } else {
      Navigator.pop(context, (e164, _remember));
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: AppColors.surface,
      title: Text('Your phone number', style: AppText.h2),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SabiTextField(
            key: const ValueKey('phone_prompt_field'),
            controller: _controller,
            hint: kPhoneHint,
            keyboardType: TextInputType.phone,
            inputFormatters: kPhoneInputFormatters,
            error: _error != null,
          ),
          if (_error != null)
            Padding(
              padding: EdgeInsets.only(top: 6.h),
              child: Text(
                _error!,
                style: AppText.caption.copyWith(color: AppColors.accentRed),
              ),
            ),
          CheckboxListTile(
            key: const ValueKey('phone_prompt_remember'),
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            value: _remember,
            onChanged: (v) => setState(() => _remember = v ?? false),
            title: Text(
              'Remember this number on this phone',
              style: AppText.label,
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        TextButton(
          key: const ValueKey('phone_prompt_ok'),
          onPressed: _submit,
          child: const Text('Continue'),
        ),
      ],
    );
  }
}
