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
import 'package:sabi_wallet/features/wallet/presentation/providers/rate_provider.dart';

import 'listing_image.dart';
import 'save_listing_button.dart';

/// Price text colour on cards and the detail page.
const Color kListingPriceColor = AppColors.textPrimary;

/// "Used · 3 hours ago" (only the parts that exist).
String listingMetaLine(MarketplaceListing l, {DateTime? now}) => [
  if (l.condition != null) conditionLabel(l.condition!),
  formatRelativeTime(l.publishedAt ?? l.createdAt, now: now),
].where((s) => s.isNotEmpty).join(' · ');

/// List-layout row: photo, price (Naira + sats), title, location,
/// condition / age, optional seller name and a save button.
class ListingCard extends ConsumerWidget {
  const ListingCard({
    super.key,
    required this.listing,
    this.onTap,
    this.showSeller = true,
    this.showSave = true,
  });

  final MarketplaceListing listing;
  final VoidCallback? onTap;
  final bool showSeller;
  final bool showSave;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final rate = ref.watch(btcToNgnRateProvider).valueOrNull;
    final price = formatNairaFirst(listing.price, rate);
    final sold = !listing.isActive;
    final meta = listingMetaLine(listing);

    return SabiCard(
      padding: EdgeInsets.all(10.w),
      color: AppColors.surfaceCard,
      onTap: onTap,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(AppRadius.sm),
            child: SizedBox(
              width: 92.w,
              height: 92.w,
              child: ListingImage(
                url: listing.images.isEmpty ? null : listing.images.first,
              ),
            ),
          ),
          SizedBox(width: 12.w),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: _PriceBlock(price: price)),
                    if (sold) ...[
                      SizedBox(width: 6.w),
                      const SabiBadge(label: 'Sold', tone: SabiTone.red),
                    ],
                    if (showSave) SaveListingButton(listing: listing),
                  ],
                ),
                SizedBox(height: 2.h),
                Text(
                  listing.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: AppText.title,
                ),
                if (listing.location.isNotEmpty)
                  _MetaLine(icon: Iconsax.location, text: listing.location),
                if (meta.isNotEmpty) _MetaLine(icon: Iconsax.clock, text: meta),
                if (showSeller) _SellerLine(pubkey: listing.pubkey),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Grid-layout card (2 columns): photo on top, then price, title,
/// location and condition / age.
class ListingGridCard extends ConsumerWidget {
  const ListingGridCard({super.key, required this.listing, this.onTap});

  final MarketplaceListing listing;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final rate = ref.watch(btcToNgnRateProvider).valueOrNull;
    final price = formatNairaFirst(listing.price, rate);
    final meta = listingMetaLine(listing);
    const radius = BorderRadius.all(Radius.circular(AppRadius.tile));

    return SabiCard(
      padding: EdgeInsets.zero,
      radius: AppRadius.tile,
      color: AppColors.surfaceCard,
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: ClipRRect(
              borderRadius: BorderRadius.only(
                topLeft: radius.topLeft,
                topRight: radius.topRight,
              ),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  ListingImage(
                    url: listing.images.isEmpty ? null : listing.images.first,
                  ),
                  if (!listing.isActive)
                    Positioned(
                      left: 8.w,
                      top: 8.w,
                      child: const SabiBadge(
                        label: 'Sold',
                        tone: SabiTone.red,
                      ),
                    ),
                  Positioned(
                    right: 4.w,
                    top: 4.w,
                    child: SaveListingButton(listing: listing, onImage: true),
                  ),
                ],
              ),
            ),
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(12.w, 10.h, 12.w, 12.h),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  listing.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppText.label.copyWith(
                    color: AppColors.textPrimary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                SizedBox(height: 4.h),
                _PriceBlock(price: price, compact: true),
                if (listing.location.isNotEmpty)
                  _MetaLine(icon: Iconsax.location, text: listing.location),
                if (meta.isNotEmpty) _MetaLine(icon: Iconsax.clock, text: meta),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// White price with the sats amount in a small orange label.
class _PriceBlock extends StatelessWidget {
  const _PriceBlock({required this.price, this.compact = false});

  final PriceDisplay price;

  /// Grid cards: price and sats label on separate lines, smaller type.
  final bool compact;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          price.primary,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: kListingPriceColor,
            fontSize: compact ? 15.sp : 16.sp,
            fontWeight: FontWeight.w800,
          ),
        ),
        if (price.secondary != null) ...[
          SizedBox(height: 3.h),
          SatsLabel(price.secondary!),
        ],
      ],
    );
  }
}

/// Small orange label for a sats amount ("≈ 16,667 sats").
class SatsLabel extends StatelessWidget {
  const SatsLabel(this.text, {super.key, this.large = false});

  final String text;
  final bool large;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: large ? 10.w : 7.w,
        vertical: large ? 4.h : 2.h,
      ),
      decoration: ShapeDecoration(
        color: AppColors.accentOrange.withValues(alpha: 0.14),
        shape: const StadiumBorder(),
      ),
      child: Text(
        text,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          color: AppColors.accentOrange,
          fontSize: large ? 13.sp : 11.sp,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

class _MetaLine extends StatelessWidget {
  const _MetaLine({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(top: 2.h),
      child: Row(
        children: [
          Icon(icon, size: 12.sp, color: AppColors.textSecondary),
          SizedBox(width: 4.w),
          Expanded(
            child: Text(
              text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppText.caption.copyWith(color: AppColors.textSecondary),
            ),
          ),
        ],
      ),
    );
  }
}

class _SellerLine extends ConsumerWidget {
  const _SellerLine({required this.pubkey});

  final String pubkey;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final profile = ref.watch(sellerProfileProvider(pubkey)).valueOrNull;
    final name = profile?.displayNameOrFallback ?? shortNpub(pubkey);
    return _MetaLine(icon: Iconsax.user, text: name);
  }
}
