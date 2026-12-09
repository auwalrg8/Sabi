import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:iconsax/iconsax.dart';
import 'package:sabi_wallet/core/constants/colors.dart';
import 'package:sabi_wallet/core/theme/app_theme.dart';
import 'package:sabi_wallet/core/widgets/sabi/sabi.dart';
import 'package:sabi_wallet/features/trade/presentation/marketplace_format.dart';
import 'package:sabi_wallet/features/trade/presentation/providers/marketplace_providers.dart';
import 'package:sabi_wallet/services/nostr/nostr_profile_service.dart';

/// Seller avatar, name, NIP-05 (as published, not verified here) and short
/// npub with a copy button.
class SellerCard extends ConsumerWidget {
  const SellerCard({super.key, required this.pubkey});

  final String pubkey;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(sellerProfileProvider(pubkey));
    final profile = async.valueOrNull;
    final npubShort = shortNpub(pubkey);
    final name = profile?.displayNameOrFallback ?? npubShort;
    final picture = profile?.picture;
    final nip05 = profile?.nip05;

    return SabiCard(
      padding: EdgeInsets.all(14.w),
      child: Row(
        children: [
          ClipOval(
            child: SizedBox(
              width: 44.w,
              height: 44.w,
              child:
                  picture == null || picture.isEmpty
                      ? SabiInitialAvatar(name: name, size: 44.w)
                      : CachedNetworkImage(
                        imageUrl: picture,
                        fit: BoxFit.cover,
                        placeholder:
                            (_, __) => SabiInitialAvatar(name: name, size: 44.w),
                        errorWidget:
                            (_, __, ___) =>
                                SabiInitialAvatar(name: name, size: 44.w),
                      ),
            ),
          ),
          SizedBox(width: 12.w),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppText.title,
                ),
                if (nip05 != null && nip05.isNotEmpty)
                  Text(
                    nip05,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppText.caption,
                  ),
                Text(
                  npubShort,
                  maxLines: 1,
                  style: AppText.caption.copyWith(fontFamily: 'monospace'),
                ),
                if (async.isLoading)
                  Text('Loading profile…', style: AppText.caption),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Copy seller npub',
            onPressed:
                () => sabiCopy(
                  context,
                  NostrProfileService.hexToNpub(pubkey) ?? pubkey,
                  'Seller npub',
                ),
            icon: Icon(Iconsax.copy, color: AppColors.primary, size: 18.sp),
          ),
        ],
      ),
    );
  }
}
