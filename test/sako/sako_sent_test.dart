import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sabi_wallet/features/cashu/domain/cashu_wallet.dart';
import 'package:sabi_wallet/features/sako/application/sako_sent_controller.dart';
import 'package:sabi_wallet/features/sako/data/sako_sent_store.dart';
import 'package:sabi_wallet/features/sako/data/sako_spend_check.dart';
import 'package:sabi_wallet/features/sako/domain/sako_sent_tokens.dart';
import 'package:sabi_wallet/features/sako/presentation/sako_providers.dart';
import 'package:sabi_wallet/features/sako/presentation/sako_sent_screen.dart';
import 'package:sabi_wallet/l10n/app_localizations.dart';
import 'package:sako/sako.dart';

import 'sako_pending_claims_test.dart' show StubEcash;
import 'sako_test_support.dart';

class _Spend implements SakoSpendCheck {
  SakoSpendSummary? answer = const SakoSpendSummary([SakoSpendState.unspent]);
  int calls = 0;

  @override
  Future<SakoSpendSummary?> check(String token) async => answer;

  @override
  Future<SakoSpendSummary?> checkYs(String mintUrl, List<String> ys) async {
    calls++;
    return answer;
  }
}

void main() {
  final token = syntheticToken('testmint_shaped_10sat');
  final view = parseCashuToken(token)!;
  final worth = view.proofs.fold<int>(0, (a, p) => a + p.amount);

  late InMemorySakoSentStore store;
  late StubEcash svc;
  late _Spend spend;
  late DateTime clock;
  late SakoSentLedger ledger;

  SakoSentLedger make({int maxRecords = 50}) => SakoSentLedger(
    store: store,
    ecashService: () async => svc,
    spendCheck: spend,
    now: () => clock,
    maxRecords: maxRecords,
  );

  setUp(() {
    store = InMemorySakoSentStore();
    svc = StubEcash();
    spend = _Spend();
    clock = DateTime.utc(2027, 1, 5, 12);
    ledger = make();
  });

  group('SakoSentLedger', () {
    test('records once, reads amount and mint, lists no token text', () async {
      final a = await ledger.record(token);
      final b = await ledger.record(' $token ');
      expect(a!.id, b!.id);
      expect(a.amountSats, worth);
      expect(a.mintUrl, view.mint);
      expect(a.status, SakoSentStatus.sent);
      expect(a.lastState, isNull);
      expect(await ledger.list(), hasLength(1));
      expect(a.toString(), isNot(contains(token.substring(6, 30))));
    });

    test('an unreadable text is not recorded', () async {
      expect(await ledger.record('not a token'), isNull);
      expect(store.value, isNull);
    });

    test('only Ys (not secrets) are stored besides the token itself', () async {
      await ledger.record(token);
      final j = jsonDecode(store.value!) as List;
      final ys = (j.single['ys'] as List).cast<String>();
      expect(ys, view.proofs.map((p) => SakoDleqVerifierYs.of(p.secret)));
      for (final y in ys) {
        for (final p in view.proofs) {
          expect(y, isNot(contains(p.secret)));
        }
      }
    });

    test('refresh: unspent stays sent, unreachable stays unknown', () async {
      await ledger.record(token);
      var v = (await ledger.refresh()).single;
      expect(v.status, SakoSentStatus.sent);
      expect(v.lastState, SakoSpendState.unspent);
      expect(v.canReclaim, isTrue);

      spend.answer = null; // offline
      v = (await ledger.refresh()).single;
      expect(v.status, SakoSentStatus.sent);
      expect(v.lastState, SakoSpendState.unknown, reason: 'never "unspent"');
      expect(v.canReclaim, isTrue);
    });

    test(
      'refresh: spent becomes claimed and the token text is dropped',
      () async {
        await ledger.record(token);
        spend.answer = SakoSpendSummary(
          List.filled(view.proofs.length, SakoSpendState.spent),
        );
        final v = (await ledger.refresh()).single;
        expect(v.status, SakoSentStatus.claimed);
        expect(v.canReclaim, isFalse);
        expect(jsonDecode(store.value!).single['token'], isNull);
      },
    );

    test('reclaim before anyone claims: it comes back', () async {
      await ledger.record(token);
      final r = await ledger.reclaim((await ledger.list()).single.id);
      expect(r.outcome, SakoReclaimOutcome.reclaimed);
      expect(r.sats, 20); // what StubEcash.redeemToken returns
      expect(svc.redeemed, 1);
      final v = (await ledger.list()).single;
      expect(v.status, SakoSentStatus.reclaimed);
      expect(v.reclaimedSats, 20);
      expect(jsonDecode(store.value!).single['token'], isNull);
      // Nothing more to take back.
      final again = await ledger.reclaim(v.id);
      expect(again.outcome, SakoReclaimOutcome.notApplicable);
      expect(svc.redeemCalls, 1);
    });

    test(
      'reclaim after the mint says spent: too late, no redeem call',
      () async {
        await ledger.record(token);
        spend.answer = SakoSpendSummary(
          List.filled(view.proofs.length, SakoSpendState.spent),
        );
        final r = await ledger.reclaim((await ledger.list()).single.id);
        expect(r.outcome, SakoReclaimOutcome.alreadyClaimed);
        expect(svc.redeemCalls, 0);
        expect((await ledger.list()).single.status, SakoSentStatus.claimed);
      },
    );

    test('reclaim loses the race at the mint: too late', () async {
      await ledger.record(token);
      svc.redeemError = const CashuException(
        CashuErrorCode.tokenAlreadySpent,
        'spent',
      );
      final r = await ledger.reclaim((await ledger.list()).single.id);
      expect(r.outcome, SakoReclaimOutcome.alreadyClaimed);
      expect((await ledger.list()).single.status, SakoSentStatus.claimed);
    });

    test('reclaim offline keeps the token and can be retried', () async {
      await ledger.record(token);
      spend.answer = null;
      svc.redeemError = const CashuException(CashuErrorCode.network, 'down');
      final id = (await ledger.list()).single.id;
      final r = await ledger.reclaim(id);
      expect(r.outcome, SakoReclaimOutcome.failed);
      expect(r.message, isNotEmpty);
      expect((await ledger.list()).single.status, SakoSentStatus.sent);
      expect(jsonDecode(store.value!).single['token'], isNotNull);

      svc.redeemError = null;
      expect((await ledger.reclaim(id)).outcome, SakoReclaimOutcome.reclaimed);
    });

    test('an unknown id is not applicable', () async {
      expect(
        (await ledger.reclaim('nope')).outcome,
        SakoReclaimOutcome.notApplicable,
      );
    });

    test('finished records are dropped first when over the cap', () async {
      ledger = make(maxRecords: 2);
      final a = syntheticToken('testmint_shaped_1sat');
      final b = syntheticToken('testmint_shaped_10sat');
      final c = syntheticToken('testmint_shaped_100sat');
      await ledger.record(a);
      clock = clock.add(const Duration(minutes: 1));
      await ledger.record(b);
      await ledger.reclaim(SakoSentLedger.idOf(a)); // a is finished
      clock = clock.add(const Duration(minutes: 1));
      await ledger.record(c);
      final ids = (await ledger.list()).map((v) => v.id).toSet();
      expect(ids, {SakoSentLedger.idOf(b), SakoSentLedger.idOf(c)});
    });

    test('remove deletes the record and the token text', () async {
      await ledger.record(token);
      await ledger.remove((await ledger.list()).single.id);
      expect(await ledger.list(), isEmpty);
      expect(store.value, isNull);
    });

    test('a corrupt store reads as empty', () async {
      store.value = 'not json';
      expect(await ledger.list(), isEmpty);
    });
  });

  group('Sent by SMS screen', () {
    Future<ProviderContainer> pump(WidgetTester tester) async {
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
                  localizationsDelegates:
                      AppLocalizations.localizationsDelegates,
                  supportedLocales: AppLocalizations.supportedLocales,
                  home: SakoSentScreen(),
                ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      return container;
    }

    testWidgets('empty list and the race note are on screen', (tester) async {
      await pump(tester);
      expect(find.byKey(const Key('sako-sent-empty')), findsOneWidget);
      expect(
        find.textContaining('whoever redeems the ecash first'),
        findsOneWidget,
      );
    });

    testWidgets('unclaimed shows Take it back; confirm; it comes back', (
      tester,
    ) async {
      await ledger.record(token);
      final container = await pump(tester);
      final id = (await ledger.list()).single.id;
      expect(
        find.text('Not claimed yet. You can still take it back.'),
        findsOneWidget,
      );
      await tester.tap(find.byKey(Key('sako-reclaim-$id')));
      await tester.pumpAndSettle();
      expect(find.text('Take this ecash back?'), findsOneWidget);
      await tester.tap(find.byKey(const Key('sako-reclaim-yes')));
      await tester.pumpAndSettle();
      expect(svc.redeemed, 1);
      expect(find.textContaining('Taken back'), findsWidgets);
      expect(find.byKey(Key('sako-reclaim-$id')), findsNothing);
      expect(
        container.read(sakoSentControllerProvider).items.single.status,
        SakoSentStatus.reclaimed,
      );
    });

    testWidgets('claimed shows what the mint says and no reclaim button', (
      tester,
    ) async {
      await ledger.record(token);
      spend.answer = SakoSpendSummary(
        List.filled(view.proofs.length, SakoSpendState.spent),
      );
      await pump(tester);
      expect(
        find.text('Claimed by someone. The mint says it is spent.'),
        findsOneWidget,
      );
      expect(find.textContaining('Take it back'), findsNothing);
    });

    testWidgets('losing the race says too late', (tester) async {
      await ledger.record(token);
      final id = (await ledger.list()).single.id;
      await pump(tester);
      svc.redeemError = const CashuException(
        CashuErrorCode.tokenAlreadySpent,
        'spent',
      );
      await tester.tap(find.byKey(Key('sako-reclaim-$id')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('sako-reclaim-yes')));
      await tester.pumpAndSettle();
      expect(find.text('Too late: it was already claimed.'), findsOneWidget);
    });
  });

  test('the controller does nothing with the flag off', () async {
    await ledger.record(token);
    final c = SakoSentController(enabled: false, ledger: ledger);
    await c.load();
    await c.check();
    expect(c.state.items, isEmpty);
    expect(await c.reclaim((await ledger.list()).single.id), isNull);
    expect(svc.redeemCalls, 0);
  });
}

/// Same Y as the app uses, so the test does not copy the algorithm.
abstract final class SakoDleqVerifierYs {
  static String of(String secret) => HttpSakoSpendCheck.yOf(secret);
}
