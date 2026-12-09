import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:iconsax/iconsax.dart';
import 'package:sabi_wallet/core/constants/colors.dart';
import 'package:sabi_wallet/core/theme/app_theme.dart';
import 'package:sabi_wallet/core/widgets/sabi/sabi.dart';
import 'package:sabi_wallet/features/trade/domain/marketplace_listing.dart';
import 'package:sabi_wallet/features/trade/presentation/marketplace_format.dart';
import 'package:sabi_wallet/features/trade/presentation/providers/marketplace_providers.dart';
import 'package:sabi_wallet/features/trade/presentation/widgets/identity_gate.dart';
import 'package:sabi_wallet/features/trade/presentation/widgets/listing_card.dart';
import 'package:sabi_wallet/features/trade/presentation/widgets/marketplace_disclaimer.dart';
import 'package:skeletonizer/skeletonizer.dart';

import 'create_edit_listing_screen.dart';
import 'listing_detail_screen.dart';
import 'my_listings_screen.dart';

/// Trade tab: browse NIP-99 listings from the marketplace relays.
class MarketplaceScreen extends ConsumerStatefulWidget {
  const MarketplaceScreen({super.key});

  @override
  ConsumerState<MarketplaceScreen> createState() => _MarketplaceScreenState();
}

class _MarketplaceScreenState extends ConsumerState<MarketplaceScreen> {
  final _search = TextEditingController();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _maybeShowDisclaimer());
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _maybeShowDisclaimer() async {
    final prefs = ref.read(marketplacePrefsProvider);
    if (await prefs.disclaimerAccepted()) return;
    if (!mounted) return;
    if (await showMarketplaceDisclaimer(context)) {
      await prefs.acceptDisclaimer();
    }
  }

  Future<void> _openListing(MarketplaceListing listing) async {
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => ListingDetailScreen(listing: listing)),
    );
  }

  Future<void> _sell() async {
    final identity = await ensureSigningIdentity(context, ref);
    if (identity == null || !mounted) return;
    final published = await Navigator.of(context).push<MarketplaceListing>(
      MaterialPageRoute(builder: (_) => const CreateEditListingScreen()),
    );
    if (published != null) {
      ref.read(marketplaceBrowseProvider.notifier).refresh();
      ref.invalidate(myListingsProvider);
    }
  }

  Future<void> _myListings() async {
    final identity = await ensureSigningIdentity(context, ref);
    if (identity == null || !mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => const MyListingsScreen()),
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(marketplaceBrowseProvider);
    final notifier = ref.read(marketplaceBrowseProvider.notifier);

    return Scaffold(
      backgroundColor: AppColors.background,
      floatingActionButton: FloatingActionButton.extended(
        heroTag: 'marketplace_sell',
        onPressed: _sell,
        backgroundColor: AppColors.primary,
        foregroundColor: AppColors.onPrimary,
        icon: const Icon(Iconsax.add),
        label: const Text(
          'Sell',
          style: TextStyle(fontWeight: FontWeight.w700),
        ),
      ),
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(20.w, 12.h, 20.w, 0),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Marketplace', style: AppText.h1),
                        SizedBox(height: 2.h),
                        Text(
                          'Buy and sell with people on Nostr',
                          style: AppText.label,
                        ),
                      ],
                    ),
                  ),
                  SabiHeaderButton(
                    icon: Iconsax.info_circle,
                    tooltip: 'Safety',
                    onTap: () => showMarketplaceDisclaimer(context),
                  ),
                  SizedBox(width: 8.w),
                  SabiHeaderButton(
                    icon: Iconsax.shop,
                    tooltip: 'My listings',
                    onTap: _myListings,
                  ),
                ],
              ),
            ),
            Padding(
              padding: EdgeInsets.fromLTRB(20.w, 14.h, 20.w, 10.h),
              child: SabiTextField(
                controller: _search,
                hint: 'Search listings',
                icon: Iconsax.search_normal,
                textInputAction: TextInputAction.search,
                onChanged: notifier.setSearch,
              ),
            ),
            SizedBox(
              height: 38.h,
              child: ListView(
                key: const ValueKey('marketplace_categories'),
                scrollDirection: Axis.horizontal,
                padding: EdgeInsets.symmetric(horizontal: 20.w),
                children: [
                  _CategoryChip(
                    label: 'All',
                    selected: state.category == null,
                    onTap: () => notifier.setCategory(null),
                  ),
                  for (final c in MarketplaceCategory.all)
                    _CategoryChip(
                      label: categoryLabel(c),
                      selected: state.category == c,
                      onTap: () => notifier.setCategory(c),
                    ),
                ],
              ),
            ),
            SizedBox(height: 8.h),
            Expanded(
              child: RefreshIndicator(
                color: AppColors.primary,
                backgroundColor: AppColors.surface,
                onRefresh: notifier.refresh,
                child: _ListingsBody(state: state, onOpen: _openListing),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CategoryChip extends StatelessWidget {
  const _CategoryChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(right: 8.w),
      child: Material(
        color: selected ? AppColors.primary : AppColors.surface,
        shape: StadiumBorder(
          side: BorderSide(
            color: selected ? AppColors.primary : AppColors.lineStrong,
          ),
        ),
        child: InkWell(
          customBorder: const StadiumBorder(),
          onTap: onTap,
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: 14.w),
            child: Center(
              child: Text(
                label,
                style: TextStyle(
                  color: selected ? AppColors.onPrimary : AppColors.textPrimary,
                  fontSize: 13.sp,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ListingsBody extends StatelessWidget {
  const _ListingsBody({required this.state, required this.onOpen});

  final MarketplaceBrowseState state;
  final ValueChanged<MarketplaceListing> onOpen;

  @override
  Widget build(BuildContext context) {
    final padding = EdgeInsets.fromLTRB(20.w, 4.h, 20.w, 100.h);

    // First load with nothing cached: skeleton cards.
    if (state.loading && state.listings.isEmpty) {
      return Skeletonizer(
        child: ListView.separated(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: padding,
          itemCount: 5,
          separatorBuilder: (_, __) => SizedBox(height: 10.h),
          itemBuilder: (_, i) => const _SkeletonCard(),
        ),
      );
    }

    final banner = <Widget>[
      if (state.offline || state.error != null)
        Padding(
          padding: EdgeInsets.only(bottom: 10.h),
          child: SabiNotice(
            icon: Iconsax.wifi_square,
            tone: SabiTone.yellow,
            message:
                state.listings.isEmpty
                    ? (state.error ??
                        'You are offline and there are no saved listings yet. '
                            'Pull down to try again.')
                    : 'Could not reach the relays. Showing saved listings; '
                        'pull down to refresh.',
          ),
        ),
    ];

    if (state.listings.isEmpty) {
      return ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: padding,
        children: [
          ...banner,
          if (!state.offline && state.error == null) const _EmptyState(),
        ],
      );
    }

    return ListView.separated(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: padding,
      itemCount: state.listings.length + banner.length,
      separatorBuilder: (_, __) => SizedBox(height: 10.h),
      itemBuilder: (_, i) {
        if (i < banner.length) return banner[i];
        final listing = state.listings[i - banner.length];
        return ListingCard(
          key: ValueKey(listing.dedupeKey),
          listing: listing,
          onTap: () => onOpen(listing),
        );
      },
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState();

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(top: 60.h),
      child: Column(
        children: [
          const SabiToneIcon(icon: Iconsax.shop, tone: SabiTone.neutral),
          SizedBox(height: 14.h),
          Text('No listings found', style: AppText.title),
          SizedBox(height: 6.h),
          Text(
            'Try another category or search, or be the first to sell '
            'something.',
            textAlign: TextAlign.center,
            style: AppText.body,
          ),
        ],
      ),
    );
  }
}

class _SkeletonCard extends StatelessWidget {
  const _SkeletonCard();

  @override
  Widget build(BuildContext context) {
    return SabiCard(
      padding: EdgeInsets.all(10.w),
      child: Row(
        children: [
          Bone.square(size: 84.w),
          SizedBox(width: 12.w),
          const Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Listing title placeholder'),
                Text('₦00,000'),
                Text('Location, Nigeria'),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
