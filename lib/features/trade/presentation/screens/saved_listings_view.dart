import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:iconsax/iconsax.dart';
import 'package:sabi_wallet/core/constants/colors.dart';
import 'package:sabi_wallet/core/theme/app_theme.dart';
import 'package:sabi_wallet/core/widgets/sabi/sabi.dart';
import 'package:sabi_wallet/features/trade/presentation/providers/marketplace_providers.dart';
import 'package:sabi_wallet/features/trade/presentation/widgets/listing_card.dart';

import 'listing_detail_screen.dart';

/// Listings the user bookmarked on this device (Hive). Resolved from the
/// listing cache first, then the relays; bookmarks that cannot be found
/// are shown as unavailable with a remove button.
class SavedListingsView extends ConsumerWidget {
  const SavedListingsView({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final keys = ref.watch(savedListingsProvider);
    final padding = EdgeInsets.fromLTRB(20.w, 8.h, 20.w, 32.h);

    if (keys.isEmpty) {
      return ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: EdgeInsets.fromLTRB(20.w, 60.h, 20.w, 20.h),
        children: [
          const Center(
            child: SabiToneIcon(icon: Iconsax.heart, tone: SabiTone.neutral),
          ),
          SizedBox(height: 14.h),
          Text(
            'No saved listings yet',
            textAlign: TextAlign.center,
            style: AppText.title,
          ),
          SizedBox(height: 6.h),
          Text(
            'Tap the heart on a listing to keep it here. Saved listings stay '
            'on this phone only.',
            textAlign: TextAlign.center,
            style: AppText.body,
          ),
        ],
      );
    }

    final async = ref.watch(savedListingEntriesProvider);
    return RefreshIndicator(
      color: AppColors.primary,
      backgroundColor: AppColors.surface,
      onRefresh: () => ref.refresh(savedListingEntriesProvider.future),
      child: async.when(
        loading:
            () => const Center(
              child: CircularProgressIndicator(color: AppColors.primary),
            ),
        error:
            (e, _) => ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: padding,
              children: const [
                SabiNotice(
                  icon: Iconsax.wifi_square,
                  tone: SabiTone.yellow,
                  message:
                      'Could not load saved listings. Pull down to try again.',
                ),
              ],
            ),
        data:
            (entries) => ListView.separated(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: padding,
              itemCount: entries.length,
              separatorBuilder: (_, __) => SizedBox(height: 10.h),
              itemBuilder: (_, i) {
                final e = entries[i];
                final listing = e.listing;
                if (listing == null) {
                  return _UnavailableRow(
                    key: ValueKey('saved_missing_${e.key}'),
                    onRemove:
                        () => ref
                            .read(savedListingsProvider.notifier)
                            .remove(e.key),
                  );
                }
                return ListingCard(
                  key: ValueKey('saved_${e.key}'),
                  listing: listing,
                  onTap:
                      () => Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => ListingDetailScreen(listing: listing),
                        ),
                      ),
                );
              },
            ),
      ),
    );
  }
}

class _UnavailableRow extends StatelessWidget {
  const _UnavailableRow({super.key, required this.onRemove});

  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    return SabiCard(
      padding: EdgeInsets.all(14.w),
      child: Row(
        children: [
          const SabiToneIcon(icon: Iconsax.box, tone: SabiTone.neutral),
          SizedBox(width: 12.w),
          Expanded(
            child: Text(
              'This listing is no longer available or could not be loaded '
              'right now.',
              style: AppText.label,
            ),
          ),
          TextButton(onPressed: onRemove, child: const Text('Remove')),
        ],
      ),
    );
  }
}
