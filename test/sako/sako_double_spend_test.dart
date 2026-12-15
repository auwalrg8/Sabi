import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sabi_wallet/core/services/sensitive_clipboard.dart';
import 'package:sabi_wallet/features/cashu/domain/cashu_wallet.dart';
import 'package:sabi_wallet/features/sako/application/sako_receive_controller.dart';
import 'package:sabi_wallet/features/sako/data/sako_spend_check.dart';
import 'package:sabi_wallet/features/sako/data/sako_transfer_store.dart';
import 'package:sabi_wallet/features/sako/domain/sako_inbound.dart';
import 'package:sabi_wallet/features/sako/domain/sako_seen_tokens.dart';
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

class _FakeSpend implements SakoSpendCheck {
  _FakeSpend(this.answer);
  SakoSpendSummary? answer;
  int calls = 0;

  @override
  Future<SakoSpendSummary?> check(String token) async {
    calls++;
    return answer;
  }

  @override
  Future<SakoSpendSummary?> checkYs(String mintUrl, List<String> ys) async {
    calls++;
    return answer;
  }
}

void main() {
  final tokenText = syntheticToken('testmint_shaped_1sat');
  final secrets =
      parseCashuToken(tokenText)!.proofs.map((p) => p.secret).toList();

  group('SakoSeenTokens', () {
    late InMemorySakoSeenStore store;
    late SakoSeenTokens seen;
    var ms = 1000;

    setUp(() {
      store = InMemorySakoSeenStore();
      ms = 1000;
      seen = SakoSeenTokens(
        store,
        now: () => DateTime.fromMillisecondsSinceEpoch(ms += 1),
        maxEntries: 3,
      );
    });

    test(
      'fresh, then seen, then claimed, and a claim is never downgraded',
      () async {
        expect(await seen.check(tokenText), SakoReplayState.fresh);
        await seen.markSeen(tokenText);
        expect(await seen.check(tokenText), SakoReplayState.seenBefore);
        await seen.markClaimed(tokenText);
        expect(await seen.check(tokenText), SakoReplayState.claimedBefore);
        await seen.markSeen(tokenText);
        expect(await seen.check(tokenText), SakoReplayState.claimedBefore);
      },
    );

    test('an unreadable text is always fresh and stores nothing', () async {
      await seen.markSeen('not a token');
      await seen.markClaimed('not a token');
      expect(await seen.check('not a token'), SakoReplayState.fresh);
      expect(await store.load(), isEmpty);
    });

    test('only hashes are stored: no secret, no token text', () async {
      await seen.markClaimed(tokenText);
      final all = await store.load();
      expect(all, isNotEmpty);
      final dump = jsonEncode(all.keys.toList());
      for (final s in secrets) {
        expect(dump, isNot(contains(s)));
      }
      expect(dump, isNot(contains(tokenText.substring(6, 40))));
      for (final k in all.keys) {
        expect(k, matches(RegExp(r'^[0-9a-f]{64}$')));
      }
      expect(all.keys, SakoSeenTokens.fingerprintsOf(tokenText).toSet());
    });

    test('the record is capped and drops the oldest first', () async {
      final tokens =
          [
            'testmint_shaped_1sat',
            'testmint_shaped_10sat',
            'testmint_shaped_100sat',
            'testmint_shaped_1000sat',
          ].map(syntheticToken).toList();
      for (final t in tokens) {
        await seen.markSeen(t);
      }
      expect((await store.load()).length, 3);
      expect(await seen.check(tokens.first), SakoReplayState.fresh);
      expect(await seen.check(tokens.last), SakoReplayState.seenBefore);
    });

    test('clear forgets everything', () async {
      await seen.markClaimed(tokenText);
      await seen.clear();
      expect(await seen.check(tokenText), SakoReplayState.fresh);
    });
  });

  group('HttpSakoSpendCheck (NUT-07)', () {
    test('asks /v1/checkstate with Ys, never with secrets', () async {
      late http.Request seenRequest;
      final client = MockClient((req) async {
        seenRequest = req;
        final ys = (jsonDecode(req.body)['Ys'] as List).cast<String>();
        return http.Response(
          jsonEncode({
            'states': [
              for (final y in ys) {'Y': y, 'state': 'UNSPENT', 'witness': null},
            ],
          }),
          200,
        );
      });
      final check = HttpSakoSpendCheck(client: client);
      final s = await check.check(tokenText);
      expect(s!.overall, SakoSpendState.unspent);
      expect(seenRequest.method, 'POST');
      expect(seenRequest.url.path, endsWith('/v1/checkstate'));
      for (final secret in secrets) {
        expect(seenRequest.body, isNot(contains(secret)));
      }
      final ys = (jsonDecode(seenRequest.body)['Ys'] as List).cast<String>();
      expect(ys, secrets.map(HttpSakoSpendCheck.yOf).toList());
      for (final y in ys) {
        expect(y, matches(RegExp(r'^0[23][0-9a-f]{64}$')));
      }
    });

    test('spent and pending are reported as the mint said them', () async {
      Future<SakoSpendState?> ask(String state) async {
        final client = MockClient((req) async {
          final ys = (jsonDecode(req.body)['Ys'] as List).cast<String>();
          return http.Response(
            jsonEncode({
              'states': [
                for (final y in ys) {'Y': y, 'state': state},
              ],
            }),
            200,
          );
        });
        return (await HttpSakoSpendCheck(
          client: client,
        ).check(tokenText))?.overall;
      }

      expect(await ask('SPENT'), SakoSpendState.spent);
      expect(await ask('PENDING'), SakoSpendState.pending);
    });

    test('offline, errors and garbage give null, never "unspent"', () async {
      Future<SakoSpendSummary?> run(MockClient c) =>
          HttpSakoSpendCheck(client: c).check(tokenText);
      expect(
        await run(MockClient((_) async => throw http.ClientException('down'))),
        isNull,
      );
      expect(
        await run(MockClient((_) async => http.Response('', 503))),
        isNull,
      );
      expect(
        await run(MockClient((_) async => http.Response('nope', 200))),
        isNull,
      );
      expect(
        await HttpSakoSpendCheck(
          client: MockClient((_) async => http.Response('{}', 200)),
        ).check('not a token'),
        isNull,
      );
    });
  });

  group('receive controller', () {
    late StubEcash svc;
    late SakoSeenTokens seen;
    late _FakeSpend spend;
    late String text;

    SakoReceiveController make({bool spendCheck = true}) {
      text =
          'sako://claim#${SakoEncoder().encodeToken(tokenText).frames.single}';
      return SakoReceiveController(
        router: SakoInboundRouter(
          store: InMemorySakoTransferStore(),
          enabled: true,
        ),
        clipboard: _NoClipboard(),
        ecashService: () async => svc,
        seen: seen,
        spendCheck: spendCheck ? spend : null,
      );
    }

    setUp(() {
      svc = StubEcash();
      seen = SakoSeenTokens(InMemorySakoSeenStore());
      spend = _FakeSpend(const SakoSpendSummary([SakoSpendState.unspent]));
    });

    test(
      'the first sight is fresh; a replayed text is flagged seenBefore',
      () async {
        final c = make();
        await c.receive(text, SakoInboundSource.link);
        expect(c.state.candidate!.replay, SakoReplayState.fresh);
        await c.dismiss();
        await c.receive(text, SakoInboundSource.clipboard);
        expect(c.state.candidate!.replay, SakoReplayState.seenBefore);
      },
    );

    test('after a claim the same text is claimedBefore', () async {
      final c = make();
      await c.receive(text, SakoInboundSource.link);
      await c.claim();
      expect(c.state.status, SakoClaimStatus.claimed);
      await c.receive(text, SakoInboundSource.link);
      expect(c.state.candidate!.replay, SakoReplayState.claimedBefore);
      svc.redeemError = const CashuException(
        CashuErrorCode.tokenAlreadySpent,
        'spent',
      );
      await c.claim();
      expect(c.state.status, SakoClaimStatus.failed);
      expect(c.state.message, contains('already claimed this ecash'));
    });

    test('an offline claim is not marked claimed', () async {
      final c = make();
      await c.receive(text, SakoInboundSource.link);
      svc.redeemError = const CashuException(CashuErrorCode.network, 'down');
      await c.claim();
      expect(c.state.status, isNot(SakoClaimStatus.claimed));
      expect(await seen.check(tokenText), SakoReplayState.seenBefore);
    });

    test('check with the mint: unspent, spent, and unreachable', () async {
      final c = make();
      await c.receive(text, SakoInboundSource.link);
      expect(c.state.candidate!.spend, isNull);

      await c.checkWithMint();
      expect(c.state.candidate!.spend, SakoSpendState.unspent);
      expect(c.state.candidate!.spendCheckFailed, isFalse);

      spend.answer = const SakoSpendSummary([SakoSpendState.spent]);
      await c.checkWithMint();
      expect(c.state.candidate!.spend, SakoSpendState.spent);

      spend.answer = null; // offline
      await c.checkWithMint();
      expect(c.state.candidate!.spend, SakoSpendState.unknown);
      expect(c.state.candidate!.spendCheckFailed, isTrue);
      expect(svc.redeemCalls, 0, reason: 'checking never claims');
    });

    test('no check for a mint that is not in the list', () async {
      svc.info = const TokenInfo(
        amountSats: 1,
        mintUrl: 'https://other.example',
        mintAllowed: false,
      );
      final c = make();
      await c.receive(text, SakoInboundSource.link);
      await c.checkWithMint();
      expect(spend.calls, 0);
      expect(c.state.candidate!.spend, isNull);
    });

    test('without a checker there is nothing to offer', () async {
      final c = make(spendCheck: false);
      expect(c.canCheckWithMint, isFalse);
      await c.receive(text, SakoInboundSource.link);
      await c.checkWithMint();
      expect(c.state.candidate!.spend, isNull);
    });
  });
}
