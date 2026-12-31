import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:iconsax/iconsax.dart';
import 'package:share_plus/share_plus.dart';
import 'package:sabi_wallet/core/constants/colors.dart';
import 'package:sabi_wallet/core/theme/app_theme.dart';
import 'package:sabi_wallet/core/widgets/sabi/sabi.dart';
import 'package:sabi_wallet/core/widgets/widgets.dart';
import 'package:sabi_wallet/services/breez_spark_service.dart';
import 'package:sabi_wallet/services/rate_service.dart';
import 'package:sabi_wallet/services/profile_service.dart';
import 'package:sabi_wallet/features/wallet/presentation/screens/onchain_deposits_screen.dart';
import 'package:sabi_wallet/features/cashu/application/ecash_service.dart';
import 'package:sabi_wallet/features/cashu/domain/ecash_mint_profile.dart';
import 'package:sabi_wallet/features/cashu/presentation/providers/cashu_providers.dart';
import 'package:sabi_wallet/features/profile/presentation/providers/settings_provider.dart';
import 'package:sabi_wallet/core/services/logger_service.dart';

/// Receive method tab
enum ReceiveMethod { lightning, bitcoin }

enum ReceiveUnit { sats, usdb }

/// Where the Receive screen opens (chosen in the Receive sheet on Home).
enum ReceiveEntry {
  /// Lightning tab, entering an amount for an invoice (the default).
  lightningAmount,

  /// Lightning tab, showing the reusable Lightning address.
  lightningAddress,

  /// Bitcoin (on-chain) tab.
  bitcoin,
}

/// Whether [payment] pays the invoice shown on the Receive screen: an
/// incoming payment for that exact invoice or, when the SDK's record does
/// not carry the invoice, an incoming payment of the invoice's amount
/// ([invoiceSats] is null for USDB invoices, which only match by invoice).
@visibleForTesting
bool paymentPaysInvoice(
  PaymentRecord payment, {
  required String bolt11,
  required int? invoiceSats,
}) {
  if (!payment.isIncoming) return false;
  final paid = payment.bolt11?.trim().toLowerCase();
  if (paid != null && paid.isNotEmpty) {
    return paid == bolt11.trim().toLowerCase();
  }
  return invoiceSats != null && payment.amountSats == invoiceSats;
}

class ReceiveScreen extends ConsumerStatefulWidget {
  const ReceiveScreen({
    super.key,
    this.initialEntry = ReceiveEntry.lightningAmount,
    this.initialUnit = ReceiveUnit.sats,
  });

  final ReceiveEntry initialEntry;

  /// Unit of the Lightning amount (USDB from the USDB wallet card).
  final ReceiveUnit initialUnit;

  @override
  ConsumerState<ReceiveScreen> createState() => _ReceiveScreenState();
}

class _ReceiveScreenState extends ConsumerState<ReceiveScreen>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;
  late ReceiveMethod _selectedMethod;

  /// Lightning tab shows the Lightning address instead of the amount entry.
  late bool _showAddress;

  // Lightning state
  int? selectedAmount;
  String _amountInput = '';
  late ReceiveUnit _receiveUnit = widget.initialUnit;
  final TextEditingController _descriptionController = TextEditingController();
  String? _bolt11;
  String? _invoiceLabel;
  int? _invoiceSats; // null for USDB invoices
  bool _invoicePaid = false;
  StreamSubscription<PaymentRecord>? _paidSub;
  bool _creating = false;
  UserProfile? _userProfile;

  // Lightning address: the ecash wallet's <npub>@npubx.cash.
  String? _lnAddress;
  String? _lnAddressMint;
  bool _addressLoaded = false;
  bool _ecashHidden = false;
  Timer? _claimTimer;

  // Bitcoin state
  String? _bitcoinAddress;
  bool _loadingBitcoinAddress = false;
  String? _bitcoinAddressError;

  final List<int> presetAmounts = [1000, 5000, 10000, 50000];

  @override
  void initState() {
    super.initState();
    final bitcoin = widget.initialEntry == ReceiveEntry.bitcoin;
    _selectedMethod = bitcoin ? ReceiveMethod.bitcoin : ReceiveMethod.lightning;
    _showAddress = widget.initialEntry == ReceiveEntry.lightningAddress;
    _tabController = TabController(
      length: 2,
      vsync: this,
      initialIndex: bitcoin ? 1 : 0,
    );
    _tabController.addListener(_onTabChanged);
    _paidSub = BreezSparkService.paymentStream.listen(_onPayment);
    _loadUserProfile();
    _loadLightningAddress();
    if (bitcoin) _loadBitcoinAddress();
  }

  /// Loads the Lightning address and claims what was paid to it, then keeps
  /// claiming while this screen is open, so a payment shows up here.
  Future<void> _loadLightningAddress() async {
    final hidden = !ref.read(settingsNotifierProvider).showEcash;
    String? address;
    String? mint;
    if (!hidden) {
      try {
        final service = await ref.read(ecashServiceProvider.future);
        address = service.lightningAddress;
        mint = service.lightningAddressMintUrl;
        if (address != null && mounted) {
          unawaited(_claim(service));
          _claimTimer = Timer.periodic(
            const Duration(seconds: 20),
            (_) => _claim(service),
          );
        }
      } catch (e) {
        LoggerService.warn('Receive: ecash wallet unavailable: ${e.runtimeType}');
      }
    }
    if (!mounted) return;
    setState(() {
      _ecashHidden = hidden;
      _lnAddress = address;
      _lnAddressMint = mint;
      _addressLoaded = true;
    });
  }

  Future<void> _claim(EcashService service) async {
    final sats = await claimLightningAddressQuietly(service);
    if (sats <= 0 || !mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'Received ${sabiGroup(sats)} sats to your Lightning address '
          '(in Ecash)',
        ),
      ),
    );
  }

  void _onTabChanged() {
    final method =
        _tabController.index == 0
            ? ReceiveMethod.lightning
            : ReceiveMethod.bitcoin;
    if (method == _selectedMethod) return;
    setState(() => _selectedMethod = method);
    if (method == ReceiveMethod.bitcoin && _bitcoinAddress == null) {
      _loadBitcoinAddress();
    }
  }

  Future<void> _loadUserProfile() async {
    UserProfile? profile;
    try {
      profile = await ProfileService.getProfile();
    } catch (e) {
      LoggerService.warn('Receive: could not load profile: $e');
    }
    if (mounted) setState(() => _userProfile = profile);
  }

  Future<void> _loadBitcoinAddress() async {
    if (_loadingBitcoinAddress) return;
    setState(() {
      _loadingBitcoinAddress = true;
      _bitcoinAddressError = null;
    });

    try {
      final address = await BreezSparkService.getBitcoinAddress();
      if (mounted) {
        setState(() {
          _bitcoinAddress = address;
          _loadingBitcoinAddress = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _bitcoinAddressError = e.toString().replaceAll('Exception: ', '');
          _loadingBitcoinAddress = false;
        });
      }
    }
  }

  @override
  void dispose() {
    _paidSub?.cancel();
    _claimTimer?.cancel();
    _tabController.removeListener(_onTabChanged);
    _tabController.dispose();
    _descriptionController.dispose();
    super.dispose();
  }

  String? get _lightningAddress => _lnAddress;

  /// What the Lightning QR shows: the invoice if one was created, otherwise
  /// the reusable Lightning address.
  String? get _lightningQrData => _bolt11 ?? _lightningAddress;

  /// What the current tab offers to copy or share.
  String? get _currentShareData =>
      _selectedMethod == ReceiveMethod.bitcoin
          ? _bitcoinAddress
          : _lightningQrData;

  Future<void> _share(String text) async {
    HapticFeedback.lightImpact();
    try {
      await SharePlus.instance.share(ShareParams(text: text));
    } catch (e) {
      LoggerService.warn('Share failed: $e');
      if (mounted) sabiCopy(context, text, 'Address');
    }
  }

  /// Sats requested via a preset or the typed amount.
  int? get _requestedSats {
    if (selectedAmount != null) return selectedAmount;
    return int.tryParse(_amountInput.replaceAll(',', '').trim());
  }

  bool get _canCreate {
    if (_receiveUnit == ReceiveUnit.sats) return (_requestedSats ?? 0) > 0;
    return (double.tryParse(_amountInput.replaceAll(',', '')) ?? 0) > 0;
  }

  @override
  Widget build(BuildContext context) {
    final shareData = _currentShareData;
    return Scaffold(
      backgroundColor: AppColors.bgCanvas,
      body: SafeArea(
        child: Column(
          children: [
            SabiTopBar(
              title: 'Receive',
              trailing: SabiHeaderButton(
                icon: Iconsax.export_1,
                tooltip: 'Share',
                onTap: () {
                  if (shareData != null) _share(shareData);
                },
              ),
            ),
            Padding(
              padding: EdgeInsets.fromLTRB(20.w, 8.h, 20.w, 4.h),
              child: SabiSegmented(
                labels: const ['Lightning', 'Bitcoin'],
                icons: const [Iconsax.flash_1, Iconsax.bitcoin_refresh],
                index: _tabController.index,
                onChanged: (i) => _tabController.animateTo(i),
              ),
            ),
            Expanded(
              child: TabBarView(
                controller: _tabController,
                children: [_buildLightningTab(), _buildBitcoinTab()],
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ---------------------------------------------------------------------
  // Lightning
  // ---------------------------------------------------------------------

  Widget _buildLightningTab() {
    if (_bolt11 != null) return _buildInvoiceView();
    if (_showAddress) return _buildAddressView();
    return _buildAmountEntry();
  }

  Widget _qrCard(String? data, String copyLabel, String emptyMessage) {
    return Center(
      child: SabiQrCard(
        data: data,
        caption: data == null ? null : 'Tap to copy',
        onTap: data == null ? null : () => sabiCopy(context, data, copyLabel),
        placeholder:
            _addressLoaded
                ? SabiQrPlaceholder(message: emptyMessage)
                : const SabiQrPlaceholder(
                  message: 'Loading your Lightning address…',
                  loading: true,
                ),
      ),
    );
  }

  /// Reusable Lightning address: QR, copy / share.
  Widget _buildAddressView() {
    final address = _lightningAddress;
    return ListView(
      key: const ValueKey('receive_address_view'),
      padding: EdgeInsets.fromLTRB(20.w, 16.h, 20.w, 28.h),
      children: [
        _qrCard(
          address,
          'Lightning address',
          _ecashHidden
              ? 'Your Lightning address receives into Ecash. Turn on '
                  '"Show Ecash" in Settings to use it.'
              : 'Your Lightning address is not available right now.',
        ),
        SizedBox(height: 18.h),
        if (address != null)
          _ShareBlock(
            title: address,
            subtitle:
                'Your Lightning address. Reuse it as often as you like. '
                'Payments arrive in your Ecash balance at '
                '${_lnAddressMint == null ? 'the mint' : EcashMintProfile.forUrl(_lnAddressMint!).host}. '
                'Ecash is custodial: the mint holds the bitcoin.',
            onCopy: () => sabiCopy(context, address, 'Lightning address'),
            onShare: () => _share(address),
          ),
        SizedBox(height: 18.h),
        SabiSecondaryButton(
          key: const ValueKey('request_amount_button'),
          label: 'Request an amount',
          icon: Iconsax.receipt_add,
          onPressed: () => setState(() => _showAddress = false),
        ),
      ],
    );
  }

  /// Marks the shown invoice paid when its payment arrives, so the screen
  /// does not keep offering an invoice that can no longer be used.
  void _onPayment(PaymentRecord payment) {
    final invoice = _bolt11;
    if (!mounted || invoice == null || _invoicePaid) return;
    if (!paymentPaysInvoice(
      payment,
      bolt11: invoice,
      invoiceSats: _invoiceSats,
    )) {
      return;
    }
    setState(() => _invoicePaid = true);
  }

  void _clearInvoice() {
    _bolt11 = null;
    _invoiceLabel = null;
    _invoiceSats = null;
    _invoicePaid = false;
  }

  /// Shown in place of the QR once the invoice is paid.
  Widget _paidCard() {
    return Container(
      key: const ValueKey('receive_invoice_paid'),
      width: double.infinity,
      padding: EdgeInsets.symmetric(vertical: 36.h, horizontal: 20.w),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(20.r),
      ),
      child: Column(
        children: [
          Icon(
            Iconsax.tick_circle5,
            size: 72.sp,
            color: AppColors.statusSuccess,
          ),
          SizedBox(height: 14.h),
          Text(
            'Paid · ${_invoiceLabel ?? ''}',
            textAlign: TextAlign.center,
            style: AppText.title.copyWith(fontSize: 18.sp),
          ),
          SizedBox(height: 6.h),
          Text(
            'This invoice has been paid. The sats are in your balance.',
            textAlign: TextAlign.center,
            style: AppText.caption,
          ),
        ],
      ),
    );
  }

  /// A created invoice: QR, copy / share, and a way to start over. Once
  /// paid, the QR and share options give way to a "Paid" card.
  Widget _buildInvoiceView() {
    final invoice = _bolt11!;
    return ListView(
      key: const ValueKey('receive_invoice_view'),
      padding: EdgeInsets.fromLTRB(20.w, 16.h, 20.w, 28.h),
      children: [
        if (_invoicePaid)
          _paidCard()
        else ...[
          _qrCard(invoice, 'Invoice', ''),
          SizedBox(height: 18.h),
          _ShareBlock(
            title: 'Invoice · ${_invoiceLabel ?? ''}',
            subtitle: 'One-time invoice. Expires if unpaid.',
            value: invoice,
            onCopy: () => sabiCopy(context, invoice, 'Invoice'),
            onShare: () => _share(invoice),
          ),
        ],
        SizedBox(height: 18.h),
        SabiSecondaryButton(
          label: 'New amount',
          icon: Iconsax.receipt_add,
          onPressed: () => setState(_clearInvoice),
        ),
        SizedBox(height: 6.h),
        TextButton.icon(
          onPressed:
              () => setState(() {
                _clearInvoice();
                _showAddress = true;
              }),
          icon: Icon(Iconsax.flash_1, size: 16.sp),
          label: const Text('Show my Lightning address'),
        ),
      ],
    );
  }

  /// Amount on the big display: grouped sats, or dollars as typed.
  String get _amountDisplay {
    if (_amountInput.isEmpty) return '0';
    if (_receiveUnit == ReceiveUnit.usdb) return _amountInput;
    return sabiGroup(int.tryParse(_amountInput) ?? 0);
  }

  void _keypadDigit(String digit) {
    setState(() {
      var next = _amountInput;
      if (digit == '.') {
        if (_receiveUnit == ReceiveUnit.sats || next.contains('.')) return;
        next = next.isEmpty ? '0.' : '$next.';
      } else {
        final cents = next.contains('.') ? next.split('.')[1].length : 0;
        if (_receiveUnit == ReceiveUnit.usdb && cents >= 2) return;
        if (next.replaceAll('.', '').length >= 12) return;
        next = next == '0' ? digit : '$next$digit';
      }
      _setAmountInput(next);
    });
  }

  void _keypadDelete() {
    if (_amountInput.isEmpty) return;
    setState(
      () => _setAmountInput(_amountInput.substring(0, _amountInput.length - 1)),
    );
  }

  /// Sets the typed amount and highlights the matching preset, if any.
  void _setAmountInput(String value) {
    _amountInput = value;
    final sats = int.tryParse(value);
    selectedAmount =
        _receiveUnit == ReceiveUnit.sats && presetAmounts.contains(sats)
            ? sats
            : null;
  }

  /// Amount entry: big amount, sats / USDB toggle, preset pills, dark
  /// keypad, optional memo, and the create button.
  Widget _buildAmountEntry() {
    final usdb = _receiveUnit == ReceiveUnit.usdb;
    return Column(
      key: const ValueKey('receive_amount_view'),
      children: [
        Expanded(
          child: ListView(
            padding: EdgeInsets.fromLTRB(20.w, 16.h, 20.w, 8.h),
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text('Request an amount', style: AppText.h2),
                  ),
                  TextButton.icon(
                    key: const ValueKey('show_address_button'),
                    onPressed: () => setState(() => _showAddress = true),
                    icon: Icon(Iconsax.flash_1, size: 15.sp),
                    label: const Text('My address'),
                  ),
                ],
              ),
              SizedBox(height: 14.h),
              Center(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text.rich(
                    TextSpan(
                      children: [
                        if (usdb)
                          TextSpan(
                            text: '\$',
                            style: AppText.display(
                              26.sp,
                              color: AppColors.textSecondary,
                            ),
                          ),
                        TextSpan(
                          text: _amountDisplay,
                          style: AppText.display(
                            44.sp,
                            color:
                                _amountInput.isEmpty
                                    ? AppColors.textMuted
                                    : AppColors.textPrimary,
                          ),
                        ),
                        TextSpan(
                          text: usdb ? ' USDB' : ' sats',
                          style: AppText.display(
                            20.sp,
                            color: AppColors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                    key: const ValueKey('receive_amount_display'),
                  ),
                ),
              ),
              SizedBox(height: 16.h),
              SabiSegmented(
                labels: const ['sats', 'USDB'],
                index: usdb ? 1 : 0,
                onChanged:
                    (i) => setState(() {
                      _receiveUnit = i == 0 ? ReceiveUnit.sats : ReceiveUnit.usdb;
                      selectedAmount = null;
                      _amountInput = '';
                    }),
              ),
              if (!usdb) ...[
                SizedBox(height: 12.h),
                AmountChips(
                  key: const ValueKey('receive_presets'),
                  amounts: presetAmounts,
                  selectedAmount: selectedAmount,
                  formatAmount: sabiSats,
                  onSelected:
                      (amount) => setState(
                        () => _setAmountInput(amount?.toString() ?? ''),
                      ),
                ),
              ],
              SizedBox(height: 12.h),
              SabiTextField(
                controller: _descriptionController,
                hint: 'What is it for? (optional)',
                icon: Iconsax.note_2,
                maxLines: 2,
                minLines: 1,
              ),
            ],
          ),
        ),
        Padding(
          padding: EdgeInsets.symmetric(horizontal: 12.w),
          child: AmountKeypad(
            showDecimal: usdb,
            onDigit: _keypadDigit,
            onDelete: _keypadDelete,
          ),
        ),
        Padding(
          padding: EdgeInsets.fromLTRB(20.w, 10.h, 20.w, 16.h),
          child: SabiPrimaryButton(
            key: const ValueKey('create_invoice_button'),
            label: 'Create invoice',
            icon: Iconsax.receipt_add,
            loading: _creating,
            onPressed:
                _canCreate
                    ? () {
                      HapticFeedback.mediumImpact();
                      FocusScope.of(context).unfocus();
                      _createInvoice();
                    }
                    : null,
          ),
        ),
      ],
    );
  }

  Future<void> _createInvoice() async {
    int satsToCreate;
    String label;
    if (_receiveUnit == ReceiveUnit.sats) {
      final sats = _requestedSats;
      if (sats == null || sats <= 0) return;
      satsToCreate = sats;
      label = '${sabiGroup(sats)} sats';
    } else {
      // USDB: convert input USD to sats
      final usd = double.tryParse(_amountInput.replaceAll(',', '')) ?? 0.0;
      final btcUsd = await RateService.getBtcToUsdRate();
      satsToCreate = ((usd / btcUsd) * 100000000).round();
      if (satsToCreate <= 0) return;
      label = '\$${sabiGroup(usd, decimals: 2)} USDB';
    }
    setState(() => _creating = true);
    try {
      final username = _userProfile?.username ?? 'Sabi Wallet';
      final memo =
          _descriptionController.text.isEmpty
              ? 'Payment to $username'
              : _descriptionController.text;
      final String result;
      if (_receiveUnit == ReceiveUnit.usdb) {
        result = await BreezSparkService.createTokenInvoice(
          sats: satsToCreate,
          tokenIdentifier: BreezSparkService.usdbTokenIdentifier,
          memo: memo,
        );
      } else {
        result = await BreezSparkService.createInvoice(
          sats: satsToCreate,
          memo: memo,
        );
      }

      if (!mounted) return;

      setState(() {
        _bolt11 = result;
        _invoiceLabel = label;
        _invoiceSats =
            _receiveUnit == ReceiveUnit.sats ? satsToCreate : null;
        _invoicePaid = false;
      });
    } catch (e) {
      if (!mounted) return;
      LoggerService.warn('Create invoice failed: ${e.runtimeType}');
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Couldn\'t create the invoice. '
            '${BreezSparkService.getUserFriendlyErrorMessage(e)}',
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _creating = false);
    }
  }

  // ---------------------------------------------------------------------
  // Bitcoin
  // ---------------------------------------------------------------------

  Widget _buildBitcoinTab() {
    final address = _bitcoinAddress;
    return ListView(
      padding: EdgeInsets.fromLTRB(20.w, 16.h, 20.w, 28.h),
      children: [
        if (address == null &&
            _loadingBitcoinAddress &&
            _bitcoinAddressError == null)
          const _QrCardSkeleton()
        else
          Center(
            child: SabiQrCard(
              data: address,
              caption: address == null ? null : 'Tap to copy',
              onTap:
                  address == null
                      ? null
                      : () => sabiCopy(context, address, 'Bitcoin address'),
              placeholder: _bitcoinPlaceholder(),
            ),
          ),
        SizedBox(height: 18.h),
        if (address != null)
          _ShareBlock(
            title: 'Bitcoin address',
            subtitle: 'For on-chain deposits',
            value: address,
            onCopy: () => sabiCopy(context, address, 'Bitcoin address'),
            onShare: () => _share(address),
          ),
        SizedBox(height: 12.h),
        SabiCard(
          onTap: () {
            Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const OnchainDepositsScreen()),
            );
          },
          child: Row(
            children: [
              const SabiToneIcon(icon: Iconsax.import_1, tone: SabiTone.green),
              SizedBox(width: 12.w),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Incoming deposits', style: AppText.title),
                    SizedBox(height: 2.h),
                    Text('Track on-chain deposits', style: AppText.caption),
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
        SizedBox(height: 12.h),
        SabiCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Good to know', style: AppText.title),
              SizedBox(height: 12.h),
              _infoRow(Iconsax.repeat, 'This address is reusable.'),
              _infoRow(
                Iconsax.clock,
                'Deposits are claimed after 3 confirmations '
                    '(about 30 minutes).',
              ),
              _infoRow(
                Iconsax.wallet_check,
                'Funds are claimed to your balance automatically.',
              ),
              _infoRow(
                Iconsax.info_circle,
                'A network fee is taken when a deposit is claimed.',
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _bitcoinPlaceholder() {
    if (_bitcoinAddressError != null) {
      return SabiQrPlaceholder(
        message: 'Could not load your Bitcoin address.',
        icon: Iconsax.warning_2,
        action: TextButton(
          onPressed: _loadBitcoinAddress,
          child: const Text('Retry'),
        ),
      );
    }
    return SabiQrPlaceholder(
      message: 'Get an address for on-chain deposits.',
      icon: Iconsax.bitcoin_refresh,
      action: TextButton(
        onPressed: _loadBitcoinAddress,
        child: const Text('Load address'),
      ),
    );
  }

  Widget _infoRow(IconData icon, String text) {
    const color = AppColors.textSecondary;
    return Padding(
      padding: EdgeInsets.only(bottom: 10.h),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: color, size: 16.sp),
          SizedBox(width: 10.w),
          Expanded(
            child: Text(text, style: AppText.label.copyWith(color: color)),
          ),
        ],
      ),
    );
  }
}

/// Grey stand-in for the on-chain QR card and address block while the
/// Bitcoin address loads.
class _QrCardSkeleton extends StatelessWidget {
  const _QrCardSkeleton();

  @override
  Widget build(BuildContext context) {
    // Same footprint as SabiQrCard: 210 QR + 10 inner + 14 outer padding.
    final cardSize = 210.w + 48.w;
    return Semantics(
      label: 'Loading Bitcoin address',
      child: Column(
        children: [
          Center(
            child: SabiSkeleton(
              width: cardSize,
              height: cardSize,
              radius: AppRadius.xl + 4.r,
            ),
          ),
          SizedBox(height: 18.h),
          SabiSkeleton(height: 72.h, radius: AppRadius.lg),
        ],
      ),
    );
  }
}

/// Title, optional value preview, and Copy / Share buttons under a QR code.
class _ShareBlock extends StatelessWidget {
  const _ShareBlock({
    required this.title,
    required this.subtitle,
    required this.onCopy,
    required this.onShare,
    this.value,
  });

  final String title;
  final String subtitle;
  final String? value;
  final VoidCallback onCopy;
  final VoidCallback onShare;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Text(
          title,
          textAlign: TextAlign.center,
          style: AppText.title.copyWith(fontSize: 16.sp),
        ),
        SizedBox(height: 4.h),
        Text(subtitle, textAlign: TextAlign.center, style: AppText.caption),
        if (value != null) ...[
          SizedBox(height: 10.h),
          Container(
            width: double.infinity,
            padding: EdgeInsets.symmetric(horizontal: 14.w, vertical: 10.h),
            decoration: BoxDecoration(
              color: AppColors.surfaceSoft,
              borderRadius: BorderRadius.circular(AppRadius.sm),
              border: Border.all(color: AppColors.line),
            ),
            child: Text(
              value!,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: TextStyle(
                color: AppColors.textSecondary,
                fontSize: 12.sp,
                fontFamily: 'monospace',
              ),
            ),
          ),
        ],
        SizedBox(height: 14.h),
        Row(
          children: [
            Expanded(
              child: SabiButton(
                label: 'Copy',
                icon: Iconsax.copy,
                secondary: true,
                onPressed: onCopy,
              ),
            ),
            SizedBox(width: 10.w),
            Expanded(
              child: SabiButton(
                label: 'Share',
                icon: Iconsax.export_1,
                onPressed: onShare,
              ),
            ),
          ],
        ),
      ],
    );
  }
}
