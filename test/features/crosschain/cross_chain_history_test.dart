import 'dart:io';

import 'package:breez_sdk_spark_flutter/breez_sdk_spark.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:sabi_wallet/features/crosschain/domain/cross_chain_order.dart';
import 'package:sabi_wallet/features/crosschain/presentation/providers/cross_chain_providers.dart';
import 'package:sabi_wallet/features/crosschain/presentation/widgets/cross_chain_history_widgets.dart';
import 'package:sabi_wallet/features/send/data/verified_payee_store.dart';
import 'package:sabi_wallet/features/wallet/presentation/providers/pending_payments_provider.dart';
import 'package:sabi_wallet/features/wallet/presentation/providers/recent_transactions_provider.dart';
import 'package:sabi_wallet/features/wallet/presentation/screens/payment_detail_screen.dart';
import 'package:sabi_wallet/features/wallet/presentation/screens/transactions_screen.dart';
import 'package:sabi_wallet/features/wallet/presentation/widgets/activity_widgets.dart';
import 'package:sabi_wallet/l10n/localization.dart';
import 'package:sabi_wallet/services/breez_spark_service.dart';
import 'package:sabi_wallet/services/cross_chain_service.dart';

import '../../helpers/fake_breez_sdk.dart';
import '../../helpers/fake_cross_chain_sdk.dart';
import 'send_usdt_screen_test.dart' show settle;

/// The history record the wallet builds from [p] (as BreezSparkService does:
/// the raw SDK amount, so a token payment's base units).
PaymentRecord recordOf(Payment p) => PaymentRecord(
  id: p.id,
  amountSats: p.amount.toInt(),
  feeSats: p.fees.toInt(),
  paymentTime: p.timestamp.toInt() * 1000,
  isIncoming: p.paymentType == PaymentType.receive,
  status: p.status,
);

ConversionSide side(ConversionChain chain, String ticker, int amount) =>
    ConversionSide(
      chain: chain,
      asset: ConversionAsset(ticker: ticker, decimals: ticker == 'BTC' ? 0 : 6),
      amount: BigInt.from(amount),
      fee: BigInt.zero,
    );

/// The Activity list with fixed payments (the SDK is not initialized in
/// tests, so the notifier's own refresh does nothing).
class _FixedTransactions extends AllTransactionsNotifier {
  _FixedTransactions(List<PaymentRecord> payments) {
    state = AsyncValue.data(payments);
  }
}

void main() {
  group('mapping', () {
    test('a bitcoin-funded send', () {
      final order = crossChainOrderOf(orchestraPayment(fees: 3))!;
      expect(order.isSend, isTrue);
      expect(order.walletSide, CrossChainWalletSide.bitcoin);
      expect(order.walletTicker, 'BTC');
      expect(order.walletDecimals, 0);
      expect(order.walletAmount, BigInt.from(5000));
      expect(order.walletFee, BigInt.from(3));
      expect(order.assetAmountIn, BigInt.from(5000000));
      expect(order.otherChainAmount, BigInt.from(4900000));
      expect(order.otherChainAmountIsEstimate, isTrue);
      expect(order.quoteId, 'quote-1');
      expect(order.serviceFeeAsset, 'USDT');
      expect(order.serviceFeeAssetDecimals, 6);
      expect(order.status, CrossChainOrderStatus.inProgress);
    });

    test('a delivered send reports the delivered amount', () {
      final order =
          crossChainOrderOf(
            orchestraPayment(
              status: ConversionStatus.completed,
              delivered: 4890000,
              externalTxHash: '0xdeliver',
            ),
          )!;
      expect(order.otherChainAmount, BigInt.from(4890000));
      expect(order.otherChainAmountIsEstimate, isFalse);
      expect(order.externalTxHash, '0xdeliver');
      expect(order.status, CrossChainOrderStatus.completed);
    });

    test('a receive landing in USDB is on the token side', () {
      final order =
          crossChainOrderOf(
            orchestraPayment(
              type: PaymentType.receive,
              token: true,
              amount: 4900000,
              assetAmountIn: 5000000,
              status: ConversionStatus.completed,
              delivered: 4900000,
            ),
          )!;
      expect(order.isSend, isFalse);
      expect(order.walletSide, CrossChainWalletSide.token);
      expect(order.walletTicker, 'USDB');
      expect(order.walletDecimals, 6);
      // The other chain's amount on a receive is the sender's deposit.
      expect(order.otherChainAmount, BigInt.from(5000000));
      expect(order.otherChainAmountIsEstimate, isFalse);
      expect(order.receivedWalletAmount, BigInt.from(4900000));
    });

    test(
      'a receive without assetAmountIn reads the deposit from its steps',
      () {
        final order =
            crossChainOrderOf(
              orchestraPayment(
                type: PaymentType.receive,
                assetAmountIn: null,
                conversionDetails: ConversionDetails(
                  status: ConversionStatus.completed,
                  conversions: [
                    Conversion(
                      provider: ConversionProvider.orchestra,
                      status: ConversionStatus.completed,
                      from: side(
                        const ConversionChain.external_(name: 'tron'),
                        'USDT',
                        2500000,
                      ),
                      to: side(const ConversionChain.spark(), 'BTC', 2400),
                    ),
                  ],
                ),
              ),
            )!;
        expect(order.steps, hasLength(1));
        expect(order.steps.single.from.isExternal, isTrue);
        expect(order.steps.single.from.chainName, 'tron');
        expect(order.steps.single.to.chainName, 'Spark');
        expect(order.steps.single.status, CrossChainOrderStatus.completed);
        expect(order.otherChainAmount, BigInt.from(2500000));
      },
    );

    test('maps every cross-chain status', () {
      final expected = {
        ConversionStatus.pending: CrossChainOrderStatus.inProgress,
        ConversionStatus.completed: CrossChainOrderStatus.completed,
        ConversionStatus.refundNeeded: CrossChainOrderStatus.refundPending,
        ConversionStatus.refunded: CrossChainOrderStatus.refunded,
        ConversionStatus.failed: CrossChainOrderStatus.failed,
      };
      for (final e in expected.entries) {
        expect(
          crossChainOrderOf(orchestraPayment(status: e.key))!.status,
          e.value,
          reason: '${e.key}',
        );
      }
    });

    test('a pending order on a failed Spark payment is failed', () {
      expect(
        crossChainOrderOf(
          orchestraPayment(paymentStatus: PaymentStatus.failed),
        )!.status,
        CrossChainOrderStatus.failed,
      );
      expect(
        crossChainOrderOf(
          orchestraPayment(
            paymentStatus: PaymentStatus.failed,
            status: ConversionStatus.refundNeeded,
          ),
        )!.status,
        CrossChainOrderStatus.refundPending,
      );
    });

    test('crossChainOrdersOf keeps only cross-chain payments', () {
      final orders = crossChainOrdersOf([
        orchestraPayment(id: 'a'),
        FakeBreezSdk.payment(id: 'plain'),
        orchestraPayment(id: 'b', type: PaymentType.receive),
      ]);
      expect(orders.keys, ['a', 'b']);
    });

    test('the history key changes with a payment status', () {
      final pending = recordOf(
        orchestraPayment(paymentStatus: PaymentStatus.pending),
      );
      final done = recordOf(orchestraPayment());
      expect(
        crossChainHistoryKey([pending]),
        isNot(crossChainHistoryKey([done])),
      );
    });
  });

  group('service', () {
    test('listOrders maps the listed payments by id', () async {
      final sdk = FakeCrossChainSdk(now: DateTime.now)
        ..payments = [
          orchestraPayment(id: 'a'),
          FakeBreezSdk.payment(id: 'plain'),
        ];
      final service = CrossChainService(
        sdk: () => sdk,
        usdbTokenIdentifier: fakeUsdbId,
      );
      final orders = await service.listOrders();
      expect(orders.keys, ['a']);
      expect(sdk.listCalls, 1);
    });

    test('listOrders is empty while the SDK is not connected', () async {
      final service = CrossChainService(
        sdk: () => null,
        usdbTokenIdentifier: fakeUsdbId,
      );
      expect(await service.listOrders(), isEmpty);
    });
  });

  group('widgets', () {
    late FakeCrossChainSdk sdk;

    setUpAll(() async {
      // The payment details screen reads a cached BTC rate from Hive.
      Hive.init(Directory.systemTemp.createTempSync('xc_history').path);
      final appBox = await Hive.openBox('app_box');
      await appBox.putAll({
        'btc_ngn_rate': 150000000.0,
        'rate_timestamp': DateTime.now().millisecondsSinceEpoch,
      });
    });

    setUp(() {
      FlutterSecureStorage.setMockInitialValues({});
      sdk = FakeCrossChainSdk(now: DateTime.now);
    });

    Future<void> pump(WidgetTester tester, Widget child) async {
      tester.view.physicalSize = const Size(900, 2600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final service = CrossChainService(
        sdk: () => sdk,
        usdbTokenIdentifier: fakeUsdbId,
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [crossChainServiceProvider.overrideWithValue(service)],
          child: ScreenUtilInit(
            designSize: const Size(390, 844),
            builder:
                (_, _) => MaterialApp(
                  locale: const Locale('en'),
                  localizationsDelegates: Localization.delegates,
                  supportedLocales: Localization.supportedLocales,
                  home: Scaffold(body: SingleChildScrollView(child: child)),
                ),
          ),
        ),
      );
      await settle(tester);
    }

    Finder row(String id) => find.byKey(ValueKey('cross_chain_row_$id'));
    Finder inRow(String id, Finder f) =>
        find.descendant(of: row(id), matching: f);

    testWidgets('labels cross-chain sends and receives in history', (
      tester,
    ) async {
      sdk.payments = [
        orchestraPayment(id: 'send'),
        orchestraPayment(
          id: 'recv',
          type: PaymentType.receive,
          token: true,
          amount: 4900000,
          status: ConversionStatus.completed,
          delivered: 4900000,
        ),
      ];
      await pump(
        tester,
        ActivityRows(payments: sdk.payments.map(recordOf).toList()),
      );

      expect(inRow('send', find.text('Sent USDT')), findsOneWidget);
      expect(inRow('send', find.textContaining('Tron · ')), findsOneWidget);
      expect(inRow('send', find.text('CONVERTING')), findsOneWidget);
      expect(inRow('send', find.text('−5,000 sats')), findsOneWidget);
      expect(inRow('send', find.text('~4.90 USDT')), findsOneWidget);

      expect(inRow('recv', find.text('Received USDT')), findsOneWidget);
      expect(inRow('recv', find.text('COMPLETED')), findsOneWidget);
      expect(inRow('recv', find.text('+4.90 USDB')), findsOneWidget);
      expect(inRow('recv', find.text('5.00 USDT')), findsOneWidget);
      // Token base units are never labelled as sats.
      expect(find.textContaining('4,900,000'), findsNothing);
      expect(find.textContaining('4900000'), findsNothing);
    });

    testWidgets('shows a badge for each order status', (tester) async {
      sdk.payments = [
        orchestraPayment(id: 'a', status: ConversionStatus.refundNeeded),
        orchestraPayment(id: 'b', status: ConversionStatus.refunded),
        orchestraPayment(id: 'c', status: ConversionStatus.failed),
        orchestraPayment(id: 'd', paymentStatus: PaymentStatus.failed),
      ];
      await pump(
        tester,
        ActivityRows(payments: sdk.payments.map(recordOf).toList()),
      );
      expect(inRow('a', find.text('REFUND PENDING')), findsOneWidget);
      expect(inRow('b', find.text('REFUNDED')), findsOneWidget);
      expect(inRow('c', find.text('FAILED')), findsOneWidget);
      expect(inRow('d', find.text('FAILED')), findsOneWidget);
    });

    testWidgets('ordinary rows render as before', (tester) async {
      final plain = FakeBreezSdk.payment(id: 'plain', amountSats: 1234);
      sdk.payments = [plain];
      await pump(tester, ActivityRows(payments: [recordOf(plain)]));
      expect(row('plain'), findsNothing);
      expect(find.text('−1,234 sats'), findsOneWidget);
      expect(find.byType(CrossChainStatusBadge), findsNothing);
      expect(find.textContaining('USDT'), findsNothing);
    });

    testWidgets('history renders ordinary rows when the SDK is offline', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(900, 2600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final p = orchestraPayment(id: 'x');
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            crossChainServiceProvider.overrideWithValue(
              CrossChainService(
                sdk: () => null,
                usdbTokenIdentifier: fakeUsdbId,
              ),
            ),
          ],
          child: ScreenUtilInit(
            designSize: const Size(390, 844),
            builder:
                (_, _) => MaterialApp(
                  localizationsDelegates: Localization.delegates,
                  supportedLocales: Localization.supportedLocales,
                  home: Scaffold(body: ActivityRows(payments: [recordOf(p)])),
                ),
          ),
        ),
      );
      await settle(tester);
      expect(row('x'), findsNothing);
      expect(find.text('−5,000 sats'), findsOneWidget);
    });

    String valueOf(WidgetTester tester, String label) {
      final labelFinder = find.text(label);
      expect(labelFinder, findsOneWidget, reason: label);
      final line = find.ancestor(of: labelFinder, matching: find.byType(Row));
      final texts = find.descendant(
        of: line.first,
        matching: find.byType(Text),
      );
      return tester
          .widgetList<Text>(texts)
          .map((t) => t.data ?? '')
          .where((t) => t != label)
          .join(' ');
    }

    testWidgets('details card shows the send breakdown', (tester) async {
      sdk.payments = [
        orchestraPayment(
          id: 'send',
          status: ConversionStatus.completed,
          delivered: 4890000,
          externalTxHash: '0xdeliveryhash000000000000000000000000000001',
        ),
      ];
      await pump(tester, const CrossChainConversionCard(paymentId: 'send'));

      expect(find.text('Cross-chain transfer'.toUpperCase()), findsOneWidget);
      expect(valueOf(tester, 'Type'), 'USDT sent to Tron');
      expect(valueOf(tester, 'Transfer status'), 'Completed');
      expect(valueOf(tester, 'You sent'), '5,000 sats');
      expect(valueOf(tester, 'Recipient gets'), '4.89 USDT');
      expect(valueOf(tester, 'Network'), 'Tron');
      expect(valueOf(tester, 'Recipient address'), contains('TRecipient'));
      expect(valueOf(tester, 'Conversion fee'), '0.10 USDT');
      expect(valueOf(tester, 'Service fee'), '0.01 USDT');
      expect(valueOf(tester, 'Delivery transaction'), contains('0xdeliver'));
      expect(valueOf(tester, 'Order ID'), 'order-1');
      expect(valueOf(tester, 'Quote ID'), 'quote-1');
      expect(find.text('Refund transaction'), findsNothing);
      expect(
        find.byKey(const ValueKey('cross_chain_detail_note')),
        findsNothing,
      );
    });

    testWidgets('details card shows the receive breakdown in USDB', (
      tester,
    ) async {
      sdk.payments = [
        orchestraPayment(
          id: 'recv',
          type: PaymentType.receive,
          token: true,
          amount: 4900000,
          status: ConversionStatus.completed,
          delivered: 4900000,
          externalTxHash: 'depositsig',
          recipientAddress: 'spark1wallet',
        ),
      ];
      await pump(tester, const CrossChainConversionCard(paymentId: 'recv'));
      expect(valueOf(tester, 'Type'), 'USDT received from Tron');
      expect(valueOf(tester, 'Sender deposited'), '5.00 USDT');
      expect(valueOf(tester, 'You received'), '4.90 USDB');
      expect(valueOf(tester, 'Credited to'), 'spark1wallet');
      expect(valueOf(tester, 'Deposit transaction'), 'depositsig');
    });

    testWidgets('an open receive marks the credit as an estimate', (
      tester,
    ) async {
      sdk.payments = [
        orchestraPayment(
          id: 'recv',
          type: PaymentType.receive,
          paymentStatus: PaymentStatus.pending,
          amount: 0,
          estimatedOut: 4800,
        ),
      ];
      await pump(tester, const CrossChainConversionCard(paymentId: 'recv'));
      expect(valueOf(tester, 'You get'), '~4,800 sats (estimate)');
      expect(find.text('You received'), findsNothing);
    });

    testWidgets('a refunded send shows the refund and no delivery estimate', (
      tester,
    ) async {
      sdk.payments = [
        orchestraPayment(
          id: 'r',
          status: ConversionStatus.refunded,
          refundTxHash: 'refundhash',
        ),
      ];
      await pump(tester, const CrossChainConversionCard(paymentId: 'r'));
      expect(valueOf(tester, 'Transfer status'), 'Refunded');
      expect(valueOf(tester, 'Refund transaction'), 'refundhash');
      expect(find.text('Recipient gets'), findsNothing);
      expect(
        find.text('The transfer didn\'t go through. Your money was returned.'),
        findsOneWidget,
      );
    });

    testWidgets('a converting order refreshes until it completes', (
      tester,
    ) async {
      sdk.payments = [orchestraPayment(id: 'p')];
      await pump(tester, const CrossChainConversionCard(paymentId: 'p'));
      expect(valueOf(tester, 'Transfer status'), 'Converting');
      expect(valueOf(tester, 'Recipient gets'), '~4.90 USDT (estimate)');
      expect(
        find.byKey(const ValueKey('cross_chain_detail_note')),
        findsOneWidget,
      );
      final reads = sdk.getCalls;

      sdk.payments = [
        orchestraPayment(
          id: 'p',
          status: ConversionStatus.completed,
          delivered: 4880000,
        ),
      ];
      await tester.pump(crossChainOrderRefreshInterval);
      await settle(tester);
      expect(sdk.getCalls, greaterThan(reads));
      expect(valueOf(tester, 'Transfer status'), 'Completed');
      expect(valueOf(tester, 'Recipient gets'), '4.88 USDT');
      expect(
        find.byKey(const ValueKey('cross_chain_detail_note')),
        findsNothing,
      );

      // A final order is not read again.
      final after = sdk.getCalls;
      await tester.pump(crossChainOrderRefreshInterval * 2);
      await settle(tester);
      expect(sdk.getCalls, after);
    });

    testWidgets('history rows follow an open order to completion', (
      tester,
    ) async {
      sdk.payments = [orchestraPayment(id: 'p')];
      final records = sdk.payments.map(recordOf).toList();
      await pump(tester, ActivityRows(payments: records));
      expect(inRow('p', find.text('CONVERTING')), findsOneWidget);

      sdk.payments = [
        orchestraPayment(
          id: 'p',
          status: ConversionStatus.completed,
          delivered: 4880000,
        ),
      ];
      await tester.pump(crossChainOrderRefreshInterval);
      await settle(tester);
      expect(inRow('p', find.text('COMPLETED')), findsOneWidget);
      expect(inRow('p', find.text('4.88 USDT')), findsOneWidget);
    });

    testWidgets('the Activity screen labels cross-chain rows', (tester) async {
      tester.view.physicalSize = const Size(900, 2600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final plain = FakeBreezSdk.payment(id: 'plain', amountSats: 777);
      sdk.payments = [
        orchestraPayment(
          id: 'recv',
          type: PaymentType.receive,
          token: true,
          amount: 4900000,
          status: ConversionStatus.refundNeeded,
        ),
        plain,
      ];
      final records = sdk.payments.map(recordOf).toList();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            crossChainServiceProvider.overrideWithValue(
              CrossChainService(
                sdk: () => sdk,
                usdbTokenIdentifier: fakeUsdbId,
              ),
            ),
            allTransactionsNotifierProvider.overrideWith(
              (ref) => _FixedTransactions(records),
            ),
            pendingPaymentsProvider.overrideWith(
              (ref) => Stream.value(const []),
            ),
            verifiedPayeesProvider.overrideWith((ref) async => const {}),
          ],
          child: ScreenUtilInit(
            designSize: const Size(390, 844),
            builder:
                (_, _) => MaterialApp(
                  localizationsDelegates: Localization.delegates,
                  supportedLocales: Localization.supportedLocales,
                  home: const TransactionsScreen(),
                ),
          ),
        ),
      );
      await settle(tester);
      expect(inRow('recv', find.text('Received USDT')), findsOneWidget);
      expect(inRow('recv', find.text('REFUND PENDING')), findsOneWidget);
      expect(inRow('recv', find.text('+4.90 USDB')), findsOneWidget);
      expect(find.textContaining('4900000'), findsNothing);
      // The ordinary row keeps its old look.
      expect(find.text('-777 sats'), findsOneWidget);
    });

    Future<void> openDetails(WidgetTester tester, Payment p) async {
      tester.view.physicalSize = const Size(900, 2600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      sdk.payments = [p];
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            crossChainServiceProvider.overrideWithValue(
              CrossChainService(
                sdk: () => sdk,
                usdbTokenIdentifier: fakeUsdbId,
              ),
            ),
            verifiedPayeesProvider.overrideWith((ref) async => const {}),
          ],
          child: ScreenUtilInit(
            designSize: const Size(390, 844),
            builder:
                (_, _) => MaterialApp(
                  localizationsDelegates: Localization.delegates,
                  supportedLocales: Localization.supportedLocales,
                  home: PaymentDetailScreen(payment: recordOf(p)),
                ),
          ),
        ),
      );
      await settle(tester);
    }

    testWidgets('payment details show the card for a cross-chain payment', (
      tester,
    ) async {
      await openDetails(tester, orchestraPayment(id: 'xc'));
      expect(
        find.byKey(const ValueKey('cross_chain_conversion_card')),
        findsOneWidget,
      );
      expect(find.text('Date & time'), findsOneWidget);
      expect(find.text('Payment ID'), findsOneWidget);
    });

    testWidgets('payment details of an ordinary payment have no card', (
      tester,
    ) async {
      await openDetails(tester, FakeBreezSdk.payment(id: 'plain'));
      expect(
        find.byKey(const ValueKey('cross_chain_conversion_card')),
        findsNothing,
      );
      expect(find.text('Date & time'), findsOneWidget);
      expect(find.text('Payment ID'), findsOneWidget);
    });

    testWidgets('no card for an ordinary payment', (tester) async {
      sdk.payments = [FakeBreezSdk.payment(id: 'plain')];
      await pump(tester, const CrossChainConversionCard(paymentId: 'plain'));
      expect(
        find.byKey(const ValueKey('cross_chain_conversion_card')),
        findsNothing,
      );
      expect(find.byType(Text), findsNothing);
    });

    testWidgets('no card when the payment cannot be read', (tester) async {
      await pump(tester, const CrossChainConversionCard(paymentId: 'missing'));
      expect(
        find.byKey(const ValueKey('cross_chain_conversion_card')),
        findsNothing,
      );
    });
  });
}
