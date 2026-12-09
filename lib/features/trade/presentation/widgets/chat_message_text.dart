import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:iconsax/iconsax.dart';
import 'package:sabi_wallet/core/constants/colors.dart';
import 'package:sabi_wallet/core/theme/app_theme.dart';
import 'package:sabi_wallet/features/trade/domain/phone_number.dart';
import 'package:sabi_wallet/features/trade/presentation/providers/contact_providers.dart';

/// Chat message text in which typed phone numbers ([PhoneNumber.findAll])
/// are tappable (underlined, accent colour) and open [showPhoneActionsSheet].
/// Other text, including links, stays plain.
class ChatMessageText extends ConsumerStatefulWidget {
  const ChatMessageText(this.text, {super.key, required this.style});

  final String text;
  final TextStyle style;

  @override
  ConsumerState<ChatMessageText> createState() => _ChatMessageTextState();
}

class _ChatMessageTextState extends ConsumerState<ChatMessageText> {
  final List<TapGestureRecognizer> _recognizers = [];
  List<PhoneMatch> _matches = const [];

  @override
  void initState() {
    super.initState();
    _matches = PhoneNumber.findAll(widget.text);
  }

  @override
  void didUpdateWidget(ChatMessageText old) {
    super.didUpdateWidget(old);
    if (old.text != widget.text) _matches = PhoneNumber.findAll(widget.text);
  }

  void _disposeRecognizers() {
    for (final r in _recognizers) {
      r.dispose();
    }
    _recognizers.clear();
  }

  @override
  void dispose() {
    _disposeRecognizers();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_matches.isEmpty) return Text(widget.text, style: widget.style);
    _disposeRecognizers();
    final spans = <InlineSpan>[];
    var at = 0;
    for (var i = 0; i < _matches.length; i++) {
      final m = _matches[i];
      if (m.start > at) spans.add(TextSpan(text: widget.text.substring(at, m.start)));
      final recognizer =
          TapGestureRecognizer()
            ..onTap = () => showPhoneActionsSheet(context, ref, m.e164);
      _recognizers.add(recognizer);
      spans.add(
        TextSpan(
          text: widget.text.substring(m.start, m.end),
          recognizer: recognizer,
          semanticsLabel: 'Phone number ${widget.text.substring(m.start, m.end)}',
          style: const TextStyle(
            color: AppColors.primary,
            decoration: TextDecoration.underline,
            decorationColor: AppColors.primary,
            fontWeight: FontWeight.w600,
          ),
        ),
      );
      at = m.end;
    }
    if (at < widget.text.length) spans.add(TextSpan(text: widget.text.substring(at)));
    return Text.rich(
      TextSpan(style: widget.style, children: spans),
      key: const ValueKey('chat_text_with_phone'),
    );
  }
}

/// "WhatsApp" / "Call" / "Copy" for a phone number found in a message.
Future<void> showPhoneActionsSheet(
  BuildContext context,
  WidgetRef ref,
  String e164,
) => showModalBottomSheet<void>(
  context: context,
  backgroundColor: AppColors.surface,
  builder:
      (sheetContext) => SafeArea(
        child: Padding(
          padding: EdgeInsets.fromLTRB(8.w, 12.h, 8.w, 8.h),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: EdgeInsets.fromLTRB(16.w, 0, 16.w, 8.h),
                child: Text(
                  PhoneNumber.display(e164),
                  key: const ValueKey('phone_sheet_number'),
                  style: AppText.h2,
                ),
              ),
              ListTile(
                key: const ValueKey('phone_sheet_whatsapp'),
                leading: const Icon(
                  Iconsax.message_text,
                  color: AppColors.primary,
                ),
                title: Text('WhatsApp', style: AppText.title),
                onTap: () {
                  Navigator.of(sheetContext).pop();
                  openExternal(
                    context,
                    ref,
                    PhoneNumber.whatsAppUri(e164),
                    failure: 'Could not open WhatsApp. Is it installed?',
                  );
                },
              ),
              ListTile(
                key: const ValueKey('phone_sheet_call'),
                leading: const Icon(Iconsax.call, color: AppColors.primary),
                title: Text('Call', style: AppText.title),
                onTap: () {
                  Navigator.of(sheetContext).pop();
                  openExternal(
                    context,
                    ref,
                    PhoneNumber.telUri(e164),
                    failure: 'Could not open the phone app',
                  );
                },
              ),
              ListTile(
                key: const ValueKey('phone_sheet_copy'),
                leading: const Icon(Iconsax.copy, color: AppColors.primary),
                title: Text('Copy', style: AppText.title),
                onTap: () async {
                  final messenger = ScaffoldMessenger.maybeOf(context);
                  Navigator.of(sheetContext).pop();
                  await Clipboard.setData(ClipboardData(text: e164));
                  messenger
                    ?..hideCurrentSnackBar()
                    ..showSnackBar(
                      const SnackBar(content: Text('Number copied')),
                    );
                },
              ),
            ],
          ),
        ),
      ),
);
