import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:iconsax/iconsax.dart';
import 'package:sabi_wallet/core/constants/colors.dart';
import 'package:sabi_wallet/core/theme/app_theme.dart';
import 'package:sabi_wallet/core/widgets/sabi/sabi.dart';
import 'package:sabi_wallet/features/crosschain/presentation/providers/cross_chain_providers.dart';
import 'package:sabi_wallet/features/crosschain/presentation/widgets/cross_chain_history_widgets.dart';
import 'package:sabi_wallet/features/send/data/verified_payee_store.dart';
import 'package:sabi_wallet/features/send/presentation/payee_verification_widgets.dart';
import 'package:sabi_wallet/features/wallet/domain/activity_search.dart';
import 'package:sabi_wallet/features/wallet/presentation/providers/pending_payments_provider.dart';
import 'package:sabi_wallet/features/wallet/presentation/providers/recent_transactions_provider.dart';
import 'package:sabi_wallet/features/wallet/presentation/screens/payment_detail_screen.dart';
import 'package:sabi_wallet/features/wallet/presentation/screens/payment_debug_screen.dart';
import 'package:sabi_wallet/features/wallet/presentation/screens/unclaimed_deposits_screen.dart';
import 'package:sabi_wallet/core/utils/date_utils.dart' as date_utils;
import 'package:sabi_wallet/l10n/app_localizations.dart';
import 'package:sabi_wallet/services/breez_spark_service.dart';

/// What the user typed in the Activity search box.
final activitySearchQueryProvider = StateProvider.autoDispose<String>(
  (ref) => '',
);

class TransactionsScreen extends ConsumerWidget {
  const TransactionsScreen({super.key, this.showBackButton = true});

  /// False when shown as the Activity tab of the home shell.
  final bool showBackButton;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final paymentsAsync = ref.watch(allTransactionsNotifierProvider);
    final pendingAsync = ref.watch(pendingPaymentsProvider);
    final pendingPayments =
        pendingAsync.valueOrNull ?? const <PendingPaymentRecord>[];
    final payees =
        ref.watch(verifiedPayeesProvider).valueOrNull ??
        const <String, VerifiedPayee>{};
    final query = ref.watch(activitySearchQueryProvider);
    final l10n = AppLocalizations.of(context)!;
    String titleFor(PaymentRecord p, VerifiedPayee? payee) =>
        payee?.name ??
        (p.description.isNotEmpty
            ? p.description
            : (p.isIncoming ? l10n.received : l10n.sent));

    return Scaffold(
      backgroundColor: AppColors.bgCanvas,
      body: SafeArea(
        child: Column(
          children: [
            _buildHeader(context),
            Padding(
              padding: EdgeInsets.fromLTRB(20.w, 4.h, 20.w, 4.h),
              child: SabiTextField(
                key: const ValueKey('activity_search'),
                hint: 'Search activity',
                icon: Iconsax.search_normal_1,
                textInputAction: TextInputAction.search,
                onChanged:
                    (value) =>
                        ref.read(activitySearchQueryProvider.notifier).state =
                            value,
              ),
            ),
            if (pendingPayments.isNotEmpty)
              _buildPendingSection(context, pendingPayments),
            Expanded(
              child: paymentsAsync.when(
                data: (allPayments) {
                  final payments =
                      query.trim().isEmpty
                          ? allPayments
                          : [
                            for (final p in allPayments)
                              if (activityMatchesQuery(
                                query: query,
                                title: titleFor(
                                  p,
                                  VerifiedPayeeStore.lookup(payees, p),
                                ),
                                amountSats: p.amountSats,
                                description: p.description,
                                payeeName:
                                    VerifiedPayeeStore.lookup(payees, p)?.name,
                              ))
                                p,
                          ];
                  if (allPayments.isNotEmpty && payments.isEmpty) {
                    return Center(
                      child: Text(
                        'No activity matches "${query.trim()}"',
                        style: AppText.body,
                      ),
                    );
                  }
                  if (payments.isEmpty) {
                    return Center(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            Icons.receipt_long_outlined,
                            size: 80.sp,
                            color: AppColors.textSecondary.withValues(
                              alpha: 0.3,
                            ),
                          ),
                          SizedBox(height: 16.h),
                          Text(
                            'No transactions yet',
                            style: TextStyle(
                              color: AppColors.textSecondary,
                              fontSize: 16.sp,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                          SizedBox(height: 8.h),
                          Text(
                            'Your transaction history will appear here',
                            style: TextStyle(
                              color: AppColors.textSecondary,
                              fontSize: 13.sp,
                            ),
                          ),
                        ],
                      ),
                    );
                  }

                  final crossChain =
                      ref
                          .watch(
                            crossChainHistoryProvider(
                              crossChainHistoryKey(payments),
                            ),
                          )
                          .valueOrNull;
                  return RefreshIndicator(
                    backgroundColor: AppColors.surface,
                    color: AppColors.primary,
                    onRefresh: () async {
                      await ref
                          .read(allTransactionsNotifierProvider.notifier)
                          .refresh();
                    },
                    child: ListView.builder(
                      padding: EdgeInsets.symmetric(
                        horizontal: 20.w,
                        vertical: 12.h,
                      ),
                      itemCount: payments.length,
                      itemBuilder: (context, index) {
                        final payment = payments[index];
                        final order = crossChain?[payment.id];
                        if (order != null) {
                          return Padding(
                            padding: EdgeInsets.only(bottom: 10.h),
                            child: CrossChainActivityRow(
                              order: order,
                              paymentTimeMillis: payment.paymentTime,
                              sendTone: SabiTone.orange,
                              onTap:
                                  () => Navigator.push(
                                    context,
                                    MaterialPageRoute(
                                      builder:
                                          (_) => PaymentDetailScreen(
                                            payment: payment,
                                          ),
                                    ),
                                  ),
                            ),
                          );
                        }
                        final isInbound = payment.isIncoming;
                        final amountColor =
                            isInbound
                                ? AppColors.accentGreen
                                : AppColors.textPrimary;
                        final amountPrefix = isInbound ? '+' : '-';

                        final timeStr = date_utils.formatTransactionTime(
                          payment.paymentTime,
                        );

                        final payee = VerifiedPayeeStore.lookup(
                          payees,
                          payment,
                        );
                        final title = titleFor(payment, payee);

                        return Padding(
                          padding: EdgeInsets.only(bottom: 10.h),
                          child: SabiActivityRow(
                            leading:
                                payee == null
                                    ? null
                                    : VerifiedPayeeAvatar(payee: payee),
                            icon:
                                isInbound
                                    ? Iconsax.arrow_down
                                    : Iconsax.arrow_up_3,
                            tone: isInbound ? SabiTone.green : SabiTone.orange,
                            title: title,
                            meta: timeStr,
                            amount: '$amountPrefix${payment.amountSats} sats',
                            amountColor: amountColor,
                            onTap: () {
                              Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder:
                                      (_) =>
                                          PaymentDetailScreen(payment: payment),
                                ),
                              );
                            },
                          ),
                        );
                      },
                    ),
                  );
                },
                loading:
                    () => const Center(
                      child: CircularProgressIndicator(
                        color: AppColors.primary,
                      ),
                    ),
                error:
                    (error, stack) => Center(
                      child: Padding(
                        padding: EdgeInsets.all(20.w),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(
                              Icons.error_outline,
                              size: 60.sp,
                              color: AppColors.textSecondary,
                            ),
                            SizedBox(height: 16.h),
                            Text(
                              'Failed to load transactions',
                              style: TextStyle(
                                color: AppColors.textSecondary,
                                fontSize: 16.sp,
                              ),
                            ),
                            SizedBox(height: 8.h),
                            Text(
                              error.toString(),
                              style: TextStyle(
                                color: AppColors.textSecondary,
                                fontSize: 12.sp,
                              ),
                              textAlign: TextAlign.center,
                            ),
                            SizedBox(height: 16.h),
                            SabiPrimaryButton(
                              label: 'Retry',
                              expand: false,
                              onPressed:
                                  () =>
                                      ref
                                          .read(
                                            allTransactionsNotifierProvider
                                                .notifier,
                                          )
                                          .refresh(),
                            ),
                          ],
                        ),
                      ),
                    ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildHeader(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(
        showBackButton ? 8.w : 20.w,
        12.h,
        20.w,
        8.h,
      ),
      child: Row(
        children: [
          if (showBackButton)
            IconButton(
              icon: const Icon(Iconsax.arrow_left, color: Colors.white),
              onPressed: () => Navigator.pop(context),
            ),
          Expanded(
            child: Text(
              AppLocalizations.of(context)!.navActivity,
              style: AppText.h1,
            ),
          ),
          SabiHeaderButton(
            icon: Icons.currency_bitcoin_rounded,
            tooltip: 'Pending Bitcoin deposits',
            onTap: () {
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => const UnclaimedDepositsScreen(),
                ),
              );
            },
          ),
          SizedBox(width: 10.w),
          SabiHeaderButton(
            icon: Iconsax.code,
            tooltip: 'Payment debug info',
            onTap: () {
              Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const PaymentDebugScreen()),
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _buildPendingSection(
    BuildContext context,
    List<PendingPaymentRecord> pendingPayments,
  ) {
    final l10n = AppLocalizations.of(context)!;
    return Padding(
      padding: EdgeInsets.fromLTRB(20.w, 12.h, 20.w, 8.h),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                l10n.paymentPending,
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 16.sp,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const Spacer(),
              Text(
                '${pendingPayments.length} ${l10n.pending.toLowerCase()}',
                style: TextStyle(
                  color: AppColors.textSecondary,
                  fontSize: 12.sp,
                ),
              ),
            ],
          ),
          SizedBox(height: 8.h),
          Column(
            children:
                pendingPayments
                    .map((payment) => _buildPendingTile(context, payment))
                    .toList(),
          ),
        ],
      ),
    );
  }

  Widget _buildPendingTile(BuildContext context, PendingPaymentRecord payment) {
    final statusText = _formatPendingDuration(payment.startedAt);
    return Container(
      margin: EdgeInsets.only(bottom: 10.h),
      padding: EdgeInsets.all(16.h),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16.r),
      ),
      child: Row(
        children: [
          Container(
            width: 48.w,
            height: 48.h,
            decoration: BoxDecoration(
              color: AppColors.accentYellow.withValues(alpha: 0.15),
              shape: BoxShape.circle,
            ),
            child: Icon(
              Icons.hourglass_top,
              color: AppColors.accentYellow,
              size: 24.sp,
            ),
          ),
          SizedBox(width: 12.w),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  payment.recipientName,
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 15.sp,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                SizedBox(height: 4.h),
                Text(
                  '${AppLocalizations.of(context)!.pending} • $statusText',
                  style: TextStyle(
                    color: AppColors.textSecondary,
                    fontSize: 12.sp,
                  ),
                ),
              ],
            ),
          ),
          Text(
            '${payment.amountSats} sats',
            style: TextStyle(
              color: AppColors.accentYellow,
              fontSize: 15.sp,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }

  String _formatPendingDuration(DateTime startedAt) {
    final diff = DateTime.now().difference(startedAt);
    if (diff.inSeconds < 60) return 'Just now';
    if (diff.inMinutes < 60) return '${diff.inMinutes}m ago';
    if (diff.inHours < 24) return '${diff.inHours}h ago';
    return '${diff.inDays}d ago';
  }
}
