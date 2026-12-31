import 'package:breez_sdk_spark_flutter/breez_sdk_spark.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sabi_wallet/core/services/secure_storage_service.dart';
import 'package:sabi_wallet/core/widgets/sabi/sabi.dart';
import 'package:sabi_wallet/core/widgets/sabi/sabi_pin_sheet.dart';
import 'package:sabi_wallet/features/crosschain/presentation/providers/cross_chain_providers.dart';
import 'package:sabi_wallet/features/crosschain/presentation/screens/send_usdt_screen.dart';
import 'package:sabi_wallet/features/wallet/presentation/providers/balance_provider.dart';
import 'package:sabi_wallet/features/wallet/presentation/providers/rate_provider.dart';
import 'package:sabi_wallet/features/wallet/presentation/providers/wallet_rails_provider.dart';
import 'package:sabi_wallet/l10n/app_localizations_en.dart';
import 'package:sabi_wallet/l10n/localization.dart';
import 'package:sabi_wallet/services/cross_chain_service.dart';

import '../../helpers/fake_cross_chain_sdk.dart';

final _en = AppLocalizationsEn();

class _FakeBalance extends StateNotifier<AsyncValue<int>>
    implements BalanceNotifier {
  _FakeBalance(int sats) : super(AsyncValue.data(sats));

  @override
  Future<void> refresh() async {}
}

class _Storage extends SecureStorageService {
  _Storage({this.pin = false});
  final bool pin;

  @override
  Future<String?> getPinCode() async => pin ? '1234' : null;
}

void main() {
  late DateTime clock;
  late FakeCrossChainSdk sdk;

  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    clock = DateTime.utc(2026, 12, 15, 12);
    sdk =
        FakeCrossChainSdk(now: () => clock)
          ..parseResult = const InputType.crossChainAddress(evmAddress)
          ..sendRoutes = [
            route(
              chain: 'Arbitrum',
              bitcoinLimits: limits(minUsd: 80, maxUsd: 5910000),
              usdbLimits: limits(minUsd: 80, maxUsd: 5910000),
            ),
            route(
              chain: 'Ethereum',
              bitcoinLimits: limits(minUsd: 80, maxUsd: 5910000),
              usdbLimits: limits(minUsd: 80, maxUsd: 5910000),
            ),
            route(chain: 'Tron', bitcoinLimits: limits(minUsd: 500)),
          ];
  });

  Future<void> open(
    WidgetTester tester, {
    bool pin = false,
    Duration sendTimeout = const Duration(seconds: 5),
  }) async {
    tester.view.physicalSize = const Size(900, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final service = CrossChainService(
      sdk: () => sdk,
      usdbTokenIdentifier: fakeUsdbId,
      now: () => clock,
      newIdempotencyKey: () => 'key',
      sendTimeout: sendTimeout,
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          crossChainServiceProvider.overrideWithValue(service),
          secureStorageServiceProvider.overrideWithValue(_Storage(pin: pin)),
          balanceNotifierProvider.overrideWith((ref) => _FakeBalance(500000)),
          usdbBalanceProvider.overrideWith((ref) async => 25.0),
          btcToUsdRateProvider.overrideWith((ref) async => 100000.0),
        ],
        child: ScreenUtilInit(
          designSize: const Size(390, 844),
          builder:
              (_, _) => MaterialApp(
                locale: const Locale('en'),
                localizationsDelegates: Localization.delegates,
                supportedLocales: Localization.supportedLocales,
                home: const SendUsdtScreen(),
              ),
        ),
      ),
    );
    await settle(tester);
  }

  Finder key(String k) => find.byKey(ValueKey(k));

  Future<void> tapKey(WidgetTester tester, String k) async {
    await tester.ensureVisible(key(k));
    await tester.tap(key(k), warnIfMissed: false);
    await settle(tester);
  }

  Future<void> toAmount(WidgetTester tester, {bool usdb = false}) async {
    await tester.enterText(key('send_usdt_address_field'), evmAddress.address);
    await tapKey(tester, 'send_usdt_continue');
    await tapKey(tester, 'send_usdt_chain_arbitrum');
    await tapKey(
      tester,
      usdb ? 'send_usdt_source_usdb' : 'send_usdt_source_bitcoin',
    );
    await tapKey(tester, 'send_usdt_source_continue');
  }

  Future<void> toReview(
    WidgetTester tester, {
    bool usdb = false,
    String amount = '5',
  }) async {
    await toAmount(tester, usdb: usdb);
    await tester.enterText(key('send_usdt_amount_field'), amount);
    await tapKey(tester, 'send_usdt_get_quote');
  }

  bool confirmDisabled(WidgetTester tester) =>
      tester.widget<SabiPrimaryButton>(key('send_usdt_confirm')).onPressed ==
      null;

  testWidgets('address, network, source and amount lead to a quote review', (
    tester,
  ) async {
    await open(tester);
    expect(find.text(_en.sendUsdtAddressTitle), findsOneWidget);

    await tester.enterText(key('send_usdt_address_field'), evmAddress.address);
    await tapKey(tester, 'send_usdt_continue');

    // Only networks that match the address family, with their limits.
    expect(key('send_usdt_chain_arbitrum'), findsOneWidget);
    expect(key('send_usdt_chain_ethereum'), findsOneWidget);
    expect(key('send_usdt_chain_tron'), findsNothing);
    expect(
      find.text(_en.sendUsdtLimits(r'$0.80', r'$59,100.00')),
      findsWidgets,
    );

    await tapKey(tester, 'send_usdt_chain_arbitrum');
    expect(key('send_usdt_source_usdb'), findsOneWidget);
    expect(key('send_usdt_source_bitcoin'), findsOneWidget);
    await tapKey(tester, 'send_usdt_source_bitcoin');
    await tapKey(tester, 'send_usdt_source_continue');
    expect(key('send_usdt_limits'), findsOneWidget);

    await tester.enterText(key('send_usdt_amount_field'), '5');
    await tapKey(tester, 'send_usdt_get_quote');

    // $5 at $100,000 per BTC is 5,000 sats; the fake quotes 4.90 USDT out.
    expect(find.text(_en.sendUsdtYouSend), findsOneWidget);
    expect(
      tester.widget<SabiAmountHero>(find.byType(SabiAmountHero)).amount,
      '5,000',
    );
    expect(find.text('~4.90 USDT'), findsOneWidget);
    expect(find.text('0.10 USDT'), findsOneWidget);
    expect(find.text(evmAddress.address), findsOneWidget);
    expect(key('send_usdt_warning'), findsOneWidget);
    expect(find.text(_en.sendUsdtExpiresIn('1:00')), findsOneWidget);
    expect(sdk.prepareRequests, hasLength(1));
    expect(sdk.sendRequests, isEmpty);
  });

  testWidgets('a bad address and amounts outside the limits are rejected', (
    tester,
  ) async {
    sdk.parseResult = const InputType.url('https://x.test');
    await open(tester);
    await tester.enterText(key('send_usdt_address_field'), 'hello');
    await tapKey(tester, 'send_usdt_continue');
    expect(find.text(_en.sendUsdtAddressInvalid), findsOneWidget);
    expect(sdk.sendRoutes, isNotEmpty);

    sdk.parseResult = const InputType.crossChainAddress(evmAddress);
    await toAmount(tester);

    await tester.enterText(key('send_usdt_amount_field'), '0.10');
    await tapKey(tester, 'send_usdt_get_quote');
    expect(key('send_usdt_error'), findsOneWidget);
    expect(sdk.prepareRequests, isEmpty);

    await tester.enterText(key('send_usdt_amount_field'), '');
    await tapKey(tester, 'send_usdt_get_quote');
    expect(find.text(_en.sendUsdtAmountInvalid), findsOneWidget);

    // More than the bitcoin balance (500,000 sats = $500).
    await tester.enterText(key('send_usdt_amount_field'), '900');
    await tapKey(tester, 'send_usdt_get_quote');
    expect(find.text(_en.sendUsdtAmountInsufficient), findsOneWidget);
    expect(sdk.prepareRequests, isEmpty);
  });

  testWidgets('a quote error keeps the user on the amount step', (
    tester,
  ) async {
    sdk.prepareError = const SdkError.networkError('down');
    await open(tester);
    await toReview(tester);
    expect(key('send_usdt_error'), findsOneWidget);
    expect(key('send_usdt_get_quote'), findsOneWidget);
    expect(key('send_usdt_confirm'), findsNothing);
  });

  testWidgets('confirm sends once and shows the pending state', (tester) async {
    await open(tester);
    await toReview(tester);
    await tapKey(tester, 'send_usdt_confirm');

    expect(sdk.sendRequests, hasLength(1));
    expect(find.text(_en.sendUsdtPendingTitle), findsOneWidget);
    expect(find.text(_en.sendUsdtPendingBody), findsOneWidget);
    expect(key('send_usdt_done'), findsOneWidget);
    // Leave no polling timer behind.
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Send is disabled while a send runs and cannot double submit', (
    tester,
  ) async {
    sdk.hangOnSend = true;
    await open(tester);
    await toReview(tester);

    await tester.tap(key('send_usdt_confirm'));
    await tester.pump(const Duration(milliseconds: 50));
    expect(confirmDisabled(tester), isTrue);

    await tester.tap(key('send_usdt_confirm'), warnIfMissed: false);
    await tester.pump(const Duration(milliseconds: 50));
    expect(sdk.sendRequests, hasLength(1));

    // The SDK never answers: the outcome is reported as unknown, with no
    // second attempt.
    await tester.pump(const Duration(seconds: 6));
    await settle(tester);
    expect(find.text(_en.sendUsdtUnknownTitle), findsOneWidget);
    expect(sdk.sendRequests, hasLength(1));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a lapsed quote is re-prepared and the new one is sent', (
    tester,
  ) async {
    await open(tester);
    await toReview(tester);
    expect(sdk.prepareRequests, hasLength(1));

    clock = clock.add(const Duration(seconds: 58));
    await tester.pump(const Duration(seconds: 1));
    await settle(tester);

    expect(sdk.prepareRequests, hasLength(2));
    expect(find.text(_en.sendUsdtExpiresIn('1:00')), findsOneWidget);

    await tapKey(tester, 'send_usdt_confirm');
    expect(sdk.sendRequests, hasLength(1));
    final method =
        sdk.sendRequests.single.prepareResponse.paymentMethod
            as SendPaymentMethod_CrossChainAddress;
    final context =
        method.providerContext as CrossChainProviderContext_Orchestra;
    expect(context.quoteId, 'q-2');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a failed refresh asks for a new quote instead of sending', (
    tester,
  ) async {
    await open(tester);
    await toReview(tester);
    sdk.prepareError = const SdkError.networkError('down');

    clock = clock.add(const Duration(seconds: 58));
    await tester.pump(const Duration(seconds: 1));
    await settle(tester);

    expect(key('send_usdt_error'), findsOneWidget);
    expect(
      find.descendant(
        of: key('send_usdt_confirm'),
        matching: find.text(_en.sendUsdtNewQuote),
      ),
      findsOneWidget,
    );
    expect(sdk.sendRequests, isEmpty);

    // One tap gets a new quote (never a send).
    sdk.prepareError = null;
    await tapKey(tester, 'send_usdt_confirm');
    expect(sdk.sendRequests, isEmpty);
    expect(
      find.descendant(
        of: key('send_usdt_confirm'),
        matching: find.text(_en.sendUsdtConfirmButton),
      ),
      findsOneWidget,
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a USDB send that fails is never resent without a new quote', (
    tester,
  ) async {
    sdk.sendError = const SdkError.networkError('down');
    await open(tester);
    await toReview(tester, usdb: true);

    await tapKey(tester, 'send_usdt_confirm');
    expect(sdk.sendRequests, hasLength(1));
    expect(key('send_usdt_error'), findsOneWidget);
    expect(
      find.descendant(
        of: key('send_usdt_confirm'),
        matching: find.text(_en.sendUsdtNewQuote),
      ),
      findsOneWidget,
    );

    await tapKey(tester, 'send_usdt_confirm');
    expect(sdk.sendRequests, hasLength(1));
    expect(sdk.prepareRequests, hasLength(2));
    await tester.pumpWidget(const SizedBox());
  });

  Payment orderPayment(ConversionStatus status, {BigInt? delivered}) => Payment(
    id: 'pay-1',
    paymentType: PaymentType.send,
    status: PaymentStatus.completed,
    amount: BigInt.from(5000),
    fees: BigInt.zero,
    timestamp: BigInt.from(1700000000),
    method: PaymentMethod.spark,
    details: PaymentDetails.spark(
      conversionInfo: ConversionInfo.orchestra(
        chain: 'Arbitrum',
        asset: 'USDT',
        recipientAddress: evmAddress.address,
        estimatedOut: BigInt.from(4900000),
        deliveredAmount: delivered,
        externalTxHash: delivered == null ? null : '0xabc',
        status: status,
        feeAmount: BigInt.from(100000),
        assetDecimals: 6,
        orderId: 'o1',
        quoteId: 'q1',
      ),
    ),
  );

  testWidgets('the result follows the order: delivered, then refunded', (
    tester,
  ) async {
    sdk.paymentToReturn = orderPayment(
      ConversionStatus.completed,
      delivered: BigInt.from(4890000),
    );
    await open(tester);
    await toReview(tester);
    await tapKey(tester, 'send_usdt_confirm');
    expect(find.text(_en.sendUsdtDeliveredTitle), findsOneWidget);
    expect(
      find.text(_en.sendUsdtDeliveredBody('4.89', 'Arbitrum')),
      findsOneWidget,
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a refunded order is explained, not shown as delivered', (
    tester,
  ) async {
    sdk.paymentToReturn = orderPayment(ConversionStatus.refunded);
    await open(tester);
    await toReview(tester);
    await tapKey(tester, 'send_usdt_confirm');
    expect(find.text(_en.sendUsdtRefundedTitle), findsOneWidget);
    expect(find.text(_en.sendUsdtDeliveredTitle), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the app PIN is asked before sending', (tester) async {
    await open(tester, pin: true);
    await toReview(tester);
    await tester.ensureVisible(key('send_usdt_confirm'));
    await tester.tap(key('send_usdt_confirm'));
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.byType(SabiPinSheet), findsOneWidget);
    expect(sdk.sendRequests, isEmpty);
    await tester.pumpWidget(const SizedBox());
  });
}

/// Lets queued futures and short animations finish without waiting for the
/// screen's repeating timers (pumpAndSettle would never return).
Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 30));
  }
}
