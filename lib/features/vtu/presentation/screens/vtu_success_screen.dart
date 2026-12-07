import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:iconsax/iconsax.dart';
import 'package:share_plus/share_plus.dart';
import 'package:sabi_wallet/core/constants/colors.dart';
import 'package:sabi_wallet/core/theme/app_theme.dart';
import 'package:sabi_wallet/core/widgets/sabi/sabi.dart';

import '../../data/models/models.dart';
import '../widgets/bill_widgets.dart';
import 'vtu_order_history_screen.dart';

class VtuSuccessScreen extends StatelessWidget {
  final VtuOrder order;

  const VtuSuccessScreen({super.key, required this.order});

  String get _headline => switch (order.serviceType) {
    VtuServiceType.airtime => 'Airtime sent',
    VtuServiceType.data => 'Data bundle sent',
    VtuServiceType.electricity => 'Electricity paid',
    VtuServiceType.cableTv => 'Subscription paid',
  };

  String get _recipientLabel => switch (order.serviceType) {
    VtuServiceType.electricity => 'Meter number',
    VtuServiceType.cableTv => 'Smartcard number',
    _ => 'Phone number',
  };

  void _shareToken(String token) => SharePlus.instance.share(
    ShareParams(
      text:
          '${order.serviceName} token for meter ${order.recipient}: '
          '${billFormatToken(token)} (${billNaira(order.amountNaira)})',
    ),
  );

  void _done(BuildContext context) =>
      Navigator.popUntil(context, (route) => route.isFirst);

  @override
  Widget build(BuildContext context) {
    final hasToken = billHasMeterToken(order);
    final reference = order.token;
    final orderId =
        order.id.length > 8 ? order.id.substring(0, 8).toUpperCase() : order.id;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _done(context);
      },
      child: Scaffold(
        backgroundColor: AppColors.background,
        body: SafeArea(
          child: Column(
            children: [
              Expanded(
                child: ListView(
                  padding: EdgeInsets.fromLTRB(20.w, 40.h, 20.w, 24.h),
                  children: [
                    const Center(
                      child: SabiResultBadge(
                        icon: Icons.check_rounded,
                        tone: SabiTone.green,
                      ),
                    ),
                    SizedBox(height: 6.h),
                    Text(
                      _headline,
                      style: AppText.h1,
                      textAlign: TextAlign.center,
                    ),
                    SizedBox(height: 10.h),
                    Center(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: SabiAmountText(
                          amount: sabiGroup(
                            order.amountNaira,
                            decimals: order.amountNaira % 1 == 0 ? 0 : 2,
                          ),
                          prefix: '₦',
                          size: 40.sp,
                        ),
                      ),
                    ),
                    SizedBox(height: 6.h),
                    Text(
                      '${order.serviceName} · ${order.recipient}',
                      style: AppText.label,
                      textAlign: TextAlign.center,
                    ),
                    SizedBox(height: 24.h),
                    if (hasToken) ...[
                      BillTokenCard(token: reference!),
                      SizedBox(height: 8.h),
                      Align(
                        child: BillLinkButton(
                          label: 'Share token',
                          icon: Iconsax.export_1,
                          onTap: () => _shareToken(reference),
                        ),
                      ),
                      SizedBox(height: 8.h),
                    ],
                    SabiDetailsCard(
                      rows: [
                        SabiDetail('Service', order.serviceName),
                        SabiDetail(_recipientLabel, order.recipient),
                        SabiDetail(
                          'Status',
                          order.status.label,
                          valueColor: billStatusTone(order.status).color,
                        ),
                        SabiDetail('Paid', '≈ ${sabiSats(order.amountSats)}'),
                        if (!hasToken &&
                            reference != null &&
                            reference.isNotEmpty)
                          SabiDetail(
                            'Reference',
                            reference,
                            copyable: true,
                            mono: true,
                          ),
                        SabiDetail(
                          'Order ID',
                          orderId,
                          copyable: true,
                          copyValue: order.id,
                        ),
                        SabiDetail(
                          'Date',
                          billDate(order.completedAt ?? order.createdAt),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              BillBottomBar(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SabiButton(label: 'Done', onPressed: () => _done(context)),
                    SizedBox(height: 10.h),
                    SabiButton(
                      label: 'View orders',
                      icon: Iconsax.receipt_1,
                      secondary: true,
                      onPressed:
                          () => Navigator.pushReplacement(
                            context,
                            MaterialPageRoute(
                              builder: (_) => const VtuOrderHistoryScreen(),
                            ),
                          ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
