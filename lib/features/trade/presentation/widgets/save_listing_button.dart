import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:iconsax/iconsax.dart';
import 'package:sabi_wallet/core/constants/colors.dart';
import 'package:sabi_wallet/features/trade/domain/marketplace_listing.dart';
import 'package:sabi_wallet/features/trade/presentation/providers/marketplace_providers.dart';

/// Heart toggle that adds / removes a listing from the local Saved list.
class SaveListingButton extends ConsumerWidget {
  const SaveListingButton({
    super.key,
    required this.listing,
    this.size,
    this.onImage = false,
  });

  final MarketplaceListing listing;
  final double? size;

  /// Draws a dark circle behind the icon so it reads on top of photos.
  final bool onImage;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final saved = ref.watch(savedListingsProvider).contains(listing.dedupeKey);
    final iconSize = size ?? 18.sp;
    final icon = Icon(
      saved ? Icons.favorite_rounded : Iconsax.heart,
      size: iconSize,
      color:
          saved
              ? AppColors.accentRed
              : (onImage ? Colors.white : AppColors.textSecondary),
    );
    return Tooltip(
      message: saved ? 'Remove from saved' : 'Save',
      child: Semantics(
        button: true,
        selected: saved,
        label: saved ? 'Remove from saved' : 'Save listing',
        child: InkResponse(
          key: ValueKey('save_${listing.dedupeKey}'),
          radius: iconSize + 6,
          onTap:
              () => ref.read(savedListingsProvider.notifier).toggle(listing),
          child: Container(
            padding: EdgeInsets.all(6.w),
            decoration:
                onImage
                    ? const BoxDecoration(
                      color: Colors.black45,
                      shape: BoxShape.circle,
                    )
                    : null,
            child: icon,
          ),
        ),
      ),
    );
  }
}
