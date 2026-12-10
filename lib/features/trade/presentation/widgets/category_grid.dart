import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:iconsax/iconsax.dart';
import 'package:sabi_wallet/core/constants/colors.dart';
import 'package:sabi_wallet/core/theme/app_theme.dart';
import 'package:sabi_wallet/core/widgets/sabi/sabi.dart';
import 'package:sabi_wallet/features/trade/domain/marketplace_listing.dart';
import 'package:sabi_wallet/features/trade/presentation/marketplace_format.dart';

/// Icon per Sabi category (browse grid, form picker).
const Map<String, IconData> kCategoryIcons = {
  MarketplaceCategory.vehicles: Iconsax.car,
  MarketplaceCategory.housing: Iconsax.building_4,
  MarketplaceCategory.phones: Iconsax.mobile,
  MarketplaceCategory.electronics: Iconsax.monitor,
  MarketplaceCategory.home: Iconsax.lamp_charge,
  MarketplaceCategory.fashion: Iconsax.bag_2,
  MarketplaceCategory.beauty: Iconsax.magicpen,
  MarketplaceCategory.services: Iconsax.briefcase,
  MarketplaceCategory.repair: Iconsax.ruler,
  MarketplaceCategory.equipment: Iconsax.truck,
  MarketplaceCategory.leisure: Iconsax.game,
  MarketplaceCategory.kids: Iconsax.happyemoji,
  MarketplaceCategory.food: Iconsax.tree,
  MarketplaceCategory.pets: Iconsax.pet,
  MarketplaceCategory.jobs: Iconsax.brifecase_tick,
  MarketplaceCategory.seekingWork: Iconsax.user_search,
  MarketplaceCategory.business: Iconsax.buildings_2,
  MarketplaceCategory.digital: Iconsax.cpu,
  MarketplaceCategory.other: Iconsax.category,
};

IconData categoryIcon(String category) =>
    kCategoryIcons[MarketplaceCategory.canonical(category) ?? category] ??
    Iconsax.category;

/// Tone used for each tile icon, cycling through the app's accent tones so
/// the grid is easy to scan without adding new colours.
const List<SabiTone> _tileTones = [
  SabiTone.orange,
  SabiTone.green,
  SabiTone.purple,
  SabiTone.yellow,
];

/// 4-column grid: a "Latest" tile (newest first across all categories) and
/// one tile per Sabi category. [onSelect] gets null for Latest.
class CategoryGrid extends StatelessWidget {
  const CategoryGrid({super.key, required this.onSelect});

  final ValueChanged<String?> onSelect;

  @override
  Widget build(BuildContext context) {
    final tiles = <Widget>[
      CategoryTile(
        key: const ValueKey('category_tile_latest'),
        icon: Iconsax.clock,
        label: 'Latest',
        tone: SabiTone.orange,
        onTap: () => onSelect(null),
      ),
      for (var i = 0; i < MarketplaceCategory.all.length; i++)
        CategoryTile(
          key: ValueKey('category_tile_${MarketplaceCategory.all[i]}'),
          icon: categoryIcon(MarketplaceCategory.all[i]),
          label: categoryLabel(MarketplaceCategory.all[i]),
          tone: _tileTones[(i + 1) % _tileTones.length],
          onTap: () => onSelect(MarketplaceCategory.all[i]),
        ),
    ];
    return GridView.count(
      key: const ValueKey('marketplace_categories'),
      crossAxisCount: 4,
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      padding: EdgeInsets.zero,
      mainAxisSpacing: 8.h,
      crossAxisSpacing: 8.w,
      childAspectRatio: 0.82,
      children: tiles,
    );
  }
}

class CategoryTile extends StatelessWidget {
  const CategoryTile({
    super.key,
    required this.icon,
    required this.label,
    required this.tone,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final SabiTone tone;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: label,
      excludeSemantics: true,
      child: SabiCard(
        radius: AppRadius.md,
        padding: EdgeInsets.symmetric(horizontal: 4.w, vertical: 8.h),
        onTap: onTap,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: 40.w,
              height: 40.w,
              decoration: BoxDecoration(
                color: tone.soft,
                borderRadius: BorderRadius.circular(AppRadius.sm),
              ),
              child: Icon(icon, size: 22.sp, color: tone.color),
            ),
            SizedBox(height: 6.h),
            Flexible(
              child: Text(
                label,
                maxLines: 2,
                textAlign: TextAlign.center,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: AppColors.textPrimary,
                  fontSize: 10.5.sp,
                  height: 1.2,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
