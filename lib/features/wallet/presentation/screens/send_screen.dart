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
import 'package:sabi_wallet/core/widgets/sabi/sabi_pin_sheet.dart';
import 'package:sabi_wallet/core/widgets/widgets.dart';
import 'package:sabi_wallet/features/profile/presentation/providers/settings_provider.dart';
import 'package:sabi_wallet/features/send/data/verified_payee_store.dart';
import 'package:sabi_wallet/features/send/presentation/payee_verification_widgets.dart';
import 'package:sabi_wallet/features/send/services/branta_verification_service.dart';
import 'package:sabi_wallet/features/wallet/domain/models/recipient.dart';
import 'package:sabi_wallet/features/wallet/domain/models/send_transaction.dart';
import 'package:sabi_wallet/features/wallet/domain/onchain_rules.dart';
import 'package:sabi_wallet/features/wallet/domain/recipient_parser.dart';
import 'package:sabi_wallet/features/wallet/presentation/providers/rate_provider.dart';
import 'package:sabi_wallet/services/breez_spark_service.dart';
import 'package:sabi_wallet/services/contact_service.dart';
import 'package:sabi_wallet/services/rate_service.dart';
import 'package:sabi_wallet/services/firebase/webhook_bridge_services.dart';
import 'package:sabi_wallet/l10n/app_localizations.dart';
import 'package:sabi_wallet/services/ln_address_service.dart';
import 'qr_scanner_screen.dart';
import 'package:sabi_wallet/features/wallet/presentation/screens/payment_success_screen.dart';
import 'package:sabi_wallet/core/services/logger_service.dart';
import 'package:sabi_wallet/features/crosschain/domain/cross_chain_format.dart';
import 'package:sabi_wallet/features/crosschain/presentation/providers/cross_chain_providers.dart';
import 'package:sabi_wallet/features/crosschain/presentation/screens/send_usdt_screen.dart';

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

  // Bitcoin address payment state
  bool _isBitcoinAddress = false;
  PrepareSendPaymentResponse? _bitcoinPrepareResponse;
  OnchainConfirmationSpeed _selectedSpeed = OnchainConfirmationSpeed.medium;
  bool _loadingBitcoinFees = false;
  String? _bitcoinFeeError;

  // Payee verification (Branta). Only used when the setting is on.
  PayeeVerification? _payee;
  bool _checkingPayee = false;

  /// The destination [_payee] was looked up for.
  String? _payeeCheckedFor;

  /// Bumped per lookup so a late answer for an old recipient is ignored.
  int _payeeCheckToken = 0;

  /// The lookup in flight for the current recipient, if any. Completes
  /// once its result is in [_payee]. Send waits for it before signing.
  Future<void>? _payeeLookup;

  /// The user saw the tampered warning and chose to send anyway.
  bool _tamperAcknowledged = false;

  /// The tampered warning on screen, so a second caller waits for the same
  /// answer instead of opening it twice.
  Future<bool>? _tamperSheet;

  /// The one-time suggestion is on screen for this visit.
  bool _showingPayeeSuggestion = false;

  /// The raw text the current recipient was picked from.
  String? _recipientInput;

  /// The picked invoice carries its own amount, so To goes straight to
  /// Confirm.
  bool _recipientHasAmount = false;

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
      LoggerService.warn('Failed to fetch rate: $e');
      _fiatPerSat = null;
    }
  }

  Future<void> _loadRecent() async {
    try {
      final recent = await ContactService.getRecentContacts();
      if (mounted) setState(() => _recent = recent);
    } catch (_) {}
  }

  /// Opens the phone's contact picker; the chosen number goes straight to
  /// the amount step, like tapping a recent recipient.
  Future<void> _pickContact() async {
    final picked = await ContactService.pickPhoneContact();
    if (picked != null && mounted) _selectRecipient(picked);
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

  void _selectRecipientFromInput(String raw, {String? displayName}) {
    final input = raw.trim();
    if (input.isEmpty) {
      _showSnack('Enter a recipient');
      return;
    }

    final parsed = parseRecipient(input);
    // An address on another chain (EVM, Solana, Tron) goes to the Send USDT
    // flow, but only once the SDK confirms it is one.
    if (parsed.kind == ParsedRecipientKind.unknown &&
        looksLikeCrossChainAddress(input)) {
      _openCrossChainIfAddress(input).then((opened) {
        if (!opened && mounted) {
          _continueWithRecipient(input, displayName: displayName);
        }
      });
      return;
    }
    _continueWithRecipient(input, displayName: displayName);
  }

  /// Opens the Send USDT flow when the SDK says [input] is an address on
  /// another chain. False (and no screen) when it is not, or when the check
  /// cannot run.
  Future<bool> _openCrossChainIfAddress(String input) async {
    try {
      final details = await ref
          .read(crossChainServiceProvider)
          .parseAddress(input);
      if (details == null || !mounted) return false;
      await Navigator.of(context).pushReplacement(
        MaterialPageRoute(
          builder: (_) => SendUsdtScreen(initialDetails: details),
        ),
      );
      return true;
    } catch (e) {
      LoggerService.warn('Cross-chain address check failed: ${e.runtimeType}');
      return false;
    }
  }

  void _continueWithRecipient(String input, {String? displayName}) {
    final parsed = parseRecipient(input);
    final isBtcAddress = parsed.isBitcoinAddress;
    final type = switch (parsed.kind) {
      ParsedRecipientKind.lightningInvoice ||
      ParsedRecipientKind.bitcoinAddress => RecipientType.lightning,
      ParsedRecipientKind.lightningAddress => RecipientType.lnAddress,
      ParsedRecipientKind.npub => RecipientType.npub,
      ParsedRecipientKind.sabiName => RecipientType.sabiName,
      ParsedRecipientKind.phone => RecipientType.phone,
      ParsedRecipientKind.unknown => RecipientType.lightning,
    };
    final parsedInvoiceSats =
        parsed.kind == ParsedRecipientKind.lightningInvoice
            ? parsed.amountSats
            : null;
    setState(() {
      _isBitcoinAddress = isBtcAddress;
      _bitcoinPrepareResponse = null; // Reset when recipient changes
      _bitcoinFeeError = null;
      _recipient = Recipient(
        name: displayName ?? (isBtcAddress ? 'Bitcoin address' : parsed.value),
        identifier: parsed.value,
        type: type,
      );
      _recipientInput = input;
      _recipientHasAmount = parsedInvoiceSats != null;
      if (parsedInvoiceSats != null) {
        _mode = _CurrencyMode.sats;
        _userChoseUnit = true;
        _amountText = parsedInvoiceSats.toString();
      }
    });
    _routeAfterRecipient(
      input,
      paidIdentifier: parsed.value,
      paidType: payeeTypeFor(
        isBitcoinAddress: isBtcAddress,
        value: parsed.value,
      ),
    );
  }

  /// Leaves the To step: Confirm for an invoice with an amount, else Amount.
  void _advanceFromRecipient() {
    if (_recipient == null) return;
    setState(
      () => _step = _recipientHasAmount ? _SendStep.confirm : _SendStep.amount,
    );
  }

  /// After a scan, paste, typed recipient or contact: moves on at once
  /// (Confirm for an invoice with an amount, else Amount) and runs the
  /// payee check in the background. Confirm shows the result live; a
  /// tampered result shows the warning wherever the user is.
  void _routeAfterRecipient(
    String input, {
    required String paidIdentifier,
    required String? paidType,
  }) {
    setState(_clearPayeeCheck);
    _advanceFromRecipient();
    // TODO(branta): Lightning addresses and LNURL are not supported by
    // Branta yet, so they are not checked (paidType is null for them).
    _startPayeeLookup(
      input,
      paidIdentifier: paidIdentifier,
      paidType: paidType,
    );
  }

  /// Continue on the To step: moves on with the recipient already checked,
  /// or picks up what was typed (a new lookup).
  void _continueFromRecipient() {
    final typed = _recipientController.text.trim();
    if (_recipient != null && typed == _recipientInput) {
      _advanceFromRecipient();
      return;
    }
    _selectRecipientFromInput(typed);
  }

  /// The user edited the field after picking: the card no longer applies.
  void _onRecipientEdited(String value) {
    if (_recipientInput == null || value.trim() == _recipientInput) return;
    setState(() {
      _clearPayeeCheck();
      _recipient = null;
      _recipientInput = null;
      _recipientHasAmount = false;
      _isBitcoinAddress = false;
      _bitcoinPrepareResponse = null;
    });
  }

  // ---------------------------------------------------------------------
  // Payee verification
  // ---------------------------------------------------------------------

  void _clearPayeeCheck() {
    _payeeCheckToken++;
    _payee = null;
    _payeeCheckedFor = null;
    _checkingPayee = false;
    _payeeLookup = null;
    _tamperAcknowledged = false;
  }

  /// Starts the payee check for the current recipient in the background.
  /// [input] is the raw scanned or pasted text, so Branta parameters
  /// survive; [paidIdentifier] is the destination the payment will pay.
  /// Does nothing, and never calls Branta, while the setting is off.
  void _startPayeeLookup(
    String input, {
    required String paidIdentifier,
    required String? paidType,
  }) {
    if (paidType == null) return;
    final token = _payeeCheckToken;
    final lookup = _lookupPayee(token, input, paidIdentifier: paidIdentifier);
    _payeeLookup = lookup;
    lookup.then((_) {
      if (!mounted || token != _payeeCheckToken) return;
      if (identical(_payeeLookup, lookup)) _payeeLookup = null;
      if (_payee?.status == PayeeStatus.tampered) _warnTampered();
    });
  }

  Future<void> _lookupPayee(
    int token,
    String input, {
    required String paidIdentifier,
  }) async {
    // Send can open with an address before saved settings are read.
    if (!ref.read(settingsNotifierProvider).loaded) {
      await ref.read(settingsNotifierProvider.notifier).ready;
      if (!mounted || token != _payeeCheckToken) return;
    }
    if (!ref.read(settingsNotifierProvider).payeeVerificationEnabled) return;

    setState(() => _checkingPayee = true);
    PayeeVerification result;
    try {
      result = await ref.read(payeeVerifierProvider).verify(input);
    } catch (e) {
      LoggerService.warn('Payee check failed: ${e.runtimeType}');
      result = const PayeeVerification.unknown();
    }
    if (!mounted || token != _payeeCheckToken) return;
    setState(() {
      _checkingPayee = false;
      _payee = result;
      _payeeCheckedFor = paidIdentifier;
    });
  }

  /// Waits for a lookup still in flight, so a tampered answer cannot slip
  /// past a fast Send. Bounded: the verifier times out after 3 seconds.
  Future<void> _waitForPayeeLookup() async {
    final lookup = _payeeLookup;
    if (lookup == null) return;
    await lookup.timeout(const Duration(seconds: 5), onTimeout: () {});
  }

  /// Shows the tampered warning. Returns true when the user confirmed
  /// "Send anyway" twice; Cancel takes them back to pick a recipient.
  Future<bool> _warnTampered() {
    if (_tamperAcknowledged) return Future.value(true);
    return _tamperSheet ??= _showTamperedWarning().whenComplete(
      () => _tamperSheet = null,
    );
  }

  Future<bool> _showTamperedWarning() async {
    final sendAnyway = await showPayeeTamperedSheet(context);
    if (!mounted) return false;
    if (sendAnyway) {
      setState(() => _tamperAcknowledged = true);
      return true;
    }
    setState(() {
      _clearPayeeCheck();
      _recipient = null;
      _recipientInput = null;
      _recipientHasAmount = false;
      _isBitcoinAddress = false;
      _bitcoinPrepareResponse = null;
      _recipientController.clear();
      _step = _SendStep.recipient;
    });
    return false;
  }

  /// Binding check, run where the payment is built and signed: the card is
  /// only true if the destination being paid is the one Branta matched.
  /// Returns false when the send must stop.
  Future<bool> _bindPayee(String paidIdentifier, String? paidType) async {
    final payee = _payee;
    if (payee == null) return true;
    if (payee.status == PayeeStatus.tampered) return _warnTampered();
    if (paidType == null) {
      // Paying something Branta did not check: the card does not apply.
      if (payee.isMatch) setState(_clearPayeeCheck);
      return true;
    }
    switch (checkPayeeBinding(
      verification: payee,
      verifiedIdentifier: _payeeCheckedFor,
      paidIdentifier: paidIdentifier,
      paidType: paidType,
    )) {
      case PayeeBinding.notApplicable:
      case PayeeBinding.bound:
        return true;
      case PayeeBinding.stale:
        // Check the raw text again: it keeps Branta parameters and the
        // scheme that the bare destination lost. The binding then compares
        // what Branta matched with what is actually being paid.
        setState(_clearPayeeCheck);
        _startPayeeLookup(
          _recipientInput ?? paidIdentifier,
          paidIdentifier: paidIdentifier,
          paidType: paidType,
        );
        _showSnack('The payee changed. Checking it again.');
        return false;
      case PayeeBinding.mismatch:
        setState(() => _payee = payee.asTampered());
        return _warnTampered();
    }
  }

  /// Saves the verified payee on the transaction for Activity.
  Future<void> _rememberVerifiedPayee({
    required String? paymentId,
    required String? bolt11,
    required String? txid,
  }) async {
    final payee = _payee;
    if (payee == null || !payee.isMatch) return;
    try {
      await ref
          .read(verifiedPayeeStoreProvider)
          .save(
            VerifiedPayee(
              name: payee.name ?? 'Verified payee',
              logoUrl: payee.logoUrl,
              logoLightUrl: payee.logoLightUrl,
              verifiedAt: DateTime.now(),
            ),
            paymentId: paymentId,
            bolt11: bolt11,
            txid: txid,
          );
      ref.invalidate(verifiedPayeesProvider);
    } catch (e) {
      LoggerService.warn('Could not save verified payee: ${e.runtimeType}');
    }
  }

  void _selectRecipient(ContactInfo contact) {
    // Invoices and Bitcoin addresses take the same path as a paste, so they
    // move on the same way and get the payee check.
    final kind = parseRecipient(contact.identifier).kind;
    if (kind == ParsedRecipientKind.lightningInvoice ||
        kind == ParsedRecipientKind.bitcoinAddress) {
      _recipientController.text = contact.identifier;
      _selectRecipientFromInput(
        contact.identifier,
        displayName: contact.displayName,
      );
      return;
    }
    setState(() {
      _clearPayeeCheck();
      _recipientInput = contact.identifier;
      _recipientHasAmount = false;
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
      LoggerService.warn('QR scanner failed: ${e.runtimeType}');
      _showSnack(
        'Couldn\'t open the scanner. Paste the invoice or address instead.',
      );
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
          _bitcoinFeeError = BreezSparkService.getUserFriendlyErrorMessage(e);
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
  Future<bool> _verifyPin() => sabiConfirmPin(
    context,
    ref.read(secureStorageServiceProvider),
    message:
        'Payments above ${_fiatLabel(_pinThresholdFiat)} need your app PIN.',
  );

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

    final recipient = _recipient;
    setState(() => _isSending = true);
    try {
      Map<String, dynamic> result;

      // A tapped Send still waits for a lookup in flight, then the binding
      // check below applies its answer. Stop if the warning sent the user
      // back to pick another recipient.
      await _waitForPayeeLookup();
      if (!mounted || !identical(_recipient, recipient)) return;

      // Use Bitcoin-specific payment flow if it's a Bitcoin address
      if (_isBitcoinAddress && _bitcoinPrepareResponse != null) {
        final prepared = _bitcoinPrepareResponse!;
        // A stale fee quote fails at the SDK. Get a fresh one and let the
        // user review it instead of sending with fees they did not see.
        if (prepared.paymentMethod
                case SendPaymentMethod_BitcoinAddress(:final feeQuote)
            when isOnchainFeeQuoteExpired(feeQuote.expiresAt, DateTime.now())) {
          _showSnack(AppLocalizations.of(context)!.onchainFeesUpdated);
          await _prepareBitcoinPayment(sats);
          return;
        }
        final paidAddress = switch (prepared.paymentMethod) {
          SendPaymentMethod_BitcoinAddress(:final address) => address.address,
          _ => _recipient!.identifier,
        };
        if (!await _bindPayee(
              paidAddress,
              PayeeDestinationType.bitcoinAddress,
            ) ||
            !identical(_recipient, recipient)) {
          return;
        }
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
        if (!await _bindPayee(
              paymentIdentifier,
              payeeTypeFor(isBitcoinAddress: false, value: paymentIdentifier),
            ) ||
            !identical(_recipient, recipient)) {
          return;
        }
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
      final txid = result['txid'] as String?;
      final paymentId = (result['payment'] as dynamic)?.id as String?;
      final transactionId = txid ?? paymentId;
      await _rememberVerifiedPayee(
        paymentId: paymentId,
        bolt11: _isBitcoinAddress ? null : _recipient?.identifier,
        txid: txid,
      );
      if (!mounted) return;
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
      LoggerService.warn('Send error', error: e, stackTrace: st);
      // Send push notification for failed payment
      BreezWebhookBridgeService().sendPaymentFailedNotification(
        amountSats: sats,
        errorMessage: e.toString(),
        recipientName: _recipient?.name,
      );
      _showSnack(friendly);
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
        backgroundColor: AppColors.bgCanvas,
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

  /// The suggestion appears once, on the first Send after settings load,
  /// and only while the setting is off.
  bool _showPayeeSuggestion() {
    final settings = ref.watch(settingsNotifierProvider);
    if (_showingPayeeSuggestion) return !settings.payeeVerificationEnabled;
    if (!settings.loaded ||
        settings.payeeVerificationEnabled ||
        settings.payeeVerificationSuggested) {
      return false;
    }
    _showingPayeeSuggestion = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        ref
            .read(settingsNotifierProvider.notifier)
            .markPayeeVerificationSuggested();
      }
    });
    return true;
  }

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
              if (_showPayeeSuggestion()) ...[
                SizedBox(height: 16.h),
                PayeeVerificationSuggestion(
                  onTurnOn: () {
                    ref
                        .read(settingsNotifierProvider.notifier)
                        .setPayeeVerification(true);
                    setState(() => _showingPayeeSuggestion = false);
                  },
                  onNotNow:
                      () => setState(() => _showingPayeeSuggestion = false),
                ),
              ],
              SizedBox(height: 18.h),
              SabiTextField(
                controller: _recipientController,
                hint: 'Address or invoice',
                onChanged: _onRecipientEdited,
                onSubmitted: _selectRecipientFromInput,
              ),
              if (_checkingPayee || _payee != null) ...[
                SizedBox(height: 12.h),
                PayeeToStepSlot(loading: _checkingPayee, verification: _payee),
              ],
              SizedBox(height: 12.h),
              Row(
                key: const ValueKey('send_entry_pills'),
                children: [
                  Expanded(
                    child: _chipButton(
                      'Paste',
                      Iconsax.clipboard_text,
                      _pasteRecipient,
                    ),
                  ),
                  SizedBox(width: 8.w),
                  Expanded(
                    child: _chipButton('Scan', Iconsax.scan, _openQRScanner),
                  ),
                  SizedBox(width: 8.w),
                  Expanded(
                    child: _chipButton(
                      'Contacts',
                      Iconsax.profile_2user,
                      _pickContact,
                    ),
                  ),
                  SizedBox(width: 8.w),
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
              if (_recent.isNotEmpty) ...[
                const SabiSectionHeader(title: 'Recent'),
                SizedBox(height: 10.h),
                ..._recent.take(5).map(_contactTile),
                SizedBox(height: 14.h),
              ],
              if (_recent.isEmpty)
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
              _continueFromRecipient();
            },
          ),
        ),
      ],
    );
  }

  /// Stadium entry pill (Paste / Scan / Contacts / Recent).
  Widget _chipButton(String label, IconData icon, VoidCallback onTap) {
    return Material(
      key: ValueKey('send_pill_${label.toLowerCase()}'),
      color: AppColors.surfaceElevated,
      shape: const StadiumBorder(),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () {
          HapticFeedback.selectionClick();
          onTap();
        },
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: 8.w, vertical: 11.h),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 15.sp, color: AppColors.textPrimary),
                SizedBox(width: 6.w),
                Text(label, style: AppText.title.copyWith(fontSize: 13.sp)),
              ],
            ),
          ),
        ),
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
          SabiInitialAvatar(name: _isBitcoinAddress ? '₿' : name, size: 36.w),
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
        if (_payee?.isMatch ?? false)
          Padding(
            padding: EdgeInsets.fromLTRB(20.w, 0, 20.w, 10.h),
            child: PayeeCompactLine(verification: _payee!),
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
              // Payee check, directly under the amount: the skeleton while
              // Branta answers, then the result in place. Never blocks Send.
              AnimatedSize(
                duration: const Duration(milliseconds: 200),
                alignment: Alignment.topCenter,
                child:
                    _checkingPayee || _payee != null
                        ? Padding(
                          padding: EdgeInsets.only(top: 14.h),
                          child: PayeeVerificationSlot(
                            loading: _checkingPayee,
                            verification: _payee,
                          ),
                        )
                        : const SizedBox(width: double.infinity),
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
              if (_isBitcoinAddress) ...[
                const OnchainSendHint(),
                SizedBox(height: 12.h),
                _buildBitcoinFeeSelector(),
              ] else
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
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Could not load fees', style: AppText.title),
                  SizedBox(height: 4.h),
                  // Why: e.g. not enough balance, or below the minimum.
                  Text(
                    _bitcoinFeeError!,
                    key: const ValueKey('bitcoin_fee_error'),
                    style: AppText.caption,
                  ),
                ],
              ),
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
          Text('Pay more to confirm faster.', style: AppText.caption),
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
                  color: isSelected ? AppColors.primary : AppColors.textPrimary,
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

/// Shown on the confirm step of an on-chain send. Most "sent but not
/// received" reports come from paying another Sabi wallet on-chain, where the
/// receiver has to wait for confirmations and open Sabi to claim.
class OnchainSendHint extends StatelessWidget {
  const OnchainSendHint({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return SabiCard(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SabiToneIcon(icon: Iconsax.info_circle, tone: SabiTone.orange),
          SizedBox(width: 12.w),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(l10n.onchainSendHintTitle, style: AppText.title),
                SizedBox(height: 4.h),
                Text(l10n.onchainSendHint, style: AppText.caption),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
