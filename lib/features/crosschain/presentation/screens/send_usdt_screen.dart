import 'dart:async';

import 'package:breez_sdk_spark_flutter/breez_sdk_spark.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_confetti/flutter_confetti.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:iconsax/iconsax.dart';
import 'package:sabi_wallet/core/constants/colors.dart';
import 'package:sabi_wallet/core/services/logger_service.dart';
import 'package:sabi_wallet/core/services/secure_storage_service.dart';
import 'package:sabi_wallet/core/theme/app_theme.dart';
import 'package:sabi_wallet/core/widgets/sabi/sabi.dart';
import 'package:sabi_wallet/core/widgets/sabi/sabi_pin_sheet.dart';
import 'package:sabi_wallet/features/crosschain/domain/cross_chain_format.dart';
import 'package:sabi_wallet/features/crosschain/domain/cross_chain_limits.dart';
import 'package:sabi_wallet/features/crosschain/domain/cross_chain_models.dart';
import 'package:sabi_wallet/features/crosschain/domain/cross_chain_order.dart';
import 'package:sabi_wallet/features/crosschain/presentation/providers/cross_chain_providers.dart';
import 'package:sabi_wallet/features/profile/presentation/providers/settings_provider.dart';
import 'package:sabi_wallet/features/wallet/presentation/providers/balance_provider.dart';
import 'package:sabi_wallet/features/wallet/presentation/providers/rate_provider.dart';
import 'package:sabi_wallet/features/wallet/presentation/providers/wallet_rails_provider.dart';
import 'package:sabi_wallet/features/wallet/presentation/screens/qr_scanner_screen.dart';
import 'package:sabi_wallet/l10n/app_localizations.dart';
import 'package:sabi_wallet/services/cross_chain_service.dart';
import 'package:sabi_wallet/services/payment_error_messages.dart';

enum _Step { address, chain, source, amount, quoting, review, result }

/// How the send ended, once the call to the SDK returned or gave up.
enum _Outcome { sent, unknown }

/// Send USDT to a wallet on another chain (Tron, Solana, Ethereum, Arbitrum,
/// ...), paid from the bitcoin or USDB balance. Modelled on Breez's Glow
/// wallet: address, network, funding, amount, a quote that is refreshed
/// before it lapses, then one confirmed send. It never retries a send by
/// itself and disables Send while one is running.
class SendUsdtScreen extends ConsumerStatefulWidget {
  const SendUsdtScreen({super.key, this.initialAddress, this.initialDetails});

  /// Text to start with (a scan or paste from elsewhere). It is checked as
  /// soon as the screen opens.
  final String? initialAddress;

  /// An address the caller already parsed; goes straight to choosing the
  /// network.
  final CrossChainAddressDetails? initialDetails;

  @override
  ConsumerState<SendUsdtScreen> createState() => _SendUsdtScreenState();
}

class _SendUsdtScreenState extends ConsumerState<SendUsdtScreen> {
  final _addressController = TextEditingController();
  final _amountController = TextEditingController();

  _Step _step = _Step.address;
  String? _error;
  bool _checkingAddress = false;

  CrossChainAddressDetails? _details;
  List<CrossChainRoutePair> _routes = const [];
  CrossChainRoutePair? _route;
  CrossChainFunding? _funding;
  double? _btcUsdRate;

  CrossChainQuote? _quote;
  Timer? _tick;
  bool _refreshing = false;
  bool _quoteChanged = false;

  /// The refresh failed (or the last send failed on a USDB quote): the only
  /// way forward is a new quote, taken by the user.
  bool _needsNewQuote = false;
  bool _sending = false;

  _Outcome? _outcome;
  CrossChainOrder? _order;
  Timer? _poll;

  CrossChainService get _service => ref.read(crossChainServiceProvider);
  String get _usdbId => _service.usdbTokenIdentifier;
  AppLocalizations get _l10n => AppLocalizations.of(context)!;

  @override
  void initState() {
    super.initState();
    final details = widget.initialDetails;
    final text = widget.initialAddress ?? details?.address;
    if (text != null) _addressController.text = text;
    if (details != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _useAddress(details));
    } else if (text != null && text.trim().isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _checkAddress());
    }
  }

  @override
  void dispose() {
    _tick?.cancel();
    _poll?.cancel();
    _addressController.dispose();
    _amountController.dispose();
    super.dispose();
  }

  String _errorText(Object error) {
    final kind = crossChainErrorKind(error);
    if (kind != null) return crossChainErrorText(_l10n, kind);
    return friendlyPaymentError(
      error,
      mayStillBeProcessing: _l10n.sendUsdtUnknownBody,
    );
  }

  // ------------------------------------------------------------- navigation

  bool get _busy =>
      _checkingAddress || _sending || _refreshing || _step == _Step.quoting;

  void _back() {
    if (_busy) return;
    if (_step == _Step.address) {
      Navigator.of(context).maybePop();
      return;
    }
    if (_step == _Step.result) {
      _done();
      return;
    }
    setState(() {
      _error = null;
      switch (_step) {
        case _Step.chain:
          _step = _Step.address;
        case _Step.source:
          _step = _Step.chain;
        case _Step.amount:
          _step = _Step.source;
        case _Step.review:
          _stopTick();
          _quote = null;
          _needsNewQuote = false;
          _quoteChanged = false;
          _step = _Step.amount;
        case _Step.address:
        case _Step.quoting:
        case _Step.result:
          break;
      }
    });
  }

  void _done() => Navigator.of(context).popUntil((r) => r.isFirst);

  // ---------------------------------------------------------------- address

  Future<void> _paste() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text?.trim();
    if (text != null && text.isNotEmpty) {
      _addressController.text = text;
      setState(() => _error = null);
    }
  }

  Future<void> _scan() async {
    try {
      final code = await Navigator.push<String>(
        context,
        MaterialPageRoute(builder: (_) => const QRScannerScreen()),
      );
      if (!mounted || code == null || code.trim().isEmpty) return;
      _addressController.text = code.trim();
      await _checkAddress();
    } catch (e) {
      LoggerService.warn('QR scanner failed: ${e.runtimeType}');
    }
  }

  Future<void> _checkAddress() async {
    if (_checkingAddress) return;
    final text = _addressController.text.trim();
    if (text.isEmpty) return;
    setState(() {
      _checkingAddress = true;
      _error = null;
    });
    try {
      final details = await _service.parseAddress(text);
      if (!mounted) return;
      if (details == null) {
        setState(() {
          _checkingAddress = false;
          _error = _l10n.sendUsdtAddressInvalid;
        });
        return;
      }
      await _useAddress(details);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _checkingAddress = false;
        _error = _errorText(e);
      });
    }
  }

  Future<void> _useAddress(CrossChainAddressDetails details) async {
    if (!mounted) return;
    setState(() {
      _checkingAddress = true;
      _error = null;
    });
    try {
      final routes = await _service.sendRoutes(details);
      if (!mounted) return;
      // One tile per network.
      final seen = <String>{};
      final unique = [
        for (final r in routes)
          // Defensive: only chains that take this kind of address.
          if (chainAddressFamily(r.chain) == details.addressFamily &&
              seen.add(r.chain.toLowerCase()))
            r,
      ];
      setState(() {
        _checkingAddress = false;
        if (unique.isEmpty) {
          _error = _l10n.sendUsdtNoRoutes;
          _step = _Step.address;
        } else {
          _details = details;
          _routes = unique;
          _route = null;
          _step = _Step.chain;
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _checkingAddress = false;
        _error = _errorText(e);
        _step = _Step.address;
      });
    }
  }

  // ------------------------------------------------------------------ chain

  void _pickChain(CrossChainRoutePair route) {
    final stable = ref.read(settingsNotifierProvider).stableBalanceEnabled;
    bool supports(CrossChainFunding f) =>
        routeSupportsFunding(route, f, usdbTokenIdentifier: _usdbId);
    CrossChainFunding? funding;
    if (stable && supports(CrossChainFunding.usdb)) {
      funding = CrossChainFunding.usdb;
    } else if (supports(CrossChainFunding.bitcoin)) {
      funding = CrossChainFunding.bitcoin;
    } else if (supports(CrossChainFunding.usdb)) {
      funding = CrossChainFunding.usdb;
    }
    setState(() {
      _route = route;
      _funding = funding;
      _error = null;
      _step = _Step.source;
    });
  }

  // ----------------------------------------------------------------- amount

  void _toAmount() {
    setState(() {
      _error = null;
      _step = _Step.amount;
    });
    if (_funding == CrossChainFunding.bitcoin) _loadRate();
  }

  Future<void> _loadRate() async {
    try {
      final rate = await ref.read(btcToUsdRateProvider.future);
      if (mounted) setState(() => _btcUsdRate = rate);
    } catch (e) {
      LoggerService.warn('BTC/USD rate unavailable: ${e.runtimeType}');
    }
  }

  /// The amount in base units of the funding asset, or null with [_error] set.
  Future<BigInt?> _amountBase() async {
    final usd = parseDecimalToBase(_amountController.text, 6);
    if (usd == null || usd <= BigInt.zero) {
      setState(() => _error = _l10n.sendUsdtAmountInvalid);
      return null;
    }
    if (_funding == CrossChainFunding.usdb) return usd;
    var rate = _btcUsdRate;
    if (rate == null) {
      try {
        rate = await ref.read(btcToUsdRateProvider.future);
        _btcUsdRate = rate;
      } catch (_) {
        rate = null;
      }
    }
    if (rate == null || rate <= 0) {
      if (mounted) setState(() => _error = _l10n.sendUsdtRateUnavailable);
      return null;
    }
    return satsForUsd(usd, rate);
  }

  bool _hasEnough(BigInt amount) {
    if (_funding == CrossChainFunding.usdb) {
      final usdb = ref.read(usdbBalanceProvider).valueOrNull ?? 0;
      return BigInt.from((usdb * 1000000).floor()) >= amount;
    }
    final sats = ref.read(balanceNotifierProvider).valueOrNull ?? 0;
    return BigInt.from(sats) >= amount;
  }

  Future<void> _getQuote() async {
    if (_busy) return;
    final route = _route;
    final funding = _funding;
    final details = _details;
    if (route == null || funding == null || details == null) return;
    setState(() => _error = null);
    final amount = await _amountBase();
    if (amount == null || !mounted) return;
    if (!_hasEnough(amount)) {
      setState(() => _error = _l10n.sendUsdtAmountInsufficient);
      return;
    }
    final limits = _service.checkSend(
      route,
      funding,
      amount,
      btcUsdRate: _btcUsdRate,
    );
    if (!limits.allowed) {
      setState(() {
        _error = crossChainErrorText(
          _l10n,
          limits.status == CrossChainLimitStatus.tooLarge
              ? CrossChainErrorKind.amountTooLarge
              : CrossChainErrorKind.amountTooSmall,
        );
      });
      return;
    }
    setState(() => _step = _Step.quoting);
    try {
      final quote = await _service.prepareSend(
        address: details.address,
        route: route,
        funding: funding,
        amount: amount,
        btcUsdRate: _btcUsdRate,
      );
      if (!mounted) return;
      setState(() {
        _quote = quote;
        _quoteChanged = false;
        _needsNewQuote = false;
        _step = _Step.review;
      });
      _startTick();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = _errorText(e);
        _step = _Step.amount;
      });
    }
  }

  // ------------------------------------------------------------------ quote

  void _startTick() {
    _tick?.cancel();
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      final quote = _quote;
      if (quote == null) return;
      if (!_sending &&
          !_refreshing &&
          !_needsNewQuote &&
          _service.isExpired(quote)) {
        _refreshQuote();
      } else {
        setState(() {});
      }
    });
  }

  void _stopTick() {
    _tick?.cancel();
    _tick = null;
  }

  /// Gets a fresh quote when the shown one is about to lapse (or the user
  /// asked for one after a failure). The user sees the new numbers before
  /// they can send.
  Future<void> _refreshQuote() async {
    final old = _quote;
    if (old == null || _refreshing || _sending) return;
    setState(() {
      _refreshing = true;
      _error = null;
    });
    try {
      final fresh =
          _needsNewQuote
              ? await _service.prepareSend(
                address: old.recipientAddress,
                route: old.route,
                funding: old.funding,
                amount: old.requestedAmount,
                feePolicy: old.feePolicy,
                maxSlippageBps: old.maxSlippageBps,
                btcUsdRate: _btcUsdRate,
              )
              : await _service.refreshIfExpired(old, btcUsdRate: _btcUsdRate);
      if (!mounted) return;
      setState(() {
        _quote = fresh;
        _refreshing = false;
        _needsNewQuote = false;
        _quoteChanged =
            !identical(fresh, old) &&
            (fresh.estimatedOut != old.estimatedOut ||
                fresh.feeAmount != old.feeAmount ||
                fresh.amountIn != old.amountIn);
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _refreshing = false;
        _needsNewQuote = true;
        _error = _errorText(e);
      });
    }
  }

  // ------------------------------------------------------------------- send

  Future<void> _send() async {
    final quote = _quote;
    if (quote == null || _sending || _refreshing) return;
    if (_needsNewQuote || _service.isExpired(quote)) {
      await _refreshQuote();
      return;
    }
    final pinOk = await sabiConfirmPin(
      context,
      ref.read(secureStorageServiceProvider),
      message: _l10n.sendUsdtPinMessage,
    );
    if (!pinOk || !mounted) return;
    // The PIN sheet can take a while: never send a lapsed quote.
    if (_service.isExpired(quote)) {
      await _refreshQuote();
      return;
    }
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      final payment = await _service.sendPrepared(quote);
      if (!mounted) return;
      _stopTick();
      setState(() {
        _sending = false;
        _outcome = _Outcome.sent;
        _step = _Step.result;
      });
      HapticFeedback.mediumImpact();
      _refreshBalances();
      _trackOrder(payment.id);
    } on CrossChainSendUnknownOutcomeException {
      if (!mounted) return;
      _stopTick();
      setState(() {
        _sending = false;
        _outcome = _Outcome.unknown;
        _step = _Step.result;
      });
      _refreshBalances();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _sending = false;
        _error = _errorText(e);
        // A USDB-funded quote can only be submitted once.
        if (!quote.retrySafe || e is CrossChainQuoteExpiredException) {
          _needsNewQuote = true;
        }
      });
    }
  }

  void _refreshBalances() {
    try {
      ref.invalidate(usdbBalanceProvider);
      ref.read(balanceNotifierProvider.notifier).refresh();
    } catch (e) {
      LoggerService.warn('Balance refresh failed: ${e.runtimeType}');
    }
  }

  /// Follows the order until its status is final.
  void _trackOrder(String paymentId) {
    Future<void> check() async {
      try {
        final order = await _service.getOrder(paymentId);
        if (!mounted) return;
        setState(() => _order = order);
        if (order != null && order.status.isFinal) {
          _poll?.cancel();
          _refreshBalances();
          if (order.status == CrossChainOrderStatus.completed) {
            HapticFeedback.heavyImpact();
          }
        }
      } catch (e) {
        LoggerService.warn('Order status check failed: ${e.runtimeType}');
      }
    }

    _poll?.cancel();
    _poll = Timer.periodic(const Duration(seconds: 5), (_) => check());
    check();
  }

  // ------------------------------------------------------------------ build

  @override
  Widget build(BuildContext context) {
    final l10n = _l10n;
    return PopScope(
      canPop: _step == _Step.address && !_busy,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _back();
      },
      child: Scaffold(
        backgroundColor: AppColors.bgCanvas,
        body: SafeArea(
          child: Column(
            children: [
              SabiTopBar(title: l10n.sendUsdtTitle, onBack: _back),
              Expanded(
                child: Stack(
                  children: [
                    SingleChildScrollView(
                      keyboardDismissBehavior:
                          ScrollViewKeyboardDismissBehavior.onDrag,
                      padding: EdgeInsets.fromLTRB(20.w, 8.h, 20.w, 32.h),
                      child: switch (_step) {
                        _Step.address => _addressStep(l10n),
                        _Step.chain => _chainStep(l10n),
                        _Step.source => _sourceStep(l10n),
                        _Step.amount || _Step.quoting => _amountStep(l10n),
                        _Step.review => _reviewStep(l10n),
                        _Step.result => _resultStep(l10n),
                      },
                    ),
                    if (_step == _Step.result &&
                        _order?.status == CrossChainOrderStatus.completed)
                      const Positioned.fill(
                        child: IgnorePointer(child: Confetti()),
                      ),
                  ],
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
        key: const ValueKey('send_usdt_error'),
        message: error,
        icon: Iconsax.info_circle,
        tone: SabiTone.red,
      ),
    );
  }

  // ---- steps

  Widget _addressStep(AppLocalizations l10n) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(l10n.sendUsdtAddressTitle, style: AppText.h2),
        SizedBox(height: 8.h),
        Text(l10n.sendUsdtAddressHelp, style: AppText.body),
        SizedBox(height: 20.h),
        SabiTextField(
          key: const ValueKey('send_usdt_address_field'),
          controller: _addressController,
          hint: l10n.sendUsdtAddressHint,
          maxLines: 3,
          minLines: 1,
          onChanged: (_) {
            if (_error != null) setState(() => _error = null);
          },
          suffix: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton(
                key: const ValueKey('send_usdt_paste'),
                tooltip: l10n.sendUsdtPaste,
                icon: Icon(
                  Iconsax.clipboard_text,
                  size: 20.sp,
                  color: AppColors.textSecondary,
                ),
                onPressed: _checkingAddress ? null : _paste,
              ),
              IconButton(
                key: const ValueKey('send_usdt_scan'),
                tooltip: l10n.sendUsdtScan,
                icon: Icon(
                  Iconsax.scan,
                  size: 20.sp,
                  color: AppColors.textSecondary,
                ),
                onPressed: _checkingAddress ? null : _scan,
              ),
            ],
          ),
        ),
        _errorNotice(),
        SizedBox(height: 24.h),
        SabiPrimaryButton(
          key: const ValueKey('send_usdt_continue'),
          label:
              _checkingAddress
                  ? l10n.sendUsdtCheckingAddress
                  : l10n.sendUsdtContinue,
          loading: _checkingAddress,
          onPressed: _checkingAddress ? null : _checkAddress,
        ),
      ],
    );
  }

  String? _limitsLabel(
    CrossChainRoutePair route, {
    CrossChainFunding? funding,
  }) {
    final bounds = routeUsdBounds(
      route,
      funding: funding,
      usdbTokenIdentifier: _usdbId,
    );
    final l10n = _l10n;
    final min = bounds.min;
    final max = bounds.max;
    if (min != null && max != null) {
      return l10n.sendUsdtLimits(formatUsdCents(min), formatUsdCents(max));
    }
    if (min != null) return l10n.sendUsdtLimitsMin(formatUsdCents(min));
    return null;
  }

  Widget _chainStep(AppLocalizations l10n) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(l10n.sendUsdtChainTitle, style: AppText.h2),
        SizedBox(height: 12.h),
        SabiNotice(
          message: l10n.sendUsdtChainWarning,
          icon: Iconsax.warning_2,
          tone: SabiTone.yellow,
        ),
        SizedBox(height: 16.h),
        for (final route in _routes) ...[
          SabiCard(
            key: ValueKey('send_usdt_chain_${route.chain.toLowerCase()}'),
            onTap: () => _pickChain(route),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(chainLabel(route.chain), style: AppText.title),
                      if (_limitsLabel(route) case final label?) ...[
                        SizedBox(height: 4.h),
                        Text(label, style: AppText.label),
                      ],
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
      ],
    );
  }

  Widget _sourceTile({
    required Key key,
    required CrossChainFunding funding,
    required String title,
    required String balance,
    required bool supported,
  }) {
    final selected = _funding == funding && supported;
    final l10n = _l10n;
    return Opacity(
      opacity: supported ? 1 : 0.5,
      child: SabiCard(
        key: key,
        onTap: supported ? () => setState(() => _funding = funding) : null,
        borderColor: selected ? AppColors.textPrimary : null,
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: AppText.title),
                  SizedBox(height: 4.h),
                  Text(
                    supported
                        ? l10n.sendUsdtSourceBalance(balance)
                        : l10n.sendUsdtSourceUnavailable,
                    style: AppText.label,
                  ),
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
      ),
    );
  }

  Widget _sourceStep(AppLocalizations l10n) {
    final route = _route!;
    final sats = ref.watch(balanceNotifierProvider).valueOrNull ?? 0;
    final usdb = ref.watch(usdbBalanceProvider).valueOrNull ?? 0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(l10n.sendUsdtSourceTitle, style: AppText.h2),
        SizedBox(height: 16.h),
        _sourceTile(
          key: const ValueKey('send_usdt_source_usdb'),
          funding: CrossChainFunding.usdb,
          title: l10n.sendUsdtSourceUsdb,
          balance: '\$${sabiGroup(usdb, decimals: 2)}',
          supported: routeSupportsFunding(
            route,
            CrossChainFunding.usdb,
            usdbTokenIdentifier: _usdbId,
          ),
        ),
        SizedBox(height: 10.h),
        _sourceTile(
          key: const ValueKey('send_usdt_source_bitcoin'),
          funding: CrossChainFunding.bitcoin,
          title: l10n.sendUsdtSourceBitcoin,
          balance: '${sabiGroup(sats)} sats',
          supported: routeSupportsFunding(
            route,
            CrossChainFunding.bitcoin,
            usdbTokenIdentifier: _usdbId,
          ),
        ),
        SizedBox(height: 24.h),
        SabiPrimaryButton(
          key: const ValueKey('send_usdt_source_continue'),
          label: l10n.sendUsdtContinue,
          onPressed: _funding == null ? null : _toAmount,
        ),
      ],
    );
  }

  Widget _amountStep(AppLocalizations l10n) {
    final quoting = _step == _Step.quoting;
    final route = _route!;
    final limits = _limitsLabel(route, funding: _funding);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(l10n.sendUsdtAmountTitle, style: AppText.h2),
        SizedBox(height: 8.h),
        Text(
          '${chainLabel(route.chain)} · ${route.asset}',
          style: AppText.label,
        ),
        SizedBox(height: 16.h),
        AbsorbPointer(
          absorbing: quoting,
          child: SabiTextField(
            key: const ValueKey('send_usdt_amount_field'),
            controller: _amountController,
            hint: l10n.sendUsdtAmountHint,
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
        if (limits != null) ...[
          SizedBox(height: 8.h),
          Text(
            limits,
            key: const ValueKey('send_usdt_limits'),
            style: AppText.label,
          ),
        ],
        _errorNotice(),
        SizedBox(height: 24.h),
        SabiPrimaryButton(
          key: const ValueKey('send_usdt_get_quote'),
          label: quoting ? l10n.sendUsdtGettingQuote : l10n.sendUsdtGetQuote,
          loading: quoting,
          onPressed: quoting ? null : _getQuote,
        ),
      ],
    );
  }

  Widget _reviewStep(AppLocalizations l10n) {
    final q = _quote!;
    final usdb = q.funding == CrossChainFunding.usdb;
    final remaining = q.expiresAt.difference(_service.now);
    final busy = _sending || _refreshing;
    final asset = q.route.asset;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SabiAmountHero(
          label: l10n.sendUsdtYouSend,
          amount:
              usdb
                  ? formatBaseUnits(q.amountIn, 6, minFractionDigits: 2)
                  : sabiGroup(q.amountIn.toInt()),
          prefix: usdb ? r'$' : null,
          suffix: usdb ? 'USDB' : 'sats',
        ),
        SizedBox(height: 16.h),
        SabiDetailsCard(
          rows: [
            SabiDetail(
              l10n.sendUsdtRecipientGets,
              '~${formatUsdt(q.estimatedOut, q.decimals)} $asset',
            ),
            SabiDetail(l10n.sendUsdtNetwork, chainLabel(q.route.chain)),
            SabiDetail(
              l10n.sendUsdtFee,
              '${formatUsdt(q.feeAmount, q.decimals)} $asset',
            ),
            if (q.sourceTransferFeeSats > BigInt.zero)
              SabiDetail(
                l10n.sendUsdtTransferFee,
                '${q.sourceTransferFeeSats} sats',
              ),
          ],
        ),
        SizedBox(height: 12.h),
        // The full destination, never shortened, so it can be checked.
        SabiCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(l10n.sendUsdtToAddress, style: AppText.label),
              SizedBox(height: 6.h),
              SelectableText(
                q.recipientAddress,
                key: const ValueKey('send_usdt_review_address'),
                style: AppText.body.copyWith(color: AppColors.textPrimary),
              ),
            ],
          ),
        ),
        SizedBox(height: 12.h),
        Center(
          child: Text(
            _refreshing
                ? l10n.sendUsdtRefreshing
                : l10n.sendUsdtExpiresIn(formatCountdown(remaining)),
            key: const ValueKey('send_usdt_countdown'),
            style: AppText.label,
          ),
        ),
        if (_quoteChanged) ...[
          SizedBox(height: 12.h),
          SabiNotice(
            key: const ValueKey('send_usdt_quote_updated'),
            message: l10n.sendUsdtQuoteUpdated,
            icon: Iconsax.refresh,
            tone: SabiTone.yellow,
          ),
        ],
        SizedBox(height: 12.h),
        SabiNotice(
          key: const ValueKey('send_usdt_warning'),
          message: l10n.sendUsdtIrreversible,
          icon: Iconsax.warning_2,
          tone: SabiTone.red,
        ),
        _errorNotice(),
        SizedBox(height: 24.h),
        SabiPrimaryButton(
          key: const ValueKey('send_usdt_confirm'),
          label:
              _sending
                  ? l10n.sendUsdtSending
                  : _refreshing
                  ? l10n.sendUsdtRefreshing
                  : _needsNewQuote
                  ? l10n.sendUsdtNewQuote
                  : l10n.sendUsdtConfirmButton,
          loading: busy,
          onPressed: busy ? null : _send,
        ),
      ],
    );
  }

  Widget _resultStep(AppLocalizations l10n) {
    final unknown = _outcome == _Outcome.unknown;
    final order = _order;
    final q = _quote;
    final status = order?.status;

    var icon = Iconsax.send_2;
    var tone = SabiTone.orange;
    var title = l10n.sendUsdtPendingTitle;
    var body = l10n.sendUsdtPendingBody;
    if (unknown) {
      icon = Iconsax.info_circle;
      tone = SabiTone.yellow;
      title = l10n.sendUsdtUnknownTitle;
      body = l10n.sendUsdtUnknownBody;
    } else if (order != null && status != null) {
      switch (status) {
        case CrossChainOrderStatus.completed:
          icon = Iconsax.tick_circle;
          tone = SabiTone.green;
          title = l10n.sendUsdtDeliveredTitle;
          body = l10n.sendUsdtDeliveredBody(
            formatUsdt(order.shownAmount, order.decimals),
            chainLabel(order.chain),
          );
        case CrossChainOrderStatus.refundPending:
          icon = Iconsax.refresh;
          tone = SabiTone.yellow;
          title = l10n.sendUsdtRefundingTitle;
          body = l10n.sendUsdtRefundingBody;
        case CrossChainOrderStatus.refunded:
          icon = Iconsax.refresh;
          tone = SabiTone.yellow;
          title = l10n.sendUsdtRefundedTitle;
          body = l10n.sendUsdtRefundedBody;
        case CrossChainOrderStatus.failed:
          icon = Iconsax.close_circle;
          tone = SabiTone.red;
          title = l10n.sendUsdtFailedTitle;
          body = l10n.sendUsdtFailedBody;
        case CrossChainOrderStatus.inProgress:
          break;
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(height: 24.h),
        Center(child: SabiToneIcon(icon: icon, tone: tone, size: 72.w)),
        SizedBox(height: 20.h),
        Text(
          title,
          key: const ValueKey('send_usdt_result_title'),
          textAlign: TextAlign.center,
          style: AppText.h2,
        ),
        SizedBox(height: 10.h),
        Text(
          body,
          key: const ValueKey('send_usdt_result_body'),
          textAlign: TextAlign.center,
          style: AppText.body,
        ),
        if (q != null && !unknown) ...[
          SizedBox(height: 20.h),
          SabiDetailsCard(
            rows: [
              SabiDetail(
                l10n.sendUsdtRecipientGets,
                '~${formatUsdt(order?.shownAmount ?? q.estimatedOut, q.decimals)} ${q.route.asset}',
              ),
              SabiDetail(l10n.sendUsdtNetwork, chainLabel(q.route.chain)),
            ],
          ),
        ],
        SizedBox(height: 28.h),
        SabiPrimaryButton(
          key: const ValueKey('send_usdt_done'),
          label: l10n.sendUsdtDone,
          onPressed: _done,
        ),
      ],
    );
  }
}
