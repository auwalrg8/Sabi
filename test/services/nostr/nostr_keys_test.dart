import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:nostr_dart/nostr_dart.dart' as nostr;
import 'package:sabi_wallet/services/nostr/nip17_gift_wrap.dart';
import 'package:sabi_wallet/services/nostr/nip44.dart';
import 'package:sabi_wallet/services/nostr/nostr_event_signer.dart';
import 'package:sabi_wallet/services/nostr/nostr_keys.dart';
import 'package:sabi_wallet/services/nostr/nostr_profile_service.dart';

import 'dm_test_helpers.dart';

/// Rows of the official BIP-340 test vectors
/// (bitcoin/bips bip-0340/test-vectors.csv, copied verbatim to the fixture).
List<Map<String, String>> _vectors() {
  final lines =
      File('test/fixtures/bip340-test-vectors.csv')
          .readAsLinesSync()
          .where((l) => l.trim().isNotEmpty)
          .toList();
  final header = lines.first.split(',');
  return [
    for (final line in lines.skip(1))
      {
        for (var i = 0; i < header.length; i++)
          header[i]: i < line.split(',').length ? line.split(',')[i] : '',
      },
  ];
}

/// Deterministic test key whose x-only pubkey starts with '0' (about 1 in
/// 16 keys), found by scanning seeds. [skip] picks a later one.
String _leadingZeroKey({int skip = 0}) {
  final rng = Random(42);
  var found = 0;
  for (var i = 0; i < 5000; i++) {
    final key = NostrKeys.generatePrivateKey(rng);
    if (NostrKeys.publicKey(key).startsWith('0')) {
      if (found++ == skip) return key;
    }
  }
  throw StateError('no leading-zero key found');
}

void main() {
  group('BIP-340 official test vectors', () {
    final vectors = _vectors();

    test('fixture is complete', () {
      expect(vectors, hasLength(19));
    });

    for (final v in vectors) {
      final index = v['index'];
      final sk = v['secret key']!;
      final pk = v['public key']!;
      final msg = NostrKeys.fromHex(v['message']!);
      final sig = NostrKeys.fromHex(v['signature']!);
      final ok = v['verification result'] == 'TRUE';

      test('vector $index (${v['comment']})', () {
        if (sk.isNotEmpty) {
          expect(NostrKeys.publicKey(sk), pk.toLowerCase());
          final produced = Bip340.sign(
            NostrKeys.fromHex(sk),
            msg,
            NostrKeys.fromHex(v['aux_rand']!),
          );
          expect(NostrKeys.toHex(produced), v['signature']!.toLowerCase());
        }
        expect(Bip340.verify(NostrKeys.fromHex(pk), msg, sig), ok);
      });
    }
  });

  group('NostrKeys', () {
    test('pads keys and rejects invalid secrets', () {
      expect(NostrKeys.normalizePrivateKey('3'), '${'0' * 63}3');
      expect(() => NostrKeys.normalizePrivateKey('0'), throwsArgumentError);
      expect(() => NostrKeys.normalizePrivateKey('zz'), throwsArgumentError);
      expect(
        () => NostrKeys.normalizePrivateKey('f' * 64), // >= n
        throwsArgumentError,
      );
      expect(NostrKeys.publicKey('3'), NostrKeys.publicKey('${'0' * 63}3'));
    });

    test('generated keys are 64 hex chars in range', () {
      for (var i = 0; i < 50; i++) {
        final k = NostrKeys.generatePrivateKey();
        expect(k, hasLength(64));
        expect(NostrKeys.isValidPrivateKey(k), isTrue);
        expect(NostrKeys.publicKey(k), hasLength(64));
      }
    });
  });

  group('keys whose pubkey starts with zero (nostr_dart bug regression)', () {
    final zeroKey = _leadingZeroKey();
    final zeroPub = NostrKeys.publicKey(zeroKey);
    final otherKey = _leadingZeroKey(skip: 1);
    final bobPub = pubOf(bobKey);

    test('nostr_dart really truncates this key (the bug is reproduced)', () {
      expect(zeroPub, startsWith('0'));
      expect(nostr.getPublicKey(zeroKey).length, lessThan(64));
    });

    test('pubkey is 64 chars and matches the padded nostr_dart value', () {
      expect(zeroPub, hasLength(64));
      expect(NostrKeys.isValidPublicKey(zeroPub), isTrue);
      expect(zeroPub, nostr.getPublicKey(zeroKey).padLeft(64, '0'));
    });

    test('npub round trip', () {
      final npub = NostrProfileService.hexToNpub(zeroPub)!;
      expect(npub, startsWith('npub1'));
      expect(npub, hasLength(63));
      expect(NostrProfileService.npubToHex(npub), zeroPub);
    });

    test('event sign + verify', () {
      for (var i = 0; i < 10; i++) {
        final event = NostrEventSigner.signEventJson(
          privateKeyHex: zeroKey,
          kind: 1,
          tags: const [],
          content: 'hello $i',
        );
        expect(event['pubkey'], zeroPub);
        expect(event['sig'], hasLength(128));
        expect(NostrEventSigner.verify(event), isTrue);
        // Tampering is detected.
        expect(
          NostrEventSigner.verify({...event, 'content': 'changed'}),
          isFalse,
        );
      }
    });

    test('NIP-44 conversation key is symmetric', () {
      expect(
        Nip44.conversationKey(zeroKey, bobPub),
        Nip44.conversationKey(bobKey, zeroPub),
      );
      expect(
        Nip44.conversationKey(zeroKey, NostrKeys.publicKey(otherKey)),
        Nip44.conversationKey(otherKey, zeroPub),
      );
    });

    test('gift wrap round trip as sender and as recipient', () {
      final zero = KeyDmIdentity(zeroKey);
      final bob = KeyDmIdentity(bobKey);
      const now = 1765000000;

      final fromZero = DmRumor.chat(
        senderPubkey: zeroPub,
        receiverPubkey: bobPub,
        content: 'from a leading-zero key',
        createdAt: now,
      );
      final wraps = GiftWrap.wrapForRecipientAndSelf(
        sender: zero,
        rumor: fromZero,
        recipientPubkey: bobPub,
        nowSecs: now,
      );
      final atBob = GiftWrap.unwrap(recipient: bob, giftWrap: wraps.toRecipient);
      expect(atBob.rumor.pubkey, zeroPub);
      expect(atBob.rumor.content, 'from a leading-zero key');
      final self = GiftWrap.unwrap(recipient: zero, giftWrap: wraps.toSelf);
      expect(self.rumor.id, fromZero.id);

      final toZero = DmRumor.chat(
        senderPubkey: bobPub,
        receiverPubkey: zeroPub,
        content: 'to a leading-zero key',
        createdAt: now,
      );
      final back = GiftWrap.wrapForRecipientAndSelf(
        sender: bob,
        rumor: toZero,
        recipientPubkey: zeroPub,
        nowSecs: now,
      );
      final atZero = GiftWrap.unwrap(recipient: zero, giftWrap: back.toRecipient);
      expect(atZero.rumor.content, 'to a leading-zero key');
      expect(atZero.rumor.receivers, [zeroPub]);
    });
  });
}
