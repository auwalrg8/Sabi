import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:breez_sdk_spark_flutter/breez_sdk_spark.dart' hide FiatCurrency;
import 'package:iconsax/iconsax.dart';
import 'package:sabi_wallet/core/constants/colors.dart';
import 'package:sabi_wallet/core/services/secure_storage_service.dart';
import 'package:sabi_wallet/core/theme/app_theme.dart';
import 'package:sabi_wallet/core/widgets/sabi/sabi.dart';
import 'package:sabi_wallet/core/widgets/widgets.dart';
import 'package:sabi_wallet/features/wallet/domain/models/recipient.dart';
import 'package:sabi_wallet/features/wallet/domain/models/send_transaction.dart';
import 'package:sabi_wallet/features/wallet/presentation/providers/rate_provider.dart';
import 'package:sabi_wallet/services/breez_spark_service.dart';
import 'package:sabi_wallet/services/contact_service.dart';
import 'package:sabi_wallet/services/rate_service.dart';
import 'package:sabi_wallet/services/firebase/webhook_bridge_services.dart';
import 'package:sabi_wallet/l10n/app_localizations.dart';
import 'package:sabi_wallet/services/ln_address_service.dart';
import 'qr_scanner_screen.dart';
import 'package:sabi_wallet/features/wallet/presentation/screens/payment_success_screen.dart';

class SendScreen extends ConsumerStatefulWidget {
  final String? initialAddress;

  const SendScreen({super.key, this.initialAddress});

  @override
  ConsumerState<SendScreen> createState() => _SendScreenState();
}

enum _SendStep { recipient, amount, confirm }

enum _CurrencyMode { sats, fiat }

/// Payments above this fiat amount ask for the app PIN.
const double _pinThresholdFiat = 10000;

class _SendScreenState extends ConsumerState<SendScreen> {
  final TextEditingController _recipientController = TextEditingController();
  final TextEditingController _memoController = TextEditingController();

  _SendStep _step = _SendStep.recipient;
  _CurrencyMode _mode = _CurrencyMode.sats;

  /// Set once the user types, picks a preset or switches unit, so a late
  /// exchange rate never flips the unit under them.
  bool _userChoseUnit = false;

  Recipient? _recipient;
  bool _isSending = false;
  double? _fiatPerSat;
  FiatCurrency _selectedCurrency = FiatCurrency.ngn;

  String _amountText = '0';

  List<ContactInfo> _recent = [];
  List<ContactInfo> _contacts = [];
  bool _loadingContacts = false;

  // Bitcoin address payment state
  bool _isBitcoinAddress = false;
  PrepareSendPaymentResponse? _bitcoinPrepareResponse;
  OnchainConfirmationSpeed _selectedSpeed = OnchainConfirmationSpeed.medium;
  bool _loadingBitcoinFees = false;
  String? _bitcoinFeeError;

  @override
  void initState() {
    super.initState();
    _bootstrap();
  }

  Future<void> _bootstrap() async {
    _fetchRate();
    _loadRecent();
    if (widget.initialAddress != null && widget.initialAddress!.isNotEmpty) {
      _recipientController.text = widget.initialAddress!;
      _selectRecipientFromInput(widget.initialAddress!);
    }
  }

  Future<void> _fetchRate() async {
    try {
      _selectedCurrency = ref.read(selectedFiatCurrencyProvider);
      final btcToFiat = await RateService.getBtcToFiatRate(_selectedCurrency);
      if (!mounted) return;
      setState(() {
        _fiatPerSat = btcToFiat / 100000000;
        // Naira first: enter amounts in fiat unless the user already started
        // in sats or the amount came from an invoice.
        if (!_userChoseUnit &&
            _amountText == '0' &&
            _step != _SendStep.confirm) {
          _mode = _CurrencyMode.fiat;
        }
      });
    } catch (e) {
      debugPrint('Failed to fetch rate: $e');
      _fiatPerSat = null;
    }
  }

  Future<void> _loadRecent() async {
    try {
      final recent = await ContactService.getRecentContacts();
      if (mounted) setState(() => _recent = recent);
    } catch (_) {}
  }

  Future<void> _importContacts() async {
    setState(() => _loadingContacts = true);
    try {
      final list = await ContactService.importPhoneContacts();
      if (mounted) setState(() => _contacts = list);
    } catch (_) {
      _showSnack('Failed to import contacts');
    } finally {
      if (mounted) setState(() => _loadingContacts = false);
    }
  }

  @override
  void dispose() {
    _recipientController.dispose();
    _memoController.dispose();
    super.dispose();
  }

  void _showSnack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(msg)));
  }

  void _selectRecipientFromInput(String raw) {
    final input = raw.trim();
    if (input.isEmpty) {
      _showSnack('Enter a recipient');
      return;
    }

    RecipientType type;
    bool isBtcAddress = false;

    // Check for Bitcoin address first
    if (BreezSparkService.looksLikeBitcoinAddress(input)) {
      type = RecipientType.lightning; // tracked separately via isBtcAddress
      isBtcAddress = true;
    } else if (input.startsWith('npub')) {
      type = RecipientType.npub;
    } else if (input.contains('@') && input.contains('.')) {
      type = RecipientType.lnAddress;
    } else if (input.toLowerCase().startsWith('lnbc') ||
        input.toLowerCase().startsWith('bcrt') ||
        input.toLowerCase().startsWith('lntb')) {
      type = RecipientType.lightning;
    } else if (RegExp(r'^\+?\d{6,}$').hasMatch(input)) {
      type = RecipientType.phone;
    } else if (input.startsWith('@')) {
      type = RecipientType.sabiName;
    } else {
      type = RecipientType.lightning;
    }

    final parsedInvoiceSats = _parseBolt11AmountSats(input);
    setState(() {
      _isBitcoinAddress = isBtcAddress;
      _bitcoinPrepareResponse = null; // Reset when recipient changes
      _bitcoinFeeError = null;
      _recipient = Recipient(
        name: isBtcAddress ? 'Bitcoin address' : input,
        identifier: input,
        type: type,
      );
      if (parsedInvoiceSats != null) {
        _mode = _CurrencyMode.sats;
        _userChoseUnit = true;
        _amountText = parsedInvoiceSats.toString();
        _step = _SendStep.confirm;
      } else {
        _step = _SendStep.amount;
      }
    });
  }

  void _selectRecipient(ContactInfo contact) {
    setState(() {
      _recipient = Recipient(
        name: contact.displayName,
        identifier: contact.identifier,
        type: _recipientTypeFromString(contact.type),
      );
      _recipientController.text = contact.identifier;
      _step = _SendStep.amount;
    });
  }

  RecipientType _recipientTypeFromString(String type) {
    switch (type) {
      case 'phone':
        return RecipientType.phone;
      case 'npub':
        return RecipientType.npub;
      case 'lnAddress':
        return RecipientType.lnAddress;
      case 'sabi':
        return RecipientType.sabiName;
      default:
        return RecipientType.lightning;
    }
  }

  double _parsedAmount() {
    final cleaned = _amountText.replaceAll(',', '').trim();
    return double.tryParse(cleaned) ?? 0;
  }

  int? _parseBolt11AmountSats(String invoice) {
    final normalized = invoice.trim().toLowerCase();
    final match = RegExp(r'^ln(?:bc|tb|bcrt)(\d+)([munp]?)').firstMatch(
      normalized,
    );
    if (match == null) return null;
    final digits = match.group(1);
    final unit = match.group(2);
    if (digits == null || digits.isEmpty) return null;
    final amountValue = double.tryParse(digits);
    if (amountValue == null || amountValue <= 0) return null;
    final sats =
        (amountValue * _bolt11UnitMultiplier(unit) * 100000000).round();
    return sats > 0 ? sats : null;
  }

  double _bolt11UnitMultiplier(String? unit) {
    switch (unit?.toLowerCase()) {
      case 'm':
        return 0.001;
      case 'u':
        return 0.000001;
      case 'n':
        return 0.000000001;
      case 'p':
        return 0.000000000001;
      default:
        return 1;
    }
  }

  int _amountSats() {
    final amt = _parsedAmount();
    if (_mode == _CurrencyMode.sats) return amt.round();
    if (_fiatPerSat == null) return 0;
    return (amt / _fiatPerSat!).round();
  }

  double _amountFiat() {
    final amt = _parsedAmount();
    if (_mode == _CurrencyMode.fiat) return amt;
    if (_fiatPerSat == null) return 0;
    return amt * _fiatPerSat!;
  }

  int get _fiatDecimals => _selectedCurrency == FiatCurrency.usd ? 2 : 0;

  String _fiatLabel(double value) =>
      '${_selectedCurrency.symbol}${sabiGroup(value, decimals: _fiatDecimals)}';

  List<int> get _quickAmounts {
    if (_mode == _CurrencyMode.sats) return const [1000, 5000, 10000, 50000];
    if (_selectedCurrency == FiatCurrency.usd) return const [5, 10, 20, 50];
    return const [1000, 2000, 5000, 10000];
  }

  void _setQuickAmount(int? value) {
    setState(() {
      _userChoseUnit = true;
      _amountText = value?.toString() ?? '0';
    });
  }

  void _appendDigit(String digit) {
    setState(() {
      _userChoseUnit = true;
      if (digit == '.' && _amountText.contains('.')) return;
      if (_amountText == '0' && digit != '.') {
        _amountText = digit;
      } else {
        _amountText = '$_amountText$digit';
      }
      if (_amountText.startsWith('0') && !_amountText.startsWith('0.')) {
        _amountText = _amountText.replaceFirst(RegExp(r'^0+'), '');
        if (_amountText.isEmpty) _amountText = '0';
      }
    });
  }

  void _deleteDigit() {
    setState(() {
      if (_amountText.length <= 1) {
        _amountText = '0';
        return;
      }
      _amountText = _amountText.substring(0, _amountText.length - 1);
      if (_amountText.endsWith('.')) {
        _amountText = _amountText.substring(0, _amountText.length - 1);
      }
      if (_amountText.isEmpty) _amountText = '0';
    });
  }

  void _toggleMode() {
    if (_fiatPerSat == null) {
      _showSnack('Exchange rate unavailable. Enter the amount in sats.');
      return;
    }
    setState(() {
      _userChoseUnit = true;
      if (_mode == _CurrencyMode.sats) {
        _amountText = (_parsedAmount() * _fiatPerSat!).toStringAsFixed(0);
        _mode = _CurrencyMode.fiat;
      } else {
        _amountText = (_parsedAmount() / _fiatPerSat!).toStringAsFixed(0);
        _mode = _CurrencyMode.sats;
      }
    });
  }

  Future<void> _openQRScanner() async {
    try {
      final String? scannedCode = await Navigator.push<String>(
        context,
        MaterialPageRoute(builder: (context) => const QRScannerScreen()),
      );

      if (scannedCode != null && scannedCode.isNotEmpty && mounted) {
        _recipientController.text = scannedCode;
        _selectRecipientFromInput(scannedCode);
      }
    } catch (e) {
      _showSnack('QR Scanner error: $e');
    }
  }

  Future<void> _pasteRecipient() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text?.trim() ?? '';
    if (!mounted) return;
    if (text.isEmpty) {
      _showSnack('Clipboard is empty');
      return;
    }
    _recipientController.text = text;
    _selectRecipientFromInput(text);
  }

  void _nextFromAmount() {
    if (_recipient == null) {
      _showSnack('Select a recipient first');
      return;
    }
    final sats = _amountSats();
    if (sats <= 0) {
      _showSnack('Enter an amount');
      return;
    }

    // If Bitcoin address, prepare the payment to get fee quotes
    if (_isBitcoinAddress) {
      _prepareBitcoinPayment(sats);
    }

    setState(() => _step = _SendStep.confirm);
  }

  Future<void> _prepareBitcoinPayment(int sats) async {
    if (_recipient == null) return;

    setState(() {
      _loadingBitcoinFees = true;
      _bitcoinFeeError = null;
    });

    try {
      final response = await BreezSparkService.prepareBitcoinPayment(
        bitcoinAddress: _recipient!.identifier,
        amountSats: sats,
      );
      if (mounted) {
        setState(() {
          _bitcoinPrepareResponse = response;
          _loadingBitcoinFees = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _bitcoinFeeError = e.toString().replaceAll('Exception: ', '');
          _loadingBitcoinFees = false;
        });
      }
    }
  }

  Future<void> _confirmAndSend() async {
    if (_amountFiat() > _pinThresholdFiat) {
      final verified = await _verifyPin();
      if (!verified) return;
    }
    await _executeSend();
  }

  /// Asks for the app PIN. Returns true when it matches, or when no app PIN
  /// is set (there is nothing to check against).
  Future<bool> _verifyPin() async {
    final storage = ref.read(secureStorageServiceProvider);
    if (!await storage.hasPinCode()) return true;
    if (!mounted) return false;
    final ok = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder:
          (_) => _PinSheet(
            threshold: _fiatLabel(_pinThresholdFiat),
            verify: storage.verifyPinCode,
          ),
    );
    return ok ?? false;
  }

  Future<void> _executeSend() async {
    if (_recipient == null) {
      _showSnack('Select a recipient');
      return;
    }
    final sats = _amountSats();
    if (sats <= 0) {
      _showSnack('Enter an amount');
      return;
    }

    setState(() => _isSending = true);
    try {
      Map<String, dynamic> result;

      // Use Bitcoin-specific payment flow if it's a Bitcoin address
      if (_isBitcoinAddress && _bitcoinPrepareResponse != null) {
        result = await BreezSparkService.sendBitcoinPayment(
          prepareResponse: _bitcoinPrepareResponse!,
          speed: _selectedSpeed,
          recipientName: _recipient?.name,
        );
      } else {
        // Regular Lightning/Spark payment
        final paymentIdentifier = await _resolvePaymentIdentifier(
          _recipient!,
          sats,
        );
        result = await BreezSparkService.sendPayment(
          paymentIdentifier,
          sats: sats,
          comment: _memoController.text,
          recipientName: _recipient?.name,
        );
      }

      if (!mounted) return;
      final feeSats = BreezSparkService.extractSendFeeSats(result);
      final amountSats = BreezSparkService.extractSendAmountSats(result);
      final feeFiat = _fiatPerSat != null ? feeSats * _fiatPerSat! : 0.0;
      final amountFiat = _fiatPerSat != null ? _amountFiat() : 0.0;
      final transactionId =
          (result['txid'] as String?) ??
          (result['payment'] as dynamic)?.id as String?;
      final transaction = SendTransaction(
        recipient: _recipient!,
        amount: amountFiat,
        memo: _memoController.text.isEmpty ? null : _memoController.text,
        fee: feeFiat,
        transactionId: transactionId,
        amountSats: amountSats,
        feeSats: feeSats,
        bolt11: _recipient?.identifier,
        fiatSymbol: _selectedCurrency.symbol,
        isOnchain: _isBitcoinAddress,
      );

      // Send push notification for successful outgoing payment
      BreezWebhookBridgeService().sendOutgoingPaymentNotification(
        amountSats: amountSats,
        recipientName: _recipient?.name,
        description: _memoController.text.isEmpty ? null : _memoController.text,
        paymentHash: transactionId,
      );

      // Save to recent contacts after successful payment
      ContactService.addRecentContact(
        ContactInfo(
          displayName: _recipient!.name,
          identifier: _recipient!.identifier,
          type: _recipient!.type.name,
        ),
      );

      Navigator.pushReplacement(
        context,
        MaterialPageRoute(
          builder: (_) => PaymentSuccessScreen(transaction: transaction),
        ),
      );
    } on PaymentPendingException {
      // Outcome unknown: it may still complete. Do not offer a retry, which
      // could pay twice; send the user to their history instead.
      if (!mounted) return;
      await _showPendingSheet();
      if (mounted) Navigator.of(context).popUntil((route) => route.isFirst);
    } catch (e, st) {
      // Map to a user-friendly message and log details
      final friendly = BreezSparkService.getUserFriendlyErrorMessage(e);
      debugPrint('Send error: $e\n$st');
      // Send push notification for failed payment
      BreezWebhookBridgeService().sendPaymentFailedNotification(
        amountSats: sats,
        errorMessage: e.toString(),
        recipientName: _recipient?.name,
      );
      _showSnack('Send failed: $friendly');
    } finally {
      if (mounted) setState(() => _isSending = false);
    }
  }

  Future<void> _showPendingSheet() {
    return showModalBottomSheet<void>(
      context: context,
      isDismissible: false,
      enableDrag: false,
      builder:
          (sheetContext) => SafeArea(
            child: Padding(
              padding: EdgeInsets.fromLTRB(24.w, 28.h, 24.w, 20.h),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SabiToneIcon(
                    icon: Iconsax.clock,
                    tone: SabiTone.yellow,
                    size: 56.w,
                  ),
                  SizedBox(height: 16.h),
                  Text('Payment processing', style: AppText.h2),
                  SizedBox(height: 8.h),
                  Text(
                    BreezSparkService.paymentMayStillBeProcessingMessage,
                    textAlign: TextAlign.center,
                    style: AppText.body,
                  ),
                  SizedBox(height: 24.h),
                  SabiButton(
                    label: 'Done',
                    onPressed: () => Navigator.pop(sheetContext),
                  ),
                ],
              ),
            ),
          ),
    );
  }

  Future<String> _resolvePaymentIdentifier(
    Recipient recipient,
    int sats,
  ) async {
    if (recipient.type == RecipientType.lnAddress) {
      return await LnAddressService.fetchInvoice(
        lnAddress: recipient.identifier,
        sats: sats,
        memo: _memoController.text,
      );
    }
    return recipient.identifier;
  }

  int get _currentStepIndex {
    switch (_step) {
      case _SendStep.recipient:
        return 0;
      case _SendStep.amount:
        return 1;
      case _SendStep.confirm:
        return 2;
    }
  }

  void _goBack() {
    if (_isSending) return;
    HapticFeedback.lightImpact();
    switch (_step) {
      case _SendStep.recipient:
        Navigator.pop(context);
      case _SendStep.amount:
        setState(() => _step = _SendStep.recipient);
      case _SendStep.confirm:
        setState(() => _step = _SendStep.amount);
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: _step == _SendStep.recipient && !_isSending,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _goBack();
      },
      child: Scaffold(
        backgroundColor: AppColors.background,
        body: SafeArea(
          child: Column(
            children: [
              SabiTopBar(
                title: AppLocalizations.of(context)!.send,
                onBack: _goBack,
              ),
              Padding(
                padding: EdgeInsets.fromLTRB(20.w, 6.h, 20.w, 18.h),
                child: StepIndicator(
                  currentStep: _currentStepIndex,
                  totalSteps: 3,
                  stepLabels: const ['To', 'Amount', 'Confirm'],
                ),
              ),
              Expanded(
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 260),
                  transitionBuilder: (child, animation) {
                    return FadeTransition(
                      opacity: animation,
                      child: SlideTransition(
                        position: Tween<Offset>(
                          begin: const Offset(0.04, 0),
                          end: Offset.zero,
                        ).animate(animation),
                        child: child,
                      ),
                    );
                  },
                  child: _buildStep(),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildStep() {
    switch (_step) {
      case _SendStep.recipient:
        return _buildRecipientStep();
      case _SendStep.amount:
        return _buildAmountStep();
      case _SendStep.confirm:
        return _buildConfirmStep();
    }
  }

  Widget _bottomAction(Widget button) {
    return Padding(
      padding: EdgeInsets.fromLTRB(20.w, 8.h, 20.w, 16.h),
      child: button,
    );
  }

  // ---------------------------------------------------------------------
  // Step 1: recipient
  // ---------------------------------------------------------------------

  Widget _buildRecipientStep() {
    return Column(
      key: const ValueKey('recipient'),
      children: [
        Expanded(
          child: ListView(
            padding: EdgeInsets.symmetric(horizontal: 20.w),
            children: [
              Text('Who are you paying?', style: AppText.h1),
              SizedBox(height: 6.h),
              Text(
                'Paste or scan a Lightning address, invoice or Bitcoin address.',
                style: AppText.body,
              ),
              SizedBox(height: 18.h),
              SabiTextField(
                controller: _recipientController,
                hint: 'Address or invoice',
                onSubmitted: _selectRecipientFromInput,
                suffix: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SabiFieldButton(
                      icon: Iconsax.clipboard_text,
                      tooltip: 'Paste',
                      onTap: _pasteRecipient,
                    ),
                    SizedBox(width: 6.w),
                    SabiFieldButton(
                      icon: Iconsax.scan,
                      tooltip: 'Scan QR code',
                      onTap: _openQRScanner,
                    ),
                  ],
                ),
              ),
              SizedBox(height: 12.h),
              Row(
                children: [
                  Expanded(
                    child: _chipButton(
                      'Contacts',
                      Iconsax.profile_2user,
                      _importContacts,
                    ),
                  ),
                  SizedBox(width: 10.w),
                  Expanded(
                    child: _chipButton('Recent', Iconsax.clock, () {
                      if (_recent.isEmpty) {
                        _showSnack('No recent recipients');
                        return;
                      }
                      _showRecentBottomSheet();
                    }),
                  ),
                ],
              ),
              SizedBox(height: 24.h),
              if (_loadingContacts)
                Padding(
                  padding: EdgeInsets.symmetric(vertical: 20.h),
                  child: const Center(
                    child: CircularProgressIndicator(strokeWidth: 2.4),
                  ),
                ),
              if (_recent.isNotEmpty) ...[
                const SabiSectionHeader(title: 'Recent'),
                SizedBox(height: 10.h),
                ..._recent.take(5).map(_contactTile),
                SizedBox(height: 14.h),
              ],
              if (_contacts.isNotEmpty) ...[
                const SabiSectionHeader(title: 'Contacts'),
                SizedBox(height: 10.h),
                ..._contacts.take(5).map(_contactTile),
              ],
              if (!_loadingContacts && _contacts.isEmpty && _recent.isEmpty)
                Padding(
                  padding: EdgeInsets.only(top: 28.h),
                  child: Column(
                    children: [
                      SabiToneIcon(
                        icon: Iconsax.send_2,
                        tone: SabiTone.neutral,
                        size: 56.w,
                      ),
                      SizedBox(height: 12.h),
                      Text(
                        'People you pay will show up here.',
                        style: AppText.caption,
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
        _bottomAction(
          SabiButton(
            label: 'Continue',
            onPressed: () {
              HapticFeedback.mediumImpact();
              _selectRecipientFromInput(_recipientController.text);
            },
          ),
        ),
      ],
    );
  }

  Widget _chipButton(String label, IconData icon, VoidCallback onTap) {
    return SabiCard(
      radius: AppRadius.pill,
      padding: EdgeInsets.symmetric(vertical: 12.h),
      onTap: () {
        HapticFeedback.selectionClick();
        onTap();
      },
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(icon, size: 17.sp, color: AppColors.primary),
          SizedBox(width: 8.w),
          Text(label, style: AppText.title.copyWith(fontSize: 14.sp)),
        ],
      ),
    );
  }

  void _showRecentBottomSheet() {
    showModalBottomSheet(
      context: context,
      builder: (_) {
        return SafeArea(
          child: ListView(
            shrinkWrap: true,
            padding: EdgeInsets.fromLTRB(20.w, 20.h, 20.w, 12.h),
            children: [
              Text('Recent', style: AppText.h2),
              SizedBox(height: 14.h),
              ..._recent.map(
                (c) => _contactTile(c, onPicked: () => Navigator.pop(context)),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _contactTile(ContactInfo c, {VoidCallback? onPicked}) {
    return Padding(
      padding: EdgeInsets.only(bottom: 8.h),
      child: SabiCard(
        padding: EdgeInsets.symmetric(horizontal: 14.w, vertical: 12.h),
        onTap: () {
          HapticFeedback.selectionClick();
          onPicked?.call();
          _selectRecipient(c);
        },
        child: Row(
          children: [
            SabiInitialAvatar(name: c.displayName, size: 40.w),
            SizedBox(width: 12.w),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    c.displayName,
                    style: AppText.title,
                    overflow: TextOverflow.ellipsis,
                  ),
                  SizedBox(height: 2.h),
                  Text(
                    c.identifier,
                    style: AppText.caption,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
            Icon(
              Iconsax.arrow_right_3,
              color: AppColors.textMuted,
              size: 16.sp,
            ),
          ],
        ),
      ),
    );
  }

  // ---------------------------------------------------------------------
  // Step 2: amount
  // ---------------------------------------------------------------------

  /// Readable name for the recipient: a pasted invoice shows as
  /// "Lightning invoice" instead of the raw string.
  String get _displayName {
    final r = _recipient;
    if (r == null) return 'Recipient';
    if (r.name == r.identifier && r.identifier.toLowerCase().startsWith('ln')) {
      return 'Lightning invoice';
    }
    return r.name;
  }

  Widget _recipientSummary() {
    final name = _displayName;
    return SabiCard(
      padding: EdgeInsets.symmetric(horizontal: 14.w, vertical: 10.h),
      onTap: () => setState(() => _step = _SendStep.recipient),
      child: Row(
        children: [
          SabiInitialAvatar(
            name: _isBitcoinAddress ? '₿' : name,
            size: 36.w,
          ),
          SizedBox(width: 12.w),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('To', style: AppText.caption),
                Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppText.title,
                ),
              ],
            ),
          ),
          Icon(Iconsax.edit_2, color: AppColors.textTertiary, size: 16.sp),
        ],
      ),
    );
  }

  Widget _buildAmountStep() {
    final fiat = _amountFiat();
    final sats = _amountSats();
    final inSats = _mode == _CurrencyMode.sats;
    final quick = _quickAmounts;
    final current = _parsedAmount();

    return Column(
      key: const ValueKey('amount'),
      children: [
        Padding(
          padding: EdgeInsets.symmetric(horizontal: 20.w),
          child: _recipientSummary(),
        ),
        Expanded(
          child: Center(
            child: SingleChildScrollView(
              padding: EdgeInsets.symmetric(horizontal: 20.w, vertical: 12.h),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  AmountDisplay(
                    amount: _amountText,
                    currency: inSats ? 'sats' : _selectedCurrency.symbol,
                    secondaryAmount:
                        _fiatPerSat == null
                            ? null
                            : inSats
                            ? fiat.toStringAsFixed(_fiatDecimals)
                            : sats.toString(),
                    secondaryCurrency:
                        _fiatPerSat == null
                            ? null
                            : inSats
                            ? _selectedCurrency.symbol
                            : '',
                    onToggleCurrency: _toggleMode,
                  ),
                  SizedBox(height: 22.h),
                  AmountChips(
                    amounts: quick,
                    selectedAmount:
                        quick.contains(current.round()) &&
                                current == current.roundToDouble()
                            ? current.round()
                            : null,
                    formatAmount:
                        (a) =>
                            inSats
                                ? '${sabiCompact(a)} sats'
                                : '${_selectedCurrency.symbol}${sabiCompact(a)}',
                    onSelected: _setQuickAmount,
                  ),
                ],
              ),
            ),
          ),
        ),
        Padding(
          padding: EdgeInsets.symmetric(horizontal: 12.w),
          child: AmountKeypad(onDigit: _appendDigit, onDelete: _deleteDigit),
        ),
        _bottomAction(
          SabiButton(
            label: 'Continue',
            onPressed:
                sats > 0
                    ? () {
                      HapticFeedback.mediumImpact();
                      _nextFromAmount();
                    }
                    : null,
          ),
        ),
      ],
    );
  }

  // ---------------------------------------------------------------------
  // Step 3: confirm
  // ---------------------------------------------------------------------

  Widget _buildConfirmStep() {
    final sats = _amountSats();
    final fiat = _amountFiat();
    final inSats = _mode == _CurrencyMode.sats || _fiatPerSat == null;
    final canSend =
        !_isSending &&
        sats > 0 &&
        (!_isBitcoinAddress || _bitcoinPrepareResponse != null);

    return Column(
      key: const ValueKey('confirm'),
      children: [
        Expanded(
          child: ListView(
            padding: EdgeInsets.symmetric(horizontal: 20.w),
            children: [
              SabiAmountHero(
                label: 'You are sending',
                amount:
                    inSats
                        ? sabiGroup(sats)
                        : sabiGroup(fiat, decimals: _fiatDecimals),
                prefix: inSats ? null : _selectedCurrency.symbol,
                suffix: inSats ? 'sats' : null,
                secondary:
                    _fiatPerSat == null
                        ? null
                        : inSats
                        ? '≈ ${_fiatLabel(fiat)}'
                        : '≈ ${sabiGroup(sats)} sats',
              ),
              SizedBox(height: 16.h),
              SabiDetailsCard(
                rows: [
                  SabiDetail('To', _displayName),
                  if (_recipient != null &&
                      _recipient!.identifier != _displayName)
                    SabiDetail(
                      'Address',
                      _recipient!.identifier,
                      copyable: true,
                      mono: true,
                    ),
                  SabiDetail(
                    'Network',
                    _isBitcoinAddress ? 'Bitcoin on-chain' : 'Lightning',
                  ),
                  if (!_isBitcoinAddress)
                    const SabiDetail(
                      'Network fee',
                      'Shown after sending',
                      valueColor: AppColors.textSecondary,
                    ),
                ],
              ),
              SizedBox(height: 12.h),
              if (_isBitcoinAddress)
                _buildBitcoinFeeSelector()
              else
                SabiTextField(
                  controller: _memoController,
                  hint: 'Add a note (optional)',
                  icon: Iconsax.note_2,
                ),
              SizedBox(height: 16.h),
            ],
          ),
        ),
        _bottomAction(
          SabiButton(
            label:
                inSats
                    ? 'Send ${sabiGroup(sats)} sats'
                    : 'Send ${_fiatLabel(fiat)}',
            icon: Iconsax.send_1,
            loading: _isSending,
            onPressed:
                canSend
                    ? () {
                      HapticFeedback.heavyImpact();
                      _confirmAndSend();
                    }
                    : null,
          ),
        ),
      ],
    );
  }

  Widget _buildBitcoinFeeSelector() {
    if (_loadingBitcoinFees) {
      return SabiCard(
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            SizedBox(
              width: 18.w,
              height: 18.w,
              child: const CircularProgressIndicator(strokeWidth: 2.2),
            ),
            SizedBox(width: 12.w),
            Text('Loading fee estimates…', style: AppText.label),
          ],
        ),
      );
    }

    if (_bitcoinFeeError != null) {
      return SabiCard(
        borderColor: AppColors.accentRed.withValues(alpha: 0.35),
        child: Row(
          children: [
            const SabiToneIcon(icon: Iconsax.warning_2, tone: SabiTone.red),
            SizedBox(width: 12.w),
            Expanded(
              child: Text('Could not load fees', style: AppText.title),
            ),
            TextButton(
              onPressed: () => _prepareBitcoinPayment(_amountSats()),
              child: const Text('Retry'),
            ),
          ],
        ),
      );
    }

    BigInt? slowFee;
    BigInt? mediumFee;
    BigInt? fastFee;

    if (_bitcoinPrepareResponse?.paymentMethod
        case SendPaymentMethod_BitcoinAddress btcMethod) {
      slowFee = btcMethod.feeQuote.speedSlow.userFeeSat;
      mediumFee = btcMethod.feeQuote.speedMedium.userFeeSat;
      fastFee = btcMethod.feeQuote.speedFast.userFeeSat;
    }

    return SabiCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Network fee', style: AppText.title),
          SizedBox(height: 2.h),
          Text(
            'Pay more to confirm faster.',
            style: AppText.caption,
          ),
          SizedBox(height: 14.h),
          Row(
            children: [
              Expanded(
                child: _buildSpeedOption(
                  'Economy',
                  '~1 hour',
                  slowFee?.toInt() ?? 0,
                  OnchainConfirmationSpeed.slow,
                ),
              ),
              SizedBox(width: 8.w),
              Expanded(
                child: _buildSpeedOption(
                  'Standard',
                  '~30 min',
                  mediumFee?.toInt() ?? 0,
                  OnchainConfirmationSpeed.medium,
                ),
              ),
              SizedBox(width: 8.w),
              Expanded(
                child: _buildSpeedOption(
                  'Fast',
                  '~10 min',
                  fastFee?.toInt() ?? 0,
                  OnchainConfirmationSpeed.fast,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildSpeedOption(
    String label,
    String time,
    int feeSats,
    OnchainConfirmationSpeed speed,
  ) {
    final isSelected = _selectedSpeed == speed;
    return Semantics(
      button: true,
      selected: isSelected,
      child: GestureDetector(
        onTap: () {
          HapticFeedback.selectionClick();
          setState(() => _selectedSpeed = speed);
        },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: EdgeInsets.symmetric(vertical: 12.h, horizontal: 6.w),
          decoration: BoxDecoration(
            color:
                isSelected
                    ? AppColors.primary.withValues(alpha: 0.12)
                    : AppColors.surfaceSoft,
            borderRadius: BorderRadius.circular(AppRadius.md),
            border: Border.all(
              color: isSelected ? AppColors.primary : AppColors.line,
            ),
          ),
          child: Column(
            children: [
              Text(
                label,
                style: TextStyle(
                  color:
                      isSelected ? AppColors.primary : AppColors.textPrimary,
                  fontSize: 12.sp,
                  fontWeight: FontWeight.w700,
                ),
              ),
              SizedBox(height: 2.h),
              Text(time, style: AppText.caption.copyWith(fontSize: 10.sp)),
              SizedBox(height: 8.h),
              Text(
                sabiGroup(feeSats),
                style: TextStyle(
                  color: AppColors.textPrimary,
                  fontSize: 15.sp,
                  fontWeight: FontWeight.w700,
                ),
              ),
              Text('sats', style: AppText.caption.copyWith(fontSize: 10.sp)),
            ],
          ),
        ),
      ),
    );
  }
}

/// Bottom sheet that checks the app PIN before a large payment.
class _PinSheet extends StatefulWidget {
  const _PinSheet({required this.threshold, required this.verify});

  final String threshold;
  final Future<bool> Function(String pin) verify;

  @override
  State<_PinSheet> createState() => _PinSheetState();
}

class _PinSheetState extends State<_PinSheet> {
  final _controller = TextEditingController();
  String? _error;
  bool _checking = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_checking) return;
    final pin = _controller.text.trim();
    if (pin.length != 4) {
      setState(() => _error = 'Enter your 4-digit PIN');
      return;
    }
    setState(() {
      _checking = true;
      _error = null;
    });
    final ok = await widget.verify(pin);
    if (!mounted) return;
    if (ok) {
      Navigator.pop(context, true);
    } else {
      HapticFeedback.heavyImpact();
      _controller.clear();
      setState(() {
        _checking = false;
        _error = 'Incorrect PIN';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).viewInsets.bottom,
      ),
      child: SafeArea(
        child: Padding(
          padding: EdgeInsets.fromLTRB(24.w, 28.h, 24.w, 20.h),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SabiToneIcon(icon: Iconsax.lock_1, size: 56.w),
              SizedBox(height: 16.h),
              Text('Enter your PIN', style: AppText.h2),
              SizedBox(height: 6.h),
              Text(
                'Payments above ${widget.threshold} need your app PIN.',
                textAlign: TextAlign.center,
                style: AppText.body,
              ),
              SizedBox(height: 20.h),
              SizedBox(
                width: 200.w,
                child: TextField(
                  controller: _controller,
                  autofocus: true,
                  obscureText: true,
                  maxLength: 4,
                  textAlign: TextAlign.center,
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  onChanged: (v) {
                    if (v.length == 4) _submit();
                  },
                  onSubmitted: (_) => _submit(),
                  cursorColor: AppColors.primary,
                  style: TextStyle(
                    color: AppColors.textPrimary,
                    fontSize: 26.sp,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 18,
                  ),
                  decoration: InputDecoration(
                    counterText: '',
                    filled: true,
                    fillColor: AppColors.surfaceSoft,
                    errorText: _error,
                    contentPadding: EdgeInsets.symmetric(vertical: 14.h),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(AppRadius.md),
                      borderSide: const BorderSide(color: AppColors.lineStrong),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(AppRadius.md),
                      borderSide: const BorderSide(color: AppColors.primary),
                    ),
                    errorBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(AppRadius.md),
                      borderSide: const BorderSide(color: AppColors.accentRed),
                    ),
                    focusedErrorBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(AppRadius.md),
                      borderSide: const BorderSide(color: AppColors.accentRed),
                    ),
                  ),
                ),
              ),
              SizedBox(height: 20.h),
              SabiButton(
                label: 'Confirm',
                loading: _checking,
                onPressed: _submit,
              ),
              SizedBox(height: 8.h),
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: Text('Cancel', style: AppText.label),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
