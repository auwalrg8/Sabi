import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sabi_wallet/core/services/sensitive_clipboard.dart';
import 'package:sabi_wallet/features/cashu/domain/cashu_wallet.dart';
import 'package:sabi_wallet/features/sako/application/sako_receive_controller.dart';
import 'package:sabi_wallet/features/sako/data/sako_mint_keys.dart';
import 'package:sabi_wallet/features/sako/data/sako_transfer_store.dart';
import 'package:sabi_wallet/features/sako/domain/sako_dleq.dart';
import 'package:sabi_wallet/features/sako/domain/sako_inbound.dart';
import 'package:sako/sako.dart';

import 'sako_pending_claims_test.dart' show StubEcash;
import 'sako_test_support.dart';

const _key =
    '02abababababababababababababababababababababababababababababababab';

/// A mint that answers GET /v1/keys with one sat keyset; counts the asks.
class _Mint {
  bool up = true;
  final List<String> asked = [];

  http.Client get client => MockClient((req) async {
    asked.add(req.url.toString());
    if (!up) throw http.ClientException('down');
    return http.Response(
      jsonEncode({
        'keysets': [
          {
            'id': '00aabbccddeeff00',
            'unit': 'sat',
            'keys': {'1': _key, '2': _key},
          },
        ],
      }),
      200,
    );
  });
}

class _Verifier extends SakoDleqVerifier {
  _Verifier(this.store) : super(store);
  final InMemorySakoMintKeysStore store;
  int calls = 0;

  /// Keys "arrive" once the store has some, like the real verifier.
  @override
  Future<SakoDleqResult> verifyToken(
    String token, {
    bool mintKnown = true,
  }) async {
    calls++;
    final has = await store.keysFor('https://new.example', '00aabbccddeeff00');
    return SakoDleqResult(
      has == null ? SakoDleqState.mintKeysNotCached : SakoDleqState.valid,
    );
  }
}

class _NoClipboard implements ClipboardPort {
  @override
  Future<void> setSensitive(String t) async {}
  @override
  Future<String?> getText() async => null;
  @override
  Future<void> clear() async {}
}

void main() {
  group('SakoMintKeySync', () {
    late _Mint mint;
    late InMemorySakoMintKeysStore store;
    late SakoMintKeySync sync;
    var now = DateTime.utc(2027, 1, 5, 12);

    setUp(() {
      mint = _Mint();
      store = InMemorySakoMintKeysStore();
      now = DateTime.utc(2027, 1, 5, 12);
      sync = SakoMintKeySync(
        SakoMintKeysRefresher(store, client: mint.client),
        now: () => now,
      );
    });

    test('a mint is fetched once, not on every tick', () async {
      await sync.sync(['https://a.example']);
      await sync.sync(['https://a.example']);
      expect(mint.asked, hasLength(1));
      expect(
        await store.keysFor('https://a.example', '00aabbccddeeff00'),
        isNotNull,
      );
    });

    test(
      'a mint added during the session is fetched on the next sync',
      () async {
        await sync.sync(['https://a.example']);
        now = now.add(const Duration(minutes: 1));
        await sync.sync(['https://a.example', 'https://new.example']);
        expect(mint.asked, [
          'https://a.example/v1/keys',
          'https://new.example/v1/keys',
        ]);
        expect(
          await store.keysFor('https://new.example', '00aabbccddeeff00'),
          isNotNull,
        );
      },
    );

    test('keys are refreshed again after the max age', () async {
      await sync.sync(['https://a.example']);
      now = now.add(const Duration(hours: 7));
      await sync.sync(['https://a.example']);
      expect(mint.asked, hasLength(2));
    });

    test('an unreachable mint is retried soon, not after hours', () async {
      mint.up = false;
      await sync.sync(['https://a.example']);
      expect(
        await store.keysFor('https://a.example', '00aabbccddeeff00'),
        isNull,
      );
      await sync.sync(['https://a.example']);
      expect(mint.asked, hasLength(1), reason: 'too soon');
      mint.up = true;
      now = now.add(const Duration(minutes: 2));
      await sync.sync(['https://a.example']);
      expect(mint.asked, hasLength(2));
      expect(
        await store.keysFor('https://a.example', '00aabbccddeeff00'),
        isNotNull,
      );
    });

    test('refreshNow ignores the schedule', () async {
      await sync.sync(['https://a.example']);
      expect(await sync.refreshNow('https://a.example'), 1);
      expect(mint.asked, hasLength(2));
    });
  });

  group('receive: keys for a mint added this session', () {
    late StubEcash svc;
    late InMemorySakoMintKeysStore store;
    late _Verifier verifier;
    late List<String> ensured;
    late String text;
    var keysAvailable = true;

    SakoReceiveController make({bool withEnsure = true}) {
      text =
          'sako://claim#${SakoEncoder().encodeToken(syntheticToken('testmint_shaped_1sat')).frames.single}';
      return SakoReceiveController(
        router: SakoInboundRouter(
          store: InMemorySakoTransferStore(),
          enabled: true,
        ),
        clipboard: _NoClipboard(),
        ecashService: () async => svc,
        dleq: verifier,
        ensureMintKeys:
            withEnsure
                ? (url) async {
                  ensured.add(url);
                  if (!keysAvailable) return 0;
                  await store.saveKeys(url, '00aabbccddeeff00', {1: _key});
                  return 1;
                }
                : null,
      );
    }

    setUp(() {
      svc =
          StubEcash()
            ..info = const TokenInfo(
              amountSats: 21,
              mintUrl: 'https://new.example',
              mintAllowed: true,
            );
      store = InMemorySakoMintKeysStore();
      verifier = _Verifier(store);
      ensured = [];
      keysAvailable = true;
    });

    test('missing keys are fetched once and the check runs again', () async {
      final c = make();
      await c.receive(text, SakoInboundSource.link);
      expect(ensured, ['https://new.example']);
      expect(verifier.calls, 2);
      expect(c.state.candidate!.dleq!.state, SakoDleqState.valid);
    });

    test('offline: stays "keys not cached", still claimable', () async {
      keysAvailable = false;
      final c = make();
      await c.receive(text, SakoInboundSource.link);
      expect(ensured, hasLength(1));
      expect(c.state.candidate!.dleq!.state, SakoDleqState.mintKeysNotCached);
      expect(c.state.status, SakoClaimStatus.ready);
    });

    test('a mint that is not in the list is never contacted', () async {
      svc.info = const TokenInfo(
        amountSats: 21,
        mintUrl: 'https://new.example',
        mintAllowed: false,
      );
      final c = make();
      await c.receive(text, SakoInboundSource.link);
      expect(ensured, isEmpty);
    });

    test('no fetcher wired: nothing is fetched', () async {
      final c = make(withEnsure: false);
      await c.receive(text, SakoInboundSource.link);
      expect(c.state.candidate!.dleq!.state, SakoDleqState.mintKeysNotCached);
    });

    test('a claim from a mint caches its keys for next time', () async {
      keysAvailable = false;
      final c = make();
      await c.receive(text, SakoInboundSource.link);
      expect(ensured, hasLength(1));
      keysAvailable = true;
      await c.claim();
      await Future<void>.delayed(Duration.zero);
      expect(c.state.status, SakoClaimStatus.claimed);
      expect(ensured, hasLength(2));
      expect(
        await store.keysFor('https://new.example', '00aabbccddeeff00'),
        isNotNull,
      );
    });
  });
}
