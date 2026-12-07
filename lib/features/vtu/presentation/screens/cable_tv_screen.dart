import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:iconsax/iconsax.dart';
import 'package:sabi_wallet/core/constants/colors.dart';
import 'package:sabi_wallet/core/theme/app_theme.dart';
import 'package:sabi_wallet/core/widgets/sabi/sabi.dart';

import '../../data/models/models.dart';
import '../../services/vtu_api_service.dart';
import '../../services/vtu_service.dart';
import '../widgets/bill_widgets.dart';
import 'vtu_confirm_screen.dart';

class CableTvScreen extends ConsumerStatefulWidget {
  const CableTvScreen({super.key});

  @override
  ConsumerState<CableTvScreen> createState() => _CableTvScreenState();
}

class _CableTvScreenState extends ConsumerState<CableTvScreen> {
  final _smartcardController = TextEditingController();
  final _phoneController = TextEditingController();
  CableTvProvider? _selectedProvider;
  VtuCableTvPlan? _selectedPlan;
  VtuCableTvCustomerInfo? _customerInfo;
  List<VtuCableTvPlan> _plans = [];
  bool _isLoadingPlans = false;
  bool _isVerifying = false;
  String? _smartcardError;

  /// Guards against a slow plan list for a previous provider landing late.
  int _planRequest = 0;

  @override
  void dispose() {
    _smartcardController.dispose();
    _phoneController.dispose();
    super.dispose();
  }

  void _onProviderSelected(CableTvProvider provider) {
    if (provider == _selectedProvider) return;
    setState(() {
      _selectedProvider = provider;
      _selectedPlan = null;
      _customerInfo = null;
      _smartcardError = null;
      _isVerifying = false;
    });
    _loadPlans(provider);
  }

  Future<void> _loadPlans(CableTvProvider provider) async {
    final request = ++_planRequest;
    setState(() {
      _plans = [];
      _isLoadingPlans = true;
    });

    List<VtuCableTvPlan> plans;
    try {
      plans = await VtuService.getCableTvPlans(provider.code);
    } catch (_) {
      plans = [];
    }

    if (!mounted || request != _planRequest) return;
    setState(() {
      _plans = plans;
      _isLoadingPlans = false;
    });
  }

  Future<void> _verifySmartcard() async {
    FocusScope.of(context).unfocus();
    final smartcard = _smartcardController.text.trim();
    final provider = _selectedProvider;

    if (provider == null) {
      setState(() => _smartcardError = 'Choose your TV provider first');
      return;
    }
    if (!VtuService.isValidSmartcardNumber(smartcard)) {
      setState(
        () => _smartcardError = 'Smartcard / IUC numbers are 10 or 11 digits',
      );
      return;
    }

    setState(() {
      _isVerifying = true;
      _smartcardError = null;
      _customerInfo = null;
    });

    VtuCableTvCustomerInfo? info;
    try {
      info = await VtuService.verifyCableTvCustomer(
        smartcardNumber: smartcard,
        providerCode: provider.code,
      );
    } catch (_) {
      info = null;
    }

    // Ignore the result if the inputs changed while we were waiting.
    if (!mounted ||
        smartcard != _smartcardController.text.trim() ||
        provider != _selectedProvider) {
      return;
    }
    setState(() {
      _isVerifying = false;
      if (info != null && info.isValid) {
        _customerInfo = info;
      } else {
        _smartcardError =
            'We couldn\'t verify this smartcard. Check the number and provider.';
      }
    });
  }

  bool get _isFormValid =>
      _selectedProvider != null &&
      _selectedPlan != null &&
      _customerInfo != null &&
      _customerInfo!.isValid;

  void _proceedToConfirm() {
    if (!_isFormValid) return;
    Navigator.push(
      context,
      MaterialPageRoute(
        builder:
            (_) => VtuConfirmScreen(
              serviceType: VtuServiceType.cableTv,
              recipient: _smartcardController.text.trim(),
              amountNaira: _selectedPlan!.displayPrice,
              cableTvProvider: _selectedProvider,
              variationId: _selectedPlan!.variationId,
              cableTvPlanName: _selectedPlan!.name,
              phone: _phoneController.text.trim(),
            ),
      ),
    );
  }

  static String _markFor(CableTvProvider p) => switch (p) {
    CableTvProvider.dstv => 'DStv',
    CableTvProvider.gotv => 'GOtv',
    CableTvProvider.startimes => 'Star',
  };

  @override
  Widget build(BuildContext context) {
    final smartcardValid = VtuService.isValidSmartcardNumber(
      _smartcardController.text.trim(),
    );
    final info = _customerInfo;
    return BillScaffold(
      title: 'Cable TV',
      bottom: SabiButton(
        label: 'Continue',
        onPressed: _isFormValid ? _proceedToConfirm : null,
      ),
      children: [
        const BillLabel('Provider'),
        BillTileGrid(
          columns: 3,
          children: [
            for (final provider in CableTvProvider.values)
              BillProviderTile(
                label: provider.label,
                mark: _markFor(provider),
                brandColor: Color(provider.primaryColor),
                selected: _selectedProvider == provider,
                onTap: () => _onProviderSelected(provider),
              ),
          ],
        ),
        SizedBox(height: 24.h),
        const BillLabel('Smartcard / IUC number'),
        SabiTextField(
          controller: _smartcardController,
          hint: '10 or 11 digits',
          icon: Iconsax.card,
          keyboardType: TextInputType.number,
          inputFormatters: [
            FilteringTextInputFormatter.digitsOnly,
            LengthLimitingTextInputFormatter(11),
          ],
          error: _smartcardError != null,
          onChanged:
              (_) => setState(() {
                _smartcardError = null;
                _customerInfo = null;
                _isVerifying = false;
              }),
          onSubmitted: (_) => _verifySmartcard(),
          suffix:
              _isVerifying
                  ? const BillFieldSpinner()
                  : info == null
                  ? Padding(
                    padding: EdgeInsets.only(right: 4.w),
                    child: BillLinkButton(
                      label: 'Verify',
                      onTap:
                          smartcardValid && _selectedProvider != null
                              ? _verifySmartcard
                              : null,
                    ),
                  )
                  : null,
        ),
        if (_smartcardError != null)
          BillFieldError(_smartcardError!)
        else if (info == null && !_isVerifying)
          const BillFieldHint('Verify the smartcard to see packages.'),
        if (info != null) ...[
          SizedBox(height: 12.h),
          BillVerifiedCard(
            name: info.customerName,
            lines: [
              if (info.currentBouquet.isNotEmpty)
                'Current package: ${info.currentBouquet}',
              if (info.dueDate.isNotEmpty) 'Due: ${info.dueDate}',
            ],
          ),
          SizedBox(height: 24.h),
          const BillLabel('Phone for SMS receipt (optional)'),
          SabiTextField(
            controller: _phoneController,
            hint: '0803 123 4567',
            icon: Iconsax.call,
            keyboardType: TextInputType.phone,
            inputFormatters: [
              FilteringTextInputFormatter.allow(RegExp(r'[0-9+ ]')),
              LengthLimitingTextInputFormatter(17),
            ],
          ),
          SizedBox(height: 24.h),
          const BillLabel('Package'),
          if (_isLoadingPlans)
            const BillLoading('Loading packages…')
          else if (_plans.isEmpty)
            BillEmpty(
              icon: Iconsax.monitor,
              title: 'No packages available',
              message: 'We couldn\'t load packages for this provider.',
              action: BillLinkButton(
                label: 'Retry',
                icon: Iconsax.refresh,
                onTap: () => _loadPlans(_selectedProvider!),
              ),
            )
          else
            SabiCard(
              padding: EdgeInsets.symmetric(vertical: 4.h),
              child: Column(
                children: [
                  for (var i = 0; i < _plans.length; i++) ...[
                    if (i > 0)
                      Divider(
                        height: 1,
                        indent: 16.w,
                        endIndent: 16.w,
                        color: AppColors.line,
                      ),
                    _PlanRow(
                      plan: _plans[i],
                      selected:
                          _selectedPlan?.variationId == _plans[i].variationId,
                      onTap: () => setState(() => _selectedPlan = _plans[i]),
                    ),
                  ],
                ],
              ),
            ),
        ],
        if (_selectedPlan != null) ...[
          SizedBox(height: 24.h),
          BillQuoteCard(
            amountNaira: _selectedPlan!.displayPrice,
            label: _selectedPlan!.name,
            detail: _selectedPlan!.validity,
          ),
        ],
      ],
    );
  }
}

class _PlanRow extends StatelessWidget {
  const _PlanRow({
    required this.plan,
    required this.selected,
    required this.onTap,
  });

  final VtuCableTvPlan plan;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: selected,
      child: InkWell(
        onTap: () {
          HapticFeedback.selectionClick();
          onTap();
        },
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: 16.w, vertical: 13.h),
          child: Row(
            children: [
              AnimatedContainer(
                duration: const Duration(milliseconds: 160),
                width: 20.w,
                height: 20.w,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: selected ? AppColors.primary : Colors.transparent,
                  border: Border.all(
                    color: selected ? AppColors.primary : AppColors.lineStrong,
                    width: 1.5,
                  ),
                ),
                child:
                    selected
                        ? Icon(
                          Icons.check_rounded,
                          size: 14.sp,
                          color: AppColors.onPrimary,
                        )
                        : null,
              ),
              SizedBox(width: 12.w),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      plan.name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: AppText.title.copyWith(fontSize: 14.sp),
                    ),
                    if (plan.validity.isNotEmpty) ...[
                      SizedBox(height: 2.h),
                      Text(plan.validity, style: AppText.caption),
                    ],
                  ],
                ),
              ),
              SizedBox(width: 12.w),
              Text(
                billNaira(plan.displayPrice),
                style: AppText.title.copyWith(
                  fontSize: 14.sp,
                  color: selected ? AppColors.primary : AppColors.textPrimary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
