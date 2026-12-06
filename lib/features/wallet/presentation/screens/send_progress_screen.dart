import 'dart:async';

import 'package:breez_sdk_spark_flutter/breez_sdk_spark.dart' show PaymentStatus;
import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:sabi_wallet/core/constants/colors.dart';
import 'package:sabi_wallet/features/wallet/domain/models/send_transaction.dart';
import 'package:sabi_wallet/features/wallet/presentation/screens/payment_success_screen.dart';
import 'package:sabi_wallet/services/breez_spark_service.dart';
import 'package:sabi_wallet/services/firebase/webhook_bridge_services.dart';

class SendProgressScreen extends StatefulWidget {
  final SendTransaction transaction;

  const SendProgressScreen({super.key, required this.transaction});

  @override
  State<SendProgressScreen> createState() => _SendProgressScreenState();
}

class _SendProgressScreenState extends State<SendProgressScreen>
    with SingleTickerProviderStateMixin {
  late AnimationController _animationController;
  late Animation<double> _scaleAnimation;
  bool _hasError = false;
  String _errorMessage = '';
  String _technicalError = '';
  bool _isRetryable = false;
  bool _navigatedToSuccess = false;

  /// The send's outcome is not known yet (SDK returned it pending, or the
  /// call timed out). We keep checking instead of guessing.
  PaymentPendingException? _pending;
  bool _checkingStatus = false;

  @override
  void initState() {
    super.initState();
    _animationController = AnimationController(
      duration: const Duration(milliseconds: 1500),
      vsync: this,
    )..repeat(reverse: true);

    _scaleAnimation = Tween<double>(begin: 0.9, end: 1.1).animate(
      CurvedAnimation(parent: _animationController, curve: Curves.easeInOut),
    );

    // ACTUAL PAYMENT EXECUTION
    _executePayment();
  }

  Future<void> _executePayment() async {
    try {
      // Convert NGN amount to sats (using the amountInSats from transaction model)
      final amountSats = widget.transaction.amountInSats.toInt();

      // Send payment via Breez Spark SDK with amount
      final sendFuture = BreezSparkService.sendPayment(
        widget.transaction.recipient.identifier,
        sats: amountSats,
        recipientName: widget.transaction.recipient.name,
      );

      // Previously a 5s timer opened the success screen whatever happened,
      // and a later failure was ignored. Now success is shown only once the
      // SDK confirms the payment.
      final result = await sendFuture;

      // Extract actual fees and amounts from SDK response
      final actualAmountSats = BreezSparkService.extractSendAmountSats(result);
      final actualFeeSats = BreezSparkService.extractSendFeeSats(result);

      // Send push notification for successful outgoing payment
      BreezWebhookBridgeService().sendOutgoingPaymentNotification(
        amountSats: actualAmountSats,
        recipientName: widget.transaction.recipient.name,
        description: widget.transaction.memo,
        paymentHash: widget.transaction.transactionId,
      );

      debugPrint(
        '✅ Payment sent: $actualAmountSats sats, fee: $actualFeeSats sats',
      );
      _navigateToSuccess();
    } on PaymentPendingException catch (e) {
      debugPrint('⏳ Payment outcome unknown, following it: $e');
      if (!mounted) return;
      setState(() => _pending = e);
      _checkPendingStatus(waitFor: const Duration(minutes: 2));
    } catch (e) {
      debugPrint('❌ Payment failed: $e');
      _showFailure(e);
    }
  }

  void _showFailure(Object e) {
    if (_navigatedToSuccess || !mounted) return;

    // Send push notification for failed payment
    BreezWebhookBridgeService().sendPaymentFailedNotification(
      amountSats: widget.transaction.amountInSats.toInt(),
      errorMessage: e.toString(),
      recipientName: widget.transaction.recipient.name,
    );

    setState(() {
      _pending = null;
      _hasError = true;
      _errorMessage = BreezSparkService.getUserFriendlyErrorMessage(e);
      _technicalError = e.toString();
      _isRetryable = BreezSparkService.isRetryableError(e);
    });
  }

  /// Ask the SDK how the pending send ended (Lightning send status lookup,
  /// SDK 0.28.4+, plus payment events).
  Future<void> _checkPendingStatus({Duration? waitFor}) async {
    final pending = _pending;
    if (pending == null || _checkingStatus) return;
    setState(() => _checkingStatus = true);
    final status = await BreezSparkService.checkSendOutcome(
      paymentId: pending.paymentId,
      invoice: pending.invoice,
      waitFor: waitFor,
    );
    if (!mounted) return;
    setState(() => _checkingStatus = false);
    if (status == PaymentStatus.completed) {
      _navigateToSuccess();
    } else if (status == PaymentStatus.failed) {
      _showFailure(Exception('Payment failed'));
    }
  }

  void _navigateToSuccess() {
    if (_navigatedToSuccess || !mounted) return;
    _navigatedToSuccess = true;
    Navigator.pushReplacement(
      context,
      MaterialPageRoute(
        builder:
            (context) => PaymentSuccessScreen(transaction: widget.transaction),
      ),
    );
  }

  @override
  void dispose() {
    _animationController.dispose();
    super.dispose();
  }

  void _retryPayment() {
    setState(() {
      _hasError = false;
      _errorMessage = '';
      _technicalError = '';
    });
    _executePayment();
  }

  void _showTechnicalDetails() {
    showModalBottomSheet(
      context: context,
      backgroundColor: AppColors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20.r)),
      ),
      builder: (context) => Padding(
        padding: EdgeInsets.all(24.h),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Technical Details',
              style: TextStyle(
                color: Colors.white,
                fontSize: 18.sp,
                fontWeight: FontWeight.bold,
              ),
            ),
            SizedBox(height: 16.h),
            Container(
              padding: EdgeInsets.all(12.h),
              decoration: BoxDecoration(
                color: AppColors.background,
                borderRadius: BorderRadius.circular(8.r),
              ),
              child: SelectableText(
                _technicalError,
                style: TextStyle(
                  color: AppColors.textSecondary,
                  fontSize: 12.sp,
                  fontFamily: 'monospace',
                ),
              ),
            ),
            SizedBox(height: 16.h),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton(
                onPressed: () => Navigator.pop(context),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.primary,
                ),
                child: const Text('Close'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildProcessing() {
    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        child: Center(
          child: Padding(
            padding: EdgeInsets.all(30.h),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(
                  Icons.hourglass_top_rounded,
                  color: AppColors.accentYellow,
                  size: 80.sp,
                ),
                SizedBox(height: 24.h),
                Text(
                  'Payment processing',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 24.sp,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                SizedBox(height: 16.h),
                Text(
                  'This is taking longer than usual. The payment may still '
                  'go through, so please don\'t send it again. We\'re '
                  'checking its status.',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: AppColors.textSecondary,
                    fontSize: 14.sp,
                  ),
                ),
                SizedBox(height: 32.h),
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton(
                    onPressed: _checkingStatus ? null : _checkPendingStatus,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.primary,
                      disabledBackgroundColor: AppColors.primary.withValues(
                        alpha: 0.5,
                      ),
                      padding: EdgeInsets.symmetric(vertical: 16.h),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12.r),
                      ),
                    ),
                    child: Text(
                      _checkingStatus ? 'Checking...' : 'Check status',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 16.sp,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
                SizedBox(height: 12.h),
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton(
                    onPressed:
                        () => Navigator.of(
                          context,
                        ).popUntil((route) => route.isFirst),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.surface,
                      padding: EdgeInsets.symmetric(vertical: 16.h),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12.r),
                      ),
                    ),
                    child: Text(
                      'Back to home',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 16.sp,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
                SizedBox(height: 16.h),
                Text(
                  'You\'ll see the result in your transaction history.',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: AppColors.textSecondary,
                    fontSize: 12.sp,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_pending != null) return _buildProcessing();
    if (_hasError) {
      return Scaffold(
        backgroundColor: AppColors.background,
        body: SafeArea(
          child: Center(
            child: Padding(
              padding: EdgeInsets.all(30.h),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.error_outline, color: Colors.red, size: 80.sp),
                  SizedBox(height: 24.h),
                  Text(
                    'Payment Failed',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 24.sp,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  SizedBox(height: 16.h),
                  Text(
                    _errorMessage,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: AppColors.textSecondary,
                      fontSize: 14.sp,
                    ),
                  ),
                  SizedBox(height: 32.h),
                  if (_isRetryable) ...[
                    SizedBox(
                      width: double.infinity,
                      child: ElevatedButton(
                        onPressed: _retryPayment,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppColors.primary,
                          padding: EdgeInsets.symmetric(
                            horizontal: 40.w,
                            vertical: 16.h,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12.r),
                          ),
                        ),
                        child: Text(
                          'Try Again',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 16.sp,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                    SizedBox(height: 12.h),
                  ],
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton(
                      onPressed:
                          () => Navigator.of(
                            context,
                          ).popUntil((route) => route.isFirst),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: _isRetryable 
                            ? AppColors.surface 
                            : AppColors.accentRed,
                        padding: EdgeInsets.symmetric(
                          horizontal: 40.w,
                          vertical: 16.h,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12.r),
                        ),
                      ),
                      child: Text(
                        _isRetryable ? 'Cancel' : 'Go Back',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 16.sp,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                  SizedBox(height: 24.h),
                  TextButton(
                    onPressed: _showTechnicalDetails,
                    child: Text(
                      'View technical details',
                      style: TextStyle(
                        color: AppColors.textSecondary,
                        fontSize: 12.sp,
                        decoration: TextDecoration.underline,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return Scaffold(
      backgroundColor: AppColors.primary,
      body: SafeArea(
        child: Center(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              AnimatedBuilder(
                animation: _scaleAnimation,
                builder: (context, child) {
                  return Transform.scale(
                    scale: _scaleAnimation.value,
                    child: child,
                  );
                },
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    Container(
                      width: 201.w,
                      height: 201.h,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: Colors.white.withValues(alpha: 0.3),
                          width: 4.w,
                        ),
                      ),
                    ),
                    Container(
                      width: 128.w,
                      height: 128.h,
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.2),
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        Icons.flash_on,
                        color: Colors.white,
                        size: 64.sp,
                      ),
                    ),
                  ],
                ),
              ),
              SizedBox(height: 66.h),
              Text(
                'Sending...',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 26.sp,
                  fontWeight: FontWeight.w700,
                ),
              ),
              SizedBox(height: 29.h),
              Text(
                'Please wait',
                style: TextStyle(color: Colors.white70, fontSize: 14.sp),
              ),
              SizedBox(height: 29.h),
              SizedBox(
                width: 160.w,
                height: 50.h,
                child: OutlinedButton(
                  onPressed: () {
                    Navigator.of(context).popUntil((route) => route.isFirst);
                  },
                  style: OutlinedButton.styleFrom(
                    backgroundColor: Colors.white.withValues(alpha: 0.2),
                    side: BorderSide.none,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16.r),
                    ),
                  ),
                  child: Text(
                    'Cancel',
                    style: TextStyle(
                      color: AppColors.accentRed,
                      fontSize: 14.sp,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
