import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:iconsax/iconsax.dart';
import 'package:sabi_wallet/core/theme/app_theme.dart';
import 'package:sabi_wallet/core/widgets/sabi/sabi.dart';

/// Shown on first open of the Trade tab (issue #71). Keep it honest: no
/// escrow, guarantees or buyer protection may be claimed anywhere.
const String kMarketplaceDisclaimer =
    'Sabi Wallet is a wallet, not a marketplace operator. Listings are posted '
    'by other people on the open Nostr network. Sabi does not check items or '
    'sellers, does not hold your money, and cannot reverse or refund '
    'Lightning payments. Meet in public places, inspect goods before paying '
    'where possible, and only pay people you trust. Never share your seed '
    'phrase or PIN with anyone.';

/// Short version for the banner on every listing.
const String kMarketplaceShortWarning =
    'Posted by someone on Nostr, not checked by Sabi. Lightning payments '
    'cannot be reversed. Only pay people you trust.';

/// Shows the safety disclaimer. The user must tap "I understand"; returns
/// true when they did.
Future<bool> showMarketplaceDisclaimer(BuildContext context) async {
  final ok = await showSabiBottomSheet<bool>(
    context: context,
    isDismissible: false,
    enableDrag: false,
    scrollable: true,
    padding: EdgeInsets.fromLTRB(20.w, 24.h, 20.w, 16.h),
    builder: (ctx) => const MarketplaceDisclaimerSheet(),
  );
  return ok ?? false;
}

class MarketplaceDisclaimerSheet extends StatelessWidget {
  const MarketplaceDisclaimerSheet({super.key});

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      child: Column(
        key: const ValueKey('marketplace_disclaimer'),
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Align(
            alignment: Alignment.centerLeft,
            child: SabiToneIcon(
              icon: Iconsax.shield_tick,
              tone: SabiTone.neutral,
              size: 48.w,
            ),
          ),
          SizedBox(height: 14.h),
          Text('Before you trade', style: AppText.h2),
          SizedBox(height: 10.h),
          Text(kMarketplaceDisclaimer, style: AppText.body),
          SizedBox(height: 22.h),
          SabiPrimaryButton(
            key: const ValueKey('disclaimer_accept'),
            label: 'I understand',
            onPressed: () => Navigator.of(context).pop(true),
          ),
        ],
      ),
    );
  }
}
