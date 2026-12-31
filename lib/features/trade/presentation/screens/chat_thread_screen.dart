import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:iconsax/iconsax.dart';
import 'package:intl/intl.dart';
import 'package:sabi_wallet/core/constants/colors.dart';
import 'package:sabi_wallet/core/services/logger_service.dart';
import 'package:sabi_wallet/core/theme/app_theme.dart';
import 'package:sabi_wallet/core/widgets/sabi/sabi.dart';
import 'package:sabi_wallet/features/trade/data/dm_service.dart';
import 'package:sabi_wallet/features/trade/domain/chat_message.dart';
import 'package:sabi_wallet/features/trade/domain/listing_mention.dart';
import 'package:sabi_wallet/features/trade/domain/phone_number.dart';
import 'package:sabi_wallet/features/trade/presentation/marketplace_format.dart';
import 'package:sabi_wallet/features/trade/presentation/providers/chat_providers.dart';
import 'package:sabi_wallet/features/trade/presentation/providers/contact_providers.dart';
import 'package:sabi_wallet/features/trade/presentation/providers/marketplace_providers.dart';
import 'package:sabi_wallet/features/trade/presentation/widgets/chat_message_text.dart';
import 'package:sabi_wallet/features/trade/presentation/widgets/peer_avatar.dart';
import 'package:sabi_wallet/features/trade/presentation/widgets/phone_contact.dart';

import 'listing_detail_screen.dart';

/// One private (NIP-17) conversation: bubbles, the listing it is about, and
/// a compose field.
class ChatThreadScreen extends ConsumerStatefulWidget {
  const ChatThreadScreen({super.key, required this.peer, this.listing});

  /// Counterparty hex pubkey.
  final String peer;

  /// Listing to show at the top before any message references one.
  final ListingRef? listing;

  @override
  ConsumerState<ChatThreadScreen> createState() => _ChatThreadScreenState();
}

class _ChatThreadScreenState extends ConsumerState<ChatThreadScreen>
    with WidgetsBindingObserver {
  final _text = TextEditingController();
  final _scroll = ScrollController();
  bool _openingListing = false;
  bool _sharingPhone = false;

  /// Distance from the newest message (the list is reversed: offset 0) that
  /// still counts as "scrolled to the end".
  static const double _endSlack = 48;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _scroll.addListener(_onScroll);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _markReadIfSeen();
      ref.read(chatControllerProvider.notifier).refresh().then((_) {
        // Read the notifier again: the controller is rebuilt (and the old
        // one disposed) when the identity finishes loading.
        if (mounted) _markReadIfSeen();
      });
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _scroll.dispose();
    _text.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _markReadIfSeen();
  }

  void _onScroll() {
    if (_atEnd) _markReadIfSeen();
  }

  bool get _atEnd => !_scroll.hasClients || _scroll.offset <= _endSlack;

  /// The thread is on screen: the top route, app in the foreground.
  bool get _visible {
    final route = ModalRoute.of(context);
    if (route != null && !route.isCurrent) return false;
    final life = WidgetsBinding.instance.lifecycleState;
    return life == null || life == AppLifecycleState.resumed;
  }

  /// Marks the conversation read only when the user can actually see the
  /// newest messages (thread visible and scrolled to the end).
  void _markReadIfSeen() {
    if (!mounted || !_visible || !_atEnd) return;
    ref.read(chatControllerProvider.notifier).markRead(widget.peer);
  }

  void _snack(String text) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _send() async {
    final text = _text.text.trim();
    if (text.isEmpty) return;
    try {
      await ref
          .read(chatControllerProvider.notifier)
          .send(peer: widget.peer, text: text);
      _text.clear();
    } on DmException catch (e) {
      _snack(e.message);
    } catch (e) {
      LoggerService.warn('Chat send failed: ${e.runtimeType}');
      _snack('Could not send. Please try again.');
    }
  }

  /// Sends the saved number (or one entered now) as a normal NIP-17
  /// message, after the user confirms that only this peer will see it.
  Future<void> _sharePhone() async {
    if (_sharingPhone) return;
    _sharingPhone = true;
    try {
      var phone = PhoneNumber.normalise(
        await ref.read(marketplacePrefsProvider).phoneNumber(),
      );
      if (!mounted) return;
      phone ??= await promptForPhoneNumber(context, ref);
      if (phone == null || !mounted) return;
      final number = phone;

      final name =
          ref
              .read(sellerProfileProvider(widget.peer))
              .valueOrNull
              ?.displayNameOrFallback ??
          shortNpub(widget.peer);
      final ok = await showDialog<bool>(
        context: context,
        builder:
            (ctx) => AlertDialog(
              backgroundColor: AppColors.surface,
              title: Text('Share your phone number?', style: AppText.h2),
              content: Text(
                'Only $name will see this. It is sent as an encrypted '
                'private message, but they can save or pass it on, and it '
                'cannot be unsent.\n\n${PhoneNumber.display(number)}',
                style: AppText.body,
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx, false),
                  child: const Text('Cancel'),
                ),
                TextButton(
                  key: const ValueKey('share_phone_confirm'),
                  onPressed: () => Navigator.pop(ctx, true),
                  child: const Text(
                    'Share',
                    style: TextStyle(
                      color: AppColors.primary,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
      );
      if (ok != true || !mounted) return;
      await ref
          .read(chatControllerProvider.notifier)
          .send(peer: widget.peer, text: PhoneNumber.shareMessage(number));
    } on DmException catch (e) {
      if (mounted) _snack(e.message);
    } catch (e) {
      // Error type only: never log the number.
      LoggerService.warn('Share phone failed: ${e.runtimeType}');
      if (mounted) _snack('Could not send. Please try again.');
    } finally {
      _sharingPhone = false;
    }
  }

  Future<void> _openListing(ListingRef listingRef) async {
    final c = listingRef.coordinates;
    if (c == null || _openingListing) return;
    setState(() => _openingListing = true);
    try {
      final listing = await ref
          .read(marketplaceServiceProvider)
          .fetchListing(c.pubkey, c.d);
      if (!mounted) return;
      if (listing == null) {
        _snack('This listing is no longer available');
        return;
      }
      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => ListingDetailScreen(listing: listing),
        ),
      );
    } catch (e) {
      LoggerService.warn('Open listing from chat failed: $e');
      if (mounted) _snack('Could not load the listing');
    } finally {
      if (mounted) setState(() => _openingListing = false);
    }
  }

  /// Blocks this peer on this phone: their chat is hidden and muted, and
  /// their listings are no longer shown.
  Future<void> _blockPeer() async {
    final ok = await showDialog<bool>(
      context: context,
      builder:
          (ctx) => AlertDialog(
            backgroundColor: AppColors.surfaceCard,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(AppRadius.card),
            ),
            title: Text('Block this person', style: AppText.h2),
            content: Text(
              'You will no longer see their chat or listings, and you will '
              'not get notifications from them.',
              style: AppText.body,
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Cancel'),
              ),
              TextButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: Text(
                  'Block',
                  style: TextStyle(
                    color: AppColors.statusDanger,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
    );
    if (ok != true || !mounted) return;
    await ref.read(marketplaceBrowseProvider.notifier).blockSeller(widget.peer);
    ref.invalidate(blockedSellersProvider);
    if (!mounted) return;
    _snack('Blocked');
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final conversation = ref.watch(chatConversationProvider(widget.peer));
    final syncing = ref.watch(chatControllerProvider.select((s) => s.syncing));
    final offline = ref.watch(chatControllerProvider.select((s) => s.offline));
    final listing = conversation.listing ?? widget.listing;
    final messages = conversation.messages.reversed.toList();

    // New incoming messages count as read only while the thread is visible
    // and scrolled to the newest message.
    ref.listen(chatConversationProvider(widget.peer), (prev, next) {
      if (next.unread) {
        WidgetsBinding.instance.addPostFrameCallback((_) => _markReadIfSeen());
      }
    });
    rememberPeerName(ref, widget.peer);

    return Scaffold(
      backgroundColor: AppColors.bgCanvas,
      body: SafeArea(
        child: Column(
          children: [
            SabiTopBar(
              title: peerName(ref, widget.peer),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  PeerAvatar(pubkey: widget.peer, size: 36.w),
                  SizedBox(width: 8.w),
                  SabiHeaderButton(
                    key: const ValueKey('chat_block_button'),
                    icon: Iconsax.user_remove,
                    tooltip: 'Block',
                    onTap: _blockPeer,
                  ),
                ],
              ),
            ),
            if (syncing) const LinearProgressIndicator(minHeight: 2),
            if (listing != null)
              Padding(
                padding: EdgeInsets.fromLTRB(16.w, 4.h, 16.w, 6.h),
                child: _ListingRefCard(
                  listing: listing,
                  loading: _openingListing,
                  onTap: () => _openListing(listing),
                ),
              ),
            if (offline)
              Padding(
                padding: EdgeInsets.symmetric(horizontal: 16.w, vertical: 4.h),
                child: const SabiNotice(
                  icon: Iconsax.wifi_square,
                  tone: SabiTone.yellow,
                  message:
                      'Could not reach the relays. New messages may be '
                      'missing.',
                ),
              ),
            Expanded(
              child: ListView.builder(
                key: const ValueKey('chat_thread'),
                controller: _scroll,
                reverse: true,
                padding: EdgeInsets.fromLTRB(16.w, 8.h, 16.w, 8.h),
                itemCount: messages.length + 1,
                itemBuilder: (_, i) {
                  if (i == messages.length) {
                    return Padding(
                      padding: EdgeInsets.only(bottom: 12.h),
                      child: const SabiNotice(
                        icon: Iconsax.shield_tick,
                        tone: SabiTone.yellow,
                        message:
                            'Messages are encrypted (NIP-17). Never share '
                            'your seed phrase, PIN or private key, and pay '
                            'only when you are sure: payments cannot be '
                            'reversed.',
                      ),
                    );
                  }
                  final m = messages[i];
                  return _Bubble(
                    key: ValueKey('bubble_${m.id}'),
                    message: m,
                    onRetry:
                        () =>
                            ref.read(chatControllerProvider.notifier).retry(m),
                  );
                },
              ),
            ),
            _Composer(
              controller: _text,
              onSend: _send,
              onSharePhone: _sharePhone,
            ),
          ],
        ),
      ),
    );
  }
}

class _ListingRefCard extends StatelessWidget {
  const _ListingRefCard({
    required this.listing,
    required this.onTap,
    required this.loading,
  });

  final ListingRef listing;
  final VoidCallback onTap;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    final canOpen = listing.coordinates != null;
    return SabiCard(
      key: const ValueKey('chat_listing_card'),
      padding: EdgeInsets.symmetric(horizontal: 12.w, vertical: 10.h),
      onTap: canOpen ? onTap : null,
      child: Row(
        children: [
          SabiToneIcon(icon: Iconsax.shop, size: 34.w),
          SizedBox(width: 10.w),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  listing.title?.isNotEmpty == true
                      ? listing.title!
                      : 'Listing',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppText.title,
                ),
                if (canOpen) Text('View listing', style: AppText.caption),
              ],
            ),
          ),
          if (loading)
            SizedBox(
              width: 16.w,
              height: 16.w,
              child: const CircularProgressIndicator(strokeWidth: 2),
            )
          else if (canOpen)
            Icon(
              Iconsax.arrow_right_3,
              size: 16.sp,
              color: AppColors.textMuted,
            ),
        ],
      ),
    );
  }
}

class _Bubble extends StatelessWidget {
  const _Bubble({super.key, required this.message, required this.onRetry});

  final ChatMessage message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final m = message;
    final mine = m.outgoing;
    final failed = m.status == ChatStatus.failed;
    final time = DateFormat('d MMM, HH:mm').format(m.time);
    final status = switch (m.status) {
      ChatStatus.sending => (Iconsax.clock, 'Sending', AppColors.textMuted),
      ChatStatus.sent => (Iconsax.tick_circle, 'Sent', AppColors.textMuted),
      ChatStatus.failed => (
        Iconsax.warning_2,
        'Not sent · Tap to retry',
        AppColors.accentRed,
      ),
      ChatStatus.received => null,
    };

    final bubble = Container(
      constraints: BoxConstraints(maxWidth: 0.78.sw),
      padding: EdgeInsets.fromLTRB(12.w, 9.h, 12.w, 7.h),
      decoration: BoxDecoration(
        color:
            mine
                ? AppColors.primary.withValues(alpha: 0.16)
                : AppColors.surface,
        borderRadius: BorderRadius.only(
          topLeft: Radius.circular(AppRadius.md),
          topRight: Radius.circular(AppRadius.md),
          bottomLeft: Radius.circular(mine ? AppRadius.md : 4.r),
          bottomRight: Radius.circular(mine ? 4.r : AppRadius.md),
        ),
        border: Border.all(
          color:
              failed
                  ? AppColors.accentRed.withValues(alpha: 0.6)
                  : mine
                  ? AppColors.primary.withValues(alpha: 0.35)
                  : AppColors.line,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // The listing preview card already names the listing.
          if (m.listingTitle != null &&
              m.listingTitle!.isNotEmpty &&
              !parseListingMentions(m.content).hasMentions) ...[
            Text(
              'About: ${m.listingTitle}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppText.caption.copyWith(color: AppColors.primary),
            ),
            SizedBox(height: 3.h),
          ],
          // Plain text; phone numbers are tappable and listing references
          // become preview cards (other links are not tappable).
          ChatMessageText(
            m.content,
            listingTitle: m.listingTitle,
            style: TextStyle(
              color: AppColors.textPrimary,
              fontSize: 14.sp,
              height: 1.4,
            ),
          ),
          SizedBox(height: 4.h),
          Wrap(
            spacing: 6.w,
            runSpacing: 2.h,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(time, style: AppText.caption.copyWith(fontSize: 10.sp)),
              if (status != null)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(status.$1, size: 12.sp, color: status.$3),
                    SizedBox(width: 3.w),
                    Flexible(
                      child: Text(
                        status.$2,
                        key: ValueKey('status_${m.status.name}'),
                        style: TextStyle(color: status.$3, fontSize: 10.sp),
                      ),
                    ),
                  ],
                ),
            ],
          ),
        ],
      ),
    );

    // A number the peer shared with "Share my phone number".
    final sharedPhone = mine ? null : PhoneNumber.parseShared(m.content);

    return Padding(
      padding: EdgeInsets.only(bottom: 8.h),
      child: Align(
        alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
        child:
            failed
                ? GestureDetector(
                  key: ValueKey('retry_${m.id}'),
                  onTap: () {
                    HapticFeedback.selectionClick();
                    onRetry();
                  },
                  child: bubble,
                )
                : sharedPhone == null
                ? bubble
                : Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    bubble,
                    SizedBox(height: 6.h),
                    _PhoneChips(phone: sharedPhone),
                  ],
                ),
      ),
    );
  }
}

/// WhatsApp / Call chips under a received "My phone / WhatsApp" message.
class _PhoneChips extends ConsumerWidget {
  const _PhoneChips({required this.phone});

  final String phone;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    Widget chip(
      String key,
      IconData icon,
      String label,
      Uri? uri,
      String fail,
    ) => ActionChip(
      key: ValueKey(key),
      avatar: Icon(icon, size: 14.sp, color: AppColors.primary),
      label: Text(label),
      labelStyle: TextStyle(
        color: AppColors.textPrimary,
        fontSize: 12.sp,
        fontWeight: FontWeight.w600,
      ),
      backgroundColor: AppColors.surfaceElevated,
      side: const BorderSide(color: AppColors.lineStrong),
      shape: const StadiumBorder(),
      onPressed: () => openExternal(context, ref, uri, failure: fail),
    );
    return Wrap(
      spacing: 8.w,
      children: [
        chip(
          'chat_phone_whatsapp',
          Iconsax.message_text,
          'WhatsApp',
          PhoneNumber.whatsAppUri(phone),
          'Could not open WhatsApp. Is it installed?',
        ),
        chip(
          'chat_phone_call',
          Iconsax.call,
          'Call',
          PhoneNumber.telUri(phone),
          'Could not open the phone app',
        ),
      ],
    );
  }
}

class _Composer extends StatelessWidget {
  const _Composer({
    required this.controller,
    required this.onSend,
    required this.onSharePhone,
  });

  final TextEditingController controller;
  final VoidCallback onSend;
  final VoidCallback onSharePhone;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: EdgeInsets.fromLTRB(12.w, 8.h, 8.w, 10.h),
      decoration: const BoxDecoration(
        color: AppColors.surfaceSoft,
        border: Border(top: BorderSide(color: AppColors.line)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          IconButton(
            key: const ValueKey('share_phone'),
            tooltip: 'Share my phone number',
            onPressed: onSharePhone,
            icon: Icon(Iconsax.call, size: 20.sp, color: AppColors.primary),
          ),
          Expanded(
            child: SabiTextField(
              key: const ValueKey('chat_compose'),
              controller: controller,
              hint: 'Write a message',
              minLines: 1,
              maxLines: 4,
              inputFormatters: [
                LengthLimitingTextInputFormatter(NostrDmService.maxLength),
              ],
            ),
          ),
          SizedBox(width: 6.w),
          IconButton(
            key: const ValueKey('chat_send'),
            tooltip: 'Send',
            onPressed: onSend,
            style: IconButton.styleFrom(
              backgroundColor: AppColors.ctaPrimaryBg,
              foregroundColor: AppColors.ctaPrimaryFg,
              minimumSize: const Size(48, 48),
            ),
            icon: Icon(Iconsax.send_1, size: 20.sp),
          ),
        ],
      ),
    );
  }
}

/// Short time label for the conversation list.
String chatTimeLabel(ChatMessage m) => formatRelativeTime(m.time);
