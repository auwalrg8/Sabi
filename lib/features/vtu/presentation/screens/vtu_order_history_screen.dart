import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:iconsax/iconsax.dart';
import 'package:sabi_wallet/core/constants/colors.dart';
import 'package:sabi_wallet/core/theme/app_theme.dart';
import 'package:sabi_wallet/core/widgets/sabi/sabi.dart';

import '../../data/models/models.dart';
import '../providers/vtu_providers.dart';
import '../widgets/bill_widgets.dart';
import '../widgets/refund_dialog.dart';

class VtuOrderHistoryScreen extends ConsumerStatefulWidget {
  const VtuOrderHistoryScreen({super.key});

  @override
  ConsumerState<VtuOrderHistoryScreen> createState() =>
      _VtuOrderHistoryScreenState();
}

class _VtuOrderHistoryScreenState extends ConsumerState<VtuOrderHistoryScreen> {
  VtuServiceType? _filterType;

  Future<void> _refresh() => ref.read(vtuOrdersProvider.notifier).refresh();

  @override
  Widget build(BuildContext context) {
    final ordersAsync = ref.watch(vtuOrdersProvider);

    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        child: Column(
          children: [
            SabiTopBar(
              title: 'Bill orders',
              trailing: SabiHeaderButton(
                icon: Iconsax.refresh,
                tooltip: 'Refresh',
                onTap: _refresh,
              ),
            ),
            Padding(
              padding: EdgeInsets.fromLTRB(20.w, 4.h, 20.w, 12.h),
              child: BillChipRow(
                children: [
                  BillChip(
                    label: 'All',
                    selected: _filterType == null,
                    onTap: () => setState(() => _filterType = null),
                  ),
                  for (final type in VtuServiceType.values)
                    BillChip(
                      label: type.label,
                      selected: _filterType == type,
                      onTap: () => setState(() => _filterType = type),
                    ),
                ],
              ),
            ),
            Expanded(
              child: ordersAsync.when(
                loading:
                    () => const Center(
                      child: CircularProgressIndicator(
                        color: AppColors.primary,
                      ),
                    ),
                error:
                    (error, _) => ListView(
                      padding: EdgeInsets.all(20.w),
                      children: [
                        BillEmpty(
                          icon: Iconsax.warning_2,
                          title: 'Couldn\'t load your orders',
                          action: BillLinkButton(
                            label: 'Retry',
                            icon: Iconsax.refresh,
                            onTap: _refresh,
                          ),
                        ),
                      ],
                    ),
                data: (orders) {
                  final filtered =
                      _filterType == null
                          ? orders
                          : orders
                              .where((o) => o.serviceType == _filterType)
                              .toList();

                  return RefreshIndicator(
                    onRefresh: _refresh,
                    color: AppColors.primary,
                    backgroundColor: AppColors.surface,
                    child:
                        filtered.isEmpty
                            ? ListView(
                              padding: EdgeInsets.all(20.w),
                              children: [
                                BillEmpty(
                                  icon:
                                      _filterType == null
                                          ? Iconsax.receipt_1
                                          : billServiceIcon(_filterType!),
                                  title:
                                      _filterType == null
                                          ? 'No bill payments yet'
                                          : 'No ${_filterType!.label.toLowerCase()} orders yet',
                                  message:
                                      'Airtime, data, electricity and TV purchases will show up here.',
                                ),
                              ],
                            )
                            : ListView.separated(
                              padding: EdgeInsets.fromLTRB(20.w, 0, 20.w, 24.h),
                              itemCount: filtered.length,
                              separatorBuilder:
                                  (_, __) => SizedBox(height: 12.h),
                              itemBuilder:
                                  (context, index) =>
                                      _OrderCard(order: filtered[index]),
                            ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _OrderCard extends StatelessWidget {
  final VtuOrder order;

  const _OrderCard({required this.order});

  @override
  Widget build(BuildContext context) {
    final hasToken = billHasMeterToken(order);
    final inProgress =
        order.status == VtuOrderStatus.pending ||
        order.status == VtuOrderStatus.processing;

    return SabiCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              SabiToneIcon(
                icon: billServiceIcon(order.serviceType),
                tone: billServiceTone(order.serviceType),
              ),
              SizedBox(width: 12.w),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      order.serviceName,
                      style: AppText.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    SizedBox(height: 2.h),
                    Text(
                      '${order.recipient} · ${billRelativeDate(order.createdAt)}',
                      style: AppText.caption,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              SizedBox(width: 8.w),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(billNaira(order.amountNaira), style: AppText.title),
                  SizedBox(height: 4.h),
                  SabiBadge(
                    label: order.status.label,
                    tone: billStatusTone(order.status),
                  ),
                ],
              ),
            ],
          ),
          SizedBox(height: 12.h),
          Row(
            children: [
              Icon(Iconsax.flash_1, color: AppColors.primary, size: 14.sp),
              SizedBox(width: 4.w),
              Text(
                order.status == VtuOrderStatus.failed &&
                        order.refundStatus == RefundStatus.none
                    ? 'Not charged'
                    : sabiSats(order.amountSats),
                style: AppText.caption.copyWith(color: AppColors.textSecondary),
              ),
              const Spacer(),
              if (!hasToken && (order.token ?? '').isNotEmpty)
                InkWell(
                  onTap: () => sabiCopy(context, order.token!, 'Reference'),
                  borderRadius: BorderRadius.circular(8.r),
                  child: Padding(
                    padding: EdgeInsets.symmetric(
                      horizontal: 4.w,
                      vertical: 2.h,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          'Ref ${_shorten(order.token!)}',
                          style: AppText.caption,
                        ),
                        SizedBox(width: 4.w),
                        Icon(
                          Iconsax.copy,
                          color: AppColors.textTertiary,
                          size: 13.sp,
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
          if (hasToken) ...[
            SizedBox(height: 12.h),
            BillTokenCard(token: order.token!, compact: true),
          ],
          if (inProgress) ...[
            SizedBox(height: 12.h),
            SabiNotice(
              icon: Iconsax.clock,
              tone: SabiTone.yellow,
              message:
                  order.status == VtuOrderStatus.pending
                      ? 'Waiting to be processed.'
                      : 'Being delivered by the provider.',
            ),
          ],
          if (order.status == VtuOrderStatus.failed) ...[
            SizedBox(height: 12.h),
            SabiNotice(
              icon: Iconsax.info_circle,
              tone: SabiTone.red,
              message: [
                if (order.errorMessage != null)
                  RegExp(r'[.!?]$').hasMatch(order.errorMessage!.trim())
                      ? order.errorMessage!.trim()
                      : '${order.errorMessage!.trim()}.',
                // Orders are delivered before they are paid, so a failed
                // order's sats never left the wallet. Refunds shown below
                // come from older builds.
                if (order.refundStatus == RefundStatus.none)
                  'You weren\'t charged for this order.',
              ].join(' '),
            ),
          ],
          if (order.hasRefundPending) ...[
            SizedBox(height: 12.h),
            _RefundStatusRow(
              icon: Iconsax.timer_1,
              tone: SabiTone.yellow,
              title: 'Refund requested',
              subtitle: 'Tap to view the refund invoice',
              onTap: () => RefundDialog.show(context, order),
            ),
          ],
          if (order.refundStatus == RefundStatus.completed) ...[
            SizedBox(height: 12.h),
            _RefundStatusRow(
              icon: Iconsax.tick_circle,
              tone: SabiTone.green,
              title: 'Refunded',
              subtitle: '${sabiSats(order.amountSats)} returned to your wallet',
            ),
          ],
        ],
      ),
    );
  }

  static String _shorten(String value) =>
      value.length <= 12
          ? value
          : '${value.substring(0, 5)}…${value.substring(value.length - 4)}';
}

class _RefundStatusRow extends StatelessWidget {
  const _RefundStatusRow({
    required this.icon,
    required this.tone,
    required this.title,
    required this.subtitle,
    this.onTap,
  });

  final IconData icon;
  final SabiTone tone;
  final String title;
  final String subtitle;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppRadius.md),
        child: Ink(
          padding: EdgeInsets.symmetric(horizontal: 14.w, vertical: 12.h),
          decoration: BoxDecoration(
            color: tone.color.withValues(alpha: 0.09),
            borderRadius: BorderRadius.circular(AppRadius.md),
            border: Border.all(color: tone.color.withValues(alpha: 0.3)),
          ),
          child: Row(
            children: [
              Icon(icon, color: tone.color, size: 18.sp),
              SizedBox(width: 10.w),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: TextStyle(
                        color: tone.color,
                        fontSize: 13.sp,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    SizedBox(height: 2.h),
                    Text(subtitle, style: AppText.caption),
                  ],
                ),
              ),
              if (onTap != null)
                Icon(
                  Iconsax.arrow_right_3,
                  color: AppColors.textTertiary,
                  size: 16.sp,
                ),
            ],
          ),
        ),
      ),
    );
  }
}
