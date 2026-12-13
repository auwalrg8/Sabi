import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:iconsax/iconsax.dart';
import 'package:sabi_wallet/core/constants/colors.dart';
import 'package:sabi_wallet/core/theme/app_theme.dart';
import 'package:sabi_wallet/features/trade/domain/listing_mention.dart';
import 'package:sabi_wallet/features/trade/domain/phone_number.dart';
import 'package:sabi_wallet/features/trade/presentation/widgets/chat_listing_preview.dart';
import 'package:sabi_wallet/features/trade/presentation/providers/contact_providers.dart';

/// Chat message text in which typed phone numbers ([PhoneNumber.findAll])
/// are tappable (underlined, accent colour) and open [showPhoneActionsSheet].
/// Marketplace references (`nostr:naddr1…`) are taken out of the text and
/// shown as [ChatListingPreviewCard]s under it. Other text, including links,
/// stays plain.
class ChatMessageText extends ConsumerStatefulWidget {
  const ChatMessageText(
    this.text, {
    super.key,
    required this.style,
    this.listingTitle,
  });

  final String text;
  final TextStyle style;

  /// Title of the listing this message is about (its `subject` tag), used
  /// by the preview card until the listing itself loads.
  final String? listingTitle;

  @override
  ConsumerState<ChatMessageText> createState() => _ChatMessageTextState();
}

class _ChatMessageTextState extends ConsumerState<ChatMessageText> {
  final List<TapGestureRecognizer> _recognizers = [];
  late ParsedChatText _parsed;
  List<PhoneMatch> _matches = const [];

  @override
  void initState() {
    super.initState();
    _parse();
  }

  @override
  void didUpdateWidget(ChatMessageText old) {
    super.didUpdateWidget(old);
    if (old.text != widget.text) _parse();
  }

  void _parse() {
    _parsed = parseListingMentions(widget.text);
    _matches = PhoneNumber.findAll(_parsed.text);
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
    final text = _buildText();
    if (!_parsed.hasMentions) return text ?? const SizedBox.shrink();
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (text != null) ...[text, SizedBox(height: 8.h)],
        for (final (i, mention) in _parsed.mentions.indexed) ...[
          if (i > 0) SizedBox(height: 6.h),
          ChatListingPreviewCard(
            mention: mention,
            // The subject tag names one listing: only label the first card.
            fallbackTitle: i == 0 ? widget.listingTitle : null,
          ),
        ],
      ],
    );
  }

  /// The message text (without listing references), or null when nothing
  /// but references was sent.
  Widget? _buildText() {
    final body = _parsed.text;
    if (body.isEmpty) return null;
    if (_matches.isEmpty) return Text(body, style: widget.style);
    _disposeRecognizers();
    final spans = <InlineSpan>[];
    var at = 0;
    for (var i = 0; i < _matches.length; i++) {
      final m = _matches[i];
      if (m.start > at) spans.add(TextSpan(text: body.substring(at, m.start)));
      final recognizer =
          TapGestureRecognizer()
            ..onTap = () => showPhoneActionsSheet(context, ref, m.e164);
      _recognizers.add(recognizer);
      spans.add(
        TextSpan(
          text: body.substring(m.start, m.end),
          recognizer: recognizer,
          semanticsLabel: 'Phone number ${body.substring(m.start, m.end)}',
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
    if (at < body.length) spans.add(TextSpan(text: body.substring(at)));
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
