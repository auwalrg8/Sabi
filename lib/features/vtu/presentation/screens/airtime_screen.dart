import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:sabi_wallet/core/widgets/sabi/sabi.dart';

import '../../data/models/models.dart';
import '../../services/vtu_service.dart';
import '../widgets/amount_selector.dart';
import '../widgets/bill_widgets.dart';
import '../widgets/network_selector.dart';
import '../widgets/phone_input_with_contacts.dart';
import 'vtu_confirm_screen.dart';

class AirtimeScreen extends ConsumerStatefulWidget {
  const AirtimeScreen({super.key});

  @override
  ConsumerState<AirtimeScreen> createState() => _AirtimeScreenState();
}

class _AirtimeScreenState extends ConsumerState<AirtimeScreen> {
  static const double _minAmount = 50;
  static const double _maxAmount = 50000;

  final _phoneController = TextEditingController();
  final _customAmountController = TextEditingController();
  NetworkProvider? _selectedNetwork;

  /// True once the user taps a network themselves; auto-detection then stops
  /// overriding it (ported numbers keep their old prefix).
  bool _networkChosenByUser = false;
  double? _selectedAmount;
  String? _phoneError;
  bool _useCustomAmount = false;

  @override
  void dispose() {
    _phoneController.dispose();
    _customAmountController.dispose();
    super.dispose();
  }

  void _onPhoneChanged(String value) {
    setState(() {
      _phoneError = null;
      if (value.trim().isEmpty) _networkChosenByUser = false;
      if (_networkChosenByUser) return;
      final detected = NetworkProviderExtension.detectFromPhone(value);
      if (detected != null) _selectedNetwork = detected;
    });
  }

  void _onNetworkSelected(NetworkProvider network) {
    setState(() {
      _selectedNetwork = network;
      _networkChosenByUser = true;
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

  bool get _isFormValid {
    final phone = VtuService.formatPhoneNumber(_phoneController.text);
    return _selectedNetwork != null &&
        VtuService.isValidNigerianPhone(phone) &&
        _amountInRange;
  }

  void _proceedToConfirm() {
    final phone = VtuService.formatPhoneNumber(_phoneController.text);

    if (!VtuService.isValidNigerianPhone(phone)) {
      setState(() {
        _phoneError = 'Enter a valid 11-digit Nigerian number';
      });
      return;
    }
    if (_selectedNetwork == null || !_amountInRange) return;

    Navigator.push(
      context,
      MaterialPageRoute(
        builder:
            (_) => VtuConfirmScreen(
              serviceType: VtuServiceType.airtime,
              recipient: phone,
              amountNaira: _selectedAmount!,
              network: _selectedNetwork,
              networkCode: _selectedNetwork!.code,
            ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return BillScaffold(
      title: 'Buy airtime',
      bottom: SabiButton(
        label: 'Continue',
        onPressed: _isFormValid ? _proceedToConfirm : null,
      ),
      children: [
        PhoneInputWithContacts(
          controller: _phoneController,
          detectedNetwork: _selectedNetwork?.label,
          errorText: _phoneError,
          onChanged: _onPhoneChanged,
        ),
        SizedBox(height: 24.h),
        NetworkSelector(
          selectedNetwork: _selectedNetwork,
          onNetworkSelected: _onNetworkSelected,
        ),
        SizedBox(height: 24.h),
        AmountSelector(
          amounts: VtuService.getAirtimeAmounts(),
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
            label: 'Airtime value',
            detail:
                _selectedNetwork != null
                    ? '${_selectedNetwork!.label} airtime'
                    : null,
          ),
        ],
      ],
    );
  }
}
