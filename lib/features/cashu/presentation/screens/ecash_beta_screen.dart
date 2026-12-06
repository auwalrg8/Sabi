import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:sabi_wallet/core/constants/colors.dart';
import 'package:sabi_wallet/features/cashu/data/fake_cashu_wallet.dart';
import 'package:sabi_wallet/features/cashu/domain/cashu_wallet.dart';
import 'package:sabi_wallet/features/cashu/presentation/providers/cashu_providers.dart';

/// Hidden "Ecash (beta)" screen. Only reachable when
/// `FeatureFlags.ecashBeta` is on. Uses a fake wallet: no real funds.
class EcashBetaScreen extends ConsumerStatefulWidget {
  const EcashBetaScreen({super.key});

  @override
  ConsumerState<EcashBetaScreen> createState() => _EcashBetaScreenState();
}

class _EcashBetaScreenState extends ConsumerState<EcashBetaScreen> {
  final _amountController = TextEditingController(text: '1000');
  final _inputController = TextEditingController();
  int _balance = 0;
  String? _output;
  bool _busy = false;

  CashuWallet get _wallet => ref.read(cashuWalletProvider);

  @override
  void initState() {
    super.initState();
    _refreshBalance();
  }

  @override
  void dispose() {
    _amountController.dispose();
    _inputController.dispose();
    super.dispose();
  }

  Future<void> _refreshBalance() async {
    final balance = await _wallet.balance();
    if (mounted) setState(() => _balance = balance);
  }

  int? get _amount => int.tryParse(_amountController.text.trim());

  Future<void> _run(Future<String> Function() action) async {
    setState(() => _busy = true);
    try {
      final message = await action();
      if (mounted) setState(() => _output = message);
    } on CashuException catch (e) {
      if (mounted) setState(() => _output = 'Error: ${e.message}');
    } finally {
      await _refreshBalance();
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<String> _mint() async {
    final quote = await _wallet.mintQuote(_amount ?? 0);
    final wallet = _wallet;
    if (wallet is! FakeCashuWallet) {
      return 'Pay this invoice to mint:\n${quote.request}';
    }
    wallet.simulatePayment(quote.id);
    final minted = await wallet.mint(quote.id);
    return 'Minted $minted sats (simulated payment).';
  }

  Future<String> _send() async {
    final token = await _wallet.sendToken(_amount ?? 0);
    await Clipboard.setData(ClipboardData(text: token));
    return 'Token copied to clipboard:\n$token';
  }

  Future<String> _receive() async {
    final received = await _wallet.receiveToken(_inputController.text);
    _inputController.clear();
    return 'Received $received sats.';
  }

  Future<String> _melt() async {
    final quote = await _wallet.meltQuote(_inputController.text.trim());
    final result = await _wallet.melt(quote.id);
    return 'Paid ${result.amountSats} sats '
        '(fee ${result.feePaidSats} sats).';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        backgroundColor: AppColors.background,
        foregroundColor: Colors.white,
        title: const Text('Ecash (beta)'),
      ),
      body: SafeArea(
        child: ListView(
          padding: EdgeInsets.all(20.w),
          children: [
            Container(
              padding: EdgeInsets.all(12.w),
              decoration: BoxDecoration(
                color: Colors.orange.withValues(alpha: 0.15),
                borderRadius: BorderRadius.circular(12.r),
              ),
              child: const Text(
                'Test mode: this wallet is simulated. Not real money.',
                key: Key('ecash-test-mode-banner'),
                style: TextStyle(color: Colors.orange),
              ),
            ),
            SizedBox(height: 24.h),
            Text(
              '$_balance sats',
              key: const Key('ecash-balance'),
              style: TextStyle(
                color: Colors.white,
                fontSize: 32.sp,
                fontWeight: FontWeight.w700,
              ),
            ),
            Text(
              _wallet.mintUrl,
              style: const TextStyle(color: AppColors.textSecondary),
            ),
            SizedBox(height: 24.h),
            _field(_amountController, 'Amount (sats)', TextInputType.number),
            SizedBox(height: 12.h),
            Row(
              children: [
                _button('Mint', _mint),
                SizedBox(width: 12.w),
                _button('Send token', _send),
              ],
            ),
            SizedBox(height: 24.h),
            _field(_inputController, 'Token or Lightning invoice', null),
            SizedBox(height: 12.h),
            Row(
              children: [
                _button('Receive token', _receive),
                SizedBox(width: 12.w),
                _button('Pay invoice', _melt),
              ],
            ),
            if (_output != null) ...[
              SizedBox(height: 24.h),
              SelectableText(
                _output!,
                style: const TextStyle(color: AppColors.textSecondary),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _field(
    TextEditingController controller,
    String label,
    TextInputType? type,
  ) {
    return TextField(
      controller: controller,
      keyboardType: type,
      style: const TextStyle(color: Colors.white),
      decoration: InputDecoration(
        labelText: label,
        labelStyle: const TextStyle(color: AppColors.textSecondary),
        border: const OutlineInputBorder(),
      ),
    );
  }

  Widget _button(String label, Future<String> Function() action) {
    return Expanded(
      child: ElevatedButton(
        onPressed: _busy ? null : () => _run(action),
        child: Text(label),
      ),
    );
  }
}
