import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:iconsax/iconsax.dart';
import 'package:sabi_wallet/core/constants/colors.dart';
import 'package:sabi_wallet/core/theme/app_theme.dart';
import 'package:sabi_wallet/core/widgets/sabi/sabi.dart';
import 'package:sabi_wallet/features/cashu/presentation/screens/ecash_beta_screen.dart';
import 'package:sabi_wallet/features/profile/presentation/providers/settings_provider.dart';
import 'package:sabi_wallet/features/profile/presentation/screens/settings_screen.dart';
import 'package:sabi_wallet/l10n/app_localizations.dart';
import 'package:sabi_wallet/features/wallet/domain/wallet_rails.dart';
import 'package:sabi_wallet/features/wallet/presentation/providers/recent_transactions_provider.dart';
import 'package:sabi_wallet/features/wallet/presentation/providers/wallet_rails_provider.dart';
import 'package:sabi_wallet/features/wallet/presentation/screens/onchain_deposits_screen.dart';
import 'package:sabi_wallet/features/wallet/presentation/screens/receive_screen.dart';
import 'package:sabi_wallet/features/crosschain/domain/cross_chain_models.dart';
import 'package:sabi_wallet/features/crosschain/presentation/screens/receive_usdt_screen.dart';
import 'package:sabi_wallet/features/crosschain/presentation/screens/send_usdt_screen.dart';
import 'package:sabi_wallet/features/wallet/presentation/screens/send_screen.dart';
import 'package:sabi_wallet/features/wallet/presentation/widgets/activity_widgets.dart';
import 'package:sabi_wallet/features/wallet/presentation/widgets/receive_options_sheet.dart';
import 'package:sabi_wallet/features/wallet/presentation/widgets/wallet_cards.dart';

/// Opens the focused view of [rail]: the rail screen for Bitcoin and USDB,
/// the ecash wallet for Cashu, or a "coming soon" sheet while ecash is off.
void openWalletRail(BuildContext context, WidgetRef ref, WalletRail rail) {
  if (rail == WalletRail.ecash) {
    if (ref.read(ecashAvailableProvider)) {
      Navigator.of(
        context,
      ).push(MaterialPageRoute(builder: (_) => const EcashBetaScreen()));
    } else {
      showSabiBottomSheet<void>(
        context: context,
        builder:
            (sheetContext) => Column(
              key: const ValueKey('ecash_coming_soon_sheet'),
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Cashu Ecash is coming soon', style: AppText.h2),
                SizedBox(height: 8.h),
                Text(
                  'Ecash lets you hold and send small amounts privately, '
                  'like digital cash. It is in beta testing and will be '
                  'switched on in a future update.',
                  style: AppText.body,
                ),
                SizedBox(height: 20.h),
                SabiPrimaryButton(
                  label: 'Got it',
                  onPressed: () => Navigator.of(sheetContext).pop(),
                ),
              ],
            ),
      );
    }
    return;
  }
  Navigator.of(
    context,
  ).push(MaterialPageRoute(builder: (_) => WalletRailScreen(rail: rail)));
}

/// Focused view of one wallet (Bitcoin & Lightning or USDB): its balance,
/// the actions that apply to it, and (for Bitcoin) its activity.
class WalletRailScreen extends ConsumerStatefulWidget {
  const WalletRailScreen({super.key, required this.rail})
    : assert(rail != WalletRail.ecash, 'Ecash opens EcashBetaScreen');

  final WalletRail rail;

  @override
  ConsumerState<WalletRailScreen> createState() => _WalletRailScreenState();
}

class _WalletRailScreenState extends ConsumerState<WalletRailScreen> {
  ActivityFilter _filter = ActivityFilter.all;

  void _push(Widget screen) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => screen));

  @override
  Widget build(BuildContext context) {
    final rail = widget.rail;
    final view = watchRailBalance(ref, rail);
    return Scaffold(
      backgroundColor: AppColors.bgCanvas,
      body: SafeArea(
        child: Column(
          children: [
            SabiTopBar(title: rail.title),
            Expanded(
              child: ListView(
                padding: EdgeInsets.fromLTRB(20.w, 8.h, 20.w, 28.h),
                children: [
                  SabiCard(
                    key: ValueKey('rail_header_${rail.name}'),
                    color: rail.color,
                    padding: EdgeInsets.all(20.w),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(rail.icon, color: rail.iconColor, size: 20.sp),
                            SizedBox(width: 8.w),
                            Flexible(
                              child: Text(
                                rail.subtitle,
                                style: AppText.label,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ),
                        SizedBox(height: 14.h),
                        if (view.loading)
                          SabiSkeleton(width: 160.w, height: 34.h)
                        else
                          Text(
                            view.primary,
                            style: AppText.display(
                              view.isSetup ? 24.sp : 34.sp,
                              color:
                                  view.isSetup
                                      ? AppColors.textSecondary
                                      : AppColors.textPrimary,
                            ),
                          ),
                        if (view.secondary != null) ...[
                          SizedBox(height: 6.h),
                          Text(view.secondary!, style: AppText.label),
                        ],
                      ],
                    ),
                  ),
                  SizedBox(height: 16.h),
                  ...switch (rail) {
                    WalletRail.bitcoin => _bitcoinBody(),
                    WalletRail.usdb => _usdbBody(),
                    WalletRail.ecash => const <Widget>[],
                  },
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _bitcoinBody() {
    final payments = ref.watch(allTransactionsNotifierProvider);
    return [
      Row(
        children: [
          Expanded(
            child: SabiPrimaryButton(
              label: 'Send',
              icon: Iconsax.arrow_up_3,
              onPressed: () => _push(const SendScreen()),
            ),
          ),
          SizedBox(width: 10.w),
          Expanded(
            child: SabiSecondaryButton(
              label: 'Receive',
              icon: Iconsax.arrow_down,
              onPressed: () => showReceiveOptionsSheet(context),
            ),
          ),
        ],
      ),
      SizedBox(height: 10.h),
      SabiSecondaryButton(
        key: const ValueKey('send_usdt_entry_bitcoin'),
        label: AppLocalizations.of(context)!.sendUsdtTitle,
        icon: Iconsax.send_2,
        onPressed: () => _push(const SendUsdtScreen()),
      ),
      SizedBox(height: 10.h),
      SabiSecondaryButton(
        key: const ValueKey('receive_usdt_entry_bitcoin'),
        label: AppLocalizations.of(context)!.receiveUsdtTitle,
        icon: Iconsax.receive_square_2,
        onPressed: () => _push(const ReceiveUsdtScreen()),
      ),
      SizedBox(height: 10.h),
      SabiCard(
        padding: EdgeInsets.symmetric(horizontal: 16.w, vertical: 14.h),
        onTap: () => _push(const OnchainDepositsScreen()),
        child: Row(
          children: [
            Icon(
              Icons.currency_bitcoin_rounded,
              color: AppColors.accentOrange,
              size: 18.sp,
            ),
            SizedBox(width: 10.w),
            Expanded(child: Text('On-chain deposits', style: AppText.title)),
            Icon(
              Iconsax.arrow_right_3,
              size: 16.sp,
              color: AppColors.textSecondary,
            ),
          ],
        ),
      ),
      SizedBox(height: 22.h),
      Text('Activity', style: AppText.h2),
      SizedBox(height: 12.h),
      ActivityFilterPills(
        selected: _filter,
        onChanged: (f) => setState(() => _filter = f),
      ),
      SizedBox(height: 12.h),
      payments.when(
        data: (list) => ActivityRows(payments: list, filter: _filter),
        loading:
            () => const Padding(
              padding: EdgeInsets.all(24),
              child: Center(child: CircularProgressIndicator.adaptive()),
            ),
        error: (_, __) => ActivityRows(payments: const [], filter: _filter),
      ),
    ];
  }

  List<Widget> _usdbBody() {
    final enabled = ref.watch(settingsNotifierProvider).stableBalanceEnabled;
    return [
      Text(
        'USDB is a dollar-stable balance on Spark. It keeps its value in '
        'dollars instead of moving with the Bitcoin price.',
        style: AppText.body,
      ),
      SizedBox(height: 18.h),
      if (enabled) ...[
        SabiPrimaryButton(
          key: const ValueKey('usdb_receive_button'),
          label: 'Receive USDB',
          icon: Iconsax.arrow_down,
          onPressed:
              () => _push(const ReceiveScreen(initialUnit: ReceiveUnit.usdb)),
        ),
        SizedBox(height: 10.h),
        SabiSecondaryButton(
          key: const ValueKey('send_usdt_entry_usdb'),
          label: AppLocalizations.of(context)!.sendUsdtTitle,
          icon: Iconsax.send_2,
          onPressed: () => _push(const SendUsdtScreen()),
        ),
        SizedBox(height: 10.h),
        SabiSecondaryButton(
          key: const ValueKey('receive_usdt_entry_usdb'),
          label: AppLocalizations.of(context)!.receiveUsdtTitle,
          icon: Iconsax.receive_square_2,
          onPressed:
              () => _push(
                const ReceiveUsdtScreen(initialLanding: CrossChainFunding.usdb),
              ),
        ),
        SizedBox(height: 10.h),
        SabiSecondaryButton(
          label: 'Stable balance settings',
          icon: Iconsax.setting_2,
          onPressed: () => _push(const SettingsScreen()),
        ),
      ] else
        SabiPrimaryButton(
          key: const ValueKey('usdb_setup_button'),
          label: 'Turn on Stable balance',
          icon: Iconsax.setting_2,
          onPressed: () => _push(const SettingsScreen()),
        ),
    ];
  }
}
