import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:iconsax/iconsax.dart';
import 'package:sabi_wallet/core/constants/colors.dart';

/// Listing photo with a neutral placeholder while loading, on error, or when
/// the listing has no image.
class ListingImage extends StatelessWidget {
  const ListingImage({
    super.key,
    required this.url,
    this.fit = BoxFit.cover,
    this.iconSize,
  });

  final String? url;
  final BoxFit fit;
  final double? iconSize;

  @override
  Widget build(BuildContext context) {
    final placeholder = _Placeholder(iconSize: iconSize);
    final u = url;
    if (u == null || u.isEmpty) return placeholder;
    return CachedNetworkImage(
      imageUrl: u,
      fit: fit,
      placeholder: (_, __) => placeholder,
      errorWidget: (_, __, ___) => _Placeholder(iconSize: iconSize, broken: true),
    );
  }
}

class _Placeholder extends StatelessWidget {
  const _Placeholder({this.iconSize, this.broken = false});

  final double? iconSize;
  final bool broken;

  @override
  Widget build(BuildContext context) {
    return Container(
      color: AppColors.surfaceElevated,
      alignment: Alignment.center,
      child: Icon(
        broken ? Iconsax.gallery_slash : Iconsax.gallery,
        color: AppColors.textMuted,
        size: iconSize ?? 24.sp,
      ),
    );
  }
}
