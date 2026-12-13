import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sabi_wallet/features/cashu/presentation/providers/cashu_providers.dart';
import 'package:sabi_wallet/features/cashu/presentation/screens/ecash_beta_screen.dart';
import 'package:sabi_wallet/features/profile/presentation/screens/profile_screen.dart';

import 'package:sabi_wallet/features/cashu/data/ecash_seed_store.dart';

import 'ecash_test_fakes.dart';

Widget _app(Widget child, {List<Override> overrides = const []}) =>
    ProviderScope(
      overrides: overrides,
      child: ScreenUtilInit(
        designSize: const Size(390, 844),
        builder: (_, __) => MaterialApp(home: child),
      ),
    );

void _usePhoneSize(WidgetTester tester) {
  tester.view.physicalSize = const Size(1170, 2532);
  tester.view.devicePixelRatio = 3.0;
  addTearDown(tester.view.reset);
}

void main() {
  testWidgets('Profile opens Ecash for everyone, marked Beta', (
    tester,
  ) async {
    _usePhoneSize(tester);
    FlutterSecureStorage.setMockInitialValues({});
    final h = EcashHarness();
    await tester.pumpWidget(
      _app(
        const Scaffold(body: SingleChildScrollView(child: ProfileMenuSection())),
        overrides: [
          ecashServiceProvider.overrideWith((ref) => h.service),
          ecashIntroStoreProvider.overrideWithValue(
            InMemoryEcashIntroStore(value: true),
          ),
        ],
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Ecash (beta)'), findsNothing);
    expect(find.text('Beta'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('profile_row_ecash')));
    await tester.pumpAndSettle();
    expect(find.byType(EcashBetaScreen), findsOneWidget);
    expect(find.byKey(const Key('ecash-beta-pill')), findsOneWidget);
  });

  testWidgets('Ecash screen shows the beta label and mints via Lightning', (
    tester,
  ) async {
    _usePhoneSize(tester);
    final h = EcashHarness();
    await tester.pumpWidget(
      _app(
        const EcashBetaScreen(),
        overrides: [
          ecashServiceProvider.overrideWith((ref) => h.service),
          ecashIntroStoreProvider.overrideWithValue(
            InMemoryEcashIntroStore(value: true),
          ),
        ],
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('ecash-beta-banner')), findsOneWidget);
    expect(find.textContaining('Ecash is in beta'), findsOneWidget);
    expect(find.textContaining('custodial to the mint'), findsOneWidget);
    expect(find.text('No ecash activity yet.'), findsOneWidget);

    await tester.tap(find.byKey(const Key('ecash-action-mint')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.descendant(
        of: find.byKey(const Key('ecash-amount')),
        matching: find.byType(TextField),
      ),
      '1000',
    );
    await tester.tap(find.byKey(const Key('ecash-mint-confirm')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('ecash-success')), findsOneWidget);
    expect(h.payer.paid, hasLength(1));

    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('Added from Lightning'), findsOneWidget);
    expect(await h.service.balance(), 1000);
  });

  testWidgets('Cap errors are shown to the user', (tester) async {
    _usePhoneSize(tester);
    final h = EcashHarness(capSats: 500);
    await tester.pumpWidget(
      _app(
        const EcashBetaScreen(),
        overrides: [
          ecashServiceProvider.overrideWith((ref) => h.service),
          ecashIntroStoreProvider.overrideWithValue(
            InMemoryEcashIntroStore(value: true),
          ),
        ],
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('ecash-action-mint')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.descendant(
        of: find.byKey(const Key('ecash-amount')),
        matching: find.byType(TextField),
      ),
      '1000',
    );
    await tester.tap(find.byKey(const Key('ecash-mint-confirm')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('ecash-error')), findsOneWidget);
    expect(find.textContaining('Beta limit'), findsWidgets);
    expect(h.payer.paid, isEmpty);
  });
}
