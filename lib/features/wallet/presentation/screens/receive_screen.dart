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
import 'package:sabi_wallet/features/wallet/presentation/widgets/edit_lightning_address_modal.dart';
import 'package:sabi_wallet/core/services/logger_service.dart';

/// Receive method tab
enum ReceiveMethod { lightning, bitcoin }

enum ReceiveUnit { sats, usdb }

class ReceiveScreen extends ConsumerStatefulWidget {
  const ReceiveScreen({super.key});

  @override
  ConsumerState<ReceiveScreen> createState() => _ReceiveScreenState();
}

class _ReceiveScreenState extends ConsumerState<ReceiveScreen>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;
  ReceiveMethod _selectedMethod = ReceiveMethod.lightning;

  // Lightning state
  int? selectedAmount;
  String _amountInput = '';
  ReceiveUnit _receiveUnit = ReceiveUnit.sats;
  final TextEditingController _amountController = TextEditingController();
  final TextEditingController _descriptionController = TextEditingController();
  String? _bolt11;
  String? _invoiceLabel;
  bool _creating = false;
  bool _isSyncingLightningAddress = false;
  UserProfile? _userProfile;
  bool _profileLoaded = false;

  // Bitcoin state
  String? _bitcoinAddress;
  bool _loadingBitcoinAddress = false;
  String? _bitcoinAddressError;

  final List<int> presetAmounts = [1000, 5000, 10000, 50000];

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    _tabController.addListener(_onTabChanged);
    _loadUserProfile();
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
    if (mounted) {
      setState(() {
        _userProfile = profile;
        _profileLoaded = true;
      });
    }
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

  // Ignored: referenced via UI callbacks in other builds or by future features
  // ignore: unused_element
  Future<void> _refreshLightningAddress() async {
    if (_isSyncingLightningAddress) return;
    setState(() => _isSyncingLightningAddress = true);
    try {
      await BreezSparkService.fetchLightningAddress();
      await _loadUserProfile();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Lightning address refreshed')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Failed to refresh: ${e.toString().replaceAll('Exception: ', '')}',
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _isSyncingLightningAddress = false);
    }
  }

  // Ignored: referenced via UI callbacks in other builds or by future features
  // ignore: unused_element
  Future<void> _showEditLightningAddressModal() async {
    final currentUsername =
        _userProfile?.lightningAddress?.username ??
        _userProfile?.username ??
        '';
    final hasExisting = _userProfile?.hasLightningAddress ?? false;

    final result = await showEditLightningAddressModal(
      context: context,
      currentUsername: currentUsername,
      hasExistingAddress: hasExisting,
    );

    if (result == true) {
      await _loadUserProfile();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Lightning address updated!')),
        );
      }
    }
  }

  @override
  void dispose() {
    _tabController.removeListener(_onTabChanged);
    _tabController.dispose();
    _amountController.dispose();
    _descriptionController.dispose();
    super.dispose();
  }

  String? get _lightningAddress => _userProfile?.sabiUsername;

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
      backgroundColor: AppColors.background,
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
    final data = _lightningQrData;
    final hasInvoice = _bolt11 != null;
    return ListView(
      padding: EdgeInsets.fromLTRB(20.w, 16.h, 20.w, 28.h),
      children: [
        Center(
          child: SabiQrCard(
            data: data,
            caption: data == null ? null : 'Tap to copy',
            onTap:
                data == null
                    ? null
                    : () => sabiCopy(
                      context,
                      data,
                      hasInvoice ? 'Invoice' : 'Lightning address',
                    ),
            placeholder:
                _profileLoaded
                    ? const SabiQrPlaceholder(
                      message: 'Request an amount below to get a QR code.',
                    )
                    : const SabiQrPlaceholder(
                      message: 'Loading your Lightning address…',
                      loading: true,
                    ),
          ),
        ),
        SizedBox(height: 18.h),
        if (hasInvoice)
          _ShareBlock(
            title: 'Invoice · ${_invoiceLabel ?? ''}',
            subtitle: 'One-time invoice. Expires if unpaid.',
            value: _bolt11!,
            onCopy: () => sabiCopy(context, _bolt11!, 'Invoice'),
            onShare: () => _share(_bolt11!),
            footer: TextButton.icon(
              onPressed:
                  () => setState(() {
                    _bolt11 = null;
                    _invoiceLabel = null;
                  }),
              icon: Icon(Iconsax.flash_1, size: 16.sp),
              label: const Text('Show my Lightning address'),
            ),
          )
        else if (_lightningAddress != null)
          _ShareBlock(
            title: _lightningAddress!,
            subtitle: 'Your Lightning address. Reuse it as often as you like.',
            onCopy:
                () => sabiCopy(context, _lightningAddress!, 'Lightning address'),
            onShare: () => _share(_lightningAddress!),
          ),
        SizedBox(height: 28.h),
        Text('Request an amount', style: AppText.h2),
        SizedBox(height: 4.h),
        Text(
          'Create an invoice for an exact amount.',
          style: AppText.body,
        ),
        SizedBox(height: 14.h),
        SabiSegmented(
          labels: const ['sats', 'USDB'],
          index: _receiveUnit == ReceiveUnit.sats ? 0 : 1,
          onChanged:
              (i) => setState(() {
                _receiveUnit = i == 0 ? ReceiveUnit.sats : ReceiveUnit.usdb;
                selectedAmount = null;
                _amountInput = '';
                _amountController.clear();
              }),
        ),
        SizedBox(height: 12.h),
        SabiTextField(
          controller: _amountController,
          hint: 'Amount',
          large: true,
          suffixText: _receiveUnit == ReceiveUnit.sats ? 'sats' : 'USDB',
          keyboardType:
              _receiveUnit == ReceiveUnit.usdb
                  ? const TextInputType.numberWithOptions(decimal: true)
                  : TextInputType.number,
          inputFormatters: [
            _receiveUnit == ReceiveUnit.sats
                ? FilteringTextInputFormatter.digitsOnly
                : FilteringTextInputFormatter.allow(RegExp(r'[0-9.]')),
          ],
          onChanged:
              (value) => setState(() {
                _amountInput = value;
                selectedAmount = null; // a typed amount replaces the preset
              }),
        ),
        if (_receiveUnit == ReceiveUnit.sats) ...[
          SizedBox(height: 12.h),
          AmountChips(
            amounts: presetAmounts,
            selectedAmount: selectedAmount,
            formatAmount: (amount) => '${sabiCompact(amount)} sats',
            onSelected:
                (amount) => setState(() {
                  selectedAmount = amount;
                  _amountInput = '';
                  _amountController.clear();
                }),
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
        SizedBox(height: 18.h),
        SabiButton(
          label: hasInvoice ? 'Create new invoice' : 'Create invoice',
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
      final username = _userProfile?.sabiUsername ?? '@sabi/user';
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
      });
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Failed to create invoice: $e')),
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
                'Deposits need at least 1 confirmation.',
              ),
              _infoRow(
                Iconsax.wallet_check,
                'Funds are claimed to your balance automatically.',
              ),
              _infoRow(
                Iconsax.info_circle,
                'A network fee is taken when a deposit is claimed.',
                warning: true,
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
    if (_loadingBitcoinAddress) {
      return const SabiQrPlaceholder(
        message: 'Loading Bitcoin address…',
        loading: true,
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

  Widget _infoRow(IconData icon, String text, {bool warning = false}) {
    final color = warning ? AppColors.accentYellow : AppColors.textSecondary;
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

/// Title, optional value preview, and Copy / Share buttons under a QR code.
class _ShareBlock extends StatelessWidget {
  const _ShareBlock({
    required this.title,
    required this.subtitle,
    required this.onCopy,
    required this.onShare,
    this.value,
    this.footer,
  });

  final String title;
  final String subtitle;
  final String? value;
  final VoidCallback onCopy;
  final VoidCallback onShare;
  final Widget? footer;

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
        if (footer != null) ...[SizedBox(height: 6.h), footer!],
      ],
    );
  }
}
