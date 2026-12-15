import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sabi_wallet/core/services/sensitive_clipboard.dart';
import 'package:sabi_wallet/features/cashu/domain/cashu_wallet.dart';
import 'package:sabi_wallet/features/sako/application/sako_receive_controller.dart';
import 'package:sabi_wallet/features/sako/data/sako_spend_check.dart';
import 'package:sabi_wallet/features/sako/data/sako_transfer_store.dart';
import 'package:sabi_wallet/features/sako/domain/sako_inbound.dart';
import 'package:sabi_wallet/features/sako/domain/sako_seen_tokens.dart';
import 'package:sabi_wallet/features/sako/presentation/sako_providers.dart';
import 'package:sabi_wallet/features/sako/presentation/sako_receive_screen.dart';
import 'package:sabi_wallet/l10n/app_localizations.dart';
import 'package:sako/sako.dart';

import 'sako_pending_claims_test.dart' show StubEcash;
import 'sako_test_support.dart';

class _NoClipboard implements ClipboardPort {
  @override
  Future<void> setSensitive(String t) async {}
  @override
  Future<String?> getText() async => null;
  @override
  Future<void> clear() async {}
}

class _Spend implements SakoSpendCheck {
  SakoSpendSummary? answer;
  @override
  Future<SakoSpendSummary?> check(String token) async => answer;
  @override
  Future<SakoSpendSummary?> checkYs(String mintUrl, List<String> ys) async =>
      answer;
}

String _textOf(String name) =>
    'sako://claim#${SakoEncoder().encodeToken(syntheticToken(name)).frames.single}';

void main() {
  late StubEcash svc;
  late _Spend spend;
  final a = _textOf('testmint_shaped_1sat');
  final b = _textOf('testmint_shaped_10sat');

  SakoReceiveController make() => SakoReceiveController(
    router: SakoInboundRouter(
      store: InMemorySakoTransferStore(),
      enabled: true,
    ),
    clipboard: _NoClipboard(),
    ecashService: () async => svc,
    seen: SakoSeenTokens(InMemorySakoSeenStore()),
    spendCheck: spend,
  );

  setUp(() {
    svc = StubEcash();
    spend = _Spend();
  });

  group('bug 3: no stale card after a claim', () {
    test(
      'a claim clears the card, even one that said "could not ask"',
      () async {
        final c = make();
        await c.receive(a, SakoInboundSource.link);
        await c.checkWithMint(); // offline: answer is null
        expect(c.state.candidate!.spendCheckFailed, isTrue);
        await c.claim();
        expect(c.state.status, SakoClaimStatus.claimed);
        expect(c.state.claimedSats, 20);
        expect(c.state.candidate, isNull);
      },
    );

    test('an already-spent claim drops the card and says why', () async {
      final c = make();
      await c.receive(a, SakoInboundSource.link);
      svc.redeemError = const CashuException(
        CashuErrorCode.tokenAlreadySpent,
        'spent',
      );
      await c.claim();
      expect(c.state.status, SakoClaimStatus.failed);
      expect(c.state.candidate, isNull);
      expect(c.state.message, isNotNull);
    });

    test('an offline claim keeps the card so the user can retry', () async {
      final c = make();
      await c.receive(a, SakoInboundSource.link);
      svc.redeemError = const CashuException(CashuErrorCode.network, 'down');
      await c.claim();
      expect(c.state.candidate, isNotNull);
      svc.redeemError = null;
      await c.claim();
      expect(c.state.status, SakoClaimStatus.claimed);
      expect(c.state.candidate, isNull);
    });
  });

  group('bug 2: dismiss and a visible queue', () {
    test(
      'dismiss clears a stuck card and the next paste shows at once',
      () async {
        final c = make();
        await c.receive(a, SakoInboundSource.link);
        await c.claim(); // claimed once
        await c.receive(a, SakoInboundSource.clipboard); // replay
        expect(c.state.candidate!.replay, SakoReplayState.claimedBefore);
        await c.dismiss();
        expect(c.state.candidate, isNull);
        expect(c.state.status, SakoClaimStatus.none);
        await c.receive(b, SakoInboundSource.clipboard);
        expect(c.state.candidate, isNotNull);
        expect(c.state.queued, 0);
      },
    );

    test('a second different paste is queued and counted', () async {
      final c = make();
      await c.receive(a, SakoInboundSource.link);
      await c.receive(b, SakoInboundSource.clipboard);
      expect(c.state.queued, 1);
      await c.dismiss();
      expect(c.state.candidate, isNotNull, reason: 'the queued one is shown');
      expect(c.state.queued, 0);
    });

    test('the same text pasted twice does not queue behind itself', () async {
      final c = make();
      await c.receive(a, SakoInboundSource.link);
      await c.receive(a, SakoInboundSource.clipboard);
      expect(c.state.queued, 0);
      expect(c.state.message, contains('already on screen'));
    });

    test('dismiss while a claim runs does nothing', () async {
      final c = make();
      await c.receive(a, SakoInboundSource.link);
      final claim = c.claim();
      await c.dismiss();
      await claim;
      expect(c.state.status, SakoClaimStatus.claimed);
    });
  });

  group('receive screen', () {
    Future<ProviderContainer> pumpScreen(
      WidgetTester tester,
      SakoReceiveController ctl,
    ) async {
      tester.view.physicalSize = const Size(1170, 4200);
      tester.view.devicePixelRatio = 3.0;
      addTearDown(tester.view.reset);
      final container = ProviderContainer(
        overrides: [
          sakoEnabledProvider.overrideWithValue(true),
          sakoReceiveControllerProvider.overrideWith((ref) => ctl),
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
                  home: SakoReceiveScreen(),
                ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      return container;
    }

    testWidgets('Dismiss clears the card; queued ones show a count', (
      tester,
    ) async {
      final ctl = make();
      await pumpScreen(tester, ctl);
      await ctl.receive(a, SakoInboundSource.link);
      await ctl.receive(b, SakoInboundSource.clipboard);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('sako-candidate')), findsOneWidget);
      expect(find.byKey(const Key('sako-queued-note')), findsOneWidget);
      expect(find.textContaining('1 more ecash text'), findsOneWidget);

      await tester.ensureVisible(find.byKey(const Key('sako-dismiss')));
      await tester.tap(find.byKey(const Key('sako-dismiss')));
      await tester.pumpAndSettle();
      // The queued one is now the current card, and nothing is left behind.
      expect(find.byKey(const Key('sako-candidate')), findsOneWidget);
      expect(find.byKey(const Key('sako-queued-note')), findsNothing);

      await tester.ensureVisible(find.byKey(const Key('sako-dismiss')));
      await tester.tap(find.byKey(const Key('sako-dismiss')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('sako-candidate')), findsNothing);
    });

    testWidgets('after a failed claim, Show next offers what is waiting', (
      tester,
    ) async {
      final ctl = make();
      await pumpScreen(tester, ctl);
      await ctl.receive(a, SakoInboundSource.link);
      await ctl.receive(b, SakoInboundSource.clipboard);
      svc.redeemError = const CashuException(
        CashuErrorCode.tokenAlreadySpent,
        'spent',
      );
      await ctl.claim();
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('sako-candidate')), findsNothing);
      expect(find.byKey(const Key('sako-show-next')), findsOneWidget);
      expect(find.text('Show next (1 waiting)'), findsOneWidget);
      await tester.tap(find.byKey(const Key('sako-show-next')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('sako-candidate')), findsOneWidget);
      expect(find.byKey(const Key('sako-show-next')), findsNothing);
    });

    testWidgets('a claim removes the card and shows only the result', (
      tester,
    ) async {
      final ctl = make();
      await pumpScreen(tester, ctl);
      await ctl.receive(a, SakoInboundSource.link);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const Key('sako-claim')));
      await tester.tap(find.byKey(const Key('sako-claim')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('sako-candidate')), findsNothing);
      expect(find.byKey(const Key('sako-claimed')), findsOneWidget);
    });
  });
}
