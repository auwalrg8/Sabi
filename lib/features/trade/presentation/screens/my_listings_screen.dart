import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:iconsax/iconsax.dart';
import 'package:sabi_wallet/core/constants/colors.dart';
import 'package:sabi_wallet/core/theme/app_theme.dart';
import 'package:sabi_wallet/core/widgets/sabi/sabi.dart';
import 'package:sabi_wallet/features/trade/domain/marketplace_listing.dart';
import 'package:sabi_wallet/features/trade/presentation/providers/marketplace_providers.dart';
import 'package:sabi_wallet/features/trade/presentation/widgets/listing_card.dart';
import 'package:sabi_wallet/features/trade/presentation/widgets/phone_contact.dart';

import 'listing_detail_screen.dart';

/// The user's own listings (active and sold), fetched by their pubkey.
/// Shown in the "My listings" section of the Trade tab.
class MyListingsView extends ConsumerWidget {
  const MyListingsView({super.key, required this.onCreate});

  /// Opens the create form (the parent refreshes lists afterwards).
  final VoidCallback onCreate;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(myListingsProvider);

    return RefreshIndicator(
      color: AppColors.primary,
      backgroundColor: AppColors.surface,
      onRefresh: () => ref.refresh(myListingsProvider.future),
      child: async.when(
        loading:
            () => const Center(
              child: CircularProgressIndicator(color: AppColors.primary),
            ),
        error:
            (e, _) => ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: EdgeInsets.all(20.w),
              children: const [
                SabiNotice(
                  icon: Iconsax.wifi_square,
                  tone: SabiTone.yellow,
                  message: 'Could not reach the relays. Pull down to try again.',
                ),
              ],
            ),
        data:
            (listings) =>
                listings.isEmpty
                    ? ListView(
                      physics: const AlwaysScrollableScrollPhysics(),
                      padding: EdgeInsets.fromLTRB(20.w, 8.h, 20.w, 20.h),
                      children: [
                        const PhoneSettingsTile(),
                        SizedBox(height: 52.h),
                        const Center(
                          child: SabiToneIcon(
                            icon: Iconsax.shop,
                            tone: SabiTone.neutral,
                          ),
                        ),
                        SizedBox(height: 14.h),
                        Text(
                          'No listings yet',
                          textAlign: TextAlign.center,
                          style: AppText.title,
                        ),
                        SizedBox(height: 18.h),
                        SabiButton(
                          label: 'Create a listing',
                          icon: Iconsax.add,
                          onPressed: onCreate,
                        ),
                      ],
                    )
                    : ListView.separated(
                      physics: const AlwaysScrollableScrollPhysics(),
                      padding: EdgeInsets.fromLTRB(20.w, 8.h, 20.w, 32.h),
                      // Row 0: the phone / WhatsApp setting.
                      itemCount: listings.length + 1,
                      separatorBuilder: (_, __) => SizedBox(height: 10.h),
                      itemBuilder:
                          (_, i) =>
                              i == 0
                                  ? const PhoneSettingsTile()
                                  : _card(context, listings[i - 1]),
                    ),
      ),
    );
  }

  Widget _card(BuildContext context, MarketplaceListing listing) => ListingCard(
    listing: listing,
    showSeller: false,
    showSave: false,
    onTap:
        () => Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => ListingDetailScreen(listing: listing),
          ),
        ),
  );
}
