import 'dart:io';

import 'package:breez_sdk_spark_flutter/breez_sdk_spark.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sabi_wallet/features/wallet/presentation/screens/payment_detail_screen.dart';
import 'package:sabi_wallet/l10n/app_localizations.dart';
import 'package:sabi_wallet/services/breez_spark_service.dart';

void main() {
  setUpAll(
    () => Hive.init(Directory.systemTemp.createTempSync('sabi_pd').path),
  );

  testWidgets('Payment details shows Lightning details and keeps the '
      'preimage out of the receipt area', (tester) async {
    tester.view.physicalSize = const Size(1170, 4000);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
    final payment = PaymentRecord(
      id: 'pay-1',
      amountSats: 2165,
      feeSats: 8,
      paymentTime: DateTime.utc(2026, 2, 3, 9, 21).millisecondsSinceEpoch,
      isIncoming: false,
      status: PaymentStatus.completed,
      method: PaymentMethod.lightning,
      details: PaymentDetails.lightning(
        invoice: 'lnbc21650n1pfakeinvoice',
        destinationPubkey: '02abc',
        htlcDetails: SparkHtlcDetails(
          paymentHash: 'aa' * 32,
          preimage: 'bb' * 32,
          expiryTime: BigInt.zero,
          status: SparkHtlcStatus.preimageShared,
        ),
      ),
    );
    await tester.pumpWidget(
      ProviderScope(
        child: ScreenUtilInit(
          designSize: const Size(390, 844),
          builder:
              (_, __) => MaterialApp(
                localizationsDelegates: const [
                  AppLocalizations.delegate,
                  GlobalMaterialLocalizations.delegate,
                  GlobalWidgetsLocalizations.delegate,
                  GlobalCupertinoLocalizations.delegate,
                ],
                supportedLocales: const [Locale('en')],
                home: PaymentDetailScreen(payment: payment),
              ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('Lightning'), findsOneWidget);
    expect(find.text('2,173 sats'), findsOneWidget);
    expect(find.text('Payment hash'), findsOneWidget);
    expect(find.text('PROOF OF PAYMENT (NOT SHARED)'), findsOneWidget);
    // The receipt image is a RepaintBoundary around the details card: it
    // holds the payment hash but not the preimage.
    Set<Element> boundariesAbove(String text) =>
        find
            .ancestor(
              of: find.text(text),
              matching: find.byType(RepaintBoundary),
            )
            .evaluate()
            .toSet();
    final receiptOnly = boundariesAbove(
      'Payment hash',
    ).difference(boundariesAbove('Preimage'));
    expect(receiptOnly, isNotEmpty);
    expect(find.text('Preimage'), findsOneWidget);
  });
}
