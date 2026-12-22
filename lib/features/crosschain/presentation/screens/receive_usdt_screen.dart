import 'dart:async';

import 'package:breez_sdk_spark_flutter/breez_sdk_spark.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:iconsax/iconsax.dart';
import 'package:sabi_wallet/core/constants/colors.dart';
import 'package:sabi_wallet/core/services/logger_service.dart';
import 'package:sabi_wallet/core/theme/app_theme.dart';
import 'package:sabi_wallet/core/widgets/sabi/sabi.dart';
import 'package:sabi_wallet/features/crosschain/domain/cross_chain_format.dart';
import 'package:sabi_wallet/features/crosschain/domain/cross_chain_limits.dart';
import 'package:sabi_wallet/features/crosschain/domain/cross_chain_models.dart';
import 'package:sabi_wallet/features/crosschain/presentation/providers/cross_chain_providers.dart';
import 'package:sabi_wallet/features/profile/presentation/providers/settings_provider.dart';
import 'package:sabi_wallet/l10n/app_localizations.dart';
import 'package:sabi_wallet/services/cross_chain_service.dart';
import 'package:sabi_wallet/services/payment_error_messages.dart';
import 'package:share_plus/share_plus.dart';

enum _Step { chain, landing, amount, generating, deposit }

/// Minimum shown for a route that publishes no bound of its own (display
/// only: the provider has the final word and its error is shown as is).
const _fallbackMinUsdCents = 80;
const _fallbackTronMinUsdCents = 1500;

/// Receive USDT sent from a wallet on another chain (Tron, Solana, Ethereum,
/// Arbitrum, ...), credited as bitcoin or USDB. Modelled on Breez's Glow
/// wallet: network, landing, amount, then a one-time deposit address with the
/// exact amount to send. The address expires; a new one can be generated for
/// the same network, amount and landing.
class ReceiveUsdtScreen extends ConsumerStatefulWidget {
  const ReceiveUsdtScreen({super.key, this.initialLanding});

  /// Where the money should land when the route allows it (the USDB rail
  /// opens with USDB). Without it the Send USDT convention applies: USDB
  /// when Stable balance is on, otherwise bitcoin.
  final CrossChainFunding? initialLanding;

  @override
  ConsumerState<ReceiveUsdtScreen> createState() => _ReceiveUsdtScreenState();
}

class _ReceiveUsdtScreenState extends ConsumerState<ReceiveUsdtScreen> {
  final _amountController = TextEditingController();

  _Step _step = _Step.chain;
  String? _error;

  CrossChainRoutePair? _route;
  List<CrossChainFunding> _landings = const [];
  CrossChainFunding? _landing;
  BigInt? _amount;

  CrossChainDeposit? _deposit;
  bool _regenerating = false;
  Timer? _tick;

  CrossChainService get _service => ref.read(crossChainServiceProvider);
  String get _usdbId => _service.usdbTokenIdentifier;
  AppLocalizations get _l10n => AppLocalizations.of(context)!;

  /// USDB is offered only to users who hold a stable balance (or who came
  /// from the USDB wallet): a bitcoin-only user could not see or spend it.
  bool get _usdbAllowed =>
      widget.initialLanding == CrossChainFunding.usdb ||
      ref.read(settingsNotifierProvider).stableBalanceEnabled;

  @override
  void dispose() {
    _tick?.cancel();
    _amountController.dispose();
    super.dispose();
  }

  String _errorText(Object error) {
    final kind = crossChainErrorKind(error);
    if (kind != null) return crossChainErrorText(_l10n, kind);
    if (error is CrossChainNotReadyException) return _l10n.receiveUsdtNotReady;
    if (error is SdkError_NetworkError) return _l10n.receiveUsdtNetworkError;
    final text = error.toString().toLowerCase();
    if (text.contains('network') ||
        text.contains('timeout') ||
        text.contains('connection')) {
      return _l10n.receiveUsdtNetworkError;
    }
    return _l10n.receiveUsdtFailed;
  }

  // ------------------------------------------------------------- navigation

  bool get _busy => _step == _Step.generating || _regenerating;

  void _back() {
    if (_busy) return;
    if (_step == _Step.chain) {
      Navigator.of(context).maybePop();
      return;
    }
    setState(() {
      _error = null;
      switch (_step) {
        case _Step.landing:
          _step = _Step.chain;
        case _Step.amount:
          _step = _landings.length > 1 ? _Step.landing : _Step.chain;
        case _Step.deposit:
          // The order already made just expires unpaid.
          _stopTick();
          _deposit = null;
          _step = _Step.amount;
        case _Step.chain:
        case _Step.generating:
          break;
      }
    });
  }

  // ------------------------------------------------------------------ chain

  List<CrossChainFunding> _landingsFor(CrossChainRoutePair route) {
    bool supports(CrossChainFunding f) =>
        routeSupportsFunding(route, f, usdbTokenIdentifier: _usdbId);
    return [
      if (supports(CrossChainFunding.bitcoin)) CrossChainFunding.bitcoin,
      if (_usdbAllowed && supports(CrossChainFunding.usdb))
        CrossChainFunding.usdb,
    ];
  }

  /// One tile per network, keeping only routes that credit this wallet.
  List<CrossChainRoutePair> _usableRoutes(List<CrossChainRoutePair> routes) {
    final seen = <String>{};
    return [
      for (final r in routes)
        if (_landingsFor(r).isNotEmpty && seen.add(r.chain.toLowerCase())) r,
    ];
  }

  void _pickChain(CrossChainRoutePair route) {
    final landings = _landingsFor(route);
    if (landings.isEmpty) return;
    final stable = ref.read(settingsNotifierProvider).stableBalanceEnabled;
    final initial = widget.initialLanding;
    CrossChainFunding landing;
    if (initial != null && landings.contains(initial)) {
      landing = initial;
    } else if (stable && landings.contains(CrossChainFunding.usdb)) {
      landing = CrossChainFunding.usdb;
    } else {
      landing = landings.first;
    }
    setState(() {
      _route = route;
      _landings = landings;
      _landing = landing;
      _error = null;
      _step = landings.length > 1 ? _Step.landing : _Step.amount;
    });
  }

  // ----------------------------------------------------------------- amount

  Future<void> _generate() async {
    if (_busy) return;
    final route = _route;
    final landing = _landing;
    if (route == null || landing == null) return;
    final amount = parseDecimalToBase(_amountController.text, route.decimals);
    if (amount == null || amount <= BigInt.zero) {
      setState(() => _error = _l10n.receiveUsdtAmountInvalid);
      return;
    }
    final limits = _service.checkReceive(route, amount, landing: landing);
    if (!limits.allowed) {
      setState(() => _error = _limitError(limits));
      return;
    }
    setState(() {
      _error = null;
      _step = _Step.generating;
    });
    try {
      final deposit = await _service.receive(
        route: route,
        amount: amount,
        landing: landing,
      );
      if (!mounted) return;
      setState(() {
        _amount = amount;
        _deposit = deposit;
        _step = _Step.deposit;
      });
      _startTick();
    } catch (e) {
      LoggerService.warn('Cross-chain receive failed: ${e.runtimeType}');
      if (!mounted) return;
      setState(() {
        _error = _errorText(e);
        _step = _Step.amount;
      });
    }
  }

  String _limitError(CrossChainLimitResult limits) {
    final bound = limits.boundUsdCents;
    final tooLarge = limits.status == CrossChainLimitStatus.tooLarge;
    if (bound != null) {
      return tooLarge
          ? _l10n.receiveUsdtAmountTooLarge(formatUsdCents(bound))
          : _l10n.receiveUsdtAmountTooSmall(formatUsdCents(bound));
    }
    return crossChainErrorText(
      _l10n,
      tooLarge
          ? CrossChainErrorKind.amountTooLarge
          : CrossChainErrorKind.amountTooSmall,
    );
  }

  /// A new deposit for the same network, amount and landing.
  Future<void> _regenerate() async {
    final route = _route;
    final landing = _landing;
    final amount = _amount;
    if (route == null || landing == null || amount == null || _busy) return;
    setState(() {
      _regenerating = true;
      _error = null;
    });
    try {
      final deposit = await _service.receive(
        route: route,
        amount: amount,
        landing: landing,
      );
      if (!mounted) return;
      setState(() {
        _deposit = deposit;
        _regenerating = false;
      });
      _startTick();
    } catch (e) {
      LoggerService.warn('Cross-chain receive failed: ${e.runtimeType}');
      if (!mounted) return;
      setState(() {
        _regenerating = false;
        _error = _errorText(e);
      });
    }
  }

  // ---------------------------------------------------------------- deposit

  bool get _expired => _deposit?.isExpired(_service.now) ?? false;

  void _startTick() {
    _tick?.cancel();
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      if (_expired) _stopTick();
      setState(() {});
    });
  }

  void _stopTick() {
    _tick?.cancel();
    _tick = null;
  }

  String _depositAmountText(CrossChainDeposit d) =>
      formatBaseUnits(d.depositAmount, d.depositDecimals, minFractionDigits: 2);

  String _receivedText(CrossChainDeposit d) {
    if (d.tokenIdentifier != null) {
      // USDB (6 decimals).
      return '~\$${formatUsdt(d.expectedReceivedAmount, 6)} USDB';
    }
    return '~${sabiGroup(d.expectedReceivedAmount.toInt())} sats';
  }

  String? _serviceFeeText(CrossChainDeposit d) {
    if (d.serviceFeeAmount <= BigInt.zero) return null;
    final decimals = d.serviceFeeAssetDecimals ?? d.depositDecimals;
    final asset = d.serviceFeeAsset ?? d.route.asset;
    return '${formatBaseUnits(d.serviceFeeAmount, decimals)} $asset';
  }

  void _copy(String text, String message) {
    Clipboard.setData(ClipboardData(text: text));
    HapticFeedback.lightImpact();
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text(message), duration: const Duration(seconds: 2)),
      );
  }

  Future<void> _share(CrossChainDeposit d) async {
    final text = _l10n.receiveUsdtShareText(
      _depositAmountText(d),
      chainLabel(d.route.chain),
      d.depositAddress,
    );
    try {
      await SharePlus.instance.share(ShareParams(text: text));
    } catch (e) {
      LoggerService.warn('Share failed: ${e.runtimeType}');
      if (mounted) _copy(d.depositAddress, _l10n.receiveUsdtAddressCopied);
    }
  }

  // ------------------------------------------------------------------ build

  @override
  Widget build(BuildContext context) {
    final l10n = _l10n;
    return PopScope(
      canPop: _step == _Step.chain && !_busy,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _back();
      },
      child: Scaffold(
        backgroundColor: AppColors.bgCanvas,
        body: SafeArea(
          child: Column(
            children: [
              SabiTopBar(title: l10n.receiveUsdtTitle, onBack: _back),
              Expanded(
                child: SingleChildScrollView(
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  padding: EdgeInsets.fromLTRB(20.w, 8.h, 20.w, 32.h),
                  child: switch (_step) {
                    _Step.chain => _chainStep(l10n),
                    _Step.landing => _landingStep(l10n),
                    _Step.amount || _Step.generating => _amountStep(l10n),
                    _Step.deposit => _depositStep(l10n),
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _errorNotice() {
    final error = _error;
    if (error == null) return const SizedBox.shrink();
    return Padding(
      padding: EdgeInsets.only(top: 12.h),
      child: SabiNotice(
        key: const ValueKey('receive_usdt_error'),
        message: error,
        icon: Iconsax.info_circle,
        tone: SabiTone.red,
      ),
    );
  }

  /// The route's published bounds, or the usual minimum when it publishes
  /// none.
  String _limitsLabel(CrossChainRoutePair route, {CrossChainFunding? landing}) {
    final bounds = routeUsdBounds(
      route,
      funding: landing,
      usdbTokenIdentifier: _usdbId,
    );
    final l10n = _l10n;
    final max = bounds.max;
    final min =
        bounds.min ??
        BigInt.from(
          route.chain.toLowerCase() == 'tron'
              ? _fallbackTronMinUsdCents
              : _fallbackMinUsdCents,
        );
    if (max != null) {
      return l10n.receiveUsdtLimits(formatUsdCents(min), formatUsdCents(max));
    }
    return l10n.receiveUsdtLimitsMin(formatUsdCents(min));
  }

  // ---- steps

  Widget _chainStep(AppLocalizations l10n) {
    final routes = ref.watch(crossChainReceiveRoutesProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(l10n.receiveUsdtChainTitle, style: AppText.h2),
        SizedBox(height: 8.h),
        Text(l10n.receiveUsdtChainHelp, style: AppText.body),
        SizedBox(height: 16.h),
        ...routes.when(
          loading:
              () => [
                for (var i = 0; i < 3; i++) ...[
                  SabiSkeleton(width: double.infinity, height: 64.h),
                  SizedBox(height: 10.h),
                ],
              ],
          error: (e, _) {
            final disabled =
                crossChainErrorKind(e) == CrossChainErrorKind.disabled;
            return [
              SabiNotice(
                key: const ValueKey('receive_usdt_routes_error'),
                message: _errorText(e),
                icon: Iconsax.info_circle,
                tone: SabiTone.red,
              ),
              if (!disabled) ...[
                SizedBox(height: 16.h),
                SabiSecondaryButton(
                  key: const ValueKey('receive_usdt_routes_retry'),
                  label: l10n.receiveUsdtRetry,
                  icon: Iconsax.refresh,
                  onPressed:
                      () => ref.invalidate(crossChainReceiveRoutesProvider),
                ),
              ],
            ];
          },
          data: (all) {
            final usable = _usableRoutes(all);
            if (usable.isEmpty) {
              return [
                SabiNotice(
                  key: const ValueKey('receive_usdt_no_routes'),
                  message: l10n.receiveUsdtNoRoutes,
                  icon: Iconsax.info_circle,
                  tone: SabiTone.yellow,
                ),
                SizedBox(height: 16.h),
                SabiSecondaryButton(
                  key: const ValueKey('receive_usdt_routes_retry'),
                  label: l10n.receiveUsdtRetry,
                  icon: Iconsax.refresh,
                  onPressed:
                      () => ref.invalidate(crossChainReceiveRoutesProvider),
                ),
              ];
            }
            return [
              SabiNotice(
                message: l10n.receiveUsdtChainWarning,
                icon: Iconsax.warning_2,
                tone: SabiTone.yellow,
              ),
              SizedBox(height: 16.h),
              for (final route in usable) ...[
                SabiCard(
                  key: ValueKey(
                    'receive_usdt_chain_${route.chain.toLowerCase()}',
                  ),
                  onTap: () => _pickChain(route),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(chainLabel(route.chain), style: AppText.title),
                            SizedBox(height: 4.h),
                            Text(
                              _limitsLabel(route),
                              key: ValueKey(
                                'receive_usdt_chain_limits_'
                                '${route.chain.toLowerCase()}',
                              ),
                              style: AppText.label,
                            ),
                          ],
                        ),
                      ),
                      Icon(
                        Iconsax.arrow_right_3,
                        size: 18.sp,
                        color: AppColors.textSecondary,
                      ),
                    ],
                  ),
                ),
                SizedBox(height: 10.h),
              ],
            ];
          },
        ),
      ],
    );
  }

  Widget _landingTile({
    required CrossChainFunding landing,
    required String title,
    required String hint,
  }) {
    final selected = _landing == landing;
    return SabiCard(
      key: ValueKey('receive_usdt_landing_${landing.name}'),
      onTap: () => setState(() => _landing = landing),
      borderColor: selected ? AppColors.textPrimary : null,
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: AppText.title),
                SizedBox(height: 4.h),
                Text(hint, style: AppText.label),
              ],
            ),
          ),
          if (selected)
            Icon(
              Iconsax.tick_circle5,
              size: 22.sp,
              color: AppColors.textPrimary,
            ),
        ],
      ),
    );
  }

  Widget _landingStep(AppLocalizations l10n) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(l10n.receiveUsdtLandingTitle, style: AppText.h2),
        SizedBox(height: 8.h),
        Text(l10n.receiveUsdtLandingHelp, style: AppText.body),
        SizedBox(height: 16.h),
        for (final landing in _landings) ...[
          landing == CrossChainFunding.usdb
              ? _landingTile(
                landing: landing,
                title: l10n.receiveUsdtLandingUsdb,
                hint: l10n.receiveUsdtLandingUsdbHint,
              )
              : _landingTile(
                landing: landing,
                title: l10n.receiveUsdtLandingBitcoin,
                hint: l10n.receiveUsdtLandingBitcoinHint,
              ),
          SizedBox(height: 10.h),
        ],
        SizedBox(height: 14.h),
        SabiPrimaryButton(
          key: const ValueKey('receive_usdt_landing_continue'),
          label: l10n.receiveUsdtContinue,
          onPressed:
              _landing == null
                  ? null
                  : () => setState(() {
                    _error = null;
                    _step = _Step.amount;
                  }),
        ),
      ],
    );
  }

  Widget _amountStep(AppLocalizations l10n) {
    final generating = _step == _Step.generating;
    final route = _route!;
    final usdb = _landing == CrossChainFunding.usdb;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(l10n.receiveUsdtAmountTitle, style: AppText.h2),
        SizedBox(height: 8.h),
        Text(
          '${chainLabel(route.chain)} · ${route.asset} · '
          '${usdb ? l10n.receiveUsdtLandingUsdb : l10n.receiveUsdtLandingBitcoin}',
          key: const ValueKey('receive_usdt_amount_summary'),
          style: AppText.label,
        ),
        SizedBox(height: 16.h),
        AbsorbPointer(
          absorbing: generating,
          child: SabiTextField(
            key: const ValueKey('receive_usdt_amount_field'),
            controller: _amountController,
            hint: l10n.receiveUsdtAmountHint,
            large: true,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: [
              FilteringTextInputFormatter.allow(RegExp(r'^\d*\.?\d{0,2}')),
            ],
            onChanged: (_) {
              if (_error != null) setState(() => _error = null);
            },
          ),
        ),
        SizedBox(height: 8.h),
        Text(
          _limitsLabel(route, landing: _landing),
          key: const ValueKey('receive_usdt_limits'),
          style: AppText.label,
        ),
        SizedBox(height: 8.h),
        Text(l10n.receiveUsdtAmountHelp, style: AppText.caption),
        _errorNotice(),
        SizedBox(height: 24.h),
        SabiPrimaryButton(
          key: const ValueKey('receive_usdt_generate'),
          label:
              generating
                  ? l10n.receiveUsdtGenerating
                  : l10n.receiveUsdtGenerate,
          loading: generating,
          onPressed: generating ? null : _generate,
        ),
      ],
    );
  }

  Widget _depositStep(AppLocalizations l10n) {
    final d = _deposit!;
    final expired = _expired;
    final network = chainLabel(d.route.chain);
    final amountText = _depositAmountText(d);
    final asset = d.route.asset;
    final remaining = formatCountdown(d.expiresAt.difference(_service.now));
    final fee = _serviceFeeText(d);

    Widget qr = SabiQrCard(
      data: d.paymentRequest,
      caption: expired ? null : l10n.receiveUsdtTapToCopy,
      onTap:
          expired
              ? null
              : () => _copy(d.depositAddress, l10n.receiveUsdtAddressCopied),
    );
    if (expired) {
      qr = Opacity(
        opacity: 0.25,
        child: ColorFiltered(
          colorFilter: const ColorFilter.matrix([
            0.2126, 0.7152, 0.0722, 0, 0, //
            0.2126, 0.7152, 0.0722, 0, 0, //
            0.2126, 0.7152, 0.0722, 0, 0, //
            0, 0, 0, 1, 0, //
          ]),
          child: IgnorePointer(child: qr),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SabiNotice(
          key: ValueKey(
            expired ? 'receive_usdt_expired_notice' : 'receive_usdt_warning',
          ),
          message:
              expired
                  ? l10n.receiveUsdtExpiredBody
                  : l10n.receiveUsdtWarning(
                    network,
                    '$amountText $asset',
                    remaining,
                  ),
          icon: Iconsax.warning_2,
          tone: expired ? SabiTone.red : SabiTone.yellow,
        ),
        SizedBox(height: 16.h),
        // The exact amount to send, full precision, tap to copy.
        SabiCard(
          key: const ValueKey('receive_usdt_amount_card'),
          onTap:
              expired
                  ? null
                  : () => _copy(amountText, l10n.receiveUsdtAmountCopied),
          child: Column(
            children: [
              Text(l10n.receiveUsdtSendExactly, style: AppText.label),
              SizedBox(height: 6.h),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Flexible(
                    child: Text(
                      '$amountText $asset',
                      key: const ValueKey('receive_usdt_exact_amount'),
                      textAlign: TextAlign.center,
                      style: AppText.display(28.sp),
                    ),
                  ),
                  if (!expired) ...[
                    SizedBox(width: 8.w),
                    Icon(
                      Iconsax.copy,
                      key: const ValueKey('receive_usdt_copy_amount'),
                      size: 18.sp,
                      color: AppColors.textSecondary,
                    ),
                  ],
                ],
              ),
              SizedBox(height: 4.h),
              Text(
                l10n.receiveUsdtOnNetwork(asset, network),
                style: AppText.label,
              ),
            ],
          ),
        ),
        SizedBox(height: 16.h),
        Center(
          child: KeyedSubtree(
            key: ValueKey(
              expired ? 'receive_usdt_qr_expired' : 'receive_usdt_qr',
            ),
            child: qr,
          ),
        ),
        SizedBox(height: 12.h),
        Center(
          child: Text(
            expired
                ? l10n.receiveUsdtExpired
                : l10n.receiveUsdtExpiresIn(remaining),
            key: const ValueKey('receive_usdt_countdown'),
            style: AppText.label.copyWith(
              color: expired ? AppColors.accentRed : null,
            ),
          ),
        ),
        SizedBox(height: 16.h),
        // The full deposit address, never shortened, so it can be checked.
        SabiCard(
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(l10n.receiveUsdtDepositAddress, style: AppText.label),
                    SizedBox(height: 6.h),
                    SelectableText(
                      d.depositAddress,
                      key: const ValueKey('receive_usdt_address'),
                      style: AppText.body.copyWith(
                        color:
                            expired
                                ? AppColors.textSecondary
                                : AppColors.textPrimary,
                      ),
                    ),
                  ],
                ),
              ),
              if (!expired)
                IconButton(
                  key: const ValueKey('receive_usdt_copy_address_icon'),
                  tooltip: l10n.receiveUsdtCopyAddress,
                  icon: Icon(
                    Iconsax.copy,
                    size: 20.sp,
                    color: AppColors.textSecondary,
                  ),
                  onPressed:
                      () => _copy(
                        d.depositAddress,
                        l10n.receiveUsdtAddressCopied,
                      ),
                ),
            ],
          ),
        ),
        SizedBox(height: 12.h),
        SabiDetailsCard(
          rows: [
            SabiDetail(l10n.receiveUsdtNetwork, network),
            SabiDetail(l10n.receiveUsdtYouReceive, _receivedText(d)),
            if (fee != null) SabiDetail(l10n.receiveUsdtServiceFee, fee),
          ],
        ),
        _errorNotice(),
        SizedBox(height: 24.h),
        if (expired)
          SabiPrimaryButton(
            key: const ValueKey('receive_usdt_regenerate'),
            label:
                _regenerating
                    ? l10n.receiveUsdtGenerating
                    : l10n.receiveUsdtRegenerate,
            icon: Iconsax.refresh,
            loading: _regenerating,
            onPressed: _regenerating ? null : _regenerate,
          )
        else
          Row(
            children: [
              Expanded(
                child: SabiPrimaryButton(
                  key: const ValueKey('receive_usdt_copy_address'),
                  label: l10n.receiveUsdtCopyAddress,
                  icon: Iconsax.copy,
                  onPressed:
                      () => _copy(
                        d.depositAddress,
                        l10n.receiveUsdtAddressCopied,
                      ),
                ),
              ),
              SizedBox(width: 10.w),
              Expanded(
                child: SabiSecondaryButton(
                  key: const ValueKey('receive_usdt_share'),
                  label: l10n.receiveUsdtShare,
                  icon: Iconsax.share,
                  onPressed: () => _share(d),
                ),
              ),
            ],
          ),
      ],
    );
  }
}
