import 'package:breez_sdk_spark_flutter/breez_sdk_spark.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:iconsax/iconsax.dart';
import 'package:sabi_wallet/core/constants/colors.dart';
import 'package:sabi_wallet/core/theme/app_theme.dart';
import 'package:sabi_wallet/core/widgets/sabi/sabi.dart';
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

  Future<void> _pasteAddress() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    if (data?.text != null) {
      _addressController.text = data!.text!.trim();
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
              title: 'Recover funds',
              onBack: () => Navigator.of(context).maybePop(),
            ),
            Expanded(
              child: SingleChildScrollView(
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                padding: EdgeInsets.fromLTRB(20.w, 8.h, 20.w, 32.h),
                child: switch (_step) {
                  _Step.enterAddress || _Step.quoting => _buildAddressStep(),
                  _Step.review || _Step.recovering => _buildReviewStep(),
                  _Step.done => _buildDoneStep(),
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildAddressStep() {
    final recoverable = BreezSparkService.currentSyncStatus.recoverableFundsSats;
    final busy = _step == _Step.quoting;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SabiAmountHero(
          label: 'Funds to recover',
          amount: sabiGroup(recoverable),
          suffix: 'sats',
        ),
        SizedBox(height: 16.h),
        Text(
          'Some of your funds were moved onto the Bitcoin blockchain, where '
          'your wallet can no longer spend them. You can send them to a '
          'Bitcoin address you control. The network fee is taken from the '
          'recovered amount.',
          style: AppText.body,
        ),
        SizedBox(height: 24.h),
        // AbsorbPointer stands in for TextField.enabled while checking.
        AbsorbPointer(
          absorbing: busy,
          child: SabiTextField(
            controller: _addressController,
            hint: 'Your Bitcoin address',
            suffix: IconButton(
              tooltip: 'Paste',
              icon: Icon(
                Iconsax.clipboard_text,
                size: 20.sp,
                color: AppColors.textSecondary,
              ),
              onPressed: _pasteAddress,
            ),
          ),
        ),
        if (_error != null) _ErrorNotice(_error!),
        SizedBox(height: 24.h),
        SabiPrimaryButton(
          label: busy ? 'Checking...' : 'Continue',
          loading: busy,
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
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SabiAmountHero(
          label: 'You will receive',
          amount: sabiGroup(BreezSparkService.recoveryArrivingSats(quote)),
          suffix: 'sats',
        ),
        SizedBox(height: 16.h),
        SabiDetailsCard(
          rows: [
            SabiDetail('Recovering', '${quote.recoverableValueSats} sats'),
            SabiDetail('Network fee', '$networkFee sats'),
            SabiDetail('Fee rate', '${quote.feeRateSatPerVbyte} sat/vB'),
          ],
        ),
        SizedBox(height: 12.h),
        // The full destination, never truncated, so it can be checked.
        SabiCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('To', style: AppText.label),
              SizedBox(height: 6.h),
              Text(
                quote.destination,
                style: AppText.title.copyWith(
                  fontSize: 13.sp,
                  fontFamily: 'monospace',
                ),
              ),
            ],
          ),
        ),
        if (quote.skipped.isNotEmpty) ...[
          SizedBox(height: 12.h),
          SabiNotice(
            icon: Iconsax.info_circle,
            tone: SabiTone.yellow,
            message:
                '${quote.skipped.length} small amount(s) can\'t be recovered '
                'at today\'s network fee and will stay for later.',
          ),
        ],
        if (_error != null) _ErrorNotice(_error!),
        SizedBox(height: 28.h),
        SabiPrimaryButton(
          label: busy ? 'Recovering...' : 'Recover funds',
          loading: busy,
          onPressed: busy ? null : _recover,
        ),
        SizedBox(height: 10.h),
        SabiSecondaryButton(
          label: 'Change address',
          onPressed:
              busy
                  ? null
                  : () => setState(() {
                    _step = _Step.enterAddress;
                    _error = null;
                  }),
        ),
      ],
    );
  }

  Widget _buildDoneStep() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(height: 8.h),
        const Center(
          child: SabiResultBadge(icon: Icons.check_rounded),
        ),
        SizedBox(height: 8.h),
        Text(
          'Recovery sent',
          textAlign: TextAlign.center,
          style: AppText.h2,
        ),
        SizedBox(height: 8.h),
        Text(
          'The funds will arrive at your address once the transaction is '
          'confirmed on the Bitcoin network, usually within an hour.',
          textAlign: TextAlign.center,
          style: AppText.body,
        ),
        if (_txids.isNotEmpty) ...[
          SizedBox(height: 20.h),
          SabiDetailsCard(
            rows: [
              for (final txid in _txids)
                SabiDetail(
                  'Transaction',
                  '${txid.substring(0, 10)}...'
                      '${txid.substring(txid.length - 10)}',
                  mono: true,
                  copyable: true,
                  copyValue: txid,
                ),
            ],
          ),
        ],
        SizedBox(height: 28.h),
        SabiPrimaryButton(
          label: 'Done',
          onPressed: () => Navigator.pop(context),
        ),
      ],
    );
  }
}

class _ErrorNotice extends StatelessWidget {
  final String message;

  const _ErrorNotice(this.message);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(top: 12.h),
      child: SabiNotice(
        icon: Iconsax.warning_2,
        tone: SabiTone.red,
        message: message,
      ),
    );
  }
}
