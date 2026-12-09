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

import 'create_edit_listing_screen.dart';
import 'listing_detail_screen.dart';

/// The user's own listings (active and sold), fetched by their pubkey.
class MyListingsScreen extends ConsumerWidget {
  const MyListingsScreen({super.key});

  Future<void> _create(BuildContext context, WidgetRef ref) async {
    final published = await Navigator.of(context).push<MarketplaceListing>(
      MaterialPageRoute(builder: (_) => const CreateEditListingScreen()),
    );
    if (published != null) {
      ref.invalidate(myListingsProvider);
      ref.read(marketplaceBrowseProvider.notifier).refresh();
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(myListingsProvider);

    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        child: Column(
          children: [
            SabiTopBar(
              title: 'My listings',
              trailing: SabiHeaderButton(
                icon: Iconsax.add,
                tooltip: 'New listing',
                onTap: () => _create(context, ref),
              ),
            ),
            Expanded(
              child: RefreshIndicator(
                color: AppColors.primary,
                backgroundColor: AppColors.surface,
                onRefresh: () => ref.refresh(myListingsProvider.future),
                child: async.when(
                  loading:
                      () => const Center(
                        child: CircularProgressIndicator(
                          color: AppColors.primary,
                        ),
                      ),
                  error:
                      (e, _) => ListView(
                        physics: const AlwaysScrollableScrollPhysics(),
                        padding: EdgeInsets.all(20.w),
                        children: const [
                          SabiNotice(
                            icon: Iconsax.wifi_square,
                            tone: SabiTone.yellow,
                            message:
                                'Could not reach the relays. Pull down to try '
                                'again.',
                          ),
                        ],
                      ),
                  data:
                      (listings) =>
                          listings.isEmpty
                              ? ListView(
                                physics: const AlwaysScrollableScrollPhysics(),
                                padding: EdgeInsets.fromLTRB(
                                  20.w,
                                  60.h,
                                  20.w,
                                  20.h,
                                ),
                                children: [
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
                                    onPressed: () => _create(context, ref),
                                  ),
                                ],
                              )
                              : ListView.separated(
                                physics: const AlwaysScrollableScrollPhysics(),
                                padding: EdgeInsets.fromLTRB(
                                  20.w,
                                  8.h,
                                  20.w,
                                  32.h,
                                ),
                                itemCount: listings.length,
                                separatorBuilder:
                                    (_, __) => SizedBox(height: 10.h),
                                itemBuilder:
                                    (_, i) => ListingCard(
                                      listing: listings[i],
                                      showSeller: false,
                                      onTap:
                                          () => Navigator.of(context).push(
                                            MaterialPageRoute(
                                              builder:
                                                  (_) => ListingDetailScreen(
                                                    listing: listings[i],
                                                  ),
                                            ),
                                          ),
                                    ),
                              ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
