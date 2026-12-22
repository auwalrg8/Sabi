import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sabi_wallet/features/cashu/data/fake_cashu_wallet.dart';
import 'package:sabi_wallet/features/cashu/domain/cashu_wallet.dart';
import 'package:sabi_wallet/features/cashu/presentation/screens/ecash_mint_screens.dart';
import 'package:sabi_wallet/features/sako/application/sako_receive_controller.dart';
import 'package:sabi_wallet/features/sako/data/sako_mint_keys.dart';
import 'package:sabi_wallet/features/sako/data/sako_sent_store.dart';
import 'package:sabi_wallet/features/sako/data/sako_spend_check.dart';
import 'package:sabi_wallet/features/sako/domain/sako_dleq.dart';
import 'package:sabi_wallet/features/sako/domain/sako_inbound.dart';
import 'package:sabi_wallet/features/sako/domain/sako_sent_tokens.dart';
import 'package:sabi_wallet/features/sako/presentation/sako_providers.dart';
import 'package:sabi_wallet/features/sako/presentation/sako_receive_screen.dart';
import 'package:sabi_wallet/features/sako/presentation/sako_send_screen.dart';
import 'package:sabi_wallet/features/sako/presentation/sako_sent_screen.dart';
import 'package:sabi_wallet/l10n/app_localizations.dart';
import 'package:sabi_wallet/l10n/app_localizations_en.dart';
import 'package:sako/sako.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../cashu/ecash_test_fakes.dart';
import 'sako_controllers_test.dart' show Phone;
import 'sako_pending_claims_test.dart' show StubEcash;
import 'sako_screens_test.dart' show pump;
import 'sako_test_support.dart';

const _newMint = 'https://new-mint.example.com';
const _keysetId = '00ad268c4d1f5826';
final _pubkey = '02${'ab' * 32}';

/// A NUT-01 `/v1/keys` answer with one sat keyset.
String _keysBody() => jsonEncode({
  'keysets': [
    {
      'id': _keysetId,
      'unit': 'sat',
      'keys': {'1': _pubkey, '2': _pubkey},
    },
  ],
});

// ---------------------------------------------------------------------------
// 1. Mint keys are cached right after a mint is added.
// ---------------------------------------------------------------------------

class _AddMintRig {
  _AddMintRig({required bool enabled, required this.client})
    : container = ProviderContainer(
        overrides: [
          sakoEnabledProvider.overrideWithValue(enabled),
          sakoMintKeysStoreProvider.overrideWithValue(
            InMemorySakoMintKeysStore(),
          ),
          sakoMintKeysRefresherProvider.overrideWith(
            (ref) => SakoMintKeysRefresher(
              ref.watch(sakoMintKeysStoreProvider),
              client: client,
            ),
          ),
        ],
      ) {
    addTearDown(container.dispose);
    h.fetcher.infos[_newMint] = satMintInfo(name: 'New Mint');
  }

  final http.Client client;
  final ProviderContainer container;
  final EcashHarness h = EcashHarness();
  bool? popped;

  SakoMintKeysStore get store => container.read(sakoMintKeysStoreProvider);

  /// Opens the add-mint screen from a launcher (to see its pop result),
  /// checks the mint and taps Add.
  Future<void> addMint(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1170, 2532);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: ScreenUtilInit(
          designSize: const Size(390, 844),
          builder:
              (_, __) => MaterialApp(
                home: Builder(
                  builder:
                      (context) => TextButton(
                        key: const Key('open-add'),
                        onPressed: () async {
                          popped = await Navigator.of(context).push<bool>(
                            MaterialPageRoute(
                              builder:
                                  (_) => EcashAddMintScreen(
                                    service: h.service,
                                    initialUrl: _newMint,
                                  ),
                            ),
                          );
                        },
                        child: const Text('open'),
                      ),
                ),
              ),
        ),
      ),
    );
    await tester.tap(find.byKey(const Key('open-add')));
    await tester.pumpAndSettle();
    expect(find.text('New Mint'), findsOneWidget, reason: 'checked at once');
    await tester.tap(find.byKey(const Key('ecash-mint-add')));
    await tester.pumpAndSettle();
  }

  Future<bool> mintIsListed() async =>
      (await h.service.mintBalances()).any((b) => b.mint.url == _newMint);
}

// ---------------------------------------------------------------------------
// 4. Sent by SMS list.
// ---------------------------------------------------------------------------

class _Spend implements SakoSpendCheck {
  SakoSpendSummary? answer;

  /// When set, checkYs waits for it (to look at the screen while busy).
  Completer<void>? hold;

  @override
  Future<SakoSpendSummary?> check(String token) async => answer;

  @override
  Future<SakoSpendSummary?> checkYs(String mintUrl, List<String> ys) async {
    await hold?.future;
    return answer;
  }
}

Future<void> _pumpSent(WidgetTester tester, SakoSentLedger ledger) async {
  tester.view.physicalSize = const Size(1170, 3000);
  tester.view.devicePixelRatio = 3.0;
  addTearDown(tester.view.reset);
  final container = ProviderContainer(
    overrides: [
      sakoEnabledProvider.overrideWithValue(true),
      sakoSentLedgerProvider.overrideWithValue(ledger),
    ],
  );
  addTearDown(container.dispose);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: ScreenUtilInit(
        designSize: const Size(390, 844),
        builder:
            (_, __) => const MaterialApp(
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: SakoSentScreen(),
            ),
      ),
    ),
  );
}

void main() {
  group('1. mint keys are cached when a mint is added', () {
    testWidgets('flag on: keys are fetched and cached right after adding', (
      tester,
    ) async {
      final asked = <Uri>[];
      final rig = _AddMintRig(
        enabled: true,
        client: MockClient((req) async {
          asked.add(req.url);
          return http.Response(_keysBody(), 200);
        }),
      );
      expect(await rig.store.keysFor(_newMint, _keysetId), isNull);
      await rig.addMint(tester);

      expect(rig.popped, isTrue);
      expect(await rig.mintIsListed(), isTrue);
      expect(asked.map((u) => u.toString()), ['$_newMint/v1/keys']);
      final keys = await rig.store.keysFor(_newMint, _keysetId);
      expect(keys, {1: _pubkey, 2: _pubkey});
      // The schedule knows, so the next app tick does not fetch again.
      expect(
        rig.container.read(sakoMintKeysScheduleProvider).isCached(_newMint),
        isTrue,
      );
    });

    testWidgets('a failing key fetch (offline) does not break adding', (
      tester,
    ) async {
      final rig = _AddMintRig(
        enabled: true,
        client: MockClient((_) async => throw const SocketException('offline')),
      );
      await rig.addMint(tester);
      expect(rig.popped, isTrue);
      expect(find.byKey(const Key('ecash-error')), findsNothing);
      expect(await rig.mintIsListed(), isTrue);
      expect(await rig.store.keysFor(_newMint, _keysetId), isNull);
    });

    testWidgets('a slow key fetch does not hold up adding', (tester) async {
      final answer = Completer<http.Response>();
      final rig = _AddMintRig(
        enabled: true,
        client: MockClient((_) => answer.future),
      );
      await rig.addMint(tester);
      expect(rig.popped, isTrue, reason: 'closed before the keys came');
      expect(await rig.mintIsListed(), isTrue);
      answer.complete(http.Response(_keysBody(), 200));
      await tester.pumpAndSettle();
      expect(await rig.store.keysFor(_newMint, _keysetId), isNotNull);
    });

    testWidgets('flag off: no key fetch at all', (tester) async {
      var calls = 0;
      final rig = _AddMintRig(
        enabled: false,
        client: MockClient((_) async {
          calls++;
          return http.Response(_keysBody(), 200);
        }),
      );
      await rig.addMint(tester);
      expect(rig.popped, isTrue);
      expect(calls, 0);
    });

    test(
      'the schedule retries uncached mints soon, cached ones at 6 h',
      () async {
        var clock = DateTime.utc(2027, 1, 1);
        final ok = <String>{};
        var calls = 0;
        final refresher = SakoMintKeysRefresher(
          InMemorySakoMintKeysStore(),
          client: MockClient((req) async {
            calls++;
            return ok.contains(req.url.host)
                ? http.Response(_keysBody(), 200)
                : http.Response('down', 503);
          }),
        );
        final s = SakoMintKeysSchedule(refresher, now: () => clock);
        const a = 'https://a.example.com';
        const b = 'https://b.example.com';
        ok.add('a.example.com');

        await s.run([a, b]);
        expect(calls, 2);
        expect(s.isCached(a), isTrue);
        expect(s.isCached(b), isFalse);

        clock = clock.add(const Duration(minutes: 1));
        await s.run([a, b]);
        expect(calls, 2, reason: 'nothing due yet');

        ok.add('b.example.com');
        clock = clock.add(const Duration(minutes: 5));
        await s.run([a, b]);
        expect(calls, 3, reason: 'only the uncached mint is retried');
        expect(s.isCached(b), isTrue);

        clock = clock.add(const Duration(hours: 1));
        await s.run([a, b]);
        expect(calls, 3, reason: 'cached mints keep the 6 hour throttle');

        clock = clock.add(const Duration(hours: 6));
        await s.run([a, b]);
        expect(calls, 5);
      },
    );

    test('a trailing slash does not split the key cache', () async {
      expect(
        sakoMintKey('https://Mint.Example.com//'),
        'https://mint.example.com',
      );
      final store = InMemorySakoMintKeysStore();
      await store.saveKeys('$_newMint/', _keysetId, {1: _pubkey});
      expect(await store.keysFor(_newMint, _keysetId), {1: _pubkey});
    });
  });

  group('2 and 3. receive: dismiss, queue, cleared card', () {
    Future<(Phone, String, String)> bobAndTwoFrames() async {
      final ledger = FakeCashuLedger();
      final alice = Phone(EcashHarness(ledger: ledger));
      final bob = Phone(EcashHarness(ledger: ledger));
      await alice.h.service.mintFromLightning(1000);
      Future<String> frame(int sats) async =>
          SakoEncoder()
              .encodeToken(
                FakeCashuWallet.toSakoShape(
                  await alice.h.service.createToken(sats),
                ),
              )
              .frames
              .single;
      return (bob, await frame(300), await frame(200));
    }

    setUp(() => SharedPreferences.setMockInitialValues({}));

    Future<void> paste(WidgetTester tester, Phone p, String text) async {
      p.clipboard.text = text;
      await tester.tap(find.byKey(const Key('sako-paste')));
      await tester.pumpAndSettle();
    }

    Finder inCandidate(String text) => find.descendant(
      of: find.byKey(const Key('sako-candidate')),
      matching: find.textContaining(text),
    );

    testWidgets('a successful claim clears the old card; Dismiss closes it', (
      tester,
    ) async {
      final (bob, a, _) = await bobAndTwoFrames();
      await pump(tester, bob, const SakoReceiveScreen());
      await paste(tester, bob, a);
      expect(find.byKey(const Key('sako-dismiss')), findsOneWidget);
      await tester.tap(find.byKey(const Key('sako-claim')));
      await tester.pumpAndSettle();

      expect(bob.receiveState.status, SakoClaimStatus.claimed);
      expect(bob.receiveState.candidate, isNull);
      expect(find.byKey(const Key('sako-claimed')), findsOneWidget);
      expect(find.byKey(const Key('sako-candidate')), findsNothing);
      expect(find.byKey(const Key('sako-claim')), findsNothing);

      await tester.tap(find.byKey(const Key('sako-dismiss-claimed')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('sako-claimed')), findsNothing);
      expect(bob.receiveState.status, SakoClaimStatus.none);
    });

    testWidgets(
      'an already-claimed card can be dismissed; the queued paste shows',
      (tester) async {
        final (bob, a, b) = await bobAndTwoFrames();
        await pump(tester, bob, const SakoReceiveScreen());
        await paste(tester, bob, a);
        await tester.tap(find.byKey(const Key('sako-claim')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('sako-dismiss-claimed')));
        await tester.pumpAndSettle();

        // The same text again: the card looks claimable until the mint says
        // no. (The fake wallet's tokens carry no V4 proofs, so the "claimed
        // before" marker is covered by sako_double_spend_test instead.)
        await paste(tester, bob, a);
        expect(inCandidate('300 sats'), findsOneWidget);

        // A new text while that card is open waits behind it, visibly.
        await paste(tester, bob, b);
        expect(inCandidate('300 sats'), findsOneWidget);
        expect(find.byKey(const Key('sako-queued')), findsOneWidget);
        expect(find.text('1 more ecash text is waiting.'), findsOneWidget);

        await tester.tap(find.byKey(const Key('sako-dismiss')));
        await tester.pumpAndSettle();
        expect(inCandidate('200 sats'), findsOneWidget);
        expect(find.byKey(const Key('sako-queued')), findsNothing);

        await tester.tap(find.byKey(const Key('sako-claim')));
        await tester.pumpAndSettle();
        expect(await bob.h.service.balance(), 500);
      },
    );

    testWidgets('a claim that fails for good: message kept, card dismissable', (
      tester,
    ) async {
      final (bob, a, b) = await bobAndTwoFrames();
      await pump(tester, bob, const SakoReceiveScreen());
      await paste(tester, bob, a);
      await tester.tap(find.byKey(const Key('sako-claim')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('sako-dismiss-claimed')));
      await tester.pumpAndSettle();
      await paste(tester, bob, a);
      await tester.tap(find.byKey(const Key('sako-claim')));
      await tester.pumpAndSettle();

      expect(bob.receiveState.status, SakoClaimStatus.failed);
      expect(bob.receiveState.candidate, isNull);
      expect(find.byKey(const Key('sako-candidate')), findsNothing);
      expect(find.byKey(const Key('sako-claim')), findsNothing);
      expect(find.byKey(const Key('sako-failed')), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const Key('sako-failed')),
          matching: find.textContaining('already claimed'),
        ),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const Key('sako-dismiss-failed')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('sako-failed')), findsNothing);
      expect(find.textContaining('already claimed'), findsNothing);

      // A new text right after a finished card is shown, not queued.
      await paste(tester, bob, b);
      expect(inCandidate('200 sats'), findsOneWidget);
      expect(find.byKey(const Key('sako-queued')), findsNothing);
    });

    testWidgets('a new text replaces the claimed card instead of queueing', (
      tester,
    ) async {
      final (bob, a, b) = await bobAndTwoFrames();
      await pump(tester, bob, const SakoReceiveScreen());
      await paste(tester, bob, a);
      await tester.tap(find.byKey(const Key('sako-claim')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('sako-claimed')), findsOneWidget);

      await paste(tester, bob, b);
      expect(find.byKey(const Key('sako-claimed')), findsNothing);
      expect(inCandidate('200 sats'), findsOneWidget);
      expect(bob.receiveState.queued, 0);
    });

    test(
      'controller: the candidate is cleared after a successful claim',
      () async {
        final (bob, a, _) = await bobAndTwoFrames();
        await bob.receive.receive(a, SakoInboundSource.clipboard);
        await bob.receive.checkWithMint(); // leaves spend-check text behind
        expect(bob.receiveState.candidate, isNotNull);
        await bob.receive.claim();
        expect(bob.receiveState.status, SakoClaimStatus.claimed);
        expect(bob.receiveState.claimedSats, 300);
        expect(bob.receiveState.candidate, isNull);
      },
    );
  });

  group('4. sent list: take it back, or too late', () {
    final token = syntheticToken('testmint_shaped_10sat');
    final view = parseCashuToken(token)!;

    late _Spend spend;
    late SakoSentLedger ledger;
    late StubEcash svc;

    setUp(() {
      spend = _Spend();
      svc = StubEcash();
      ledger = SakoSentLedger(
        store: InMemorySakoSentStore(),
        ecashService: () async => svc,
        spendCheck: spend,
      );
    });

    for (final (label, answer, text) in [
      ('unspent', SakoSpendState.unspent, 'Not claimed yet'),
      ('pending', SakoSpendState.pending, 'spending it right now'),
      ('unknown (offline)', null, 'Could not check'),
    ]) {
      testWidgets('$label after the auto-check: Take it back is shown', (
        tester,
      ) async {
        spend.answer =
            answer == null
                ? null
                : SakoSpendSummary(List.filled(view.proofs.length, answer));
        await ledger.record(token);
        final id = (await ledger.list()).single.id;
        await _pumpSent(tester, ledger);
        await tester.pumpAndSettle();
        expect(find.textContaining(text), findsOneWidget);
        expect(find.byKey(Key('sako-reclaim-$id')), findsOneWidget);
        expect(find.text('Take it back'), findsOneWidget);
        expect(find.byKey(Key('sako-sent-too-late-$id')), findsNothing);
      });
    }

    testWidgets('while the auto-check runs the button stays visible', (
      tester,
    ) async {
      spend.hold = Completer<void>();
      await ledger.record(token);
      final id = (await ledger.list()).single.id;
      await _pumpSent(tester, ledger);
      await tester.pump(); // load done, check still waiting on the mint
      await tester.pump();
      expect(find.byKey(Key('sako-reclaim-$id')), findsOneWidget);
      expect(find.text('Not checked yet'), findsOneWidget);
      spend.hold!.complete();
      await tester.pumpAndSettle();
      expect(find.byKey(Key('sako-reclaim-$id')), findsOneWidget);
    });

    testWidgets('claimed online: no button, a clear too-late note', (
      tester,
    ) async {
      spend.answer = SakoSpendSummary(
        List.filled(view.proofs.length, SakoSpendState.spent),
      );
      await ledger.record(token);
      final id = (await ledger.list()).single.id;
      await _pumpSent(tester, ledger);
      await tester.pumpAndSettle();
      expect(
        find.text('Claimed by someone. The mint says it is spent.'),
        findsOneWidget,
      );
      expect(find.byKey(Key('sako-sent-too-late-$id')), findsOneWidget);
      expect(find.text('Too late to take it back.'), findsOneWidget);
      expect(find.byKey(Key('sako-reclaim-$id')), findsNothing);
      expect(svc.redeemCalls, 0, reason: 'spent tokens are never redeemed');
    });

    testWidgets('losing the race online also leaves the too-late note', (
      tester,
    ) async {
      spend.answer = SakoSpendSummary(
        List.filled(view.proofs.length, SakoSpendState.unspent),
      );
      await ledger.record(token);
      final id = (await ledger.list()).single.id;
      await _pumpSent(tester, ledger);
      await tester.pumpAndSettle();
      svc.redeemError = const CashuException(
        CashuErrorCode.tokenAlreadySpent,
        'spent',
      );
      await tester.tap(find.byKey(Key('sako-reclaim-$id')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('sako-reclaim-yes')));
      await tester.pumpAndSettle();
      expect(find.text('Too late: it was already claimed.'), findsOneWidget);
      expect(find.byKey(Key('sako-sent-too-late-$id')), findsOneWidget);
      expect(find.byKey(Key('sako-reclaim-$id')), findsNothing);
    });
  });

  group('5. send: texts vs SMS parts', () {
    // A real-sized (synthetic) token: the fake wallet's tokens fit in one
    // SMS, which would not show the difference between texts and parts.
    Future<Phone> prepare(WidgetTester tester, {required bool parts}) async {
      final phone = Phone(EcashHarness());
      phone.send.prepare(
        syntheticToken(
          parts ? 'testmint_shaped_1sat' : 'testmint_shaped_100sat',
        ),
        mode: parts ? SakoMode.parts : SakoMode.single,
      );
      await pump(tester, phone, const SakoSendScreen());
      return phone;
    }

    String segmentsText(WidgetTester tester) =>
        tester.widget<Text>(find.byKey(const Key('sako-segments'))).data!;

    testWidgets('one long text: says 1 text sent as N SMS parts', (
      tester,
    ) async {
      final phone = await prepare(tester, parts: false);
      final s = phone.sendState;
      expect(s.flow!.total, 1);
      expect(s.segmentCount, greaterThan(1), reason: 'a token is long');
      expect(
        segmentsText(tester),
        'This is 1 long text. Your phone sends it as ${s.segmentCount} '
        'SMS parts.',
      );
      expect(segmentsText(tester), isNot(contains('text messages')));
    });

    testWidgets('short parts: says how many texts and SMS parts in total', (
      tester,
    ) async {
      final phone = await prepare(tester, parts: true);
      final s = phone.sendState;
      expect(s.flow!.total, greaterThan(1));
      expect(
        segmentsText(tester),
        'This is ${s.flow!.total} separate texts, ${s.segmentCount} SMS '
        'parts in total.',
      );
    });

    test('copy for a single short text and the mode labels', () {
      final l = AppLocalizationsEn();
      expect(l.sakoSegmentsOneText(1), 'This is 1 text message.');
      expect(
        l.sakoSegmentsOneText(3),
        'This is 1 long text. Your phone sends it as 3 SMS parts.',
      );
      expect(
        l.sakoSegmentsParts(4, 4),
        'This is 4 separate texts, 4 SMS parts in total.',
      );
      expect(l.sakoModeSingle, 'One text');
      expect(l.sakoModeParts, 'Short parts');
    });
  });
}
