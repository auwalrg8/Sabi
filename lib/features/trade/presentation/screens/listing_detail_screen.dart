import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:iconsax/iconsax.dart';
import 'package:sabi_wallet/core/constants/colors.dart';
import 'package:sabi_wallet/core/services/logger_service.dart';
import 'package:sabi_wallet/core/theme/app_theme.dart';
import 'package:sabi_wallet/core/widgets/sabi/sabi.dart';
import 'package:sabi_wallet/features/trade/data/dm_service.dart';
import 'package:sabi_wallet/features/trade/data/marketplace_service.dart';
import 'package:sabi_wallet/features/trade/domain/chat_message.dart';
import 'package:sabi_wallet/features/trade/domain/marketplace_listing.dart';
import 'package:sabi_wallet/features/trade/presentation/marketplace_format.dart';
import 'package:sabi_wallet/features/trade/presentation/providers/chat_providers.dart';
import 'package:sabi_wallet/features/trade/presentation/providers/marketplace_providers.dart';
import 'package:sabi_wallet/features/trade/presentation/widgets/category_grid.dart';
import 'package:sabi_wallet/features/trade/presentation/widgets/contact_seller_sheet.dart';
import 'package:sabi_wallet/features/trade/presentation/widgets/identity_gate.dart';
import 'package:sabi_wallet/features/trade/presentation/widgets/listing_card.dart';
import 'package:sabi_wallet/features/trade/presentation/widgets/listing_description.dart';
import 'package:sabi_wallet/features/trade/presentation/widgets/listing_image.dart';
import 'package:sabi_wallet/features/trade/presentation/widgets/marketplace_disclaimer.dart';
import 'package:sabi_wallet/features/trade/presentation/widgets/pay_seller_sheet.dart';
import 'package:sabi_wallet/features/trade/presentation/widgets/phone_contact.dart';
import 'package:sabi_wallet/features/trade/presentation/widgets/save_listing_button.dart';
import 'package:sabi_wallet/features/trade/presentation/widgets/seller_card.dart';
import 'package:sabi_wallet/features/wallet/presentation/providers/rate_provider.dart';

import 'chat_thread_screen.dart';
import 'create_edit_listing_screen.dart';

class ListingDetailScreen extends ConsumerStatefulWidget {
  const ListingDetailScreen({super.key, required this.listing});

  final MarketplaceListing listing;

  @override
  ConsumerState<ListingDetailScreen> createState() =>
      _ListingDetailScreenState();
}

class _ListingDetailScreenState extends ConsumerState<ListingDetailScreen> {
  late MarketplaceListing _listing = widget.listing;
  final _message = TextEditingController();
  bool _busy = false;
  bool _startingChat = false;

  void _snack(String text) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  Future<bool> _confirm({
    required String title,
    required String message,
    required String action,
    bool danger = false,
  }) async {
    final ok = await showDialog<bool>(
      context: context,
      builder:
          (ctx) => AlertDialog(
            backgroundColor: AppColors.surface,
            title: Text(title, style: AppText.h2),
            content: Text(message, style: AppText.body),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Cancel'),
              ),
              TextButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: Text(
                  action,
                  style: TextStyle(
                    color: danger ? AppColors.accentRed : AppColors.primary,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
    );
    return ok ?? false;
  }

  void _afterOwnChange() {
    ref.read(marketplaceBrowseProvider.notifier).refresh();
    ref.invalidate(myListingsProvider);
  }

  Future<void> _report() async {
    final ok = await _confirm(
      title: 'Report listing',
      message:
          'This hides the listing on this phone. The report is stored '
          'only on your device for now; it is not sent to anyone.',
      action: 'Hide listing',
      danger: true,
    );
    if (!ok || !mounted) return;
    await ref.read(marketplaceBrowseProvider.notifier).reportListing(_listing);
    if (!mounted) return;
    _snack('Listing hidden');
    Navigator.of(context).pop();
  }

  Future<void> _block() async {
    final ok = await _confirm(
      title: 'Block seller',
      message:
          'You will no longer see listings from this seller on this phone.',
      action: 'Block',
      danger: true,
    );
    if (!ok || !mounted) return;
    await ref
        .read(marketplaceBrowseProvider.notifier)
        .blockSeller(_listing.pubkey);
    ref.invalidate(blockedSellersProvider);
    if (!mounted) return;
    _snack('Seller blocked');
    Navigator.of(context).pop();
  }

  Future<void> _edit() async {
    final updated = await Navigator.of(context).push<MarketplaceListing>(
      MaterialPageRoute(
        builder: (_) => CreateEditListingScreen(existing: _listing),
      ),
    );
    if (updated != null && mounted) {
      setState(() => _listing = updated);
      _afterOwnChange();
    }
  }

  Future<void> _markSold() async {
    final ok = await _confirm(
      title: 'Mark as sold',
      message:
          'The listing is republished as sold and disappears from browse '
          'in Sabi and other Nostr marketplace apps that respect the status.',
      action: 'Mark sold',
    );
    if (!ok || !mounted) return;
    await _run(() async {
      final sold = await ref.read(marketplaceServiceProvider).markSold(_listing);
      if (mounted) setState(() => _listing = sold);
      _afterOwnChange();
      _snack('Marked as sold');
    });
  }

  Future<void> _delete() async {
    final ok = await _confirm(
      title: 'Delete listing',
      message:
          'Sabi sends a deletion request to the relays and replaces the '
          'listing with an empty "sold" version. Relays and other apps are '
          'not obliged to honour deletions, so copies may remain visible '
          'elsewhere.',
      action: 'Delete',
      danger: true,
    );
    if (!ok || !mounted) return;
    await _run(() async {
      await ref.read(marketplaceServiceProvider).deleteListing(_listing);
      _afterOwnChange();
      if (!mounted) return;
      _snack('Deletion requested');
      Navigator.of(context).pop();
    });
  }

  Future<void> _run(Future<void> Function() action) async {
    setState(() => _busy = true);
    try {
      await action();
    } on MarketplaceException catch (e) {
      if (mounted) _snack(e.message);
    } catch (e) {
      LoggerService.warn('Listing action failed: $e');
      if (mounted) _snack('Something went wrong. Please try again.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  void dispose() {
    _message.dispose();
    super.dispose();
  }

  /// Sends the chat box text (or a default question) to the seller as a
  /// NIP-17 DM with the listing's naddr link and `a` / `subject` tags, then
  /// opens the thread.
  Future<void> _startChat(MarketplaceListing l) async {
    if (_startingChat) return;
    setState(() => _startingChat = true);
    try {
      final identity = await ensureSigningIdentity(
        context,
        ref,
        purpose: IdentityPurpose.chat,
      );
      if (identity == null || !mounted) return;
      if (identity.pubkey == l.pubkey) {
        _snack('This is your own listing');
        return;
      }
      final listingRef = ListingRef(address: l.activeAddress, title: l.title);
      final note = _message.text.trim();
      await ref
          .read(chatControllerProvider.notifier)
          .send(
            peer: l.pubkey,
            text: contactMessage(l, note: note.isEmpty ? null : note),
            listing: listingRef,
          );
      _message.clear();
      if (!mounted) return;
      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => ChatThreadScreen(peer: l.pubkey, listing: listingRef),
        ),
      );
    } on DmException catch (e) {
      if (mounted) _snack(e.message);
    } catch (e) {
      LoggerService.warn('Start chat failed: ${e.runtimeType}');
      if (mounted) _snack('Could not start the chat. Please try again.');
    } finally {
      if (mounted) setState(() => _startingChat = false);
    }
  }

  void _quickReply(String text) {
    _message.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l = _listing;
    final rate = ref.watch(btcToNgnRateProvider).valueOrNull;
    final price = formatNairaFirst(l.price, rate);
    final myPubkey = ref.watch(marketplaceIdentityProvider).valueOrNull?.pubkey;
    final isOwner = myPubkey != null && myPubkey == l.pubkey;
    final posted = formatRelativeTime(l.publishedAt ?? l.createdAt);

    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        child: Column(
          children: [
            SabiTopBar(
              title: 'Listing',
              trailing: SaveListingButton(listing: l, size: 22.sp),
            ),
            Expanded(
              child: ListView(
                padding: EdgeInsets.fromLTRB(20.w, 4.h, 20.w, 32.h),
                children: [
                  ListingPhotoCarousel(images: l.images),
                  SizedBox(height: 14.h),
                  if (l.location.isNotEmpty || posted.isNotEmpty)
                    Row(
                      children: [
                        if (l.location.isNotEmpty) ...[
                          Icon(
                            Iconsax.location,
                            size: 14.sp,
                            color: AppColors.textTertiary,
                          ),
                          SizedBox(width: 4.w),
                          Flexible(
                            child: Text(
                              l.location,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppText.caption,
                            ),
                          ),
                        ],
                        if (l.location.isNotEmpty && posted.isNotEmpty)
                          Text('  ·  ', style: AppText.caption),
                        if (posted.isNotEmpty)
                          Text(posted, style: AppText.caption),
                      ],
                    ),
                  SizedBox(height: 8.h),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(child: Text(l.title, style: AppText.h2)),
                      if (!l.isActive) ...[
                        SizedBox(width: 8.w),
                        const SabiBadge(label: 'Sold', tone: SabiTone.red),
                      ],
                    ],
                  ),
                  SizedBox(height: 8.h),
                  Text(
                    price.primary,
                    style: AppText.display(26.sp, color: kListingPriceColor),
                  ),
                  if (price.secondary != null) ...[
                    SizedBox(height: 2.h),
                    Text(price.secondary!, style: AppText.label),
                  ],
                  SizedBox(height: 12.h),
                  ListingAttributeChips(listing: l),
                  if (l.expiration != null) ...[
                    SizedBox(height: 8.h),
                    Text(
                      'Expires ${formatDay(l.expiration!)}',
                      style: AppText.caption,
                    ),
                  ],
                  SizedBox(height: 14.h),
                  const SabiNotice(
                    icon: Iconsax.shield_tick,
                    tone: SabiTone.yellow,
                    message: kMarketplaceShortWarning,
                  ),
                  SizedBox(height: 16.h),
                  Text('Description', style: AppText.title),
                  SizedBox(height: 8.h),
                  ListingDescription(markdown: l.content),
                  SizedBox(height: 16.h),
                  Text('Seller', style: AppText.title),
                  SizedBox(height: 8.h),
                  SellerCard(pubkey: l.pubkey),
                  SizedBox(height: 16.h),
                  if (isOwner)
                    ..._ownerActions(l)
                  else
                    ..._buyerActions(l),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _buyerActions(MarketplaceListing l) => [
    SabiCard(
      key: const ValueKey('chat_box'),
      padding: EdgeInsets.all(14.w),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Chat with the seller', style: AppText.title),
          SizedBox(height: 10.h),
          Wrap(
            spacing: 8.w,
            runSpacing: 8.h,
            children: [
              for (final (label, text) in kQuickReplies)
                ActionChip(
                  key: ValueKey('quick_reply_$label'),
                  label: Text(label),
                  labelStyle: TextStyle(
                    color: AppColors.textPrimary,
                    fontSize: 12.sp,
                    fontWeight: FontWeight.w600,
                  ),
                  backgroundColor: AppColors.surfaceElevated,
                  side: const BorderSide(color: AppColors.lineStrong),
                  shape: const StadiumBorder(),
                  onPressed: () => _quickReply(text),
                ),
            ],
          ),
          SizedBox(height: 10.h),
          SabiTextField(
            key: const ValueKey('chat_message'),
            controller: _message,
            hint: 'Write your message',
            maxLines: 4,
            minLines: 2,
            inputFormatters: [LengthLimitingTextInputFormatter(500)],
          ),
          SizedBox(height: 10.h),
          SabiButton(
            key: const ValueKey('start_chat'),
            label: 'Start chat',
            icon: Iconsax.message,
            loading: _startingChat,
            onPressed: () => _startChat(l),
          ),
          // Only when the seller opted in and published a valid number.
          if (l.phone != null) ...[
            SizedBox(height: 10.h),
            PhoneContactButtons(
              phone: l.phone!,
              whatsAppLabel: 'WhatsApp seller',
              whatsAppMessage: whatsAppListingMessage(l),
            ),
          ],
          SizedBox(height: 4.h),
          Center(
            child: TextButton.icon(
              key: const ValueKey('share_copy'),
              onPressed:
                  () => showContactSellerSheet(context, l, note: _message.text),
              icon: Icon(
                Iconsax.share,
                size: 16.sp,
                color: AppColors.textSecondary,
              ),
              label: Text('Share / copy instead', style: AppText.label),
            ),
          ),
        ],
      ),
    ),
    SizedBox(height: 10.h),
    SabiButton(
      label: 'Pay / Zap seller',
      icon: Iconsax.flash_1,
      secondary: true,
      onPressed: l.isActive ? () => showPaySellerSheet(context, l) : null,
    ),
    SizedBox(height: 14.h),
    Row(
      children: [
        Expanded(
          child: TextButton.icon(
            onPressed: _report,
            icon: Icon(Iconsax.flag, size: 16.sp, color: AppColors.textSecondary),
            label: Text('Report', style: AppText.label),
          ),
        ),
        Expanded(
          child: TextButton.icon(
            onPressed: _block,
            icon: Icon(
              Iconsax.user_remove,
              size: 16.sp,
              color: AppColors.accentRed,
            ),
            label: Text(
              'Block seller',
              style: AppText.label.copyWith(color: AppColors.accentRed),
            ),
          ),
        ),
      ],
    ),
  ];

  List<Widget> _ownerActions(MarketplaceListing l) => [
    SabiButton(
      label: 'Edit',
      icon: Iconsax.edit,
      onPressed: _busy ? null : _edit,
    ),
    SizedBox(height: 10.h),
    if (l.isActive) ...[
      SabiButton(
        label: 'Mark sold',
        icon: Iconsax.tick_circle,
        secondary: true,
        loading: _busy,
        onPressed: _markSold,
      ),
      SizedBox(height: 10.h),
    ],
    TextButton.icon(
      onPressed: _busy ? null : _delete,
      icon: Icon(Iconsax.trash, size: 16.sp, color: AppColors.accentRed),
      label: Text(
        'Delete listing',
        style: AppText.label.copyWith(color: AppColors.accentRed),
      ),
    ),
  ];
}

/// Quick replies for the chat box: (chip label, text put in the field).
const List<(String, String)> kQuickReplies = [
  ('Make an offer', 'Hi! I would like to make an offer: '),
  ('Is this available?', 'Hi! Is this still available?'),
  ('Last price?', 'Hi! What is your last price?'),
];

/// Small chips built only from the listing's real tags: condition, category,
/// status and any extra `t` tags.
class ListingAttributeChips extends StatelessWidget {
  const ListingAttributeChips({super.key, required this.listing});

  final MarketplaceListing listing;

  @override
  Widget build(BuildContext context) {
    final l = listing;
    final chips = <Widget>[
      if (l.condition != null)
        _AttrChip(icon: Iconsax.box_tick, label: conditionLabel(l.condition!)),
      if (l.categories.isNotEmpty)
        _AttrChip(
          icon: categoryIcon(l.primaryCategory),
          label: categoryLabel(l.primaryCategory),
        ),
      _AttrChip(
        icon: l.isActive ? Iconsax.tick_circle : Iconsax.close_circle,
        label:
            l.isActive
                ? 'Active'
                : (l.status == ListingStatus.sold ? 'Sold' : 'Inactive'),
        tone: l.isActive ? SabiTone.green : SabiTone.red,
      ),
      for (final t in l.extraTags) _AttrChip(label: '#$t', small: true),
    ];
    return Wrap(spacing: 6.w, runSpacing: 6.h, children: chips);
  }
}

class _AttrChip extends StatelessWidget {
  const _AttrChip({
    required this.label,
    this.icon,
    this.tone = SabiTone.neutral,
    this.small = false,
  });

  final String label;
  final IconData? icon;
  final SabiTone tone;
  final bool small;

  @override
  Widget build(BuildContext context) {
    final fg = tone == SabiTone.neutral ? AppColors.textSecondary : tone.color;
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: small ? 8.w : 10.w,
        vertical: small ? 3.h : 5.h,
      ),
      decoration: BoxDecoration(
        color: tone.soft,
        borderRadius: BorderRadius.circular(AppRadius.pill),
        border: Border.all(color: AppColors.line),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 13.sp, color: fg),
            SizedBox(width: 4.w),
          ],
          ConstrainedBox(
            constraints: BoxConstraints(maxWidth: 200.w),
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: fg,
                fontSize: small ? 11.sp : 12.sp,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Swipeable photo header with an "n/total" counter badge.
class ListingPhotoCarousel extends StatefulWidget {
  const ListingPhotoCarousel({super.key, required this.images});

  final List<String> images;

  @override
  State<ListingPhotoCarousel> createState() => _ListingPhotoCarouselState();
}

class _ListingPhotoCarouselState extends State<ListingPhotoCarousel> {
  int _page = 0;

  @override
  Widget build(BuildContext context) {
    final images = widget.images;
    return ClipRRect(
      borderRadius: BorderRadius.circular(AppRadius.lg),
      child: AspectRatio(
        aspectRatio: 4 / 3,
        child:
            images.isEmpty
                ? ListingImage(url: null, iconSize: 40.sp)
                : Stack(
                  children: [
                    PageView.builder(
                      itemCount: images.length,
                      onPageChanged: (i) => setState(() => _page = i),
                      itemBuilder:
                          (_, i) =>
                              ListingImage(url: images[i], iconSize: 40.sp),
                    ),
                    Positioned(
                      right: 10.w,
                      bottom: 10.h,
                      child: Container(
                        key: const ValueKey('photo_counter'),
                        padding: EdgeInsets.symmetric(
                          horizontal: 10.w,
                          vertical: 4.h,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.black54,
                          borderRadius: BorderRadius.circular(AppRadius.pill),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Iconsax.gallery,
                              size: 12.sp,
                              color: Colors.white,
                            ),
                            SizedBox(width: 4.w),
                            Text(
                              '${_page + 1}/${images.length}',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 12.sp,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
      ),
    );
  }
}
