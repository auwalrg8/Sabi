import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sabi_wallet/features/cashu/data/ecash_seed_store.dart';
import 'package:sabi_wallet/features/cashu/data/fake_cashu_wallet.dart';
import 'package:sabi_wallet/features/cashu/domain/ecash_mints.dart';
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

  testWidgets('mint picker: built-in mints, Default pill, balance, status', (
    tester,
  ) async {
    _usePhoneSize(tester);
    final h = EcashHarness();
    h.fetcher.infos[realMintUrl] = satMintInfo(name: 'Example mint');
    await h.service.mintFromLightning(250);
    await tester.pumpWidget(
      _app(
        Scaffold(
          body: SingleChildScrollView(
            child: EcashMintPicker(service: h.service),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('ecash-mint-picker')), findsOneWidget);
    for (final host in [
      'mint.minibits.cash/Bitcoin',
      'kashu.me',
      'mint.cashu.chat',
      'mint.example.com',
    ]) {
      expect(find.byKey(Key('ecash-mint-$host')), findsOneWidget, reason: host);
    }
    expect(find.text('Minibits'), findsOneWidget);
    expect(find.text('Kashu'), findsOneWidget);
    expect(find.text('cashu.chat'), findsOneWidget);
    expect(
      tester
          .widget<Text>(
            find.byKey(const Key('ecash-mint-balance-mint.example.com')),
          )
          .data,
      '250 sats',
    );
    // The harness makes the example mint the default.
    expect(
      find.byKey(const Key('ecash-mint-default-mint.example.com')),
      findsOneWidget,
    );
    expect(find.text('DEFAULT'), findsOneWidget);
    // Answered /v1/info: online. The built-ins are unknown to the fake
    // fetcher: offline.
    expect(
      find.descendant(
        of: find.byKey(const Key('ecash-mint-status-mint.example.com')),
        matching: find.text('Online'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(const Key('ecash-mint-status-kashu.me')),
        matching: find.text('Offline'),
      ),
      findsOneWidget,
    );
    expect(find.text('Add mint by URL'), findsOneWidget);

    await tester.tap(find.byKey(const Key('ecash-mint-kashu.me')));
    await tester.pumpAndSettle();
    expect(find.byType(EcashMintDetailScreen), findsOneWidget);
  });

  testWidgets('mint detail: about, methods, set as default, remove', (
    tester,
  ) async {
    _usePhoneSize(tester);
    final h = EcashHarness();
    h.fetcher.infos[EcashMintList.minibitsUrl] = {
      ...satMintInfo(name: 'Minibits mint'),
      'description': 'Minibits is an active research project in BETA.',
      'description_long': 'Do not use with large amounts of ecash.',
      'tos_url': 'https://minibits.cash/terms',
      'contact': [
        {'method': 'email', 'info': 'support@minibits.cash'},
      ],
    };
    await tester.pumpWidget(
      _app(
        EcashMintDetailScreen(
          service: h.service,
          url: EcashMintList.minibitsUrl,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Minibits'), findsOneWidget);
    expect(
      tester.widget<Text>(find.byKey(const Key('ecash-mint-detail-url'))).data,
      EcashMintList.minibitsUrl,
    );
    expect(find.textContaining('research project in BETA'), findsOneWidget);
    expect(
      find.textContaining('Do not use with large amounts'),
      findsOneWidget,
    );
    expect(find.text('LIGHTNING (BOLT11)'), findsOneWidget);
    expect(find.byKey(const Key('ecash-nut-9')), findsOneWidget);
    expect(find.text('support@minibits.cash'), findsOneWidget);
    expect(find.byKey(const Key('ecash-mint-terms')), findsOneWidget);
    expect(find.byTooltip('Copy mint address'), findsOneWidget);
    expect(find.byKey(const Key('ecash-mint-detail-default')), findsNothing);

    await tester.scrollUntilVisible(
      find.byKey(const Key('ecash-mint-set-default')),
      200,
    );
    await tester.tap(find.byKey(const Key('ecash-mint-set-default')));
    await tester.pumpAndSettle();
    expect(h.service.mintUrl, EcashMintList.minibitsUrl);
    expect(
      find.byKey(const Key('ecash-mint-detail-default'), skipOffstage: false),
      findsOneWidget,
    );
    // The default mint can't be removed.
    expect(find.byKey(const Key('ecash-mint-remove')), findsNothing);
    expect(find.byKey(const Key('ecash-mint-is-default')), findsOneWidget);
  });

  testWidgets('remove is blocked while the mint holds ecash', (tester) async {
    _usePhoneSize(tester);
    final h = EcashHarness(extraMints: [otherMintUrl]);
    await h.service.mintFromLightning(250); // at the example (default) mint
    await h.service.setActiveMint(otherMintUrl);
    await tester.pumpWidget(
      _app(EcashMintDetailScreen(service: h.service, url: realMintUrl)),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('ecash-mint-remove')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('ecash-remove-blocked')), findsOneWidget);
    expect(find.textContaining('You still have 250 sats'), findsOneWidget);
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(h.service.mintList.contains(realMintUrl), isTrue);
  });

  testWidgets('remove an empty mint after confirming in a sheet', (
    tester,
  ) async {
    _usePhoneSize(tester);
    final h = EcashHarness();
    await tester.pumpWidget(
      _app(
        Builder(
          builder:
              (context) => Scaffold(
                body: TextButton(
                  onPressed:
                      () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder:
                              (_) => EcashMintDetailScreen(
                                service: h.service,
                                url: EcashMintList.kashuUrl,
                              ),
                        ),
                      ),
                  child: const Text('open'),
                ),
              ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('ecash-mint-remove')));
    await tester.pumpAndSettle();
    expect(find.text('Remove Kashu?'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('confirm_sheet_confirm')));
    await tester.pumpAndSettle();
    expect(h.service.mintList.contains(EcashMintList.kashuUrl), isFalse);
    expect(h.service.mintList.removedBuiltIns, {'https://kashu.me'});
    expect(find.byType(EcashMintDetailScreen), findsNothing);
  });

  testWidgets('home shows the total over all mints and opens the picker', (
    tester,
  ) async {
    _usePhoneSize(tester);
    final h = EcashHarness(extraMints: [otherMintUrl]);
    await h.service.mintFromLightning(300);
    await h.service.setActiveMint(otherMintUrl);
    await h.service.mintFromLightning(20);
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
    expect(
      tester.widget<Text>(find.byKey(const Key('ecash-total-balance'))).data,
      'All mints: 320 sats',
    );
    expect(find.textContaining('Beta limit (all mints)'), findsOneWidget);
    await tester.tap(find.byKey(const Key('ecash-mints')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('ecash-mint-picker')), findsOneWidget);
  });

  testWidgets('home shows ecash still being settled, then clears it', (
    tester,
  ) async {
    _usePhoneSize(tester);
    final h = EcashHarness();
    // An interrupted send left 25 sats reserved and the mint is unreachable.
    h.wallet
      ..reservedSats = 25
      ..failRecover = true;
    Widget app() => _app(
      const EcashBetaScreen(),
      overrides: [
        ecashServiceProvider.overrideWith((ref) => h.service),
        ecashIntroStoreProvider.overrideWithValue(
          InMemoryEcashIntroStore(value: true),
        ),
      ],
    );
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('ecash-unsettled')), findsOneWidget);
    expect(h.wallet.recoverCalls, greaterThanOrEqualTo(1));

    // The mint is back: opening the screen again settles it.
    h.wallet.failRecover = false;
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('ecash-unsettled')), findsNothing);
  });

  testWidgets('first open shows the "keep small amounts" note once', (
    tester,
  ) async {
    _usePhoneSize(tester);
    final h = EcashHarness();
    final intro = InMemoryEcashIntroStore();
    Widget app() => _app(
      const EcashBetaScreen(),
      overrides: [
        ecashServiceProvider.overrideWith((ref) => h.service),
        ecashIntroStoreProvider.overrideWithValue(intro),
      ],
    );
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('ecash-intro')), findsOneWidget);
    expect(find.text(ecashIntroCopy), findsOneWidget);
    await tester.tap(find.byKey(const Key('ecash-intro-ok')));
    await tester.pumpAndSettle();
    expect(intro.value, isTrue);

    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('ecash-intro')), findsNothing);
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
