import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:iconsax/iconsax.dart';
import 'package:sabi_wallet/core/constants/colors.dart';
import 'package:sabi_wallet/core/services/logger_service.dart';
import 'package:sabi_wallet/core/theme/app_theme.dart';
import 'package:sabi_wallet/features/trade/domain/listing_mention.dart';
import 'package:sabi_wallet/features/trade/domain/marketplace_listing.dart';
import 'package:sabi_wallet/features/trade/presentation/marketplace_format.dart';
import 'package:sabi_wallet/features/trade/presentation/providers/marketplace_providers.dart';
import 'package:sabi_wallet/features/trade/presentation/screens/listing_detail_screen.dart';

/// The listing a chat message points to, fetched once per session.
/// Null when it was deleted or no relay has it.
final chatListingProvider =
    FutureProvider.family<MarketplaceListing?, ListingMention>((
      ref,
      mention,
    ) async {
      try {
        return await ref
            .watch(marketplaceServiceProvider)
            .fetchListing(mention.pubkeyHex, mention.identifier);
      } catch (e) {
        LoggerService.warn('Chat listing preview fetch failed: ${e.runtimeType}');
        return null;
      }
    });

/// Compact card shown inside a chat bubble in place of a raw
/// `nostr:naddr1…` string: listing title and price, tap to open it.
class ChatListingPreviewCard extends ConsumerWidget {
  const ChatListingPreviewCard({
    super.key,
    required this.mention,
    this.fallbackTitle,
  });

  final ListingMention mention;

  /// Title known from the message itself (its `subject` tag), shown until
  /// (or instead of) the fetched listing.
  final String? fallbackTitle;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(chatListingProvider(mention));
    final listing = async.valueOrNull;
    final loading = async.isLoading;
    final known = fallbackTitle?.trim() ?? '';
    final title =
        listing?.title ?? (known.isNotEmpty ? known : 'Marketplace listing');
    final subtitle =
        listing != null
            ? formatListingPrice(listing.price, null).primary
            : loading
            ? 'Loading listing…'
            : 'Listing unavailable';

    return Semantics(
      button: true,
      label: 'Listing: $title',
      excludeSemantics: true,
      child: Material(
        color: AppColors.surfaceCard,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.nested),
          side: const BorderSide(color: AppColors.line),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: ValueKey('chat_listing_${mention.identifier}'),
          onTap: () => _open(context, listing, loading),
          child: Padding(
            padding: EdgeInsets.all(10.w),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 38.w,
                  height: 38.w,
                  decoration: BoxDecoration(
                    color: AppColors.surfaceElevated,
                    borderRadius: BorderRadius.circular(12.r),
                  ),
                  child: Icon(
                    Iconsax.shop,
                    size: 18.sp,
                    color: AppColors.textPrimary,
                  ),
                ),
                SizedBox(width: 10.w),
                Flexible(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: AppColors.textPrimary,
                          fontSize: 13.sp,
                          fontWeight: FontWeight.w600,
                          height: 1.3,
                        ),
                      ),
                      SizedBox(height: 2.h),
                      Text(
                        subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppText.caption,
                      ),
                    ],
                  ),
                ),
                SizedBox(width: 6.w),
                Icon(
                  Iconsax.arrow_right_3,
                  size: 16.sp,
                  color: AppColors.textSecondary,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _open(BuildContext context, MarketplaceListing? listing, bool loading) {
    HapticFeedback.selectionClick();
    if (listing != null) {
      Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => ListingDetailScreen(listing: listing)),
      );
      return;
    }
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            loading
                ? 'Still loading this listing…'
                : 'This listing is no longer available',
          ),
        ),
      );
  }
}
