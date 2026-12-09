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

/// One row in the browse list: photo, title, price (Naira + sats),
/// location and seller name.
class ListingCard extends ConsumerWidget {
  const ListingCard({
    super.key,
    required this.listing,
    this.onTap,
    this.showSeller = true,
  });

  final MarketplaceListing listing;
  final VoidCallback? onTap;
  final bool showSeller;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final rate = ref.watch(btcToNgnRateProvider).valueOrNull;
    final price = formatListingPrice(listing.price, rate);
    final sold = !listing.isActive;

    return SabiCard(
      padding: EdgeInsets.all(10.w),
      onTap: onTap,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(AppRadius.sm),
            child: SizedBox(
              width: 84.w,
              height: 84.w,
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
                  children: [
                    Expanded(
                      child: Text(
                        listing.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: AppText.title,
                      ),
                    ),
                    if (sold) ...[
                      SizedBox(width: 6.w),
                      const SabiBadge(label: 'Sold', tone: SabiTone.red),
                    ],
                  ],
                ),
                SizedBox(height: 4.h),
                Text(
                  price.primary,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: AppColors.primary,
                    fontSize: 15.sp,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                if (price.secondary != null)
                  Text(
                    price.secondary!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppText.caption,
                  ),
                SizedBox(height: 4.h),
                _MetaLine(
                  icon: Iconsax.location,
                  text:
                      listing.location.isEmpty
                          ? 'No location'
                          : listing.location,
                ),
                if (showSeller) _SellerLine(pubkey: listing.pubkey),
              ],
            ),
          ),
        ],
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
          Icon(icon, size: 12.sp, color: AppColors.textTertiary),
          SizedBox(width: 4.w),
          Expanded(
            child: Text(
              text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppText.caption,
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
