import 'package:breez_sdk_spark_flutter/breez_sdk_spark.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:sabi_wallet/core/constants/colors.dart';
import 'package:sabi_wallet/services/breez_spark_service.dart';

/// Recover funds that left the wallet balance (Breez SDK 0.27+).
///
/// Some funds can end up on the Bitcoin blockchain where Spark can no longer
/// move them. The Spark operators co-sign a transaction that sends them to
/// an address the user controls, paying the network fee from the funds
/// themselves. Funds that would need a unilateral exit (the user's own
/// Bitcoin to pay fees, days of follow-up) are not handled here.
class RecoverFundsScreen extends StatefulWidget {
  const RecoverFundsScreen({super.key});

  @override
  State<RecoverFundsScreen> createState() => _RecoverFundsScreenState();
}

enum _Step { enterAddress, quoting, review, recovering, done }

class _RecoverFundsScreenState extends State<RecoverFundsScreen> {
  final _addressController = TextEditingController();
  _Step _step = _Step.enterAddress;
  String? _error;
  PrepareRecoverFundsResponse? _quote;
  List<String> _txids = const [];

  @override
  void dispose() {
    _addressController.dispose();
    super.dispose();
  }

  Future<void> _getQuote() async {
    final address = _addressController.text.trim();
    setState(() {
      _error = null;
      _step = _Step.quoting;
    });
    try {
      final parsed = await BreezSparkService.parseInput(address);
      if (parsed is! InputType_BitcoinAddress) {
        throw Exception('Enter a Bitcoin address (starts with bc1, 1 or 3).');
      }
      final fees = await BreezSparkService.getRecommendedFees();
      final feeRate = fees.halfHourFee.toInt().clamp(1, 1000);
      final quote = await BreezSparkService.prepareCooperativeRecovery(
        destination: address,
        feeRateSatPerVbyte: feeRate,
      );
      if (!mounted) return;
      if (quote == null) {
        setState(() {
          _step = _Step.enterAddress;
          _error =
              'These funds can\'t be recovered from the app right now. '
              'They may be too small to cover the network fee, or need an '
              'advanced recovery. Please try again later or contact support.';
        });
        return;
      }
      setState(() {
        _quote = quote;
        _step = _Step.review;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _step = _Step.enterAddress;
        _error = e.toString().replaceAll('Exception: ', '');
      });
    }
  }

  Future<void> _recover() async {
    final quote = _quote;
    if (quote == null) return;
    setState(() {
      _error = null;
      _step = _Step.recovering;
    });
    try {
      final txids = await BreezSparkService.executeCooperativeRecovery(quote);
      if (!mounted) return;
      setState(() {
        _txids = txids;
        _step = _Step.done;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _step = _Step.review;
        _error = e.toString().replaceAll('Exception: ', '');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        backgroundColor: AppColors.background,
        foregroundColor: Colors.white,
        elevation: 0,
        title: Text(
          'Recover funds',
          style: TextStyle(fontSize: 18.sp, fontWeight: FontWeight.w700),
        ),
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: EdgeInsets.all(20.w),
          child: switch (_step) {
            _Step.enterAddress || _Step.quoting => _buildAddressStep(),
            _Step.review || _Step.recovering => _buildReviewStep(),
            _Step.done => _buildDoneStep(),
          },
        ),
      ),
    );
  }

  Widget _buildAddressStep() {
    final recoverable = BreezSparkService.currentSyncStatus.recoverableFundsSats;
    final busy = _step == _Step.quoting;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _AmountHeader(label: 'Funds to recover', sats: recoverable),
        SizedBox(height: 16.h),
        Text(
          'Some of your funds were moved onto the Bitcoin blockchain, where '
          'your wallet can no longer spend them. You can send them to a '
          'Bitcoin address you control. The network fee is taken from the '
          'recovered amount.',
          style: TextStyle(color: AppColors.textSecondary, fontSize: 13.sp),
        ),
        SizedBox(height: 24.h),
        TextField(
          controller: _addressController,
          enabled: !busy,
          style: const TextStyle(color: Colors.white),
          decoration: InputDecoration(
            hintText: 'Your Bitcoin address',
            hintStyle: TextStyle(color: AppColors.textSecondary),
            filled: true,
            fillColor: AppColors.surface,
            suffixIcon: IconButton(
              icon: Icon(Icons.paste_rounded, color: AppColors.textSecondary),
              onPressed: () async {
                final data = await Clipboard.getData(Clipboard.kTextPlain);
                if (data?.text != null) {
                  _addressController.text = data!.text!.trim();
                }
              },
            ),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12.r),
              borderSide: BorderSide.none,
            ),
          ),
        ),
        if (_error != null) _ErrorText(_error!),
        SizedBox(height: 24.h),
        _PrimaryButton(
          label: busy ? 'Checking...' : 'Continue',
          onPressed: busy ? null : _getQuote,
        ),
      ],
    );
  }

  Widget _buildReviewStep() {
    final quote = _quote!;
    final busy = _step == _Step.recovering;
    final networkFee =
        (quote.cooperativeFeeSats + quote.refundFeeSats + quote.sweepFeeSats)
            .toInt();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _AmountHeader(
          label: 'You will receive',
          sats: BreezSparkService.recoveryArrivingSats(quote),
        ),
        SizedBox(height: 20.h),
        _Row('Recovering', '${quote.recoverableValueSats} sats'),
        _Row('Network fee', '$networkFee sats'),
        _Row('Fee rate', '${quote.feeRateSatPerVbyte} sat/vB'),
        _Row('To', quote.destination, mono: true),
        if (quote.skipped.isNotEmpty) ...[
          SizedBox(height: 12.h),
          Text(
            '${quote.skipped.length} small amount(s) can\'t be recovered at '
            'today\'s network fee and will stay for later.',
            style: TextStyle(color: AppColors.accentYellow, fontSize: 12.sp),
          ),
        ],
        if (_error != null) _ErrorText(_error!),
        SizedBox(height: 28.h),
        _PrimaryButton(
          label: busy ? 'Recovering...' : 'Recover funds',
          onPressed: busy ? null : _recover,
        ),
        SizedBox(height: 8.h),
        Center(
          child: TextButton(
            onPressed:
                busy
                    ? null
                    : () => setState(() {
                      _step = _Step.enterAddress;
                      _error = null;
                    }),
            child: Text(
              'Change address',
              style: TextStyle(color: AppColors.textSecondary),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildDoneStep() {
    return Column(
      children: [
        SizedBox(height: 24.h),
        Icon(
          Icons.check_circle_rounded,
          color: AppColors.accentGreen,
          size: 72.sp,
        ),
        SizedBox(height: 16.h),
        Text(
          'Recovery sent',
          style: TextStyle(
            color: Colors.white,
            fontSize: 20.sp,
            fontWeight: FontWeight.w700,
          ),
        ),
        SizedBox(height: 8.h),
        Text(
          'The funds will arrive at your address once the transaction is '
          'confirmed on the Bitcoin network, usually within an hour.',
          textAlign: TextAlign.center,
          style: TextStyle(color: AppColors.textSecondary, fontSize: 13.sp),
        ),
        SizedBox(height: 20.h),
        for (final txid in _txids)
          _Row(
            'Transaction',
            '${txid.substring(0, 10)}...${txid.substring(txid.length - 10)}',
            mono: true,
            onCopy: () => Clipboard.setData(ClipboardData(text: txid)),
          ),
        SizedBox(height: 28.h),
        _PrimaryButton(
          label: 'Done',
          onPressed: () => Navigator.pop(context),
        ),
      ],
    );
  }
}

class _AmountHeader extends StatelessWidget {
  final String label;
  final int sats;

  const _AmountHeader({required this.label, required this.sats});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: EdgeInsets.all(18.r),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16.r),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: TextStyle(color: AppColors.textSecondary, fontSize: 12.sp),
          ),
          SizedBox(height: 6.h),
          Text(
            '$sats sats',
            style: TextStyle(
              color: Colors.white,
              fontSize: 26.sp,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }
}

class _Row extends StatelessWidget {
  final String label;
  final String value;
  final bool mono;
  final VoidCallback? onCopy;

  const _Row(this.label, this.value, {this.mono = false, this.onCopy});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.symmetric(vertical: 6.h),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 100.w,
            child: Text(
              label,
              style: TextStyle(color: AppColors.textSecondary, fontSize: 13.sp),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: TextStyle(
                color: Colors.white,
                fontSize: 13.sp,
                fontFamily: mono ? 'monospace' : null,
              ),
            ),
          ),
          if (onCopy != null)
            GestureDetector(
              onTap: onCopy,
              child: Icon(
                Icons.copy_rounded,
                color: AppColors.textSecondary,
                size: 16.sp,
              ),
            ),
        ],
      ),
    );
  }
}

class _ErrorText extends StatelessWidget {
  final String message;

  const _ErrorText(this.message);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(top: 12.h),
      child: Text(
        message,
        style: TextStyle(color: AppColors.accentRed, fontSize: 12.sp),
      ),
    );
  }
}

class _PrimaryButton extends StatelessWidget {
  final String label;
  final VoidCallback? onPressed;

  const _PrimaryButton({required this.label, required this.onPressed});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: double.infinity,
      height: 52.h,
      child: ElevatedButton(
        onPressed: onPressed,
        style: ElevatedButton.styleFrom(
          backgroundColor: AppColors.primary,
          disabledBackgroundColor: AppColors.primary.withValues(alpha: 0.5),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12.r),
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: Colors.white,
            fontSize: 15.sp,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }
}
