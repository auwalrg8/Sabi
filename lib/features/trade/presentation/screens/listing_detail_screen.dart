import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:iconsax/iconsax.dart';
import 'package:sabi_wallet/core/constants/colors.dart';
import 'package:sabi_wallet/core/services/logger_service.dart';
import 'package:sabi_wallet/core/theme/app_theme.dart';
import 'package:sabi_wallet/core/widgets/sabi/sabi.dart';
import 'package:sabi_wallet/features/trade/data/marketplace_service.dart';
import 'package:sabi_wallet/features/trade/domain/marketplace_listing.dart';
import 'package:sabi_wallet/features/trade/presentation/marketplace_format.dart';
import 'package:sabi_wallet/features/trade/presentation/providers/marketplace_providers.dart';
import 'package:sabi_wallet/features/trade/presentation/widgets/contact_seller_sheet.dart';
import 'package:sabi_wallet/features/trade/presentation/widgets/listing_description.dart';
import 'package:sabi_wallet/features/trade/presentation/widgets/listing_image.dart';
import 'package:sabi_wallet/features/trade/presentation/widgets/marketplace_disclaimer.dart';
import 'package:sabi_wallet/features/trade/presentation/widgets/pay_seller_sheet.dart';
import 'package:sabi_wallet/features/trade/presentation/widgets/seller_card.dart';
import 'package:sabi_wallet/features/wallet/presentation/providers/rate_provider.dart';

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
  bool _busy = false;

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
  Widget build(BuildContext context) {
    final l = _listing;
    final rate = ref.watch(btcToNgnRateProvider).valueOrNull;
    final price = formatListingPrice(l.price, rate);
    final myPubkey = ref.watch(marketplaceIdentityProvider).valueOrNull?.pubkey;
    final isOwner = myPubkey != null && myPubkey == l.pubkey;

    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        child: Column(
          children: [
            SabiTopBar(title: 'Listing'),
            Expanded(
              child: ListView(
                padding: EdgeInsets.fromLTRB(20.w, 4.h, 20.w, 32.h),
                children: [
                  _Carousel(images: l.images),
                  SizedBox(height: 16.h),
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
                    style: AppText.display(26.sp, color: AppColors.primary),
                  ),
                  if (price.secondary != null) ...[
                    SizedBox(height: 2.h),
                    Text(price.secondary!, style: AppText.label),
                  ],
                  SizedBox(height: 14.h),
                  const SabiNotice(
                    icon: Iconsax.shield_tick,
                    tone: SabiTone.yellow,
                    message: kMarketplaceShortWarning,
                  ),
                  SizedBox(height: 14.h),
                  SabiDetailsCard(
                    rows: [
                      SabiDetail(
                        'Location',
                        l.location.isEmpty ? 'Not given' : l.location,
                      ),
                      SabiDetail('Category', categoryLabel(l.primaryCategory)),
                      SabiDetail(
                        'Posted',
                        formatPostedDate(l.publishedAt ?? l.createdAt),
                      ),
                      if (l.expiration != null)
                        SabiDetail('Expires', formatDay(l.expiration!)),
                    ],
                  ),
                  SizedBox(height: 16.h),
                  Text('Description', style: AppText.title),
                  SizedBox(height: 8.h),
                  ListingDescription(markdown: l.content),
                  SizedBox(height: 16.h),
                  Text('Seller', style: AppText.title),
                  SizedBox(height: 8.h),
                  SellerCard(pubkey: l.pubkey),
                  SizedBox(height: 20.h),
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
    SabiButton(
      label: 'Contact seller',
      icon: Iconsax.message,
      onPressed: () => showContactSellerSheet(context, l),
    ),
    SizedBox(height: 10.h),
    SabiButton(
      label: 'Pay with Lightning / Zap',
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

class _Carousel extends StatefulWidget {
  const _Carousel({required this.images});

  final List<String> images;

  @override
  State<_Carousel> createState() => _CarouselState();
}

class _CarouselState extends State<_Carousel> {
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
                          (_, i) => ListingImage(
                            url: images[i],
                            iconSize: 40.sp,
                          ),
                    ),
                    if (images.length > 1)
                      Positioned(
                        bottom: 10.h,
                        left: 0,
                        right: 0,
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            for (var i = 0; i < images.length; i++)
                              Container(
                                width: i == _page ? 16.w : 6.w,
                                height: 6.w,
                                margin: EdgeInsets.symmetric(horizontal: 3.w),
                                decoration: BoxDecoration(
                                  color:
                                      i == _page
                                          ? AppColors.primary
                                          : Colors.white.withValues(
                                            alpha: 0.5,
                                          ),
                                  borderRadius: BorderRadius.circular(3.w),
                                ),
                              ),
                          ],
                        ),
                      ),
                  ],
                ),
      ),
    );
  }
}
