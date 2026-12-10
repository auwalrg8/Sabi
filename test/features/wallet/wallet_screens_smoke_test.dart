import 'dart:io';

import 'package:breez_sdk_spark_flutter/breez_sdk_spark.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:sabi_wallet/features/profile/presentation/screens/settings_screen.dart';
import 'package:sabi_wallet/features/wallet/presentation/screens/home_screen.dart';
import 'package:sabi_wallet/features/wallet/presentation/screens/receive_screen.dart';
import 'package:sabi_wallet/features/wallet/presentation/screens/send_screen.dart';
import 'package:sabi_wallet/l10n/app_localizations.dart';
import 'package:sabi_wallet/l10n/localization.dart';
import 'package:sabi_wallet/services/app_state_service.dart';
import 'package:sabi_wallet/services/breez_spark_service.dart';
import 'package:sabi_wallet/services/contact_service.dart';
import 'package:sabi_wallet/services/profile_service.dart';
import 'package:sabi_wallet/services/secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../helpers/fake_breez_sdk.dart';

/// Smoke tests: each main screen builds against the fake Breez SDK without
/// throwing and shows its key content. No goldens (they are font- and
/// platform-dependent). Network calls fail fast: the flutter_test binding
/// answers every HTTP request with 400, and rates come from a seeded cache.

/// Seeded BTC/NGN rate: 25,000 sats -> ₦39,000.
const _btcNgn = 156000000.0;

/// Pumps fixed frames: pumpAndSettle never settles with spinners on screen.
Future<void> _pumpFor(WidgetTester tester, [int frames = 10]) async {
  for (var i = 0; i < frames; i++) {
    await tester.pump(const Duration(milliseconds: 60));
  }
}

Future<void> _pumpScreen(
  WidgetTester tester,
  Widget screen, {
  Locale locale = const Locale('en'),
}) async {
  tester.view.physicalSize = const Size(1080, 2340);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      child: ScreenUtilInit(
        designSize: const Size(390, 844),
        builder:
            (_, __) => MaterialApp(
              locale: locale,
              // Same delegates as main.dart (Material/Cupertino fall back to English).
              localizationsDelegates: Localization.delegates,
              supportedLocales: Localization.supportedLocales,
              home: screen,
            ),
      ),
    ),
  );
  await _pumpFor(tester);
}

void main() {
  setUpAll(() async {
    Hive.init(Directory.systemTemp.createTempSync('screens_smoke').path);
    final appBox = await Hive.openBox('app_box');
    await appBox.putAll({
      'btc_ngn_rate': _btcNgn,
      'rate_timestamp': DateTime.now().millisecondsSinceEpoch,
    });
    // The same startup services main.dart initialises before the first screen.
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

  group('HomeScreen', () {
    testWidgets('shows the SDK balance, actions and recent payments', (
      tester,
    ) async {
      BreezSparkService.debugSetSdk(
        FakeBreezSdk(
          balanceSats: 25000,
          payments: [
            FakeBreezSdk.payment(
              id: 'in-1',
              type: PaymentType.receive,
              amountSats: 1234,
            ),
          ],
        ),
      );

      await _pumpScreen(tester, const HomeScreen());

      expect(tester.takeException(), isNull);
      expect(find.text('≈ 25,000 sats'), findsOneWidget);
      expect(find.text('39,000'), findsOneWidget);
      expect(find.text('Send'), findsWidgets);
      expect(find.text('Receive'), findsWidgets);
      expect(find.text('Received Payment'), findsOneWidget);
      expect(find.text('+1,234 sats'), findsOneWidget);

      // Unmount so the screen's timers and subscriptions are disposed.
      await tester.pumpWidget(const SizedBox());
      await _pumpFor(tester);
    });

    testWidgets('empty wallet shows the empty state', (tester) async {
      BreezSparkService.debugSetSdk(FakeBreezSdk());

      await _pumpScreen(tester, const HomeScreen());

      expect(tester.takeException(), isNull);
      expect(find.text('≈ 0 sats'), findsOneWidget);
      expect(find.text('No transactions yet'), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
      await _pumpFor(tester);
    });
  });

  group('SendScreen', () {
    testWidgets('opens on the recipient step', (tester) async {
      await _pumpScreen(tester, const SendScreen());

      expect(tester.takeException(), isNull);
      expect(find.text('Who are you paying?'), findsOneWidget);
      expect(find.text('Continue'), findsOneWidget);
      expect(find.byType(TextField), findsWidgets);
    });

    testWidgets('title follows the selected language', (tester) async {
      await _pumpScreen(tester, const SendScreen(), locale: const Locale('ha'));

      expect(tester.takeException(), isNull);
      expect(
        find.text(lookupAppLocalizations(const Locale('ha')).send),
        findsWidgets,
      );
    });
  });

  group('ReceiveScreen', () {
    testWidgets('shows Lightning and Bitcoin tabs and amount request', (
      tester,
    ) async {
      await _pumpScreen(tester, const ReceiveScreen());

      expect(tester.takeException(), isNull);
      expect(find.text('Lightning'), findsWidgets);
      expect(find.text('Bitcoin'), findsWidgets);
      expect(find.text('Request an amount'), findsOneWidget);
    });
  });

  group('SettingsScreen', () {
    testWidgets('shows security and preference sections', (tester) async {
      await _pumpScreen(tester, const SettingsScreen());

      expect(tester.takeException(), isNull);
      expect(find.text('Settings'), findsWidgets);
      expect(find.text('SECURITY'), findsOneWidget);
      expect(find.text('PREFERENCES'), findsOneWidget);
      expect(find.text('Language'), findsOneWidget);
    });
  });
}
