import 'dart:convert';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:sabi_wallet/services/nostr/nip17_gift_wrap.dart';
import 'package:sabi_wallet/services/nostr/nip44.dart';
import 'package:sabi_wallet/services/nostr/nostr_event_signer.dart';

import 'dm_test_helpers.dart';

const _now = 1765000000;
final _listing = '30402:${'ab' * 32}:tecno-spark';

void main() {
  final alice = KeyDmIdentity(aliceKey);
  final bob = KeyDmIdentity(bobKey);
  final carol = KeyDmIdentity(carolKey);

  DmRumor rumor({String content = 'Hi! Is this still available?'}) =>
      DmRumor.chat(
        senderPubkey: alice.pubkey!,
        receiverPubkey: bob.pubkey!,
        content: content,
        createdAt: _now,
        listingAddress: _listing,
        subject: 'Tecno Spark 10',
      );

  /// A gift wrap around [seal] with a known ephemeral key, so tests can
  /// craft malformed wraps that still carry a valid wrap signature.
  Map<String, dynamic> wrapWithKey(
    String sealJson,
    String recipient, {
    String Function(String payload)? tamper,
  }) {
    final eph = NostrEventSigner.generateEphemeralKey();
    var content = Nip44.encrypt(sealJson, Nip44.conversationKey(eph, recipient));
    if (tamper != null) content = tamper(content);
    return NostrEventSigner.signEventJson(
      privateKeyHex: eph,
      kind: kGiftWrapKind,
      tags: [
        ['p', recipient],
      ],
      content: content,
    );
  }

  group('rumor', () {
    test('kind 14, unsigned, tags and computed id', () {
      final r = rumor();
      final json = r.toJson();
      expect(json['kind'], 14);
      expect(json.containsKey('sig'), isFalse);
      expect(r.tags, [
        ['p', bob.pubkey],
        ['a', _listing],
        ['subject', 'Tecno Spark 10'],
      ]);
      expect(
        r.id,
        NostrEventSigner.eventId(
          pubkey: alice.pubkey!,
          createdAt: _now,
          kind: 14,
          tags: r.tags,
          content: r.content,
        ),
      );
      expect(DmRumor.fromJson(json).id, r.id);
      expect(
        () => DmRumor.fromJson({...json, 'content': 'changed'}),
        throwsA(isA<GiftWrapException>()),
      );
    });
  });

  group('seal and wrap', () {
    test('A wraps to B; B unwraps; self-copy unwraps for A', () {
      final r = rumor();
      final wraps = GiftWrap.wrapForRecipientAndSelf(
        sender: alice,
        rumor: r,
        recipientPubkey: bob.pubkey!,
        nowSecs: _now,
        random: Random(1),
      );

      final toBob = wraps.toRecipient;
      expect(toBob['kind'], kGiftWrapKind);
      expect(toBob['tags'], [
        ['p', bob.pubkey],
      ]);
      // Signed by a random key, not by the sender.
      expect(toBob['pubkey'], isNot(alice.pubkey));
      expect(GiftWrap.isAuthentic(toBob), isTrue);
      final ts = toBob['created_at'] as int;
      expect(ts, lessThanOrEqualTo(_now));
      expect(ts, greaterThan(_now - kGiftWrapTimeJitter.inSeconds));

      final opened = GiftWrap.unwrap(recipient: bob, giftWrap: toBob);
      expect(opened.wrapId, toBob['id']);
      expect(opened.rumor.id, r.id);
      expect(opened.rumor.pubkey, alice.pubkey);
      expect(opened.rumor.content, r.content);
      expect(opened.rumor.tag('a'), _listing);
      expect(opened.rumor.tag('subject'), 'Tecno Spark 10');

      final toSelf = wraps.toSelf;
      expect(toSelf['tags'], [
        ['p', alice.pubkey],
      ]);
      expect(toSelf['pubkey'], isNot(toBob['pubkey']));
      final mine = GiftWrap.unwrap(recipient: alice, giftWrap: toSelf);
      expect(mine.rumor.id, r.id);
    });

    test('seal is kind 13, signed by the sender, empty tags, jittered time', () {
      final seal = GiftWrap.seal(
        sender: alice,
        rumor: rumor(),
        recipientPubkey: bob.pubkey!,
        nowSecs: _now,
        random: Random(7),
      );
      expect(seal['kind'], kSealKind);
      expect(seal['pubkey'], alice.pubkey);
      expect(seal['tags'], isEmpty);
      expect(GiftWrap.isAuthentic(seal), isTrue);
      expect(seal['created_at'], lessThanOrEqualTo(_now));
      expect(
        seal['created_at'],
        greaterThan(_now - kGiftWrapTimeJitter.inSeconds),
      );
      // The rumor is not readable from the seal without a key.
      expect(seal['content'], isNot(contains('available')));
    });

    test('wrong recipient cannot unwrap', () {
      final wraps = GiftWrap.wrapForRecipientAndSelf(
        sender: alice,
        rumor: rumor(),
        recipientPubkey: bob.pubkey!,
        nowSecs: _now,
      );
      expect(
        () => GiftWrap.unwrap(recipient: carol, giftWrap: wraps.toRecipient),
        throwsA(isA<GiftWrapException>()),
      );
    });

    test('tampered MAC is rejected', () {
      final seal = GiftWrap.seal(
        sender: alice,
        rumor: rumor(),
        recipientPubkey: bob.pubkey!,
        nowSecs: _now,
      );
      final wrap = wrapWithKey(
        jsonEncode(seal),
        bob.pubkey!,
        tamper: (payload) {
          final bytes = base64.decode(payload);
          bytes[bytes.length - 1] ^= 0x01; // last MAC byte
          return base64.encode(bytes);
        },
      );
      expect(GiftWrap.isAuthentic(wrap), isTrue);
      expect(
        () => GiftWrap.unwrap(recipient: bob, giftWrap: wrap),
        throwsA(
          isA<GiftWrapException>().having(
            (e) => e.message,
            'message',
            contains('invalid MAC'),
          ),
        ),
      );
    });

    test('tampered wrap (content changed, signature stale) is rejected', () {
      final wraps = GiftWrap.wrapForRecipientAndSelf(
        sender: alice,
        rumor: rumor(),
        recipientPubkey: bob.pubkey!,
        nowSecs: _now,
      );
      final bad = {...wraps.toRecipient, 'created_at': _now + 1};
      expect(
        () => GiftWrap.unwrap(recipient: bob, giftWrap: bad),
        throwsA(isA<GiftWrapException>()),
      );
    });

    test('seal with an invalid signature is rejected', () {
      final seal = GiftWrap.seal(
        sender: alice,
        rumor: rumor(),
        recipientPubkey: bob.pubkey!,
        nowSecs: _now,
      );
      // Signature from another event.
      final other = alice.signEvent(kind: 13, content: 'x', tags: const [])!;
      final forged = {...seal, 'sig': other['sig']};
      expect(
        () => GiftWrap.unwrap(
          recipient: bob,
          giftWrap: wrapWithKey(jsonEncode(forged), bob.pubkey!),
        ),
        throwsA(
          isA<GiftWrapException>().having(
            (e) => e.message,
            'message',
            'invalid seal signature',
          ),
        ),
      );
    });

    test('rumor author different from seal signer is rejected', () {
      // Carol seals a rumor that claims to be from Alice.
      final spoofed = rumor();
      final content = carol.nip44Encrypt(
        bob.pubkey!,
        jsonEncode(spoofed.toJson()),
      )!;
      final seal = carol.signEvent(
        kind: kSealKind,
        content: content,
        tags: const [],
      )!;
      expect(
        () => GiftWrap.unwrap(
          recipient: bob,
          giftWrap: wrapWithKey(jsonEncode(seal), bob.pubkey!),
        ),
        throwsA(
          isA<GiftWrapException>().having(
            (e) => e.message,
            'message',
            'rumor author does not match seal',
          ),
        ),
      );
      // And GiftWrap.seal refuses to build such a seal.
      expect(
        () => GiftWrap.seal(
          sender: carol,
          rumor: spoofed,
          recipientPubkey: bob.pubkey!,
          nowSecs: _now,
        ),
        throwsA(isA<GiftWrapException>()),
      );
    });

    test('wrapping never fails on keys nostr_dart mis-encodes', () {
      // ~1 in 16 random keys has a pubkey with a leading zero, which
      // nostr_dart's getPublicKey truncates; ephemeral keys must avoid them.
      for (var i = 0; i < 200; i++) {
        final key = NostrEventSigner.generateEphemeralKey();
        expect(pubOf(key), hasLength(64));
      }
      final r = rumor();
      for (var i = 0; i < 40; i++) {
        final wrap = GiftWrap.wrap(
          seal: GiftWrap.seal(
            sender: alice,
            rumor: r,
            recipientPubkey: bob.pubkey!,
            nowSecs: _now,
          ),
          recipientPubkey: bob.pubkey!,
          nowSecs: _now,
        );
        expect(GiftWrap.unwrap(recipient: bob, giftWrap: wrap).rumor.id, r.id);
      }
    });

    test('non-wrap kinds are rejected', () {
      final note = alice.signEvent(kind: 1, content: 'hi', tags: const [])!;
      expect(
        () => GiftWrap.unwrap(recipient: bob, giftWrap: note),
        throwsA(isA<GiftWrapException>()),
      );
    });
  });

  group('kind 10050 relay list', () {
    Map<String, dynamic> list(
      String priv,
      List<List<String>> tags, {
      int? createdAt,
    }) => NostrEventSigner.signEventJson(
      privateKeyHex: priv,
      kind: kDmRelayListKind,
      tags: tags,
      content: '',
      createdAt: createdAt,
    );

    test('parses relay tags of the newest list by the author', () {
      final old = list(bobKey, [
        ['relay', 'wss://old.example'],
      ], createdAt: 100);
      final current = list(bobKey, [
        ['relay', 'wss://inbox.example/'],
        ['relay', 'wss://inbox.example'],
        ['relay', 'ws://insecure.example'],
        ['relay', 'https://not-a-relay.example'],
        ['relay', 'wss://two.example/path'],
        ['r', 'wss://ignored.example'],
        ['relay'],
      ], createdAt: 200);
      final someoneElse = list(aliceKey, [
        ['relay', 'wss://alice.example'],
      ], createdAt: 300);
      expect(
        DmRelayList.parse([old, current, someoneElse], pubOf(bobKey)),
        ['wss://inbox.example', 'wss://two.example/path'],
      );
    });

    test('empty when there is no list; capped at maxRelays', () {
      expect(DmRelayList.parse(const [], pubOf(bobKey)), isEmpty);
      final many = list(bobKey, [
        for (var i = 0; i < 10; i++) ['relay', 'wss://r$i.example'],
      ]);
      expect(
        DmRelayList.parse([many], pubOf(bobKey)),
        hasLength(DmRelayList.maxRelays),
      );
    });

    test('buildTags', () {
      expect(DmRelayList.buildTags(['wss://a', 'wss://b']), [
        ['relay', 'wss://a'],
        ['relay', 'wss://b'],
      ]);
    });
  });
}
