import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:iconsax/iconsax.dart';
import 'package:sabi_wallet/core/theme/app_theme.dart';
import 'package:sabi_wallet/core/widgets/sabi/sabi_settings.dart';
import 'package:sabi_wallet/core/widgets/sabi/sabi_surfaces.dart';
import 'package:sabi_wallet/features/trade/data/chat_settings.dart';
import 'package:sabi_wallet/features/trade/presentation/providers/chat_providers.dart';

/// Short explanation under "Message notifications".
const String kChatNotificationsHelp =
    'Checks about every 15 minutes while Sabi is closed. Not instant: '
    'Android may delay checks to save battery.';

/// Short explanation under "Publish my DM relays automatically".
const String kPublishDmRelaysHelp =
    'Publishes a public list (kind 10050) of where you receive messages, '
    'so others can reach you';

/// Shown under the group while "Publish my DM relays automatically" is off.
const String kPublishDmRelaysOffNote =
    'People may not be able to message you unless you publish a DM relay '
    'list with another Nostr app. A list already published is not deleted.';

/// The "Messages" group of the main Settings screen: chat (NIP-17)
/// notifications, previews and the kind 10050 relay-list opt-out. All side
/// effects (background check schedule, notification permission) live in
/// [ChatSettingsController].
class ChatSettingsSection extends ConsumerWidget {
  const ChatSettingsSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings =
        ref.watch(chatSettingsControllerProvider) ?? const ChatSettings();
    final notifier = ref.read(chatSettingsControllerProvider.notifier);
    final notificationsOn = settings.notificationsEnabled;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SabiSettingsGroup(
          title: 'Messages',
          children: [
            SabiSettingsRow.toggle(
              key: const ValueKey('chat_setting_notifications'),
              icon: Iconsax.message_notif,
              tone: SabiTone.yellow,
              title: 'Message notifications',
              subtitle: kChatNotificationsHelp,
              value: notificationsOn,
              onChanged: notifier.setNotifications,
            ),
            SabiSettingsRow.toggle(
              key: const ValueKey('chat_setting_previews'),
              icon: Iconsax.eye,
              tone: SabiTone.purple,
              title: 'Show message previews',
              subtitle:
                  notificationsOn
                      ? 'Show the text in notifications, not just who '
                          'wrote to you'
                      : 'Turn on message notifications first',
              value: settings.previews,
              onChanged: notificationsOn ? notifier.setPreviews : null,
            ),
            SabiSettingsRow.toggle(
              key: const ValueKey('chat_setting_publish_relays'),
              icon: Iconsax.routing_2,
              tone: SabiTone.green,
              title: 'Publish my DM relays automatically',
              subtitle: kPublishDmRelaysHelp,
              value: settings.publishDmRelays,
              onChanged: notifier.setPublishDmRelays,
            ),
          ],
        ),
        if (!settings.publishDmRelays)
          Padding(
            key: const ValueKey('chat_setting_publish_relays_off'),
            padding: EdgeInsets.fromLTRB(4.w, 8.h, 4.w, 0),
            child: Text(kPublishDmRelaysOffNote, style: AppText.caption),
          ),
      ],
    );
  }
}
