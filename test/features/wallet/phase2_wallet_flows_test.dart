import 'dart:io';

import 'package:breez_sdk_spark_flutter/breez_sdk_spark.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:sabi_wallet/features/wallet/domain/wallet_rails.dart';
import 'package:sabi_wallet/features/wallet/presentation/providers/wallet_rails_provider.dart';
import 'package:sabi_wallet/core/widgets/sabi/sabi.dart';
import 'package:sabi_wallet/features/wallet/presentation/screens/receive_screen.dart';
import 'package:sabi_wallet/features/wallet/presentation/screens/wallet_rail_screen.dart';
import 'package:sabi_wallet/features/wallet/presentation/screens/wallet_tab_screen.dart';
import 'package:sabi_wallet/features/wallet/presentation/widgets/receive_options_sheet.dart';
import 'package:sabi_wallet/features/wallet/presentation/widgets/wallet_cards.dart';
import 'package:sabi_wallet/l10n/localization.dart';
import 'package:sabi_wallet/services/app_state_service.dart';
import 'package:sabi_wallet/services/breez_spark_service.dart';
import 'package:sabi_wallet/services/contact_service.dart';
import 'package:sabi_wallet/services/profile_service.dart';
import 'package:sabi_wallet/services/secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../helpers/fake_breez_sdk.dart';

/// Phase 2 widget tests: the Home wallet stack, the Wallet tab, the Receive
/// options sheet and the Lightning preset chips. Run against the fake Breez
/// SDK; USDB and ecash balances are overridden so nothing touches the
/// network or the Cashu native library.

Future<void> _pumpFor(WidgetTester tester, [int frames = 10]) async {
  for (var i = 0; i < frames; i++) {
    await tester.pump(const Duration(milliseconds: 60));
  }
}

Future<void> _pump(
  WidgetTester tester,
  Widget child, {
  bool ecash = true,
  bool usdt = false,
  bool wrapInScaffold = true,
}) async {
  tester.view.physicalSize = const Size(1080, 2340);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        ecashAvailableProvider.overrideWithValue(ecash),
        usdbBalanceProvider.overrideWith((ref) async => 12.5),
        usdtAvailableProvider.overrideWithValue(usdt),
        usdtBalanceProvider.overrideWith((ref) async => usdt ? 3.25 : null),
        ecashBalanceProvider.overrideWith((ref) async => ecash ? 2100 : null),
      ],
      child: ScreenUtilInit(
        designSize: const Size(390, 844),
        builder:
            (_, __) => MaterialApp(
              // Avoids the InkSparkle shader, which the test runner can't load.
              theme: ThemeData.dark().copyWith(
                splashFactory: InkRipple.splashFactory,
              ),
              localizationsDelegates: Localization.delegates,
              supportedLocales: Localization.supportedLocales,
              home: wrapInScaffold ? Scaffold(body: child) : child,
            ),
      ),
    ),
  );
  await _pumpFor(tester);
}

Future<void> _unmount(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await _pumpFor(tester);
}

void main() {
  setUpAll(() async {
    Hive.init(Directory.systemTemp.createTempSync('phase2_flows').path);
    final appBox = await Hive.openBox('app_box');
    await appBox.putAll({
      'btc_ngn_rate': 156000000.0,
      'rate_timestamp': DateTime.now().millisecondsSinceEpoch,
    });
    FlutterSecureStorage.setMockInitialValues({});
    await SecureStorage.init();
    await AppStateService.init();
    await ContactService.init();
    await ProfileService.init();
  });

  tearDownAll(() => Hive.close());

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    BreezSparkService.debugSetSdk(FakeBreezSdk(balanceSats: 25000));
  });

  tearDown(() => BreezSparkService.debugSetSdk(null));

  group('WalletStackDeck', () {
    testWidgets('shows Bitcoin in front with USDB and Cashu peeking', (
      tester,
    ) async {
      final selected = <WalletRail>[];
      await _pump(
        tester,
        SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: WalletStackDeck(onSelect: selected.add),
        ),
      );

      expect(tester.takeException(), isNull);
      expect(find.byKey(const ValueKey('wallet_stack')), findsOneWidget);
      expect(find.byKey(const ValueKey('wallet_card_bitcoin')), findsOneWidget);
      expect(find.byKey(const ValueKey('wallet_peek_usdb')), findsOneWidget);
      expect(find.byKey(const ValueKey('wallet_peek_ecash')), findsOneWidget);
      expect(find.text('Bitcoin & Lightning'), findsOneWidget);
      expect(find.text('USDB Stable'), findsOneWidget);
      expect(find.text('Cashu Ecash'), findsOneWidget);
      expect(find.text('25,000 sats'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('wallet_card_bitcoin')));
      await tester.tap(find.byKey(const ValueKey('wallet_peek_usdb')));
      await tester.tap(find.byKey(const ValueKey('wallet_peek_ecash')));
      await tester.pump();
      expect(selected, [WalletRail.bitcoin, WalletRail.usdb, WalletRail.ecash]);

      await _unmount(tester);
    });

    testWidgets('hides balances when asked', (tester) async {
      await _pump(
        tester,
        WalletStackDeck(onSelect: (_) {}, hidden: true),
      );
      expect(find.text('25,000 sats'), findsNothing);
      expect(find.text(RailBalanceView.hidden), findsWidgets);
      await _unmount(tester);
    });
  });

  group('WalletTabScreen', () {
    testWidgets('lists the three rails and filters activity', (tester) async {
      BreezSparkService.debugSetSdk(
        FakeBreezSdk(
          balanceSats: 25000,
          payments: [
            FakeBreezSdk.payment(
              id: 'in-1',
              type: PaymentType.receive,
              amountSats: 1234,
            ),
            FakeBreezSdk.payment(
              id: 'out-1',
              amountSats: 500,
              timestampSecs: 1700000100,
            ),
          ],
        ),
      );

      await _pump(tester, const WalletTabScreen());

      expect(tester.takeException(), isNull);
      expect(find.text('WALLETS'), findsOneWidget);
      expect(find.byKey(const ValueKey('wallet_total')), findsOneWidget);
      for (final rail in WalletRail.values) {
        expect(
          find.byKey(ValueKey('wallet_card_${rail.name}')),
          // USDT is hidden until its token id is verified.
          rail == WalletRail.usdt ? findsNothing : findsOneWidget,
        );
      }

      // Activity is further down the list.
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('activity_filter_received')),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await _pumpFor(tester, 3);
      expect(find.byKey(const ValueKey('full_history_button')), findsOneWidget);
      expect(find.text('+1,234 sats'), findsOneWidget);
      expect(find.text('−500 sats'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('activity_filter_received')));
      await _pumpFor(tester, 3);
      expect(find.text('+1,234 sats'), findsOneWidget);
      expect(find.text('−500 sats'), findsNothing);

      await tester.tap(find.byKey(const ValueKey('activity_filter_sent')));
      await _pumpFor(tester, 3);
      expect(find.text('+1,234 sats'), findsNothing);
      expect(find.text('−500 sats'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('activity_filter_bills')));
      await _pumpFor(tester, 3);
      expect(find.byKey(const ValueKey('activity_empty')), findsOneWidget);

      await _unmount(tester);
    });
  });

  group('USDT wallet', () {
    testWidgets('card shows the USDT balance when the rail is on', (
      tester,
    ) async {
      await _pump(tester, const WalletTabScreen(), usdt: true);
      expect(tester.takeException(), isNull);
      expect(find.byKey(const ValueKey('wallet_card_usdt')), findsOneWidget);
      expect(find.text('\$3.25'), findsOneWidget);
      await _unmount(tester);
    });

    testWidgets('rail screen offers receive and a disabled send', (
      tester,
    ) async {
      await _pump(
        tester,
        const WalletRailScreen(rail: WalletRail.usdt),
        usdt: true,
        wrapInScaffold: false,
      );
      expect(tester.takeException(), isNull);
      expect(find.byKey(const ValueKey('usdt_receive_button')), findsOneWidget);
      expect(find.text('Receive USDT'), findsOneWidget);
      expect(find.text('Send · coming soon'), findsOneWidget);
      final send = tester.widget<SabiSecondaryButton>(
        find.byKey(const ValueKey('usdt_send_button')),
      );
      expect(send.onPressed, isNull);
      expect(find.byKey(const ValueKey('usdt_network_note')), findsOneWidget);
      await _unmount(tester);
    });

    testWidgets('receive screen opens on USDT with a USDT unit', (
      tester,
    ) async {
      await _pump(
        tester,
        const ReceiveScreen(initialUnit: ReceiveUnit.usdt),
        usdt: true,
        wrapInScaffold: false,
      );
      expect(tester.takeException(), isNull);
      expect(find.text('USDT'), findsWidgets);
      await _unmount(tester);
    });
  });

  group('ReceiveOptionsSheet', () {
    testWidgets('offers four ways to receive', (tester) async {
      final picked = <ReceiveOption>[];
      await _pump(
        tester,
        Padding(
          padding: const EdgeInsets.all(20),
          child: ReceiveOptionsSheet(onSelected: picked.add),
        ),
        ecash: true,
      );

      expect(tester.takeException(), isNull);
      expect(find.text('Lightning'), findsOneWidget);
      expect(find.text('On-chain Bitcoin'), findsOneWidget);
      expect(find.text('Cashu Ecash'), findsOneWidget);
      expect(find.text('Your Lightning Address'), findsOneWidget);

      for (final option in ReceiveOption.values) {
        await tester.tap(find.byKey(ValueKey('receive_option_${option.name}')));
      }
      await tester.pump();
      expect(picked, ReceiveOption.values);

      await _unmount(tester);
    });

    testWidgets('ecash is left out when the user hides it', (tester) async {
      final picked = <ReceiveOption>[];
      await _pump(
        tester,
        ReceiveOptionsSheet(onSelected: picked.add),
        ecash: false,
      );

      expect(find.byKey(const ValueKey('receive_option_ecash')), findsNothing);
      expect(find.text('Lightning'), findsOneWidget);

      await _unmount(tester);
    });
  });

  group('Lightning receive presets', () {
    testWidgets('a preset chip fills in the amount', (tester) async {
      await _pump(tester, const ReceiveScreen(), wrapInScaffold: false);

      expect(tester.takeException(), isNull);
      expect(find.byKey(const ValueKey('receive_presets')), findsOneWidget);
      for (final label in ['1,000', '5,000', '10,000', '50,000']) {
        expect(find.text('$label sats'), findsWidgets);
      }

      String display() =>
          tester
              .widget<Text>(find.byKey(const ValueKey('receive_amount_display')))
              .textSpan!
              .toPlainText();

      expect(display(), isNot(contains('5,000')));
      await tester.tap(find.byKey(const ValueKey('amount_chip_5,000 sats')));
      await _pumpFor(tester, 3);
      expect(display(), contains('5,000'));

      await _unmount(tester);
    });
  });
}





