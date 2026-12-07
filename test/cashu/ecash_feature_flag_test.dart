import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sabi_wallet/config/feature_flags.dart';
import 'package:sabi_wallet/features/cashu/presentation/screens/ecash_beta_screen.dart';
import 'package:sabi_wallet/features/profile/presentation/screens/profile_screen.dart';

Widget _app(Widget child) => ProviderScope(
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
    await tester.pumpWidget(
      _app(const Scaffold(body: ProfileMenuSection())),
    );
    await tester.pumpAndSettle();
    expect(find.text('Settings'), findsOneWidget);
    expect(find.text('Backup & Recovery'), findsOneWidget);
    expect(find.text('Ecash (beta)'), findsNothing);
  });

  testWidgets('Ecash screen shows the test-mode banner and mints fake sats', (
    tester,
  ) async {
    _usePhoneSize(tester);
    await tester.pumpWidget(_app(const EcashBetaScreen()));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('ecash-test-mode-banner')), findsOneWidget);
    expect(find.text('0 sats'), findsOneWidget);

    await tester.tap(find.widgetWithText(ElevatedButton, 'Mint'));
    await tester.pumpAndSettle();
    expect(find.text('1000 sats'), findsOneWidget);
  });
}
