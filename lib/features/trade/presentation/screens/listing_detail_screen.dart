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
import 'package:sabi_wallet/features/trade/presentation/listing_report.dart';
import 'package:sabi_wallet/features/trade/presentation/marketplace_format.dart';
import 'package:sabi_wallet/features/trade/presentation/providers/chat_providers.dart';
import 'package:sabi_wallet/features/trade/presentation/providers/contact_providers.dart';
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
            backgroundColor: AppColors.surfaceCard,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(AppRadius.card),
            ),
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
                    color:
                        danger ? AppColors.statusDanger : AppColors.textPrimary,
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
          'This hides the listing on this phone and opens an email to Sabi '
          'support with the listing details. Add what is wrong and send it '
          'so we can review and remove it.',
      action: 'Report',
      danger: true,
    );
    if (!ok || !mounted) return;
    await ref.read(marketplaceBrowseProvider.notifier).reportListing(_listing);
    if (!mounted) return;
    await openExternal(
      context,
      ref,
      listingReportUri(_listing),
      failure: 'No email app found. Write to $reportEmail to report it.',
    );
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
      final sold = await ref
          .read(marketplaceServiceProvider)
          .markSold(_listing);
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

  /// "..." menu: Report and Block, kept out of the main actions.
  Future<void> _showMoreMenu() async {
    final choice = await showSabiBottomSheet<String>(
      context: context,
      builder:
          (ctx) => Column(
            key: const ValueKey('listing_more_sheet'),
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _MenuRow(
                key: const ValueKey('menu_report'),
                icon: Iconsax.flag,
                label: 'Report',
                subtitle: 'Hide it and email Sabi support',
                onTap: () => Navigator.pop(ctx, 'report'),
              ),
              _MenuRow(
                key: const ValueKey('menu_block'),
                icon: Iconsax.user_remove,
                label: 'Block seller',
                subtitle: 'Stop seeing this seller\'s listings',
                danger: true,
                onTap: () => Navigator.pop(ctx, 'block'),
              ),
            ],
          ),
    );
    if (!mounted) return;
    switch (choice) {
      case 'report':
        await _report();
      case 'block':
        await _block();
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
      backgroundColor: AppColors.bgCanvas,
      body: SafeArea(
        child: Column(
          children: [
            SabiTopBar(
              title: 'Listing',
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SaveListingButton(listing: l, size: 22.sp),
                  if (!isOwner)
                    IconButton(
                      key: const ValueKey('listing_more'),
                      tooltip: 'More',
                      onPressed: _showMoreMenu,
                      icon: Icon(
                        Icons.more_horiz_rounded,
                        color: AppColors.textPrimary,
                        size: 24.sp,
                      ),
                    ),
                ],
              ),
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
                  SizedBox(height: 10.h),
                  Wrap(
                    key: const ValueKey('listing_price_block'),
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 10.w,
                    runSpacing: 6.h,
                    children: [
                      Text(
                        price.primary,
                        style: AppText.display(
                          28.sp,
                          color: kListingPriceColor,
                        ),
                      ),
                      if (price.secondary != null)
                        SatsLabel(price.secondary!, large: true),
                    ],
                  ),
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
                    tone: SabiTone.neutral,
                    message: kMarketplaceShortWarning,
                  ),
                  SizedBox(height: 16.h),
                  Text('Description', style: AppText.title),
                  SizedBox(height: 8.h),
                  ExpandableListingDescription(markdown: l.content),
                  SizedBox(height: 16.h),
                  Text('Seller', style: AppText.title),
                  SizedBox(height: 8.h),
                  SellerCard(pubkey: l.pubkey),
                  SizedBox(height: 16.h),
                  if (isOwner) ..._ownerActions(l) else ..._buyerActions(l),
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
      color: AppColors.surfaceCard,
      padding: EdgeInsets.all(16.w),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Chat with the seller', style: AppText.title),
          SizedBox(height: 10.h),
          Wrap(
            spacing: 8.w,
            runSpacing: 8.h,
            children: [
              for (final (label, text) in kQuickReplies)
                SabiFilterPill(
                  key: ValueKey('quick_reply_$label'),
                  label: label,
                  selected: false,
                  onTap: () => _quickReply(text),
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
          SizedBox(height: 12.h),
          SabiPrimaryButton(
            key: const ValueKey('start_chat'),
            label: 'Message seller',
            icon: Iconsax.message,
            loading: _startingChat,
            onPressed: () => _startChat(l),
          ),
          SizedBox(height: 10.h),
          SabiSecondaryButton(
            key: const ValueKey('pay_seller'),
            label: 'Pay / Zap seller',
            icon: Iconsax.flash_1,
            onPressed: l.isActive ? () => showPaySellerSheet(context, l) : null,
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
  ];

  List<Widget> _ownerActions(MarketplaceListing l) => [
    SabiPrimaryButton(
      label: 'Edit',
      icon: Iconsax.edit,
      onPressed: _busy ? null : _edit,
    ),
    SizedBox(height: 10.h),
    if (l.isActive) ...[
      SabiSecondaryButton(
        label: 'Mark sold',
        icon: Iconsax.tick_circle,
        loading: _busy,
        onPressed: _markSold,
      ),
      SizedBox(height: 10.h),
    ],
    TextButton.icon(
      onPressed: _busy ? null : _delete,
      icon: Icon(Iconsax.trash, size: 16.sp, color: AppColors.statusDanger),
      label: Text(
        'Delete listing',
        style: AppText.label.copyWith(color: AppColors.statusDanger),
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
      ),
      for (final t in l.extraTags) _AttrChip(label: '#$t', small: true),
    ];
    return Wrap(spacing: 6.w, runSpacing: 6.h, children: chips);
  }
}

/// Dark tag pill.
class _AttrChip extends StatelessWidget {
  const _AttrChip({required this.label, this.icon, this.small = false});

  final String label;
  final IconData? icon;
  final bool small;

  @override
  Widget build(BuildContext context) {
    final fg = small ? AppColors.textSecondary : AppColors.textPrimary;
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: small ? 10.w : 12.w,
        vertical: small ? 5.h : 7.h,
      ),
      decoration: const ShapeDecoration(
        color: AppColors.surfaceElevated,
        shape: StadiumBorder(),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 13.sp, color: fg),
            SizedBox(width: 5.w),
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

/// Row in the listing "..." sheet.
class _MenuRow extends StatelessWidget {
  const _MenuRow({
    super.key,
    required this.icon,
    required this.label,
    required this.subtitle,
    required this.onTap,
    this.danger = false,
  });

  final IconData icon;
  final String label;
  final String subtitle;
  final VoidCallback onTap;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final fg = danger ? AppColors.statusDanger : AppColors.textPrimary;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(AppRadius.nested),
        onTap: onTap,
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: 8.w, vertical: 12.h),
          child: Row(
            children: [
              Container(
                width: 40.w,
                height: 40.w,
                decoration: const BoxDecoration(
                  color: AppColors.surfaceElevated,
                  shape: BoxShape.circle,
                ),
                child: Icon(icon, size: 18.sp, color: fg),
              ),
              SizedBox(width: 12.w),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(label, style: AppText.title.copyWith(color: fg)),
                    SizedBox(height: 2.h),
                    Text(subtitle, style: AppText.caption),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Listing description, clipped to a few lines with a "Read more" pill
/// when it is long.
class ExpandableListingDescription extends StatefulWidget {
  const ExpandableListingDescription({super.key, required this.markdown});

  final String markdown;

  /// Descriptions longer than this (characters or lines) start collapsed.
  static const int collapseChars = 280;
  static const int collapseLines = 6;

  @override
  State<ExpandableListingDescription> createState() =>
      _ExpandableListingDescriptionState();
}

class _ExpandableListingDescriptionState
    extends State<ExpandableListingDescription> {
  bool _expanded = false;

  bool get _long =>
      widget.markdown.length > ExpandableListingDescription.collapseChars ||
      '\n'.allMatches(widget.markdown).length >=
          ExpandableListingDescription.collapseLines;

  @override
  Widget build(BuildContext context) {
    final body = ListingDescription(markdown: widget.markdown);
    if (!_long) return body;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        AnimatedSize(
          duration: const Duration(milliseconds: 200),
          alignment: Alignment.topCenter,
          child:
              _expanded
                  ? body
                  : ConstrainedBox(
                    key: const ValueKey('description_collapsed'),
                    constraints: BoxConstraints(maxHeight: 132.h),
                    child: ShaderMask(
                      shaderCallback:
                          (rect) => const LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [
                              Colors.white,
                              Colors.white,
                              Colors.transparent,
                            ],
                            stops: [0, 0.7, 1],
                          ).createShader(rect),
                      blendMode: BlendMode.dstIn,
                      child: SingleChildScrollView(
                        physics: const NeverScrollableScrollPhysics(),
                        child: body,
                      ),
                    ),
                  ),
        ),
        SizedBox(height: 8.h),
        SabiFilterPill(
          key: const ValueKey('description_toggle'),
          label: _expanded ? 'Show less' : 'Read more',
          selected: false,
          onTap: () => setState(() => _expanded = !_expanded),
        ),
      ],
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
      borderRadius: BorderRadius.circular(AppRadius.card),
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
                    if (images.length > 1)
                      Positioned(
                        left: 0,
                        right: 0,
                        bottom: 12.h,
                        child: Row(
                          key: const ValueKey('photo_dots'),
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            for (var i = 0; i < images.length; i++)
                              AnimatedContainer(
                                duration: const Duration(milliseconds: 180),
                                margin: EdgeInsets.symmetric(horizontal: 3.w),
                                width: i == _page ? 18.w : 6.w,
                                height: 6.w,
                                decoration: ShapeDecoration(
                                  color:
                                      i == _page
                                          ? Colors.white
                                          : Colors.white.withValues(
                                            alpha: 0.45,
                                          ),
                                  shape: const StadiumBorder(),
                                ),
                              ),
                          ],
                        ),
                      ),
                    Positioned(
                      right: 10.w,
                      top: 10.h,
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
