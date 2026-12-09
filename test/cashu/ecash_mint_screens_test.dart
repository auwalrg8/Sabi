import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sabi_wallet/features/cashu/data/fake_cashu_wallet.dart';
import 'package:sabi_wallet/features/cashu/presentation/providers/cashu_providers.dart';
import 'package:sabi_wallet/features/cashu/presentation/screens/ecash_beta_screen.dart';
import 'package:sabi_wallet/features/cashu/presentation/screens/ecash_flow_screens.dart';
import 'package:sabi_wallet/features/cashu/presentation/screens/ecash_mint_screens.dart';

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

Future<void> _type(WidgetTester tester, Key key, String text) =>
    tester.enterText(
      find.descendant(of: find.byKey(key), matching: find.byType(TextField)),
      text,
    );

const _newMint = 'https://new-mint.example.com';

void main() {
  testWidgets('add a mint: risk copy, info card with NUT chips, add', (
    tester,
  ) async {
    _usePhoneSize(tester);
    final h = EcashHarness();
    h.fetcher.infos[_newMint] = satMintInfo(name: 'New Mint', restore: false);
    await tester.pumpWidget(_app(EcashAddMintScreen(service: h.service)));
    await tester.pumpAndSettle();

    expect(find.text(ecashMintRiskCopy), findsOneWidget);
    expect(find.text('https://…'), findsOneWidget, reason: 'neutral hint');
    expect(find.byKey(const Key('ecash-mint-add')), findsNothing);

    await _type(
      tester,
      const Key('ecash-mint-url'),
      'http://new-mint.example.com',
    );
    await tester.tap(find.byKey(const Key('ecash-mint-check')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Only secure mints'), findsOneWidget);
    expect(h.fetcher.calls, isEmpty);

    await _type(tester, const Key('ecash-mint-url'), 'new-mint.example.com/');
    await tester.tap(find.byKey(const Key('ecash-mint-check')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('ecash-mint-info')), findsOneWidget);
    expect(find.text('New Mint'), findsOneWidget);
    expect(find.text('A mint for tests.'), findsOneWidget);
    expect(find.textContaining('Nutshell/0.16.0'), findsOneWidget);
    expect(find.text('Units: sat'), findsOneWidget);
    expect(find.text('NUT-04 MINT'), findsOneWidget);
    expect(find.text('NUT-05 MELT'), findsOneWidget);
    expect(find.byKey(const Key('ecash-nut-12')), findsOneWidget);
    expect(find.byKey(const Key('ecash-mint-no-restore')), findsOneWidget);

    await tester.tap(find.byKey(const Key('ecash-mint-add')));
    await tester.pumpAndSettle();
    expect(h.service.mintList.contains(_newMint), isTrue);
  });

  testWidgets('a mint without sat is shown but cannot be added', (
    tester,
  ) async {
    _usePhoneSize(tester);
    final h = EcashHarness();
    h.fetcher.infos[_newMint] = satMintInfo(units: ['usd', 'eur']);
    await tester.pumpWidget(
      _app(EcashAddMintScreen(service: h.service, initialUrl: _newMint)),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('ecash-mint-info')), findsOneWidget);
    expect(find.byKey(const Key('ecash-mint-unsupported')), findsOneWidget);
    expect(find.textContaining('does not use sats'), findsOneWidget);
    expect(find.byKey(const Key('ecash-mint-add')), findsNothing);
  });

  testWidgets('mint list: balances, switch active, remove with warning', (
    tester,
  ) async {
    _usePhoneSize(tester);
    final h = EcashHarness(extraMints: [otherMintUrl]);
    await h.service.mintFromLightning(250);
    await tester.pumpWidget(_app(EcashMintsScreen(service: h.service)));
    await tester.pumpAndSettle();

    expect(
      tester
          .widget<Text>(
            find.byKey(const Key('ecash-mint-balance-mint.example.com')),
          )
          .data,
      '250 sats',
    );
    expect(
      find.byKey(const Key('ecash-mint-remove-testnut.cashudevkit.org')),
      findsNothing,
      reason: 'the test mint cannot be removed',
    );

    await tester.tap(
      find.byKey(const Key('ecash-mint-testnut.cashudevkit.org')),
    );
    await tester.pumpAndSettle();
    expect(h.service.mintUrl, testMintUrl);

    // Funded mint: warning dialog; cancel keeps it.
    await tester.tap(
      find.byKey(const Key('ecash-mint-remove-mint.example.com')),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('ecash-remove-mint-dialog')), findsOneWidget);
    expect(find.textContaining('You still have 250 sats'), findsOneWidget);
    expect(find.textContaining('recovery words'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(h.service.mintList.contains(realMintUrl), isTrue);

    await tester.tap(
      find.byKey(const Key('ecash-mint-remove-mint.example.com')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('ecash-remove-mint-confirm')));
    await tester.pumpAndSettle();
    expect(h.service.mintList.contains(realMintUrl), isFalse);

    // Empty mint: removed without a dialog.
    await tester.tap(
      find.byKey(const Key('ecash-mint-remove-other-mint.example.com')),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('ecash-remove-mint-dialog')), findsNothing);
    expect(h.service.mintList.allowList, [testMintUrl]);
  });

  testWidgets('home shows the total over all mints and opens the list', (
    tester,
  ) async {
    _usePhoneSize(tester);
    final h = EcashHarness();
    await h.service.mintFromLightning(300);
    await h.service.setActiveMint(testMintUrl);
    await h.service.mintFromLightning(20);
    await tester.pumpWidget(
      _app(
        const EcashBetaScreen(),
        overrides: [ecashServiceProvider.overrideWith((ref) => h.service)],
      ),
    );
    await tester.pumpAndSettle();
    expect(
      tester.widget<Text>(find.byKey(const Key('ecash-total-balance'))).data,
      'All mints: 320 sats',
    );
    expect(find.textContaining('Beta limit (all mints)'), findsOneWidget);
    await tester.tap(find.byKey(const Key('ecash-mints')));
    await tester.pumpAndSettle();
    expect(find.byType(EcashMintsScreen), findsOneWidget);
  });

  testWidgets('real-mint Add screen shows the custodial risk copy', (
    tester,
  ) async {
    _usePhoneSize(tester);
    final real = EcashHarness();
    await tester.pumpWidget(_app(EcashMintScreen(service: real.service)));
    await tester.pumpAndSettle();
    expect(find.text(ecashMintRiskCopy), findsOneWidget);

    final test = EcashHarness(testMint: true);
    await tester.pumpWidget(_app(EcashMintScreen(service: test.service)));
    await tester.pumpAndSettle();
    expect(find.text(ecashMintRiskCopy), findsNothing);
  });

  testWidgets('receive: unknown mint offers "Add this mint?", then claims', (
    tester,
  ) async {
    _usePhoneSize(tester);
    final ledger = FakeCashuLedger();
    final alice = EcashHarness(ledger: ledger, extraMints: [_newMint]);
    await alice.service.setActiveMint(_newMint);
    await alice.service.mintFromLightning(90);
    final token = await alice.service.createToken(60);

    final bob = EcashHarness(ledger: ledger);
    bob.fetcher.infos[_newMint] = satMintInfo(name: 'New Mint');
    await tester.pumpWidget(_app(EcashReceiveScreen(service: bob.service)));
    await tester.pumpAndSettle();
    await _type(tester, const Key('ecash-token-input'), token);
    await tester.tap(find.byKey(const Key('ecash-receive-confirm')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('ecash-token-unknown-mint')), findsOneWidget);
    expect(find.byKey(const Key('ecash-receive-confirm')), findsNothing);

    await tester.tap(find.byKey(const Key('ecash-add-token-mint')));
    await tester.pumpAndSettle();
    expect(find.byType(EcashAddMintScreen), findsOneWidget);
    expect(find.text(ecashMintRiskCopy), findsOneWidget);
    expect(find.text('New Mint'), findsOneWidget, reason: 'checked at once');
    await tester.tap(find.byKey(const Key('ecash-mint-add')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('ecash-token-unknown-mint')), findsNothing);
    await tester.tap(find.byKey(const Key('ecash-receive-confirm')));
    await tester.pumpAndSettle();
    expect(find.text('Received 60 sats.'), findsOneWidget);
    expect(await bob.walletAt(_newMint).balance(), 60);
  });
}
