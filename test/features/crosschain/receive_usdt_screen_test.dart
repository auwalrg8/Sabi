import 'package:breez_sdk_spark_flutter/breez_sdk_spark.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sabi_wallet/core/widgets/sabi/sabi.dart';
import 'package:sabi_wallet/features/crosschain/domain/cross_chain_models.dart';
import 'package:sabi_wallet/features/crosschain/presentation/providers/cross_chain_providers.dart';
import 'package:sabi_wallet/features/crosschain/presentation/screens/receive_usdt_screen.dart';
import 'package:sabi_wallet/l10n/app_localizations_en.dart';
import 'package:sabi_wallet/l10n/localization.dart';
import 'package:sabi_wallet/services/cross_chain_service.dart';

import '../../helpers/fake_cross_chain_sdk.dart';
import 'send_usdt_screen_test.dart' show settle;

final _en = AppLocalizationsEn();

void main() {
  late DateTime clock;
  late FakeCrossChainSdk sdk;

  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    clock = DateTime.utc(2026, 12, 15, 12);
    sdk = FakeCrossChainSdk(now: () => clock)
      ..receiveRoutes = [
        route(
          chain: 'Ethereum',
          bitcoinLimits: limits(minUsd: 80, maxUsd: 5910000),
          usdbLimits: limits(minUsd: 80, maxUsd: 5910000),
        ),
        // No published bounds: the screen shows the usual minimum.
        route(chain: 'Solana'),
        route(
          chain: 'Tron',
          bitcoinLimits: limits(minUsd: 1500),
          usdbLimits: limits(minUsd: 1500),
        ),
        // Lands only a token this wallet does not hold: not listed.
        route(chain: 'Polygon', bitcoin: false, usdb: false),
      ];
  });

  Future<void> open(
    WidgetTester tester, {
    bool stable = false,
    bool sdkReady = true,
    CrossChainFunding? initialLanding,
  }) async {
    if (stable) {
      FlutterSecureStorage.setMockInitialValues({
        'stable_balance_active': 'true',
      });
    }
    tester.view.physicalSize = const Size(900, 2600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final service = CrossChainService(
      sdk: () => sdkReady ? sdk : null,
      usdbTokenIdentifier: fakeUsdbId,
      now: () => clock,
      newIdempotencyKey: () => 'key',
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
                home: ReceiveUsdtScreen(initialLanding: initialLanding),
              ),
        ),
      ),
    );
    await settle(tester);
  }

  Finder key(String k) => find.byKey(ValueKey(k));

  String textOf(WidgetTester tester, String k) {
    final widget = tester.widget(key(k));
    if (widget is Text) return widget.data ?? widget.textSpan!.toPlainText();
    if (widget is SelectableText) return widget.data!;
    if (widget is SabiNotice) return widget.message;
    throw StateError('No text in $k');
  }

  Future<void> tapKey(WidgetTester tester, String k) async {
    await tester.ensureVisible(key(k));
    await tester.tap(key(k), warnIfMissed: false);
    await settle(tester);
  }

  Future<void> toDeposit(
    WidgetTester tester, {
    String chain = 'tron',
    String amount = '20',
  }) async {
    await tapKey(tester, 'receive_usdt_chain_$chain');
    await tester.enterText(key('receive_usdt_amount_field'), amount);
    await tapKey(tester, 'receive_usdt_generate');
  }

  testWidgets('lists each network with its minimum and maximum', (
    tester,
  ) async {
    await open(tester);

    expect(find.text(_en.receiveUsdtChainTitle), findsOneWidget);
    expect(
      textOf(tester, 'receive_usdt_chain_limits_ethereum'),
      _en.receiveUsdtLimits(r'$0.80', r'$59,100.00'),
    );
    expect(
      textOf(tester, 'receive_usdt_chain_limits_tron'),
      _en.receiveUsdtLimitsMin(r'$15.00'),
    );
    // Solana publishes no bounds: the general $0.80 minimum is shown.
    expect(
      textOf(tester, 'receive_usdt_chain_limits_solana'),
      _en.receiveUsdtLimitsMin(r'$0.80'),
    );
    expect(key('receive_usdt_chain_polygon'), findsNothing);
    expect(sdk.routeFilters.single, isA<CrossChainRouteFilter_Receive>());
  });

  testWidgets('a Tron route without bounds falls back to a \$15 minimum', (
    tester,
  ) async {
    sdk.receiveRoutes = [route(chain: 'Tron')];
    await open(tester);

    expect(
      textOf(tester, 'receive_usdt_chain_limits_tron'),
      _en.receiveUsdtLimitsMin(r'$15.00'),
    );
  });

  testWidgets('Tron amounts under \$15 are refused before calling the SDK', (
    tester,
  ) async {
    await open(tester);
    await tapKey(tester, 'receive_usdt_chain_tron');
    // Bitcoin-only user: no landing step.
    expect(key('receive_usdt_amount_field'), findsOneWidget);

    await tester.enterText(key('receive_usdt_amount_field'), '10');
    await tapKey(tester, 'receive_usdt_generate');
    expect(
      textOf(tester, 'receive_usdt_error'),
      _en.receiveUsdtAmountTooSmall(r'$15.00'),
    );

    await tester.enterText(key('receive_usdt_amount_field'), '0');
    await tapKey(tester, 'receive_usdt_generate');
    expect(textOf(tester, 'receive_usdt_error'), _en.receiveUsdtAmountInvalid);
    expect(sdk.receiveRequests, isEmpty);

    await tester.enterText(key('receive_usdt_amount_field'), '15');
    await tapKey(tester, 'receive_usdt_generate');
    expect(sdk.receiveRequests, hasLength(1));
    expect(key('receive_usdt_address'), findsOneWidget);
  });

  testWidgets('other networks take \$0.80 and refuse above the maximum', (
    tester,
  ) async {
    await open(tester);
    await tapKey(tester, 'receive_usdt_chain_ethereum');

    await tester.enterText(key('receive_usdt_amount_field'), '0.79');
    await tapKey(tester, 'receive_usdt_generate');
    expect(
      textOf(tester, 'receive_usdt_error'),
      _en.receiveUsdtAmountTooSmall(r'$0.80'),
    );

    await tester.enterText(key('receive_usdt_amount_field'), '60000');
    await tapKey(tester, 'receive_usdt_generate');
    expect(
      textOf(tester, 'receive_usdt_error'),
      _en.receiveUsdtAmountTooLarge(r'$59,100.00'),
    );
    expect(sdk.receiveRequests, isEmpty);

    await tester.enterText(key('receive_usdt_amount_field'), '0.80');
    await tapKey(tester, 'receive_usdt_generate');
    expect(sdk.receiveRequests, hasLength(1));
  });

  testWidgets('shows the deposit address, QR, exact amount and fee', (
    tester,
  ) async {
    await open(tester);
    await toDeposit(tester, amount: '20.25');

    final request = sdk.receiveRequests.single;
    final method = request.paymentMethod as ReceivePaymentMethod_CrossChain;
    expect(method.amount, BigInt.from(20250000));
    expect(method.destination, isNull, reason: 'lands as bitcoin');
    expect(method.route.chain, 'Tron');

    expect(textOf(tester, 'receive_usdt_address'), 'TDeposit');
    final qr = tester.widget<SabiQrCard>(
      find.descendant(
        of: key('receive_usdt_qr'),
        matching: find.byType(SabiQrCard),
      ),
    );
    expect(qr.data, 'tron:TDeposit?amount=5');
    expect(textOf(tester, 'receive_usdt_exact_amount'), '20.25 USDT');
    expect(
      textOf(tester, 'receive_usdt_warning'),
      _en.receiveUsdtWarning('Tron', '20.25 USDT', '10:00'),
    );
    expect(find.text('~4,800 sats'), findsOneWidget);
    expect(find.text('0.01 USDT'), findsOneWidget);
    expect(key('receive_usdt_copy_address'), findsOneWidget);
    expect(key('receive_usdt_share'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('USDB landing is offered with Stable balance and credits USDB', (
    tester,
  ) async {
    await open(tester, stable: true);
    await tapKey(tester, 'receive_usdt_chain_tron');
    expect(key('receive_usdt_landing_bitcoin'), findsOneWidget);
    expect(key('receive_usdt_landing_usdb'), findsOneWidget);
    // Stable balance on: USDB is preselected.
    await tapKey(tester, 'receive_usdt_landing_continue');
    await tester.enterText(key('receive_usdt_amount_field'), '20');
    await tapKey(tester, 'receive_usdt_generate');

    final method =
        sdk.receiveRequests.single.paymentMethod
            as ReceivePaymentMethod_CrossChain;
    expect(
      method.destination,
      const SparkAsset.token(tokenIdentifier: fakeUsdbId),
    );
    expect(find.text(r'~$4.90 USDB'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the USDB wallet opens with USDB landing', (tester) async {
    await open(tester, initialLanding: CrossChainFunding.usdb);
    await tapKey(tester, 'receive_usdt_chain_ethereum');
    await tapKey(tester, 'receive_usdt_landing_continue');
    await tester.enterText(key('receive_usdt_amount_field'), '5');
    await tapKey(tester, 'receive_usdt_generate');

    final method =
        sdk.receiveRequests.single.paymentMethod
            as ReceivePaymentMethod_CrossChain;
    expect(method.destination, isA<SparkAsset_Token>());
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('countdown runs out, then a new address can be generated', (
    tester,
  ) async {
    await open(tester);
    await toDeposit(tester);
    expect(
      textOf(tester, 'receive_usdt_countdown'),
      'Address expires in 10:00',
    );

    clock = clock.add(const Duration(minutes: 3, seconds: 15));
    await tester.pump(const Duration(seconds: 1));
    expect(textOf(tester, 'receive_usdt_countdown'), 'Address expires in 6:45');

    clock = clock.add(const Duration(minutes: 7));
    await tester.pump(const Duration(seconds: 1));
    expect(textOf(tester, 'receive_usdt_countdown'), _en.receiveUsdtExpired);
    expect(key('receive_usdt_qr_expired'), findsOneWidget);
    expect(key('receive_usdt_expired_notice'), findsOneWidget);
    expect(key('receive_usdt_copy_address'), findsNothing);

    await tapKey(tester, 'receive_usdt_regenerate');
    expect(sdk.receiveRequests, hasLength(2));
    final first =
        sdk.receiveRequests.first.paymentMethod
            as ReceivePaymentMethod_CrossChain;
    final second =
        sdk.receiveRequests.last.paymentMethod
            as ReceivePaymentMethod_CrossChain;
    expect(second.amount, first.amount);
    expect(second.route.chain, first.route.chain);
    expect(second.destination, first.destination);

    expect(textOf(tester, 'receive_usdt_address'), 'TDeposit2');
    expect(key('receive_usdt_qr'), findsOneWidget);
    expect(
      textOf(tester, 'receive_usdt_countdown'),
      'Address expires in 10:00',
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('route unavailable from the SDK is shown on the amount step', (
    tester,
  ) async {
    sdk.receiveError = const SdkError.crossChainRouteUnavailable(
      reason: 'paused',
      temporary: false,
      docsUrl: '',
    );
    await open(tester);
    await toDeposit(tester);

    expect(
      textOf(tester, 'receive_usdt_error'),
      _en.crossChainRouteUnavailable,
    );
    expect(key('receive_usdt_amount_field'), findsOneWidget);
  });

  testWidgets('an amount the provider refuses is explained', (tester) async {
    sdk.receiveError = const SdkError.crossChainAmountOutOfRange(
      reason: 'below minimum',
      tooSmall: true,
      docsUrl: '',
    );
    await open(tester);
    await toDeposit(tester);

    expect(textOf(tester, 'receive_usdt_error'), _en.crossChainAmountTooSmall);
  });

  testWidgets('a network error can be retried', (tester) async {
    sdk.receiveError = const SdkError.networkError('down');
    await open(tester);
    await toDeposit(tester);
    expect(textOf(tester, 'receive_usdt_error'), _en.receiveUsdtNetworkError);

    sdk.receiveError = null;
    await tapKey(tester, 'receive_usdt_generate');
    expect(key('receive_usdt_address'), findsOneWidget);
    expect(key('receive_usdt_error'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('cross-chain disabled: no networks and no retry', (tester) async {
    sdk.routesError = const SdkError.crossChainDisabled(docsUrl: '');
    await open(tester);

    expect(textOf(tester, 'receive_usdt_routes_error'), _en.crossChainDisabled);
    expect(key('receive_usdt_routes_retry'), findsNothing);
  });

  testWidgets('routes failing on the network can be retried', (tester) async {
    sdk.routesError = const SdkError.networkError('down');
    await open(tester);
    expect(
      textOf(tester, 'receive_usdt_routes_error'),
      _en.receiveUsdtNetworkError,
    );

    sdk.routesError = null;
    await tapKey(tester, 'receive_usdt_routes_retry');
    expect(key('receive_usdt_chain_tron'), findsOneWidget);
  });

  testWidgets('a wallet still loading says so', (tester) async {
    await open(tester, sdkReady: false);
    expect(
      textOf(tester, 'receive_usdt_routes_error'),
      _en.receiveUsdtNotReady,
    );
  });
}
