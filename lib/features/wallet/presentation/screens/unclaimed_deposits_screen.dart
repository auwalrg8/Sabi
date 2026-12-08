import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:breez_sdk_spark_flutter/breez_sdk_spark.dart';
import 'package:sabi_wallet/core/constants/colors.dart';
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
        backgroundColor: isError ? Colors.red : AppColors.accentGreen,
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

    final choice = await showModalBottomSheet<ClaimDepositQuote>(
      context: context,
      backgroundColor: AppColors.surface,
      isScrollControlled: true,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20.r)),
      ),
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
            child: CircularProgressIndicator(color: Color(0xFFF7931A)),
          ),
    );
    try {
      return await future;
    } finally {
      if (mounted) Navigator.of(context, rootNavigator: true).pop();
    }
  }

  Future<void> _refundDeposit(DepositInfo deposit) async {
    final addressController = TextEditingController();
    
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: AppColors.surface,
        title: const Text(
          'Refund Deposit',
          style: TextStyle(color: Colors.white),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Amount: ${deposit.amountSats} sats',
              style: const TextStyle(color: Colors.white),
            ),
            SizedBox(height: 16.h),
            TextField(
              controller: addressController,
              style: const TextStyle(color: Colors.white),
              decoration: InputDecoration(
                hintText: 'Enter Bitcoin address',
                hintStyle: TextStyle(color: AppColors.textSecondary),
                filled: true,
                fillColor: AppColors.background,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12.r),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.orange,
            ),
            onPressed: () {
              if (addressController.text.trim().isEmpty) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Enter a valid address')),
                );
                return;
              }
              Navigator.pop(context, true);
            },
            child: const Text('Refund'),
          ),
        ],
      ),
    );

    if (confirmed == true && addressController.text.trim().isNotEmpty) {
      try {
        final feeSatPerVbyte = _recommendedFees?.halfHourFee.toInt() ?? 5;
        await BreezSparkService.refundDeposit(
          txid: deposit.txid,
          vout: deposit.vout,
          destinationAddress: addressController.text.trim(),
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
    addressController.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        child: Column(
          children: [
            _buildHeader(),
            Expanded(child: _buildContent()),
          ],
        ),
      ),
    );
  }

  Widget _buildHeader() {
    return Container(
      padding: EdgeInsets.fromLTRB(16.w, 16.h, 16.w, 20.h),
      child: Row(
        children: [
          GestureDetector(
            onTap: () {
              HapticFeedback.lightImpact();
              Navigator.pop(context);
            },
            child: Container(
              width: 40.w,
              height: 40.h,
              decoration: BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(12.r),
              ),
              child: Icon(
                Icons.arrow_back,
                color: Colors.white,
                size: 20.sp,
              ),
            ),
          ),
          SizedBox(width: 16.w),
          Expanded(
            child: Text(
              'Pending Deposits',
              style: TextStyle(
                color: Colors.white,
                fontSize: 20.sp,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          IconButton(
            onPressed: _loadDeposits,
            icon: Icon(
              Icons.refresh_rounded,
              color: AppColors.primary,
              size: 24.sp,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildContent() {
    if (_loading) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircularProgressIndicator(
              color: const Color(0xFFF7931A),
              strokeWidth: 2.w,
            ),
            SizedBox(height: 16.h),
            Text(
              'Loading deposits...',
              style: TextStyle(
                color: AppColors.textSecondary,
                fontSize: 14.sp,
              ),
            ),
          ],
        ),
      );
    }

    if (_error != null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.error_outline_rounded,
              color: Colors.red,
              size: 48.sp,
            ),
            SizedBox(height: 16.h),
            Text(
              'Failed to load deposits',
              style: TextStyle(
                color: Colors.white,
                fontSize: 16.sp,
                fontWeight: FontWeight.w600,
              ),
            ),
            SizedBox(height: 8.h),
            Text(
              _error!,
              style: TextStyle(
                color: AppColors.textSecondary,
                fontSize: 13.sp,
              ),
              textAlign: TextAlign.center,
            ),
            SizedBox(height: 16.h),
            TextButton.icon(
              onPressed: _loadDeposits,
              icon: const Icon(Icons.refresh_rounded),
              label: const Text('Retry'),
            ),
          ],
        ),
      );
    }

    if (_deposits == null || _deposits!.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.check_circle_outline_rounded,
              color: AppColors.accentGreen,
              size: 64.sp,
            ),
            SizedBox(height: 16.h),
            Text(
              'No Pending Deposits',
              style: TextStyle(
                color: Colors.white,
                fontSize: 18.sp,
                fontWeight: FontWeight.w600,
              ),
            ),
            SizedBox(height: 8.h),
            Text(
              'All your on-chain deposits have been claimed',
              style: TextStyle(
                color: AppColors.textSecondary,
                fontSize: 14.sp,
              ),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      );
    }

    return RefreshIndicator(
      onRefresh: _loadDeposits,
      color: const Color(0xFFF7931A),
      backgroundColor: AppColors.surface,
      child: ListView.builder(
        padding: EdgeInsets.all(16.w),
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
    Color statusColor = Colors.orange;

    final key = '${deposit.txid}:${deposit.vout}';
    final meta = _claimsMeta[key];
    if (meta != null && meta is Map) {
      final state = meta['state'] ?? '';
      final lastError = meta['lastError'] ?? meta['lastErrorMsg'] ?? '';
      final attempts = meta['attempts'] ?? 0;
      if (state == 'in_progress') {
        statusText = 'Claim in progress ($attempts attempts)';
        statusColor = Colors.orange;
      } else if (state == 'failed') {
        statusText = 'Auto-claim failed (${attempts} attempts)';
        statusColor = Colors.red;
      } else if (state == 'claimed') {
        statusText = 'Claimed';
        statusColor = Colors.green;
      } else if (state == 'needs_approval') {
        statusText = 'Fee above auto-claim limit - tap Claim to review';
        statusColor = Colors.orange;
      }
      // If there's a lastError and it's failed, show it below
      if (lastError != null && lastError.toString().isNotEmpty && state == 'failed') {
        statusText = '$statusText: ${lastError.toString().split('\n').first}';
      }
    }

    if (meta == null && !deposit.isMature && deposit.claimError == null) {
      statusText = 'Waiting for confirmations - tap Claim to see options';
      statusColor = AppColors.textSecondary;
    }

    if (deposit.claimError != null) {
      if (deposit.claimError case DepositClaimError_MaxDepositClaimFeeExceeded _) {
        statusText = 'Fee too high - manual claim needed';
        statusColor = Colors.orange;
      } else if (deposit.claimError case DepositClaimError_MissingUtxo _) {
        statusText = 'UTXO not found';
        statusColor = Colors.red;
      } else if (deposit.claimError case DepositClaimError_Generic _) {
        statusText = 'Claim failed';
        statusColor = Colors.red;
      }
    }

    return Container(
      margin: EdgeInsets.only(bottom: 12.h),
      padding: EdgeInsets.all(16.r),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16.r),
        border: Border.all(
          color: const Color(0xFFF7931A).withValues(alpha: 0.3),
          width: 1,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: EdgeInsets.all(10.r),
                decoration: BoxDecoration(
                  color: const Color(0xFFF7931A).withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(12.r),
                ),
                child: Icon(
                  Icons.currency_bitcoin_rounded,
                  color: const Color(0xFFF7931A),
                  size: 24.sp,
                ),
              ),
              SizedBox(width: 12.w),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${deposit.amountSats} sats',
                      style: TextStyle(
                        color: Colors.white,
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
            padding: EdgeInsets.all(10.r),
            decoration: BoxDecoration(
              color: AppColors.background,
              borderRadius: BorderRadius.circular(8.r),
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
                      color: Colors.white,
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
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: () => _refundDeposit(deposit),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Colors.orange,
                    side: const BorderSide(color: Colors.orange),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10.r),
                    ),
                  ),
                  child: Text(
                    'Refund',
                    style: TextStyle(fontSize: 13.sp),
                  ),
                ),
              ),
              SizedBox(width: 12.w),
              Expanded(
                child: ElevatedButton(
                  onPressed: () => _claimDeposit(deposit),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFFF7931A),
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10.r),
                    ),
                  ),
                  child: Text(
                    'Claim',
                    style: TextStyle(fontSize: 13.sp),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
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
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(20.w, 20.h, 20.w, 16.h),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Claim ${quote.amountSats} sats',
              style: TextStyle(
                color: Colors.white,
                fontSize: 18.sp,
                fontWeight: FontWeight.w700,
              ),
            ),
            SizedBox(height: 4.h),
            Text(
              '${quote.confirmations} confirmation${quote.confirmations == 1 ? '' : 's'} so far',
              style: TextStyle(color: AppColors.textSecondary, fontSize: 12.sp),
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
            SizedBox(
              width: double.infinity,
              height: 50.h,
              child: ElevatedButton(
                onPressed:
                    _selected == null
                        ? null
                        : () => Navigator.pop(context, _selected),
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFFF7931A),
                  disabledBackgroundColor: const Color(
                    0xFFF7931A,
                  ).withValues(alpha: 0.4),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12.r),
                  ),
                ),
                child: Text(
                  _selected == null
                      ? 'Not ready yet'
                      : 'Claim for ${_selected!.feeSats} sats fee',
                  style: TextStyle(color: Colors.white, fontSize: 15.sp),
                ),
              ),
            ),
            if (_selected == null) ...[
              SizedBox(height: 8.h),
              Text(
                'Check back after the next confirmation (about 10 minutes).',
                style: TextStyle(color: AppColors.textSecondary, fontSize: 12.sp),
              ),
            ],
          ],
        ),
      ),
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
            color: AppColors.background,
            borderRadius: BorderRadius.circular(12.r),
            border: Border.all(
              color:
                  selected
                      ? const Color(0xFFF7931A)
                      : AppColors.borderColor.withValues(alpha: 0.4),
              width: selected ? 2 : 1,
            ),
          ),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 15.sp,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    SizedBox(height: 2.h),
                    Text(
                      '$subtitle - $when',
                      style: TextStyle(
                        color: AppColors.textSecondary,
                        fontSize: 12.sp,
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
                      color: Colors.white,
                      fontSize: 13.sp,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  Text(
                    'You get ${q.creditAmountSats}',
                    style: TextStyle(
                      color: AppColors.accentGreen,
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
