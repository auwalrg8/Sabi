import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:iconsax/iconsax.dart';
import 'package:sabi_wallet/core/widgets/sabi/sabi.dart';

import '../../data/models/models.dart';
import '../../services/vtu_service.dart';
import '../widgets/amount_selector.dart';
import '../widgets/bill_widgets.dart';
import 'vtu_confirm_screen.dart';

/// Electricity bill payment.
class UtilitiesScreen extends ConsumerStatefulWidget {
  const UtilitiesScreen({super.key});

  @override
  ConsumerState<UtilitiesScreen> createState() => _UtilitiesScreenState();
}

class _UtilitiesScreenState extends ConsumerState<UtilitiesScreen> {
  static const double _minAmount = 1000;
  static const double _maxAmount = 100000;

  final _meterController = TextEditingController();
  final _customAmountController = TextEditingController();
  ElectricityProvider? _selectedProvider;
  MeterType _selectedMeterType = MeterType.prepaid;
  double? _selectedAmount;
  String? _meterError;
  bool _useCustomAmount = false;

  bool _isVerifying = false;
  String? _verifiedName;
  String? _verifiedAddress;

  @override
  void dispose() {
    _meterController.dispose();
    _customAmountController.dispose();
    super.dispose();
  }

  void _resetVerification() {
    _verifiedName = null;
    _verifiedAddress = null;
    _meterError = null;
    _isVerifying = false;
  }

  void _onProviderSelected(ElectricityProvider provider) {
    setState(() {
      _selectedProvider = provider;
      _resetVerification();
    });
  }

  void _onMeterTypeSelected(MeterType type) {
    setState(() {
      _selectedMeterType = type;
      _resetVerification();
    });
  }

  void _onAmountSelected(double amount) {
    FocusScope.of(context).unfocus();
    setState(() {
      _selectedAmount = amount;
      _useCustomAmount = false;
      _customAmountController.clear();
    });
  }

  void _onCustomAmountChanged(String value) {
    setState(() {
      _useCustomAmount = value.isNotEmpty;
      _selectedAmount =
          value.isEmpty ? null : double.tryParse(value.replaceAll(',', ''));
    });
  }

  bool get _amountInRange =>
      _selectedAmount != null &&
      _selectedAmount! >= _minAmount &&
      _selectedAmount! <= _maxAmount;

  String? get _amountError {
    if (!_useCustomAmount || _selectedAmount == null) return null;
    if (_selectedAmount! < _minAmount) {
      return 'Minimum is ${billNaira(_minAmount)}';
    }
    if (_selectedAmount! > _maxAmount) {
      return 'Maximum is ${billNaira(_maxAmount)}';
    }
    return null;
  }

  bool get _isFormValid =>
      _selectedProvider != null &&
      VtuService.isValidMeterNumber(_meterController.text.trim()) &&
      _amountInRange &&
      _verifiedName != null;

  Future<void> _verifyMeter() async {
    FocusScope.of(context).unfocus();
    final meter = _meterController.text.trim();
    final provider = _selectedProvider;
    final type = _selectedMeterType;

    setState(_resetVerification);

    if (provider == null) {
      setState(() => _meterError = 'Choose your electricity company first');
      return;
    }
    if (!VtuService.isValidMeterNumber(meter)) {
      setState(() => _meterError = 'Meter numbers are 11 to 13 digits');
      return;
    }

    setState(() => _isVerifying = true);

    String? name;
    String? address;
    String? error;
    try {
      final info = await VtuService.verifyMeter(
        meterNumber: meter,
        discoCode: provider.code,
        meterType: type.code,
      );
      if (info != null && info.isValid) {
        name = info.customerName;
        address = info.address;
      } else {
        error = 'We couldn\'t find this meter. Check the number and company.';
      }
    } catch (_) {
      error = 'Verification failed. Check your connection and try again.';
    }

    // Ignore the result if the inputs changed while we were waiting.
    if (!mounted ||
        meter != _meterController.text.trim() ||
        provider != _selectedProvider ||
        type != _selectedMeterType) {
      return;
    }
    setState(() {
      _isVerifying = false;
      _verifiedName = name;
      _verifiedAddress = address;
      _meterError = error;
    });
  }

  void _proceedToConfirm() {
    if (!_isFormValid) return;
    Navigator.push(
      context,
      MaterialPageRoute(
        builder:
            (_) => VtuConfirmScreen(
              serviceType: VtuServiceType.electricity,
              recipient: _meterController.text.trim(),
              amountNaira: _selectedAmount!,
              electricityProvider: _selectedProvider,
              meterType: _selectedMeterType,
            ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final meterValid = VtuService.isValidMeterNumber(
      _meterController.text.trim(),
    );
    return BillScaffold(
      title: 'Pay electricity',
      bottom: SabiButton(
        label: 'Continue',
        onPressed: _isFormValid ? _proceedToConfirm : null,
      ),
      children: [
        const BillLabel('Electricity company'),
        BillTileGrid(
          children: [
            for (final provider in ElectricityProvider.values)
              BillProviderTile(
                label: provider.shortName,
                mark: provider.shortName,
                markIcon: Iconsax.flash_1,
                brandColor: Color(provider.primaryColor),
                selected: _selectedProvider == provider,
                onTap: () => _onProviderSelected(provider),
              ),
          ],
        ),
        if (_selectedProvider != null) BillFieldHint(_selectedProvider!.label),
        SizedBox(height: 24.h),
        const BillLabel('Meter type'),
        SabiSegmented(
          labels: [for (final t in MeterType.values) t.label],
          index: MeterType.values.indexOf(_selectedMeterType),
          onChanged: (i) => _onMeterTypeSelected(MeterType.values[i]),
        ),
        SizedBox(height: 24.h),
        const BillLabel('Meter number'),
        SabiTextField(
          controller: _meterController,
          hint: '11 to 13 digits',
          icon: Iconsax.home_2,
          keyboardType: TextInputType.number,
          inputFormatters: [
            FilteringTextInputFormatter.digitsOnly,
            LengthLimitingTextInputFormatter(13),
          ],
          error: _meterError != null,
          onChanged: (_) => setState(_resetVerification),
          onSubmitted: (_) => _verifyMeter(),
          suffix:
              _isVerifying
                  ? const BillFieldSpinner()
                  : _verifiedName == null
                  ? Padding(
                    padding: EdgeInsets.only(right: 4.w),
                    child: BillLinkButton(
                      label: 'Verify',
                      onTap:
                          meterValid && _selectedProvider != null
                              ? _verifyMeter
                              : null,
                    ),
                  )
                  : null,
        ),
        if (_meterError != null)
          BillFieldError(_meterError!)
        else if (_verifiedName == null && !_isVerifying)
          const BillFieldHint('Verify the meter to continue.'),
        if (_verifiedName != null) ...[
          SizedBox(height: 12.h),
          BillVerifiedCard(
            name: _verifiedName!,
            lines: [if (_verifiedAddress != null) _verifiedAddress!],
          ),
        ],
        SizedBox(height: 24.h),
        AmountSelector(
          amounts: VtuService.getElectricityAmounts(),
          selectedAmount: _useCustomAmount ? null : _selectedAmount,
          onAmountSelected: _onAmountSelected,
        ),
        SizedBox(height: 18.h),
        CustomAmountInput(
          controller: _customAmountController,
          onChanged: _onCustomAmountChanged,
          errorText: _amountError,
          minAmount: _minAmount,
          maxAmount: _maxAmount,
        ),
        if (_amountInRange) ...[
          SizedBox(height: 24.h),
          BillQuoteCard(
            amountNaira: _selectedAmount!,
            label: 'Electricity units',
            detail:
                _selectedProvider != null
                    ? '${_selectedProvider!.shortName} · ${_selectedMeterType.label}'
                    : null,
          ),
        ],
      ],
    );
  }
}
