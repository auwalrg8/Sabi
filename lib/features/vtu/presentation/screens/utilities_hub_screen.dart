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

/// Utilities: airtime, data, electricity and cable TV, paid in sats.
/// Opened from the Utilities action on the Home tab.
class UtilitiesHubScreen extends StatelessWidget {
  const UtilitiesHubScreen({super.key});

  void _open(BuildContext context, Widget screen) {
    Navigator.push(context, MaterialPageRoute(builder: (_) => screen));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final services = <_Service>[
      _Service(
        Iconsax.mobile,
        SabiTone.orange,
        l10n.airtime,
        'MTN, Airtel, Glo, 9mobile',
        () => _open(context, const AirtimeScreen()),
      ),
      _Service(
        Iconsax.wifi,
        SabiTone.purple,
        'Data',
        'Bundles for every network',
        () => _open(context, const DataScreen()),
      ),
      _Service(
        Iconsax.flash_1,
        SabiTone.yellow,
        'Electricity',
        'Prepaid & postpaid meters',
        () => _open(context, const UtilitiesScreen()),
      ),
      _Service(
        Iconsax.monitor,
        SabiTone.green,
        'Cable TV',
        'DStv, GOtv, Startimes',
        () => _open(context, const CableTvScreen()),
      ),
    ];

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        leading: IconButton(
          icon: const Icon(Iconsax.arrow_left),
          onPressed: () => Navigator.pop(context),
        ),
      ),
      body: ListView(
        padding: EdgeInsets.fromLTRB(20.w, 0, 20.w, 32.h),
        children: [
          Text(l10n.utilities, style: AppText.h1),
          SizedBox(height: 6.h),
          Text(
            'Top up and pay bills straight from your balance. Priced in Naira, paid in sats.',
            style: AppText.body,
          ),
          SizedBox(height: 22.h),
          GridView.count(
            crossAxisCount: 2,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            mainAxisSpacing: 12.h,
            crossAxisSpacing: 12.w,
            childAspectRatio: 1.05,
            children: [for (final s in services) _ServiceTile(service: s)],
          ),
          SizedBox(height: 12.h),
          SabiCard(
            onTap: () => _open(context, const VtuOrderHistoryScreen()),
            child: Row(
              children: [
                const SabiToneIcon(
                  icon: Iconsax.receipt_item,
                  tone: SabiTone.neutral,
                ),
                SizedBox(width: 12.w),
                Expanded(child: Text('Order history', style: AppText.title)),
                Icon(
                  Iconsax.arrow_right_3,
                  color: AppColors.textMuted,
                  size: 18.sp,
                ),
              ],
            ),
          ),
          SizedBox(height: 28.h),
          Row(
            children: [
              Text('More services', style: AppText.h2),
              SizedBox(width: 10.w),
              const SabiBadge(label: 'Coming soon'),
            ],
          ),
          SizedBox(height: 12.h),
          Row(
            children: const [
              Expanded(child: _ComingSoonTile(Iconsax.drop, 'Water')),
              SizedBox(width: 10),
              Expanded(child: _ComingSoonTile(Iconsax.global, 'Internet')),
              SizedBox(width: 10),
              Expanded(child: _ComingSoonTile(Iconsax.game, 'Betting')),
            ],
          ),
        ],
      ),
    );
  }
}

class _Service {
  const _Service(this.icon, this.tone, this.label, this.description, this.onTap);

  final IconData icon;
  final SabiTone tone;
  final String label;
  final String description;
  final VoidCallback onTap;
}

class _ServiceTile extends StatelessWidget {
  const _ServiceTile({required this.service});

  final _Service service;

  @override
  Widget build(BuildContext context) {
    return SabiCard(
      onTap: service.onTap,
      padding: EdgeInsets.all(16.w),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          SabiToneIcon(icon: service.icon, tone: service.tone, size: 46.w),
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
    );
  }
}

class _ComingSoonTile extends StatelessWidget {
  const _ComingSoonTile(this.icon, this.label);

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: EdgeInsets.symmetric(vertical: 16.h),
      decoration: BoxDecoration(
        color: AppColors.surfaceSoft,
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: Border.all(color: AppColors.line),
      ),
      child: Column(
        children: [
          Icon(icon, color: AppColors.textMuted, size: 22.sp),
          SizedBox(height: 8.h),
          Text(label, style: AppText.caption.copyWith(color: AppColors.textMuted)),
        ],
      ),
    );
  }
}
