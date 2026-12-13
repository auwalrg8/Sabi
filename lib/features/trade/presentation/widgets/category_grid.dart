import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:iconsax/iconsax.dart';
import 'package:sabi_wallet/core/constants/colors.dart';
import 'package:sabi_wallet/core/theme/app_theme.dart';
import 'package:sabi_wallet/core/widgets/sabi/sabi.dart';
import 'package:sabi_wallet/features/trade/domain/marketplace_listing.dart';
import 'package:sabi_wallet/features/trade/presentation/marketplace_format.dart';

/// Monochrome icon per Sabi category (category sheet, form picker, chips).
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

/// Categories with their own pill in the Browse row, in order, with short
/// labels; every other category is under "More".
const List<(String, String)> kQuickCategories = [
  (MarketplaceCategory.phones, 'Phones'),
  (MarketplaceCategory.electronics, 'Electronics'),
  (MarketplaceCategory.fashion, 'Fashion'),
  (MarketplaceCategory.home, 'Home'),
  (MarketplaceCategory.services, 'Services'),
];

/// One horizontal row of category pills: All, the [kQuickCategories] and
/// More (which opens [showCategorySheet] with every category). A selected
/// category that has no pill of its own is shown, selected, after All.
/// [onSelect] gets null for All.
class CategoryPillRow extends StatelessWidget {
  const CategoryPillRow({
    super.key,
    required this.selected,
    required this.onSelect,
    this.padding,
  });

  final String? selected;
  final ValueChanged<String?> onSelect;
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) {
    final current =
        selected == null
            ? null
            : MarketplaceCategory.canonical(selected!) ?? selected;
    final quick = {for (final (c, _) in kQuickCategories) c};
    return SabiPillRow(
      key: const ValueKey('marketplace_categories'),
      padding: padding,
      children: [
        SabiFilterPill(
          key: const ValueKey('category_pill_all'),
          label: 'All',
          selected: current == null,
          onTap: () => onSelect(null),
        ),
        if (current != null && !quick.contains(current))
          SabiFilterPill(
            key: ValueKey('category_pill_$current'),
            label: categoryLabel(current),
            selected: true,
            onTap: () => onSelect(null),
          ),
        for (final (c, label) in kQuickCategories)
          SabiFilterPill(
            key: ValueKey('category_pill_$c'),
            label: label,
            selected: current == c,
            onTap: () => onSelect(current == c ? null : c),
          ),
        SabiFilterPill(
          key: const ValueKey('category_pill_more'),
          label: 'More',
          selected: false,
          trailing: Icon(
            Iconsax.arrow_down_1,
            size: 14.sp,
            color: AppColors.textSecondary,
          ),
          onTap: () async {
            final picked = await showCategorySheet(context, selected: current);
            if (picked != null) onSelect(picked);
          },
        ),
      ],
    );
  }
}

/// Bottom sheet listing every category. Returns the tapped one, or null
/// when dismissed.
Future<String?> showCategorySheet(
  BuildContext context, {
  String? selected,
  String title = 'All categories',
}) {
  return showSabiBottomSheet<String>(
    context: context,
    scrollable: true,
    builder:
        (ctx) => Column(
          key: const ValueKey('category_sheet'),
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: AppText.h2),
            SizedBox(height: 12.h),
            for (final c in MarketplaceCategory.all)
              _CategorySheetRow(
                key: ValueKey('category_option_$c'),
                category: c,
                selected: c == selected,
                onTap: () => Navigator.pop(ctx, c),
              ),
          ],
        ),
  );
}

class _CategorySheetRow extends StatelessWidget {
  const _CategorySheetRow({
    super.key,
    required this.category,
    required this.selected,
    required this.onTap,
  });

  final String category;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: selected,
      label: categoryLabel(category),
      excludeSemantics: true,
      child: Material(
        color: selected ? AppColors.surfaceElevated : Colors.transparent,
        borderRadius: BorderRadius.circular(AppRadius.nested),
        child: InkWell(
          borderRadius: BorderRadius.circular(AppRadius.nested),
          onTap: onTap,
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: 12.w, vertical: 12.h),
            child: Row(
              children: [
                Icon(
                  categoryIcon(category),
                  size: 20.sp,
                  color: AppColors.textPrimary,
                ),
                SizedBox(width: 14.w),
                Expanded(
                  child: Text(categoryLabel(category), style: AppText.title),
                ),
                if (selected)
                  Icon(
                    Icons.check_rounded,
                    size: 20.sp,
                    color: AppColors.textPrimary,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
