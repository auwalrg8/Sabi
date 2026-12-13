import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sabi_wallet/config/feature_flags.dart';
import 'package:sabi_wallet/features/cashu/presentation/providers/cashu_providers.dart';
import 'package:sabi_wallet/features/cashu/presentation/screens/ecash_beta_screen.dart';
import 'package:sabi_wallet/features/profile/presentation/screens/profile_screen.dart';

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
  test('ecash beta flag is off by default', () {
    expect(FeatureFlags.ecashBeta, isFalse);
  });

  testWidgets('Profile menu hides the Ecash entry when the flag is off', (
    tester,
  ) async {
    _usePhoneSize(tester);
    FlutterSecureStorage.setMockInitialValues({});
    await tester.pumpWidget(
      _app(
        const Scaffold(body: SingleChildScrollView(child: ProfileMenuSection())),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Backup & recovery'), findsOneWidget);
    expect(find.text('Ecash (beta)'), findsNothing);
    // The row stays visible but only explains that ecash is coming.
    expect(find.text('Soon'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('profile_row_ecash')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('ecash_sheet')), findsOneWidget);
    expect(find.byType(EcashBetaScreen), findsNothing);
  });

  testWidgets('Ecash screen shows the beta label and mints via Lightning', (
    tester,
  ) async {
    _usePhoneSize(tester);
    final h = EcashHarness();
    await tester.pumpWidget(
      _app(
        const EcashBetaScreen(),
        overrides: [ecashServiceProvider.overrideWith((ref) => h.service)],
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('ecash-beta-banner')), findsOneWidget);
    expect(find.textContaining('Beta – ecash is custodial'), findsOneWidget);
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
        overrides: [ecashServiceProvider.overrideWith((ref) => h.service)],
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
