import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:iconsax/iconsax.dart';
import 'package:sabi_wallet/core/constants/colors.dart';
import 'package:sabi_wallet/core/theme/app_theme.dart';
import 'package:sabi_wallet/core/widgets/sabi/sabi.dart';
import 'package:sabi_wallet/features/profile/presentation/screens/settings_screen.dart';
import 'package:sabi_wallet/features/trade/domain/chat_message.dart';
import 'package:sabi_wallet/features/trade/domain/listing_mention.dart';
import 'package:sabi_wallet/features/trade/presentation/providers/chat_providers.dart';
import 'package:sabi_wallet/features/trade/presentation/widgets/peer_avatar.dart';

import 'chat_thread_screen.dart';

/// Trade > Messages: private (NIP-17) conversations, newest first. New
/// messages are fetched when the view opens, on pull to refresh and when the
/// app resumes on the Trade tab. The gear opens the main Settings screen at
/// its Messages section (chat notifications, previews, relay list).
class MessagesView extends ConsumerStatefulWidget {
  const MessagesView({super.key});

  @override
  ConsumerState<MessagesView> createState() => _MessagesViewState();
}

class _MessagesViewState extends ConsumerState<MessagesView> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) ref.read(chatControllerProvider.notifier).refresh();
    });
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(chatControllerProvider);
    final conversations = ref.watch(chatConversationsProvider);
    final notifier = ref.read(chatControllerProvider.notifier);

    final children = <Widget>[
      Row(
        children: [
          Expanded(
            child: Text('Private messages (NIP-17)', style: AppText.caption),
          ),
          IconButton(
            key: const ValueKey('chat_settings'),
            tooltip: 'Message settings',
            onPressed:
                () => Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder:
                        (_) => const SettingsScreen(
                          initialSection: SettingsSection.messages,
                        ),
                  ),
                ),
            icon: Icon(
              Iconsax.setting_2,
              size: 20.sp,
              color: AppColors.textSecondary,
            ),
          ),
        ],
      ),
      if (state.offline)
        Padding(
          padding: EdgeInsets.only(bottom: 10.h),
          child: SabiNotice(
            icon: Iconsax.wifi_square,
            tone: SabiTone.yellow,
            message:
                conversations.isEmpty
                    ? 'Could not reach the relays. Pull down to try again.'
                    : 'Could not reach the relays. Showing saved messages; '
                        'pull down to refresh.',
          ),
        ),
      if (!state.loaded || (state.syncing && conversations.isEmpty))
        Padding(
          padding: EdgeInsets.only(top: 40.h),
          child: const Center(child: CircularProgressIndicator()),
        )
      else if (conversations.isEmpty)
        const _EmptyMessages()
      else
        for (final c in conversations)
          Padding(
            padding: EdgeInsets.only(bottom: 8.h),
            child: ConversationTile(
              key: ValueKey('conversation_${c.peer}'),
              conversation: c,
              onTap:
                  () => Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => ChatThreadScreen(peer: c.peer),
                    ),
                  ),
            ),
          ),
    ];

    return RefreshIndicator(
      color: AppColors.primary,
      backgroundColor: AppColors.surface,
      onRefresh: notifier.refresh,
      child: ListView(
        key: const ValueKey('messages_list'),
        physics: const AlwaysScrollableScrollPhysics(),
        padding: EdgeInsets.fromLTRB(20.w, 4.h, 20.w, 32.h),
        children: children,
      ),
    );
  }
}

/// Avatar, name, last message preview, time and unread dot.
class ConversationTile extends ConsumerWidget {
  const ConversationTile({
    super.key,
    required this.conversation,
    required this.onTap,
  });

  final ChatConversation conversation;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = conversation;
    final last = c.last;
    rememberPeerName(ref, c.peer);
    // Listing links (`nostr:naddr1…`) are noise in a one-line preview.
    final parsed = parseListingMentions(last.content);
    final body =
        parsed.text.isNotEmpty
            ? parsed.text
            : parsed.hasMentions
            ? 'Shared a listing'
            : last.content;
    final preview = switch (last.status) {
      ChatStatus.failed => 'Not sent: $body',
      _ when last.outgoing => 'You: $body',
      _ => body,
    };
    final listingTitle = c.listing?.title;

    return SabiCard(
      padding: EdgeInsets.symmetric(horizontal: 12.w, vertical: 10.h),
      onTap: onTap,
      child: Row(
        children: [
          PeerAvatar(pubkey: c.peer, size: 44.w),
          SizedBox(width: 12.w),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        peerName(ref, c.peer),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppText.title.copyWith(
                          fontWeight:
                              c.unread ? FontWeight.w800 : FontWeight.w600,
                        ),
                      ),
                    ),
                    SizedBox(width: 6.w),
                    Text(chatTimeLabel(last), style: AppText.caption),
                  ],
                ),
                if (listingTitle != null && listingTitle.isNotEmpty)
                  Text(
                    listingTitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppText.caption.copyWith(color: AppColors.primary),
                  ),
                SizedBox(height: 2.h),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        preview.replaceAll('\n', ' '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppText.label.copyWith(
                          color:
                              last.status == ChatStatus.failed
                                  ? AppColors.accentRed
                                  : c.unread
                                  ? AppColors.textPrimary
                                  : AppColors.textSecondary,
                        ),
                      ),
                    ),
                    if (c.unread) ...[
                      SizedBox(width: 8.w),
                      SabiCountBadge(
                        key: const ValueKey('unread_dot'),
                        count: c.unreadCount,
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _EmptyMessages extends StatelessWidget {
  const _EmptyMessages();

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(top: 30.h),
      child: Column(
        children: [
          const SabiToneIcon(icon: Iconsax.messages_2, tone: SabiTone.neutral),
          SizedBox(height: 14.h),
          Text('No messages yet', style: AppText.title),
          SizedBox(height: 6.h),
          Text(
            'Open a listing and use "Chat with the seller" to start a '
            'private conversation.',
            textAlign: TextAlign.center,
            style: AppText.body,
          ),
        ],
      ),
    );
  }
}
