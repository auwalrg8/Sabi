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
import '../widgets/network_selector.dart';
import '../widgets/phone_input_with_contacts.dart';
import 'vtu_confirm_screen.dart';

class DataScreen extends ConsumerStatefulWidget {
  const DataScreen({super.key});

  @override
  ConsumerState<DataScreen> createState() => _DataScreenState();
}

class _DataScreenState extends ConsumerState<DataScreen> {
  final _phoneController = TextEditingController();
  NetworkProvider? _selectedNetwork;
  bool _networkChosenByUser = false;
  DataPlan? _selectedPlan;
  String? _selectedGroup;
  String? _phoneError;

  List<DataPlan> _plans = [];
  bool _isLoadingPlans = false;
  String? _loadError;

  /// Incremented per request so a slow response for a previous network
  /// cannot overwrite the plans of the current one.
  int _planRequest = 0;

  @override
  void dispose() {
    _phoneController.dispose();
    super.dispose();
  }

  void _onPhoneChanged(String value) {
    setState(() {
      _phoneError = null;
      if (value.trim().isEmpty) _networkChosenByUser = false;
    });
    if (_networkChosenByUser) return;
    final detected = NetworkProviderExtension.detectFromPhone(value);
    if (detected != null && detected != _selectedNetwork) {
      _setNetwork(detected);
    }
  }

  void _onNetworkSelected(NetworkProvider network) {
    _networkChosenByUser = true;
    if (network != _selectedNetwork) _setNetwork(network);
  }

  void _setNetwork(NetworkProvider network) {
    setState(() {
      _selectedNetwork = network;
      _selectedPlan = null;
      _selectedGroup = null;
    });
    _loadPlans(network);
  }

  Future<void> _loadPlans(NetworkProvider network) async {
    final request = ++_planRequest;
    setState(() {
      _isLoadingPlans = true;
      _loadError = null;
      _plans = [];
    });

    List<DataPlan> plans;
    String? error;
    try {
      final vtuPlans = await VtuApiService.getDataPlans(network.code);
      plans = vtuPlans.map((p) => p.toDataPlan(network)).toList();
    } catch (_) {
      error =
          'Couldn\'t reach the plan list. Showing saved plans; prices may have changed.';
      plans = DataPlan.getPlansForNetwork(network);
    }

    if (!mounted || request != _planRequest) return;
    setState(() {
      _plans = plans;
      _loadError = error;
      _isLoadingPlans = false;
    });
  }

  Map<String, List<DataPlan>> get _groups {
    final groups = <String, List<DataPlan>>{};
    for (final plan in _plans) {
      groups.putIfAbsent(plan.serviceName ?? 'Data plans', () => []).add(plan);
    }
    return groups;
  }

  bool get _isFormValid {
    final phone = VtuService.formatPhoneNumber(_phoneController.text);
    return _selectedNetwork != null &&
        VtuService.isValidNigerianPhone(phone) &&
        _selectedPlan != null;
  }

  void _proceedToConfirm() {
    final phone = VtuService.formatPhoneNumber(_phoneController.text);

    if (!VtuService.isValidNigerianPhone(phone)) {
      setState(() => _phoneError = 'Enter a valid 11-digit Nigerian number');
      return;
    }
    if (_selectedNetwork == null || _selectedPlan == null) return;

    Navigator.push(
      context,
      MaterialPageRoute(
        builder:
            (_) => VtuConfirmScreen(
              serviceType: VtuServiceType.data,
              recipient: phone,
              amountNaira: _selectedPlan!.priceNaira,
              network: _selectedNetwork,
              networkCode: _selectedNetwork!.code,
              dataPlan: _selectedPlan,
            ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final groups = _groups;
    final groupKeys = groups.keys.toList();
    final activeGroup =
        groupKeys.contains(_selectedGroup)
            ? _selectedGroup!
            : (groupKeys.isNotEmpty ? groupKeys.first : null);
    final visiblePlans =
        activeGroup == null ? const <DataPlan>[] : groups[activeGroup]!;

    return BillScaffold(
      title: 'Buy data',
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
        const BillLabel('Plan'),
        if (_selectedNetwork == null)
          const BillEmpty(
            icon: Iconsax.wifi,
            title: 'Pick a network',
            message: 'Enter a number or choose a network to see data plans.',
          )
        else if (_isLoadingPlans)
          const BillLoading('Loading plans…')
        else if (_plans.isEmpty)
          BillEmpty(
            icon: Iconsax.wifi,
            title: 'No plans available',
            message: 'Try again in a moment.',
            action: BillLinkButton(
              label: 'Retry',
              icon: Iconsax.refresh,
              onTap: () => _loadPlans(_selectedNetwork!),
            ),
          )
        else ...[
          if (_loadError != null) ...[
            SabiNotice(
              message: _loadError!,
              icon: Iconsax.warning_2,
              tone: SabiTone.yellow,
            ),
            SizedBox(height: 12.h),
          ],
          if (groupKeys.length > 1) ...[
            BillChipRow(
              children: [
                for (final key in groupKeys)
                  BillChip(
                    label: key,
                    selected: key == activeGroup,
                    onTap: () => setState(() => _selectedGroup = key),
                  ),
              ],
            ),
            SizedBox(height: 12.h),
          ],
          BillTileGrid(
            columns: 2,
            children: [
              for (final plan in visiblePlans)
                _DataPlanTile(
                  plan: plan,
                  selected: _selectedPlan?.id == plan.id,
                  onTap: () {
                    FocusScope.of(context).unfocus();
                    setState(() => _selectedPlan = plan);
                  },
                ),
            ],
          ),
        ],
        if (_selectedPlan != null) ...[
          SizedBox(height: 24.h),
          BillQuoteCard(
            amountNaira: _selectedPlan!.priceNaira,
            retailNaira: _selectedPlan!.retailPrice,
            label: _selectedPlan!.dataAmount,
            detail: _selectedPlan!.validity,
          ),
        ],
      ],
    );
  }
}

class _DataPlanTile extends StatelessWidget {
  const _DataPlanTile({
    required this.plan,
    required this.selected,
    required this.onTap,
  });

  final DataPlan plan;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final retail = plan.retailPrice;
    final hasDiscount = retail != null && retail > plan.priceNaira;
    return Semantics(
      button: true,
      selected: selected,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: () {
            HapticFeedback.selectionClick();
            onTap();
          },
          borderRadius: BorderRadius.circular(AppRadius.md),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            padding: EdgeInsets.all(14.w),
            decoration: BoxDecoration(
              color:
                  selected
                      ? AppColors.primary.withValues(alpha: 0.10)
                      : AppColors.surface,
              borderRadius: BorderRadius.circular(AppRadius.md),
              border: Border.all(
                color: selected ? AppColors.primary : AppColors.line,
                width: selected ? 1.5 : 1,
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        plan.dataAmount,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppText.display(20.sp),
                      ),
                    ),
                    if (hasDiscount && plan.discountPercent >= 1)
                      SabiBadge(
                        label: '-${plan.discountPercent.round()}%',
                        tone: SabiTone.green,
                      ),
                  ],
                ),
                SizedBox(height: 4.h),
                Text(
                  plan.validity,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppText.caption,
                ),
                SizedBox(height: 12.h),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      billNaira(plan.priceNaira),
                      style: AppText.title.copyWith(
                        color:
                            selected
                                ? AppColors.primary
                                : AppColors.textPrimary,
                      ),
                    ),
                    if (hasDiscount) ...[
                      SizedBox(width: 6.w),
                      Flexible(
                        child: Text(
                          billNaira(retail),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppText.caption.copyWith(
                            decoration: TextDecoration.lineThrough,
                            decorationColor: AppColors.textTertiary,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
