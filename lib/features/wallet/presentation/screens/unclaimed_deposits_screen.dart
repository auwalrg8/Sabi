import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:breez_sdk_spark_flutter/breez_sdk_spark.dart';
import 'package:sabi_wallet/core/constants/colors.dart';
import 'package:sabi_wallet/core/theme/app_theme.dart';
import 'package:sabi_wallet/core/widgets/sabi/sabi.dart';
import 'package:sabi_wallet/features/wallet/presentation/widgets/mempool_link_button.dart';
import 'package:sabi_wallet/l10n/app_localizations.dart';
import 'package:sabi_wallet/services/breez_spark_service.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:sabi_wallet/core/services/logger_service.dart';

class UnclaimedDepositsScreen extends ConsumerStatefulWidget {
  const UnclaimedDepositsScreen({super.key});

  @override
  ConsumerState<UnclaimedDepositsScreen> createState() =>
      _UnclaimedDepositsScreenState();
}

class _UnclaimedDepositsScreenState
    extends ConsumerState<UnclaimedDepositsScreen> {
  List<DepositInfo>? _deposits;
  bool _loading = true;
  String? _error;
  RecommendedFees? _recommendedFees;
  Box? _claimsBox;
  Map<String, dynamic> _claimsMeta = {};

  StreamSubscription<void>? _depositEventsSub;

  @override
  void initState() {
    super.initState();
    _loadDeposits();
    // Reload when the SDK reports deposits detected, claimed or unclaimed.
    _depositEventsSub = BreezSparkService.depositsChanged.listen((_) {
      if (mounted && !_loading) _loadDeposits();
    });
  }

  @override
  void dispose() {
    _depositEventsSub?.cancel();
    super.dispose();
  }

  Future<void> _loadDeposits() async {
    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      final deposits = await BreezSparkService.listUnclaimedDeposits();
      final fees = await BreezSparkService.getRecommendedFees();
      try {
        await Hive.initFlutter();
        _claimsBox = await Hive.openBox('onchain_claims');
        final keys = _claimsBox!.keys;
        for (final k in keys) {
          final v = _claimsBox!.get(k);
          if (v is Map) _claimsMeta[k.toString()] = Map<String, dynamic>.from(v);
        }
      } catch (e) {
        LoggerService.warn('Failed to open onchain_claims box: $e');
      }
      if (mounted) {
        setState(() {
          _deposits = deposits;
          _recommendedFees = fees;
          _loading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e.toString().replaceAll('Exception: ', '');
          _loading = false;
        });
      }
    }
  }

  void _showSnack(String msg, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg),
        backgroundColor:
            isError ? AppColors.statusDanger : AppColors.statusSuccess,
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  /// Price the claim with the SDK (standard and, when offered, faster
  /// claim), let the user pick, then claim with that exact fee as the cap.
  Future<void> _claimDeposit(DepositInfo deposit) async {
    FetchClaimDepositQuoteResponse quote;
    try {
      quote = await _withProgress(
        BreezSparkService.fetchClaimDepositQuote(
          txid: deposit.txid,
          vout: deposit.vout,
        ),
      );
    } catch (e) {
      final msg = e.toString().toLowerCase();
      _showSnack(
        msg.contains('too small')
            ? 'This deposit is too small to claim at today\'s network fees. '
                'Try again later, or refund it.'
            : 'Could not get a claim fee: ${e.toString().replaceAll('Exception: ', '')}',
        isError: true,
      );
      return;
    }
    if (!mounted) return;

    final choice = await showSabiBottomSheet<ClaimDepositQuote>(
      context: context,
      scrollable: true,
      builder: (_) => _ClaimQuoteSheet(quote: quote),
    );
    if (choice == null) return;

    try {
      final outcome = await _withProgress(
        BreezSparkService.claimDeposit(
          txid: deposit.txid,
          vout: deposit.vout,
          maxFeeSats: choice.feeSats.toInt(),
        ),
      );
      _showSnack(
        outcome is ClaimDepositOutcome_Submitted
            ? 'Claim submitted. The funds will show in your balance shortly.'
            : 'Deposit claimed!',
      );
      _loadDeposits();
    } on ClaimDeferredException catch (e) {
      _showSnack(e.toString(), isError: true);
      _loadDeposits();
    } catch (e) {
      final msg = e.toString();
      _showSnack(
        msg.contains('DepositClaimInProgress') || msg.toLowerCase().contains('in progress')
            ? 'This deposit is already being claimed.'
            : 'Failed to claim: ${msg.replaceAll('Exception: ', '')}',
        isError: true,
      );
    }
  }

  /// Run [future] behind a blocking progress indicator.
  Future<T> _withProgress<T>(Future<T> future) async {
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder:
          (_) => const Center(
            child: CircularProgressIndicator(color: AppColors.textPrimary),
          ),
    );
    try {
      return await future;
    } finally {
      if (mounted) Navigator.of(context, rootNavigator: true).pop();
    }
  }

  Future<void> _refundDeposit(DepositInfo deposit) async {
    // The sheet owns its text controller and resolves to the trimmed
    // address, or null when cancelled.
    final l10n = AppLocalizations.of(context)!;
    final address = await showSabiBottomSheet<String>(
      context: context,
      scrollable: true,
      builder: (_) => _RefundSheet(amountSats: deposit.amountSats),
    );

    if (address != null && address.isNotEmpty) {
      // Check the address before money moves: a typo here loses the deposit.
      final isAddress = await _isBitcoinAddress(address);
      if (!mounted) return;
      if (!isAddress) {
        _showSnack(l10n.invalidBitcoinAddress, isError: true);
        return;
      }
      final feeSatPerVbyte = _recommendedFees?.halfHourFee.toInt() ?? 5;
      final confirmed = await showSabiBottomSheet<bool>(
        context: context,
        scrollable: true,
        builder: (sheetContext) => Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(l10n.depositRefundConfirmTitle, style: AppText.h2),
            SizedBox(height: 8.h),
            Text(
              l10n.depositRefundConfirmBody(
                '${deposit.amountSats}',
                address,
                '$feeSatPerVbyte',
              ),
              style: AppText.body,
            ),
            SizedBox(height: 24.h),
            SabiPrimaryButton(
              label: l10n.confirm,
              onPressed: () => Navigator.pop(sheetContext, true),
            ),
            SizedBox(height: 10.h),
            SabiSecondaryButton(
              label: l10n.cancel,
              onPressed: () => Navigator.pop(sheetContext, false),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
      try {
        await BreezSparkService.refundDeposit(
          txid: deposit.txid,
          vout: deposit.vout,
          destinationAddress: address,
          feeSatPerVbyte: feeSatPerVbyte,
        );
        _showSnack('Refund transaction broadcast!');
        _loadDeposits();
      } catch (e) {
        _showSnack(
          'Refund failed: ${e.toString().replaceAll('Exception: ', '')}',
          isError: true,
        );
      }
    }
  }

  Future<bool> _isBitcoinAddress(String address) async {
    try {
      return await BreezSparkService.parseInput(address)
          is InputType_BitcoinAddress;
    } catch (_) {
      return false;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.bgCanvas,
      body: SafeArea(
        child: Column(
          children: [
            SabiTopBar(
              title: 'Pending Deposits',
              onBack: () => Navigator.pop(context),
              trailing: SabiHeaderButton(
                icon: Icons.refresh_rounded,
                tooltip: 'Refresh',
                onTap: _loadDeposits,
              ),
            ),
            Expanded(child: _buildContent()),
          ],
        ),
      ),
    );
  }

  Widget _buildContent() {
    if (_loading) {
      return Semantics(
        label: 'Loading deposits...',
        child: ListView(
          physics: const NeverScrollableScrollPhysics(),
          padding: EdgeInsets.fromLTRB(20.w, 8.h, 20.w, 32.h),
          children: [
            for (var i = 0; i < 3; i++)
              Padding(
                padding: EdgeInsets.only(bottom: 12.h),
                child: SabiSkeleton(
                  height: 168.h,
                  radius: AppRadius.card,
                ),
              ),
          ],
        ),
      );
    }

    if (_error != null) {
      return Center(
        child: SingleChildScrollView(
          child: SabiEmptyState(
            icon: Icons.error_outline_rounded,
            title: 'Failed to load deposits',
            message: _error!,
            actionLabel: 'Retry',
            onAction: _loadDeposits,
          ),
        ),
      );
    }

    if (_deposits == null || _deposits!.isEmpty) {
      return const Center(
        child: SabiEmptyState(
          icon: Icons.check_circle_outline_rounded,
          title: 'No Pending Deposits',
          message: 'All your on-chain deposits have been claimed',
        ),
      );
    }

    return RefreshIndicator(
      onRefresh: _loadDeposits,
      color: AppColors.textPrimary,
      backgroundColor: AppColors.surfaceCard,
      child: ListView.builder(
        padding: EdgeInsets.fromLTRB(20.w, 8.h, 20.w, 32.h),
        itemCount: _deposits!.length,
        itemBuilder: (context, index) {
          final deposit = _deposits![index];
          return _buildDepositCard(deposit);
        },
      ),
    );
  }

  Widget _buildDepositCard(DepositInfo deposit) {
    String statusText = 'Pending claim';
    Color statusColor = AppColors.accentYellow;

    final key = '${deposit.txid}:${deposit.vout}';
    final meta = _claimsMeta[key];
    if (meta != null && meta is Map) {
      final state = meta['state'] ?? '';
      final lastError = meta['lastError'] ?? meta['lastErrorMsg'] ?? '';
      final attempts = meta['attempts'] ?? 0;
      if (state == 'in_progress') {
        statusText = 'Claim in progress ($attempts attempts)';
        statusColor = AppColors.accentYellow;
      } else if (state == 'failed') {
        statusText = 'Auto-claim failed (${attempts} attempts)';
        statusColor = AppColors.statusDanger;
      } else if (state == 'claimed') {
        statusText = 'Claimed';
        statusColor = AppColors.statusSuccess;
      } else if (state == 'needs_approval') {
        statusText = 'Fee above auto-claim limit - tap Claim to review';
        statusColor = AppColors.accentYellow;
      }
      // If there's a lastError and it's failed, show it below
      if (lastError != null && lastError.toString().isNotEmpty && state == 'failed') {
        statusText = '$statusText: ${lastError.toString().split('\n').first}';
      }
    }

    final l10n = AppLocalizations.of(context)!;
    if (meta == null && !deposit.isMature && deposit.claimError == null) {
      statusText = l10n.depositWaitingConfirmations;
      statusColor = AppColors.textSecondary;
    }

    if (deposit.claimError != null) {
      if (deposit.claimError case DepositClaimError_MaxDepositClaimFeeExceeded _) {
        statusText = 'Fee too high - manual claim needed';
        statusColor = AppColors.accentYellow;
      } else if (deposit.claimError case DepositClaimError_MissingUtxo _) {
        statusText = 'UTXO not found';
        statusColor = AppColors.statusDanger;
      } else if (deposit.claimError case DepositClaimError_Generic _) {
        statusText = 'Claim failed';
        statusColor = AppColors.statusDanger;
      }
    }

    // A refund was made: show it instead of offering claim/refund again.
    final refundPending = deposit.refundState is RefundState_BroadcastPending;
    final refunded = deposit.refundTxId != null && !refundPending;
    if (refunded) {
      statusText = l10n.depositRefundSent;
      statusColor = AppColors.accentYellow;
    } else if (refundPending) {
      statusText = l10n.depositRefundNotBroadcast;
      statusColor = AppColors.statusDanger;
    }

    return Padding(
      padding: EdgeInsets.only(bottom: 12.h),
      child: SabiCard(
        padding: EdgeInsets.all(16.w),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const SabiToneIcon(
                  icon: Icons.currency_bitcoin_rounded,
                  tone: SabiTone.orange,
                ),
                SizedBox(width: 12.w),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${deposit.amountSats} sats',
                        style: AppText.title.copyWith(
                          fontSize: 18.sp,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      SizedBox(height: 2.h),
                      Text(
                        statusText,
                        style: TextStyle(
                          color: statusColor,
                          fontSize: 12.sp,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            SizedBox(height: 12.h),
            Container(
              padding: EdgeInsets.symmetric(horizontal: 12.w, vertical: 10.h),
              decoration: BoxDecoration(
                color: AppColors.surfaceElevated,
                borderRadius: BorderRadius.circular(AppRadius.sm),
              ),
              child: Row(
                children: [
                  Text(
                    'TX: ',
                    style: TextStyle(
                      color: AppColors.textSecondary,
                      fontSize: 11.sp,
                    ),
                  ),
                  Expanded(
                    child: Text(
                      '${deposit.txid.substring(0, 8)}...${deposit.txid.substring(deposit.txid.length - 8)}',
                      style: TextStyle(
                        color: AppColors.textPrimary,
                        fontSize: 11.sp,
                        fontFamily: 'monospace',
                      ),
                    ),
                  ),
                  GestureDetector(
                    onTap: () {
                      Clipboard.setData(ClipboardData(text: deposit.txid));
                      _showSnack('Transaction ID copied');
                    },
                    child: Icon(
                      Icons.copy_rounded,
                      color: AppColors.textSecondary,
                      size: 16.sp,
                    ),
                  ),
                ],
              ),
            ),
            SizedBox(height: 16.h),
            if (refunded)
              MempoolLinkButton(txid: deposit.refundTxId)
            else ...[
              Row(
                children: [
                  Expanded(
                    child: SabiSecondaryButton(
                      label: 'Refund',
                      onPressed: () => _refundDeposit(deposit),
                    ),
                  ),
                  SizedBox(width: 12.w),
                  Expanded(
                    child: SabiPrimaryButton(
                      label: 'Claim',
                      onPressed: () => _claimDeposit(deposit),
                    ),
                  ),
                ],
              ),
              SizedBox(height: 10.h),
              // Confirmations live on the explorer; DepositInfo has no count.
              MempoolLinkButton(txid: deposit.txid),
            ],
          ],
        ),
      ),
    );
  }
}

/// Asks for the Bitcoin address to refund a deposit to. Pops with the
/// trimmed address, or nothing when cancelled.
class _RefundSheet extends StatefulWidget {
  final BigInt amountSats;

  const _RefundSheet({required this.amountSats});

  @override
  State<_RefundSheet> createState() => _RefundSheetState();
}

class _RefundSheetState extends State<_RefundSheet> {
  final _addressController = TextEditingController();

  @override
  void dispose() {
    _addressController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Refund Deposit', style: AppText.h2),
        SizedBox(height: 8.h),
        Text(
          'Amount: ${widget.amountSats} sats',
          style: AppText.body,
        ),
        SizedBox(height: 16.h),
        SabiTextField(
          controller: _addressController,
          hint: 'Enter Bitcoin address',
        ),
        SizedBox(height: 24.h),
        SabiPrimaryButton(
          label: 'Refund',
          onPressed: () {
            final address = _addressController.text.trim();
            if (address.isEmpty) {
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('Enter a valid address')),
              );
              return;
            }
            Navigator.pop(context, address);
          },
        ),
        SizedBox(height: 10.h),
        SabiSecondaryButton(
          label: 'Cancel',
          onPressed: () => Navigator.pop(context),
        ),
      ],
    );
  }
}

/// Lets the user pick between the standard claim and, when the provider
/// offers it, a faster (instant/expedited) claim. Only options available
/// now can be chosen; the others show how many blocks remain.
class _ClaimQuoteSheet extends StatefulWidget {
  final FetchClaimDepositQuoteResponse quote;

  const _ClaimQuoteSheet({required this.quote});

  @override
  State<_ClaimQuoteSheet> createState() => _ClaimQuoteSheetState();
}

class _ClaimQuoteSheetState extends State<_ClaimQuoteSheet> {
  ClaimDepositQuote? _selected;

  bool _availableNow(ClaimDepositQuote q) =>
      widget.quote.confirmations >= q.confirmationsRequired;

  @override
  void initState() {
    super.initState();
    final instant = widget.quote.instant;
    final mature = widget.quote.mature;
    // Default to the fastest option the user can take now.
    if (instant != null && _availableNow(instant)) {
      _selected = instant;
    } else if (_availableNow(mature)) {
      _selected = mature;
    }
  }

  @override
  Widget build(BuildContext context) {
    final quote = widget.quote;
    final instant = quote.instant;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Claim ${quote.amountSats} sats', style: AppText.h2),
        SizedBox(height: 4.h),
        Text(
          '${quote.confirmations} confirmation${quote.confirmations == 1 ? '' : 's'} so far',
          style: AppText.caption.copyWith(color: AppColors.textSecondary),
        ),
        SizedBox(height: 16.h),
        if (instant != null)
          _option(
            instant,
            title: instant.confirmationsRequired == 0 ? 'Instant' : 'Faster',
            subtitle: 'Credited before the standard wait',
          ),
        _option(
          quote.mature,
          title: 'Standard',
          subtitle: 'Lowest fee',
        ),
        SizedBox(height: 16.h),
        SabiPrimaryButton(
          label:
              _selected == null
                  ? 'Not ready yet'
                  : 'Claim for ${_selected!.feeSats} sats fee',
          onPressed:
              _selected == null
                  ? null
                  : () => Navigator.pop(context, _selected),
        ),
        if (_selected == null) ...[
          SizedBox(height: 8.h),
          Text(
            'Check back after the next confirmation (about 10 minutes).',
            style: AppText.caption.copyWith(color: AppColors.textSecondary),
          ),
        ],
      ],
    );
  }

  Widget _option(
    ClaimDepositQuote q, {
    required String title,
    required String subtitle,
  }) {
    final available = _availableNow(q);
    final blocksLeft = q.confirmationsRequired - widget.quote.confirmations;
    final selected = identical(_selected, q);
    final when =
        available
            ? 'Available now'
            : 'Available in $blocksLeft block${blocksLeft == 1 ? '' : 's'} (~${blocksLeft * 10} min)';
    return GestureDetector(
      onTap: available ? () => setState(() => _selected = q) : null,
      child: Opacity(
        opacity: available ? 1 : 0.5,
        child: Container(
          margin: EdgeInsets.only(bottom: 10.h),
          padding: EdgeInsets.all(14.r),
          decoration: BoxDecoration(
            color: AppColors.surfaceElevated,
            borderRadius: BorderRadius.circular(AppRadius.nested),
            border: Border.all(
              color: selected ? AppColors.textPrimary : AppColors.line,
              width: selected ? 2 : 1,
            ),
          ),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: AppText.title),
                    SizedBox(height: 2.h),
                    Text(
                      '$subtitle - $when',
                      style: AppText.caption.copyWith(
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    '${q.isEstimate ? '~' : ''}${q.feeSats} sats fee',
                    style: TextStyle(
                      color: AppColors.textPrimary,
                      fontSize: 13.sp,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  Text(
                    'You get ${q.creditAmountSats}',
                    style: TextStyle(
                      color: AppColors.statusSuccess,
                      fontSize: 12.sp,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
