import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:iconsax/iconsax.dart';
import 'package:sabi_wallet/core/constants/colors.dart';
import 'package:sabi_wallet/core/theme/app_theme.dart';
import 'package:sabi_wallet/core/widgets/sabi/sabi.dart';

/// Trade tab placeholder: the decentralized NIP-99 marketplace is in
/// development. Explains what is coming; no functionality yet.
class MarketplaceComingSoonScreen extends StatelessWidget {
  const MarketplaceComingSoonScreen({super.key});

  static const _features = <_Feature>[
    _Feature(
      Iconsax.tag,
      SabiTone.orange,
      'List anything',
      'Sell goods, services and gigs. Post a listing in minutes with photos, a price and your location.',
    ),
    _Feature(
      Iconsax.flash_1,
      SabiTone.orange,
      'Pay in sats, see Naira',
      'Prices show in Naira. Payments settle instantly over Lightning, straight from your wallet.',
    ),
    _Feature(
      Iconsax.global,
      SabiTone.purple,
      'No middleman',
      'Listings are NIP-99 classified events on Nostr relays, not on our servers. Nobody can delist you or freeze your shop.',
    ),
    _Feature(
      Iconsax.profile_circle,
      SabiTone.green,
      'Your Nostr identity is your shop',
      'Your profile and reputation follow you to any Nostr marketplace app.',
    ),
    _Feature(
      Iconsax.messages_2,
      SabiTone.purple,
      'Private chat',
      'Agree on details with buyers and sellers in encrypted messages.',
    ),
    _Feature(
      Iconsax.location,
      SabiTone.green,
      'Local first',
      'Find sellers near you, from Kaduna to Lagos and beyond.',
    ),
  ];

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        bottom: false,
        child: ListView(
          padding: EdgeInsets.fromLTRB(20.w, 12.h, 20.w, 32.h),
          children: [
            Text('Trade', style: AppText.h1),
            SizedBox(height: 20.h),
            const _Hero(),
            SizedBox(height: 28.h),
            Text('What to expect', style: AppText.h2),
            SizedBox(height: 14.h),
            for (final f in _features) ...[
              _FeatureRow(feature: f),
              SizedBox(height: 10.h),
            ],
            SizedBox(height: 8.h),
            const SabiNotice(
              icon: Iconsax.info_circle,
              tone: SabiTone.neutral,
              message:
                  'The marketplace is still being built. We will announce it in the app and on our socials when it is ready.',
            ),
          ],
        ),
      ),
    );
  }
}

class _Hero extends StatelessWidget {
  const _Hero();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: EdgeInsets.fromLTRB(22.w, 24.h, 22.w, 26.h),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(AppRadius.xl),
        border: Border.all(color: AppColors.primary.withValues(alpha: 0.22)),
        gradient: const RadialGradient(
          center: Alignment(1.0, -1.0),
          radius: 1.4,
          colors: [Color(0x59F7931A), Color(0x00F7931A)],
          stops: [0, 0.6],
        ),
        color: AppColors.surface,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const SabiToneIcon(icon: Iconsax.shop, tone: SabiTone.orange),
              const Spacer(),
              const SabiBadge(label: 'Coming soon', tone: SabiTone.orange),
            ],
          ),
          SizedBox(height: 22.h),
          Text(
            'Marketplace',
            style: AppText.display(34.sp),
          ),
          Text(
            'for Bitcoiners.',
            style: AppText.display(34.sp, color: AppColors.primary),
          ),
          SizedBox(height: 12.h),
          Text(
            'A decentralized marketplace built on Nostr (NIP-99). Buy and sell anything, pay with sats, and keep your shop beyond anyone\'s control.',
            style: AppText.body,
          ),
        ],
      ),
    );
  }
}

class _Feature {
  const _Feature(this.icon, this.tone, this.title, this.body);

  final IconData icon;
  final SabiTone tone;
  final String title;
  final String body;
}

class _FeatureRow extends StatelessWidget {
  const _FeatureRow({required this.feature});

  final _Feature feature;

  @override
  Widget build(BuildContext context) {
    return SabiCard(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SabiToneIcon(icon: feature.icon, tone: feature.tone),
          SizedBox(width: 14.w),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(feature.title, style: AppText.title),
                SizedBox(height: 4.h),
                Text(
                  feature.body,
                  style: AppText.body.copyWith(fontSize: 13.sp),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
