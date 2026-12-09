import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:sabi_wallet/core/constants/colors.dart';
import 'package:sabi_wallet/core/theme/app_theme.dart';
import 'package:sabi_wallet/features/trade/data/chat_settings.dart';
import 'package:sabi_wallet/features/trade/presentation/providers/chat_providers.dart';

/// Explanation under "Message notifications".
const String kChatNotificationsHelp =
    'Sabi checks for new messages about every 15 minutes while the app is '
    'closed. This is not instant: Android may delay or skip checks to save '
    'battery, and there is no real-time push.';

/// Explanation under "Publish my DM relays automatically".
const String kPublishDmRelaysHelp =
    'Others find your DM relays through it: after your first message Sabi '
    'publishes a public list (kind 10050) of the relays where you receive '
    'messages. If you switch this off, people may not be able to reach you '
    'unless you publish such a list with another Nostr app.';

/// Opens the Chat settings sheet (gear in Trade > Messages).
Future<void> showChatSettingsSheet(BuildContext context) =>
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.surface,
      builder: (_) => const ChatSettingsSheet(),
    );

class ChatSettingsSheet extends ConsumerWidget {
  const ChatSettingsSheet({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings =
        ref.watch(chatSettingsControllerProvider) ?? const ChatSettings();
    final notifier = ref.read(chatSettingsControllerProvider.notifier);
    final notificationsOn = settings.notificationsEnabled;

    Widget toggle({
      required String key,
      required String title,
      required String help,
      required bool value,
      required ValueChanged<bool>? onChanged,
    }) => SwitchListTile.adaptive(
      key: ValueKey(key),
      contentPadding: EdgeInsets.zero,
      activeThumbColor: AppColors.primary,
      title: Text(title, style: AppText.title),
      subtitle: Padding(
        padding: EdgeInsets.only(top: 4.h),
        child: Text(help, style: AppText.caption),
      ),
      value: value,
      onChanged: onChanged,
    );

    return SafeArea(
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(20.w, 20.h, 20.w, 16.h),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Chat settings', style: AppText.h2),
            SizedBox(height: 12.h),
            toggle(
              key: 'chat_setting_notifications',
              title: 'Message notifications',
              help: kChatNotificationsHelp,
              value: notificationsOn,
              onChanged: notifier.setNotifications,
            ),
            SizedBox(height: 6.h),
            toggle(
              key: 'chat_setting_previews',
              title: 'Show message previews',
              help:
                  'Show the message text in notifications. When off, they '
                  'only say who wrote to you.',
              value: settings.previews,
              onChanged: notificationsOn ? notifier.setPreviews : null,
            ),
            SizedBox(height: 6.h),
            toggle(
              key: 'chat_setting_publish_relays',
              title: 'Publish my DM relays automatically',
              help: kPublishDmRelaysHelp,
              value: settings.publishDmRelays,
              onChanged: notifier.setPublishDmRelays,
            ),
          ],
        ),
      ),
    );
  }
}
