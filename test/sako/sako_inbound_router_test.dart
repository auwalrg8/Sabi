import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:sabi_wallet/features/sako/data/sako_transfer_store.dart';
import 'package:sabi_wallet/features/sako/domain/sako_inbound.dart';
import 'package:sako/sako.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'sako_test_support.dart';

/// A fake-wallet-shaped token: 'cashuB' + base64url(JSON). Synthetic.
String fakeShaped(String id, int amount) =>
    'cash'
    'uB${base64Url.encode(utf8.encode(jsonEncode({'id': id, 'amount': amount})))}';

List<String> partsOf(String token, String id, {int max = 153}) =>
    SakoEncoder()
        .encodeToken(
          token,
          options: SakoOptions(
            mode: SakoMode.parts,
            transferId: id,
            maxFrameChars: max,
          ),
        )
        .frames;

String damage(String frame) {
  final i = frame.length - 8;
  return frame.replaceRange(i, i + 1, frame[i] == 'A' ? 'B' : 'A');
}

/// Fails the test if the router touches storage.
class _ExplodingStore implements SakoTransferStore {
  @override
  Future<String?> read() => throw StateError('store read');

  @override
  Future<void> write(String? json) => throw StateError('store write');
}

void main() {
  late InMemorySakoTransferStore store;
  late DateTime now;
  SakoInboundRouter router({bool enabled = true, int max = 20}) =>
      SakoInboundRouter(
        store: store,
        enabled: enabled,
        clock: () => now,
        maxTransfers: max,
      );

  final token = syntheticToken('testmint_shaped_1000sat');
  final frames = partsOf(token, 'Ab3_');

  setUp(() {
    store = InMemorySakoTransferStore();
    now = DateTime(2026, 12, 28, 10);
  });

  test('the synthetic token needs several parts', () {
    expect(frames.length, greaterThanOrEqualTo(4));
  });

  group('three sources', () {
    test(
      'link: sako: scheme and the https placeholder carry one frame',
      () async {
        final one = syntheticToken('testmint_shaped_1sat');
        final msg = SakoEncoder().encodeToken(one);
        for (final base in [
          'sako://claim',
          'https://sako-app-link-host.invalid/s',
        ]) {
          final r = await router().handle(
            msg.linkFor(Uri.parse(base)),
            SakoInboundSource.link,
          );
          expect(r.completed.single.value, one);
          expect(r.completed.single.source, SakoInboundSource.link);
          expect(r.completed.single.transferKey, isNull);
        }
        expect(store.writes, 0, reason: 'a complete token is never stored');
      },
    );

    test('share: a shared SMS body with words around the frame', () async {
      final r = router();
      final res = await r.handle(
        'Sabi ecash, part 1: “${frames[0]}” thanks!',
        SakoInboundSource.share,
      );
      expect(res.accepted, 1);
      expect(res.transfers.single.received, [1]);
      expect(res.completed, isEmpty);
    });

    test('clipboard: a whole pasted thread, and a raw token', () async {
      final r = router();
      final thread = [
        for (final f in frames) '> Auwal, 10:0${frames.indexOf(f)}\n$f',
      ].join('\n\n');
      final res = await r.handle(thread, SakoInboundSource.clipboard);
      expect(res.completed.single.value, token);
      expect(res.completed.single.source, SakoInboundSource.clipboard);
      expect(res.completed.single.transferKey, 'Ab3_/${frames.length}');
      expect(res.transfers.single.complete, isTrue);
      expect(await r.pending(), isEmpty);

      final raw = await r.handle('  $token\n', SakoInboundSource.clipboard);
      expect(raw.completed.single.value, token);
    });
  });

  test('out of order, one text at a time, with progress', () async {
    final r = router();
    final n = frames.length;
    var res = await r.handle(frames[1], SakoInboundSource.share);
    expect(
      res.transfers.single.label,
      startsWith('Have 1 of $n, missing 1, 3'),
    );
    res = await r.handle(frames[0], SakoInboundSource.share);
    final p = res.transfers.single;
    expect(p.received, [1, 2]);
    expect(p.missing, [for (var i = 3; i <= n; i++) i]);
    expect(p.transferId, 'Ab3_');
    expect(p.expiresAt, now.add(sakoPartialTransferTtl));
    for (var i = n - 1; i >= 3; i--) {
      res = await r.handle(frames[i], SakoInboundSource.clipboard);
      expect(res.completed, isEmpty);
    }
    expect((await r.pending()).single.label, 'Have ${n - 1} of $n, missing 3');
    res = await r.handle(frames[2], SakoInboundSource.link);
    expect(res.completed.single.value, token);
    expect(res.completed.single.source, SakoInboundSource.link);
    expect(await r.pending(), isEmpty);
    expect(store.value, isNull, reason: 'cleared once complete');
  });

  test('label for four parts', () {
    final p = SakoTransferProgress(
      transferId: 'Ab3_',
      total: 4,
      received: [1, 2],
      firstSeen: now,
      expiresAt: now,
    );
    expect(p.label, 'Have 2 of 4, missing 3 and 4');
  });

  test('duplicates are counted, not stored twice', () async {
    final r = router();
    await r.handle(frames[0], SakoInboundSource.share);
    final res = await r.handle(
      '${frames[0]}\n${frames[0]}\n${frames[1]}',
      SakoInboundSource.clipboard,
    );
    expect(res.accepted, 1);
    expect(res.duplicates, 2);
    expect(res.transfers.single.received, [1, 2]);

    final one = SakoEncoder().encodeToken(
      syntheticToken('testmint_shaped_1sat'),
    );
    final twice = await r.handle(
      '${one.frames.single} ${one.frames.single}',
      SakoInboundSource.clipboard,
    );
    expect(twice.completed, hasLength(1));
    expect(twice.duplicates, 1);
  });

  test(
    'a damaged part is reported and stays missing until a good copy',
    () async {
      final r = router();
      final res = await r.handle(
        [frames[0], damage(frames[1])].join('\n'),
        SakoInboundSource.clipboard,
      );
      expect(res.accepted, 1);
      expect(res.problems.single.kind, SakoProblemKind.damagedPart);
      expect(res.problems.single.part, 2);
      expect(res.problems.single.message, contains('Part 2 was damaged'));
      expect(res.transfers.single.missing, contains(2));
      final done = await r.handle(
        frames.join('\n'),
        SakoInboundSource.clipboard,
      );
      expect(done.completed.single.value, token);
    },
  );

  test('only damaged text: a problem, nothing stored', () async {
    final res = await router().handle(
      damage(frames[0]),
      SakoInboundSource.share,
    );
    expect(res.isIgnored, isFalse);
    expect(res.problems.single.kind, SakoProblemKind.damagedPart);
    expect(res.transfers, isEmpty);
    expect(store.writes, 0);
  });

  test(
    'wrong transfer: parts of two transfers are tracked separately',
    () async {
      final other = syntheticToken('testmint_shaped_100sat');
      final otherFrames = partsOf(other, 'Zz9-');
      final r = router();
      var res = await r.handle(frames[0], SakoInboundSource.share);
      res = await r.handle(otherFrames[1], SakoInboundSource.share);
      expect(res.transfers.single.transferId, 'Zz9-');
      expect(res.problems, isEmpty);
      final pending = await r.pending();
      expect(pending.map((p) => p.key), [
        'Ab3_/${frames.length}',
        'Zz9-/${otherFrames.length}',
      ]);
      res = await r.handle(otherFrames.join(' '), SakoInboundSource.clipboard);
      expect(res.completed.single.value, other);
      expect((await r.pending()).single.received, [1]);
    },
  );

  test('conflicting copies of a part are reported, first one kept', () async {
    final a = fakeShaped('tok-1-aaaaaaaa', 100);
    final b = fakeShaped('tok-2-bbbbbbbb', 100);
    final fa = partsOf(a, 'TEST', max: 60);
    final fb = partsOf(b, 'TEST', max: 60);
    expect(fa.length, fb.length);
    final r = router();
    await r.handle(fa[0], SakoInboundSource.share);
    final res = await r.handle(fb[0], SakoInboundSource.share);
    expect(res.problems.single.kind, SakoProblemKind.conflictingPart);
    expect(res.problems.single.part, 1);
    expect(res.problems.single.transferKey, 'TEST/${fa.length}');
    final done = await r.handle(fa.skip(1).join('\n'), SakoInboundSource.share);
    expect(done.completed.single.value, a);
  });

  test(
    'parts of two messages with the same id: damaged message, dropped',
    () async {
      final a = fakeShaped('tok-1-aaaaaaaa', 100);
      final b = fakeShaped('tok-2-bbbbbbbb', 100);
      final fa = partsOf(a, 'TEST', max: 60);
      final fb = partsOf(b, 'TEST', max: 60);
      final mixed = [fa[0], ...fb.skip(1)];
      final r = router();
      final res = await r.handle(mixed.join('\n'), SakoInboundSource.clipboard);
      expect(res.completed, isEmpty);
      expect(res.problems.single.kind, SakoProblemKind.damagedMessage);
      expect(await r.pending(), isEmpty);
    },
  );

  test('expiry: old parts are dropped and a late part starts over', () async {
    final r = router();
    await r.handle(frames[0], SakoInboundSource.share);
    now = now.add(sakoPartialTransferTtl - const Duration(minutes: 1));
    expect(await r.pending(), hasLength(1));
    now = now.add(const Duration(minutes: 1));
    expect(await r.pending(), isEmpty);
    expect(store.value, isNull);
    final res = await r.handle(frames[1], SakoInboundSource.share);
    expect(res.transfers.single.received, [2]);
    expect(res.transfers.single.firstSeen, now);
  });

  test(
    'partial transfers survive a restart (new router, same store)',
    () async {
      await router().handle(frames.take(2).join('\n'), SakoInboundSource.share);
      expect(store.value, isNotNull);
      expect(store.value, isNot(contains(token)));
      final again = router();
      expect((await again.pending()).single.received, [1, 2]);
      final res = await again.handle(
        frames.skip(2).join('\n'),
        SakoInboundSource.clipboard,
      );
      expect(res.completed.single.value, token);
      expect(store.value, isNull);
    },
  );

  test('discard and clearAll delete stored parts', () async {
    final r = router();
    await r.handle(frames[0], SakoInboundSource.share);
    final key = (await r.pending()).single.key;
    await r.discard(key);
    expect(await r.pending(), isEmpty);
    await r.handle(frames[0], SakoInboundSource.share);
    await r.clearAll();
    expect(store.value, isNull);
  });

  test('corrupt or tampered storage is dropped, not trusted', () async {
    store.value = '{not json';
    expect(await router().pending(), isEmpty);
    store.value = jsonEncode({
      'v': 1,
      'transfers': [
        {
          'id': 'Ab3_',
          'n': frames.length,
          'first': now.millisecondsSinceEpoch,
          'last': now.millisecondsSinceEpoch,
          // Part 2 stored under key 1, and a damaged part 3: both dropped.
          'frames': {'1': frames[1], '3': damage(frames[2]), '4': frames[3]},
        },
      ],
    });
    expect((await router().pending()).single.received, [4]);
  });

  test('at most maxTransfers partial transfers, oldest dropped', () async {
    final r = router(max: 2);
    for (final id in ['AAAA', 'BBBB', 'CCCC']) {
      await r.handle(partsOf(token, id).first, SakoInboundSource.share);
      now = now.add(const Duration(seconds: 1));
    }
    expect((await r.pending()).map((p) => p.transferId), ['BBBB', 'CCCC']);
  });

  test('ignored inputs', () async {
    final r = router();
    expect(
      (await r.handle('   ', SakoInboundSource.clipboard)).ignored,
      SakoIgnoreReason.empty,
    );
    expect(
      (await r.handle('see you at 5', SakoInboundSource.share)).ignored,
      SakoIgnoreReason.noSakoText,
    );
    expect(
      (await r.handle(
        'x' * (sakoMaxInboundChars + 1),
        SakoInboundSource.share,
      )).ignored,
      SakoIgnoreReason.tooLong,
    );
    expect(store.writes, 0);
  });

  test('a payment request is reported, not claimed', () async {
    // Synthetic NUT-18 request: CBOR {"a": 10} as creqA.
    final req =
        'cre'
        'qA${base64Url.encode([0xA1, 0x61, 0x61, 0x0A]).replaceAll('=', '')}';
    final msg = SakoEncoder().encodeRequest(req);
    final res = await router().handle(
      msg.frames.single,
      SakoInboundSource.link,
    );
    expect(res.completed, isEmpty);
    expect(res.problems.single.kind, SakoProblemKind.paymentRequest);
  });

  test('flag off: ignored, storage never touched', () async {
    final r = SakoInboundRouter(store: _ExplodingStore(), enabled: false);
    for (final source in SakoInboundSource.values) {
      final res = await r.handle(frames.join('\n'), source);
      expect(res.ignored, SakoIgnoreReason.disabled);
      expect(res.completed, isEmpty);
      expect(res.transfers, isEmpty);
    }
    expect(await r.pending(), isEmpty);
    await r.discard('Ab3_/4');
    await r.clearAll();
  });

  test('toString never shows a token or frame', () async {
    final res = await router().handle(
      frames.join('\n'),
      SakoInboundSource.clipboard,
    );
    final t = res.completed.single;
    for (final s in [t.toString(), res.toString()]) {
      expect(s, isNot(contains(token.substring(6, 30))));
      expect(s, isNot(contains('SAKO1')));
    }
  });

  test('shared_preferences store round trip', () async {
    SharedPreferences.setMockInitialValues({});
    const s = SharedPrefsSakoTransferStore();
    expect(await s.read(), isNull);
    await s.write('{"v":1}');
    expect(await s.read(), '{"v":1}');
    await s.write(null);
    expect(await s.read(), isNull);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.containsKey(SharedPrefsSakoTransferStore.key), isFalse);
  });
}
