import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:iconsax/iconsax.dart';
import 'package:sabi_wallet/core/constants/colors.dart';
import 'package:sabi_wallet/core/theme/app_theme.dart';
import 'package:sabi_wallet/core/widgets/sabi/sabi.dart';
import 'package:sabi_wallet/l10n/app_localizations.dart';
import 'airtime_screen.dart';
import 'cable_tv_screen.dart';
import 'data_screen.dart';
import 'utilities_screen.dart';
import 'vtu_order_history_screen.dart';

/// Bills: airtime, data, electricity and cable TV, paid in sats. Opened
/// from the Bills action on Home. Four uniform cards with monochrome icons
/// (provider logos appear only in each service's provider picker), Order
/// history as a pill at the top right, and upcoming services as one line.
class UtilitiesHubScreen extends StatelessWidget {
  const UtilitiesHubScreen({super.key});

  /// Services that are not available yet, shown as one subtle line.
  static const List<String> comingSoon = ['Water', 'Internet', 'Betting'];

  void _open(BuildContext context, Widget screen) {
    Navigator.push(context, MaterialPageRoute(builder: (_) => screen));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final services = <_Service>[
      _Service(
        'airtime',
        Iconsax.mobile,
        l10n.airtime,
        'MTN, Airtel, Glo, 9mobile',
        () => _open(context, const AirtimeScreen()),
      ),
      _Service(
        'data',
        Iconsax.wifi,
        'Data',
        'Bundles for every network',
        () => _open(context, const DataScreen()),
      ),
      _Service(
        'electricity',
        Iconsax.flash_1,
        'Electricity',
        'Prepaid & postpaid meters',
        () => _open(context, const UtilitiesScreen()),
      ),
      _Service(
        'cable',
        Iconsax.monitor,
        'Cable TV',
        'DStv, GOtv, Startimes',
        () => _open(context, const CableTvScreen()),
      ),
    ];

    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        child: Column(
          children: [
            SabiTopBar(
              title: '',
              trailing: SabiFilterPill(
                key: const ValueKey('order_history_pill'),
                label: 'Order history',
                icon: Iconsax.receipt_item,
                selected: false,
                onTap: () => _open(context, const VtuOrderHistoryScreen()),
              ),
            ),
            Expanded(
              child: ListView(
                key: const ValueKey('utilities_hub'),
                padding: EdgeInsets.fromLTRB(20.w, 4.h, 20.w, 32.h),
                children: [
                  Text(l10n.utilities, style: AppText.h1),
                  SizedBox(height: 6.h),
                  Text(
                    'Top up and pay bills straight from your balance. '
                    'Priced in Naira, paid in sats.',
                    style: AppText.body,
                  ),
                  SizedBox(height: 22.h),
                  GridView.count(
                    crossAxisCount: 2,
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    padding: EdgeInsets.zero,
                    mainAxisSpacing: 12.h,
                    crossAxisSpacing: 12.w,
                    childAspectRatio: 1.05,
                    children: [
                      for (final s in services) _ServiceTile(service: s),
                    ],
                  ),
                  SizedBox(height: 24.h),
                  Row(
                    key: const ValueKey('bills_coming_soon'),
                    children: [
                      Icon(
                        Iconsax.clock,
                        size: 14.sp,
                        color: AppColors.textMuted,
                      ),
                      SizedBox(width: 6.w),
                      Expanded(
                        child: Text(
                          'Coming soon: ${comingSoon.join(' · ')}',
                          style: AppText.caption.copyWith(
                            color: AppColors.textMuted,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Service {
  const _Service(this.id, this.icon, this.label, this.description, this.onTap);

  final String id;
  final IconData icon;
  final String label;
  final String description;
  final VoidCallback onTap;
}

/// Uniform 24px card: white icon in a dark circle, name and short detail.
class _ServiceTile extends StatelessWidget {
  const _ServiceTile({required this.service});

  final _Service service;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: service.label,
      child: SabiCard(
        key: ValueKey('bill_service_${service.id}'),
        color: AppColors.surfaceCard,
        radius: AppRadius.card,
        onTap: service.onTap,
        padding: EdgeInsets.all(16.w),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Container(
              width: 44.w,
              height: 44.w,
              decoration: const BoxDecoration(
                color: AppColors.surfaceElevated,
                shape: BoxShape.circle,
              ),
              child: Icon(
                service.icon,
                size: 20.sp,
                color: AppColors.textPrimary,
              ),
            ),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(service.label, style: AppText.title),
                SizedBox(height: 3.h),
                Text(
                  service.description,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: AppText.caption,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
