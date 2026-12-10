import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sabi_wallet/features/cashu/domain/ecash_history.dart';
import 'package:sabi_wallet/features/cashu/presentation/providers/cashu_providers.dart';
import 'package:sabi_wallet/features/cashu/presentation/screens/ecash_beta_screen.dart';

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

Widget _row(EcashHistoryEntry e, {bool testMint = false}) => _app(
  Scaffold(
    body: Padding(
      padding: const EdgeInsets.all(16),
      child: EcashHistoryRow(entry: e, testMint: testMint),
    ),
  ),
);

final _t = DateTime(2026, 12, 8, 10, 30);
const _longReason =
    'Lightning payment failed: no Lightning route to the mint was found, '
    'the main wallet tried several paths and gave up after all of them';

Future<void> _enterAmount(WidgetTester tester, String v) => tester.enterText(
  find.descendant(
    of: find.byKey(const Key('ecash-amount')),
    matching: find.byType(TextField),
  ),
  v,
);

void main() {
  group('EcashHistoryRow', () {
    testWidgets('failed: no sign, Failed chip, full reason, details sheet', (
      tester,
    ) async {
      _usePhoneSize(tester);
      final e = EcashHistoryEntry(
        id: 'f1',
        type: EcashTxType.mint,
        amountSats: 15,
        time: _t,
        status: EcashTxStatus.failed,
        note: _longReason,
      );
      await tester.pumpWidget(_row(e));
      await tester.pumpAndSettle();

      final amount = tester.widget<Text>(
        find.byKey(const Key('ecash-history-amount-f1')),
      );
      expect(amount.data, '15 sats');
      expect(amount.style!.decoration, TextDecoration.lineThrough);
      expect(find.textContaining('+'), findsNothing);
      expect(find.text('FAILED'), findsOneWidget);
      expect(find.text('Added from Lightning'), findsOneWidget);
      // The reason is shown in full (wraps), not cut after a few words.
      final note = find.text(_longReason);
      expect(note, findsOneWidget);
      expect(tester.getSize(note).height, greaterThan(20));

      await tester.tap(find.byKey(const Key('ecash-history-f1')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('ecash-history-details')), findsOneWidget);
      expect(find.text('Failed'), findsOneWidget);
      expect(find.text(_longReason), findsNWidgets(2));
    });

    testWidgets('completed credit and debit are signed', (tester) async {
      _usePhoneSize(tester);
      await tester.pumpWidget(
        _row(
          EcashHistoryEntry(
            id: 'c1',
            type: EcashTxType.mint,
            amountSats: 1000,
            time: _t,
            status: EcashTxStatus.completed,
            note: '',
          ),
          testMint: true,
        ),
      );
      expect(find.text('+1,000 sats'), findsOneWidget);
      expect(find.text('Free test sats'), findsOneWidget);
      expect(find.text('FAILED'), findsNothing);
      expect(find.text('PENDING'), findsNothing);

      await tester.pumpWidget(
        _row(
          EcashHistoryEntry(
            id: 'd1',
            type: EcashTxType.melt,
            amountSats: 200,
            feeSats: 1,
            time: _t,
            status: EcashTxStatus.completed,
          ),
          testMint: true,
        ),
      );
      expect(find.text('−200 sats'), findsOneWidget);
      expect(find.text('Test withdraw'), findsOneWidget);
      expect(find.text('fee 1 sat'), findsOneWidget);
    });

    testWidgets('pending shows a Pending chip and no sign', (tester) async {
      _usePhoneSize(tester);
      await tester.pumpWidget(
        _row(
          EcashHistoryEntry(
            id: 'p1',
            type: EcashTxType.mint,
            amountSats: 250,
            time: _t,
            status: EcashTxStatus.pending,
            note: 'Lightning payment pending',
          ),
        ),
      );
      expect(find.text('PENDING'), findsOneWidget);
      expect(find.text('250 sats'), findsOneWidget);
    });
  });

  group('test mint screens', () {
    testWidgets('home shows test sats chip and ₦ cap; Add gives free sats', (
      tester,
    ) async {
      _usePhoneSize(tester);
      final h = EcashHarness(testMint: true)..payer.available = 25;
      await tester.pumpWidget(
        _app(
          const EcashBetaScreen(),
          overrides: [ecashServiceProvider.overrideWith((ref) => h.service)],
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('ecash-test-sats-chip')), findsOneWidget);
      final cap = tester.widget<Text>(find.byKey(const Key('ecash-cap')));
      expect(cap.data, 'Beta limit (all mints): 100,000 sats (about ₦20,000)');

      await tester.tap(find.byKey(const Key('ecash-action-mint')));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('the test mint hands out free play sats'),
        findsOneWidget,
      );
      expect(find.text('Pay from my wallet'), findsNothing);
      expect(find.text('Get free test sats'), findsOneWidget);

      await _enterAmount(tester, '2000');
      await tester.tap(find.byKey(const Key('ecash-mint-confirm')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('ecash-success')), findsOneWidget);
      expect(h.payer.payInvoiceCalls, 0);

      await tester.tap(find.byKey(const Key('ecash-done')));
      await tester.pumpAndSettle();
      expect(find.text('Free test sats'), findsOneWidget);
      expect(find.text('+2,000 sats'), findsOneWidget);
      expect(find.text('Added from Lightning'), findsNothing);
    });

    testWidgets('withdraw hides "To my wallet" and warns before paying', (
      tester,
    ) async {
      _usePhoneSize(tester);
      final h = EcashHarness(testMint: true);
      await h.service.mintFromLightning(500);
      await tester.pumpWidget(
        _app(
          const EcashBetaScreen(),
          overrides: [ecashServiceProvider.overrideWith((ref) => h.service)],
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('ecash-action-melt')));
      await tester.pumpAndSettle();
      expect(find.text('To my wallet'), findsNothing);
      expect(
        find.textContaining("Test sats can't be withdrawn to real Bitcoin"),
        findsOneWidget,
      );
      await tester.enterText(
        find.descendant(
          of: find.byKey(const Key('ecash-invoice-input')),
          matching: find.byType(TextField),
        ),
        'lnbc1u1pasted',
      );
      await tester.tap(find.byKey(const Key('ecash-melt-quote')));
      await tester.pumpAndSettle();
      expect(
        find.text(
          'Test mint: no real Lightning payment is made and no real sats '
          'move.',
        ),
        findsOneWidget,
      );
    });
  });

  testWidgets('real mint: Add pays from wallet and shows balance errors', (
    tester,
  ) async {
    _usePhoneSize(tester);
    final h = EcashHarness()..payer.available = 25;
    await tester.pumpWidget(
      _app(
        const EcashBetaScreen(),
        overrides: [ecashServiceProvider.overrideWith((ref) => h.service)],
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('ecash-test-sats-chip')), findsNothing);
    await tester.tap(find.byKey(const Key('ecash-action-mint')));
    await tester.pumpAndSettle();
    expect(find.text('Pay from my wallet'), findsOneWidget);
    await _enterAmount(tester, '2000');
    await tester.tap(find.byKey(const Key('ecash-mint-confirm')));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('You have 25 sats in your main wallet'),
      findsOneWidget,
    );
    expect(h.payer.payInvoiceCalls, 0);
  });
}
