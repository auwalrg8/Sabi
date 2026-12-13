import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:iconsax/iconsax.dart';
import 'package:sabi_wallet/core/constants/colors.dart';
import 'package:sabi_wallet/core/services/secure_storage_service.dart';
import 'package:sabi_wallet/core/theme/app_theme.dart';
import 'package:sabi_wallet/core/widgets/sabi/sabi.dart';
import 'package:sabi_wallet/core/widgets/sabi/sabi_pin_sheet.dart';
import 'package:sabi_wallet/services/breez_spark_service.dart';
import 'package:sabi_wallet/services/payment_error_messages.dart';

import '../../data/models/models.dart';
import '../../services/vtu_service.dart';
import '../providers/vtu_providers.dart';
import '../widgets/bill_widgets.dart';
import 'vtu_success_screen.dart';

class VtuConfirmScreen extends ConsumerStatefulWidget {
  final VtuServiceType serviceType;
  final String recipient;
  final double amountNaira;
  final NetworkProvider? network;
  final String? networkCode;
  final DataPlan? dataPlan;
  final ElectricityProvider? electricityProvider;
  final MeterType? meterType;
  final String? variationId; // For live API data plans
  final CableTvProvider? cableTvProvider;
  final String? cableTvPlanName;
  final String? phone; // Contact phone for notifications

  const VtuConfirmScreen({
    super.key,
    required this.serviceType,
    required this.recipient,
    required this.amountNaira,
    this.network,
    this.networkCode,
    this.dataPlan,
    this.electricityProvider,
    this.meterType,
    this.variationId,
    this.cableTvProvider,
    this.cableTvPlanName,
    this.phone,
  });

  @override
  ConsumerState<VtuConfirmScreen> createState() => _VtuConfirmScreenState();
}

class _VtuConfirmScreenState extends ConsumerState<VtuConfirmScreen> {
  /// Same rule as the send flow: purchases above this need the app PIN.
  static const double _pinThresholdNaira = 10000;

  bool _isProcessing = false;

  /// Set once the PIN has been entered, so "Try again" doesn't ask again.
  bool _pinVerified = false;
  bool _infoLoaded = false;
  int _amountSats = 0;
  int _userBalance = 0;
  String? _errorMessage;

  bool get _hasSufficientBalance => _userBalance >= _amountSats;

  @override
  void initState() {
    super.initState();
    _loadPaymentInfo();
  }

  Future<void> _loadPaymentInfo() async {
    setState(() {
      _infoLoaded = false;
      _errorMessage = null;
    });
    try {
      final sats = await VtuService.nairaToSats(widget.amountNaira);
      final balance = await BreezSparkService.getBalance();
      if (!mounted) return;
      setState(() {
        _amountSats = sats;
        _userBalance = balance;
        _infoLoaded = true;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _errorMessage =
            'Couldn\'t load the Bitcoin price or your balance. Check your connection.';
      });
    }
  }

  String get _serviceTitle {
    switch (widget.serviceType) {
      case VtuServiceType.airtime:
        return '${widget.network?.label ?? ''} Airtime'.trim();
      case VtuServiceType.data:
        return '${widget.network?.label ?? ''} Data'.trim();
      case VtuServiceType.electricity:
        return '${widget.electricityProvider?.shortName ?? ''} Electricity'
            .trim();
      case VtuServiceType.cableTv:
        return '${widget.cableTvProvider?.label ?? ''} Cable TV'.trim();
    }
  }

  /// "airtime", "data bundle", "electricity token", "subscription".
  String get _deliverable => switch (widget.serviceType) {
    VtuServiceType.airtime => 'airtime',
    VtuServiceType.data => 'data bundle',
    VtuServiceType.electricity => 'electricity token',
    VtuServiceType.cableTv => 'subscription',
  };

  String get _recipientLabel => switch (widget.serviceType) {
    VtuServiceType.electricity => 'Meter number',
    VtuServiceType.cableTv => 'Smartcard number',
    _ => 'Phone number',
  };

  Future<void> _processPayment() async {
    if (_isProcessing || !_infoLoaded) return;
    if (!_hasSufficientBalance) {
      _showInsufficientBalance();
      return;
    }

    if (widget.amountNaira > _pinThresholdNaira && !_pinVerified) {
      final ok = await sabiConfirmPin(
        context,
        ref.read(secureStorageServiceProvider),
        message:
            'Bill payments above ${billNaira(_pinThresholdNaira)} need your app PIN.',
      );
      if (!ok || !mounted) return;
      _pinVerified = true;
    }

    HapticFeedback.mediumImpact();
    setState(() {
      _isProcessing = true;
      _errorMessage = null;
    });

    try {
      // Pre-validation: check liquidity & balance again
      await VtuService.validateTransaction(widget.amountNaira);

      VtuOrder completedOrder;

      switch (widget.serviceType) {
        case VtuServiceType.airtime:
          completedOrder = await VtuService.processAirtimePurchase(
            phone: widget.recipient,
            networkCode: widget.networkCode ?? widget.network?.code ?? 'mtn',
            amountNaira: widget.amountNaira,
          );

        case VtuServiceType.data:
          completedOrder = await VtuService.processDataPurchase(
            phone: widget.recipient,
            networkCode: widget.networkCode ?? widget.network?.code ?? 'mtn',
            variationId: widget.variationId ?? widget.dataPlan?.id ?? '',
            amountNaira: widget.amountNaira,
            planName: widget.dataPlan?.name ?? 'Data Bundle',
          );

        case VtuServiceType.electricity:
          completedOrder = await VtuService.processElectricityPurchase(
            meterNumber: widget.recipient,
            discoCode: widget.electricityProvider?.code ?? '',
            meterType: widget.meterType?.code ?? 'prepaid',
            amountNaira: widget.amountNaira,
          );

        case VtuServiceType.cableTv:
          completedOrder = await VtuService.processCableTvPurchase(
            smartcardNumber: widget.recipient,
            providerCode: widget.cableTvProvider?.code ?? '',
            variationId: widget.variationId ?? '',
            amountNaira: widget.amountNaira,
            planName: widget.cableTvPlanName ?? 'Cable TV Subscription',
            phone: widget.phone ?? '',
          );
      }

      ref.read(vtuOrdersProvider.notifier).refresh();
      if (!mounted) return;

      Navigator.pushReplacement(
        context,
        MaterialPageRoute(
          builder: (_) => VtuSuccessScreen(order: completedOrder),
        ),
      );
      return;
    } on InsufficientBalanceException catch (e) {
      _fail('You need ${sabiSats(e.required)} for this purchase.');
      setState(() => _userBalance = e.available);
      _showInsufficientBalance();
    } on PaymentFailedException catch (e) {
      final friendly = _friendly(e.message);
      _fail(friendly);
      _showProblem(
        icon: Iconsax.close_circle,
        tone: SabiTone.red,
        title: 'Payment didn\'t go through',
        message:
            'The Lightning payment couldn\'t be completed. No money left your wallet.',
        detail: friendly,
        retry: true,
      );
    } on VtuDeliveryException catch (e) {
      // VtuService delivers before it pays, so a delivery failure means the
      // wallet was never charged.
      _fail(e.message);
      if (e.isVtuLiquidityIssue || e.isServiceUnavailable) {
        _showProblem(
          icon: Iconsax.clock,
          tone: SabiTone.yellow,
          title: 'Service temporarily unavailable',
          message:
              'Our provider can\'t deliver $_deliverable right now. You weren\'t charged. Please try again later.',
          detail: e.message,
          retry: e.isServiceUnavailable,
        );
      } else {
        _showProblem(
          icon: Iconsax.warning_2,
          tone: SabiTone.red,
          title: 'Couldn\'t deliver your $_deliverable',
          message:
              'The provider rejected this order, so you weren\'t charged. Check the details and try again.',
          detail: e.message,
          retry: e.isRecoverable,
        );
      }
    } on VtuNetworkException catch (e) {
      _fail(e.message);
      _showProblem(
        icon: Iconsax.wifi,
        tone: SabiTone.yellow,
        title: 'Connection problem',
        message:
            'We couldn\'t reach the service. Check your internet connection and try again.',
        detail: e.message,
        retry: true,
      );
    } on VtuServiceException catch (e) {
      _fail(e.message);
      _showProblem(
        icon: Iconsax.warning_2,
        tone: SabiTone.yellow,
        title: 'Service unavailable',
        message:
            'Something went wrong with the bills service. Check your order history before trying again.',
        detail: e.message,
        retry: true,
      );
    } catch (e) {
      _fail(_friendly(e));
    }
  }

  /// One short, user-safe sentence for a raw payment error (Phase 1
  /// [friendlyPaymentError]); SDK and exception text never reach the user.
  String _friendly(Object? error) => friendlyPaymentError(
    error,
    mayStillBeProcessing: BreezSparkService.paymentMayStillBeProcessingMessage,
  );

  void _fail(String message) {
    if (!mounted) return;
    setState(() {
      _isProcessing = false;
      _errorMessage = message;
    });
  }

  void _showInsufficientBalance() {
    if (!mounted) return;
    final shortfall = (_amountSats - _userBalance).clamp(0, _amountSats);
    showModalBottomSheet<void>(
      context: context,
      builder:
          (sheetContext) => _ProblemSheet(
            icon: Iconsax.wallet_2,
            tone: SabiTone.orange,
            title: 'Not enough balance',
            message:
                'You need ${sabiSats(_amountSats)} but have ${sabiSats(_userBalance)}. Add ${sabiSats(shortfall)} to continue.',
            primaryLabel: 'Add funds',
            onPrimary: () {
              Navigator.pop(sheetContext);
              Navigator.popUntil(context, (route) => route.isFirst);
            },
            secondaryLabel: 'Cancel',
            onSecondary: () => Navigator.pop(sheetContext),
          ),
    );
  }

  void _showProblem({
    required IconData icon,
    required SabiTone tone,
    required String title,
    required String message,
    String? detail,
    bool retry = false,
  }) {
    if (!mounted) return;
    showModalBottomSheet<void>(
      context: context,
      builder:
          (sheetContext) => _ProblemSheet(
            icon: icon,
            tone: tone,
            title: title,
            message: message,
            detail: detail,
            primaryLabel: retry ? 'Try again' : 'OK',
            onPrimary: () {
              Navigator.pop(sheetContext);
              if (retry) _processPayment();
            },
            secondaryLabel: retry ? 'Cancel' : null,
            onSecondary: retry ? () => Navigator.pop(sheetContext) : null,
          ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final rows = <SabiDetail>[
      SabiDetail('Service', _serviceTitle),
      SabiDetail(_recipientLabel, widget.recipient),
      if (widget.electricityProvider != null)
        SabiDetail('Company', widget.electricityProvider!.label),
      if (widget.dataPlan != null)
        SabiDetail(
          'Plan',
          '${widget.dataPlan!.dataAmount} · ${widget.dataPlan!.validity}',
        ),
      if (widget.cableTvPlanName != null)
        SabiDetail('Package', widget.cableTvPlanName!),
      if (widget.meterType != null)
        SabiDetail('Meter type', widget.meterType!.label),
      if (widget.serviceType == VtuServiceType.cableTv &&
          (widget.phone ?? '').isNotEmpty)
        SabiDetail('SMS receipt to', widget.phone!),
      SabiDetail('Amount', billNaira(widget.amountNaira)),
      SabiDetail('Paid with', 'Lightning (sats)'),
    ];

    final String buttonLabel;
    final VoidCallback? onPressed;
    if (!_infoLoaded) {
      buttonLabel = 'Pay ${billNaira(widget.amountNaira)}';
      onPressed = null;
    } else if (!_hasSufficientBalance) {
      buttonLabel = 'Not enough balance';
      onPressed = _showInsufficientBalance;
    } else {
      buttonLabel = 'Pay ${billNaira(widget.amountNaira)}';
      onPressed = _processPayment;
    }

    return PopScope(
      canPop: !_isProcessing,
      child: BillScaffold(
        title: 'Confirm purchase',
        showHistory: false,
        bottom: SabiButton(
          label: buttonLabel,
          icon: _hasSufficientBalance || !_infoLoaded ? Iconsax.flash_1 : null,
          secondary: _infoLoaded && !_hasSufficientBalance,
          loading: _isProcessing,
          onPressed: onPressed,
        ),
        children: [
          SabiAmountHero(
            label: 'You pay',
            prefix: '₦',
            amount: sabiGroup(
              widget.amountNaira,
              decimals: widget.amountNaira % 1 == 0 ? 0 : 2,
            ),
            secondary:
                _infoLoaded ? '≈ ${sabiSats(_amountSats)}' : 'Getting rate…',
          ),
          SizedBox(height: 16.h),
          SabiDetailsCard(rows: rows),
          SizedBox(height: 12.h),
          _BalanceRow(
            loaded: _infoLoaded,
            balance: _userBalance,
            sufficient: _hasSufficientBalance,
          ),
          SizedBox(height: 12.h),
          SabiNotice(
            icon: Iconsax.shield_tick,
            tone: SabiTone.green,
            message:
                'Delivered first, then paid: sats only leave your wallet after your $_deliverable is delivered.',
          ),
          if (_errorMessage != null) ...[
            SizedBox(height: 12.h),
            SabiNotice(
              icon: Iconsax.info_circle,
              tone: SabiTone.red,
              message: _errorMessage!,
            ),
            if (!_infoLoaded) ...[
              SizedBox(height: 4.h),
              Align(
                alignment: Alignment.centerLeft,
                child: BillLinkButton(
                  label: 'Retry',
                  icon: Iconsax.refresh,
                  onTap: _loadPaymentInfo,
                ),
              ),
            ],
          ],
        ],
      ),
    );
  }
}

class _BalanceRow extends StatelessWidget {
  const _BalanceRow({
    required this.loaded,
    required this.balance,
    required this.sufficient,
  });

  final bool loaded;
  final int balance;
  final bool sufficient;

  @override
  Widget build(BuildContext context) {
    return SabiCard(
      padding: EdgeInsets.symmetric(horizontal: 16.w, vertical: 14.h),
      child: Row(
        children: [
          const SabiToneIcon(icon: Iconsax.wallet_2, tone: SabiTone.neutral),
          SizedBox(width: 12.w),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Wallet balance', style: AppText.label),
                SizedBox(height: 2.h),
                Text(loaded ? sabiSats(balance) : '…', style: AppText.title),
              ],
            ),
          ),
          if (loaded)
            SabiBadge(
              label: sufficient ? 'Enough' : 'Not enough',
              tone: sufficient ? SabiTone.green : SabiTone.red,
            ),
        ],
      ),
    );
  }
}

/// Bottom sheet explaining why a purchase didn't complete.
class _ProblemSheet extends StatelessWidget {
  const _ProblemSheet({
    required this.icon,
    required this.tone,
    required this.title,
    required this.message,
    required this.primaryLabel,
    required this.onPrimary,
    this.detail,
    this.secondaryLabel,
    this.onSecondary,
  });

  final IconData icon;
  final SabiTone tone;
  final String title;
  final String message;
  final String? detail;
  final String primaryLabel;
  final VoidCallback onPrimary;
  final String? secondaryLabel;
  final VoidCallback? onSecondary;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(24.w, 28.h, 24.w, 20.h),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SabiToneIcon(icon: icon, tone: tone, size: 56.w),
            SizedBox(height: 16.h),
            Text(title, style: AppText.h2, textAlign: TextAlign.center),
            SizedBox(height: 8.h),
            Text(message, style: AppText.body, textAlign: TextAlign.center),
            if (detail != null && detail!.trim().isNotEmpty) ...[
              SizedBox(height: 12.h),
              Container(
                width: double.infinity,
                padding: EdgeInsets.all(12.w),
                decoration: BoxDecoration(
                  color: AppColors.surfaceSoft,
                  borderRadius: BorderRadius.circular(AppRadius.sm),
                  border: Border.all(color: AppColors.line),
                ),
                child: Text(
                  detail!,
                  style: AppText.caption,
                  textAlign: TextAlign.center,
                  maxLines: 4,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
            SizedBox(height: 22.h),
            SabiButton(label: primaryLabel, onPressed: onPrimary),
            if (secondaryLabel != null) ...[
              SizedBox(height: 10.h),
              SabiButton(
                label: secondaryLabel!,
                secondary: true,
                onPressed: onSecondary,
              ),
            ],
          ],
        ),
      ),
    );
  }
}
