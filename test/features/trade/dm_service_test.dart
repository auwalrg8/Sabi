import 'package:flutter_test/flutter_test.dart';
import 'package:sabi_wallet/features/trade/data/chat_settings.dart';
import 'package:sabi_wallet/features/trade/data/chat_store.dart';
import 'package:sabi_wallet/features/trade/data/dm_service.dart';
import 'package:sabi_wallet/features/trade/data/marketplace_service.dart';
import 'package:sabi_wallet/features/trade/domain/chat_message.dart';
import 'package:sabi_wallet/services/nostr/nip17_gift_wrap.dart';
import 'package:sabi_wallet/services/nostr/nostr_event_signer.dart';

import '../../services/nostr/dm_test_helpers.dart';

const _t0 = 1765000000;

ChatMessage _msg(
  String id, {
  String peer = 'peer',
  ChatStatus status = ChatStatus.received,
  int createdAt = _t0,
  bool outgoing = false,
  int seq = 0,
}) => ChatMessage(
  id: id,
  peer: peer,
  sender: outgoing ? 'me' : peer,
  content: 'hello $id',
  createdAt: createdAt,
  outgoing: outgoing,
  status: status,
  seq: seq,
);

void main() {
  group('ChatStore', () {
    test('dedupes by rumor id', () async {
      final store = ChatStore(MemoryChatKeyValue());
      expect(await store.add('me', _msg('a')), isTrue);
      expect(await store.add('me', _msg('a')), isFalse);
      expect(await store.add('me', _msg('b', createdAt: _t0 - 5)), isTrue);
      final all = await store.messages('me');
      expect(all.map((m) => m.id), ['b', 'a']); // oldest first
    });

    test('relay copy upgrades a local sending/failed message to sent', () async {
      final store = ChatStore(MemoryChatKeyValue());
      await store.put(
        'me',
        _msg('x', outgoing: true, status: ChatStatus.failed),
      );
      expect(
        await store.add('me', _msg('x', outgoing: true, status: ChatStatus.sent)),
        isFalse,
      );
      expect((await store.message('me', 'x'))!.status, ChatStatus.sent);
    });

    test('is scoped per own pubkey', () async {
      final store = ChatStore(MemoryChatKeyValue());
      await store.add('me', _msg('a'));
      expect(await store.messages('other'), isEmpty);
      await store.markRead('me', 'peer', 10);
      expect(await store.readState('other'), isEmpty);
      expect(await store.readState('me'), {'peer': 10});
    });

    test('read marks only move forward; seen wraps are capped', () async {
      final store = ChatStore(MemoryChatKeyValue());
      await store.markRead('me', 'p', 20);
      await store.markRead('me', 'p', 10);
      expect((await store.readState('me'))['p'], 20);
      await store.addSeenWraps('me', [
        for (var i = 0; i < ChatStore.maxSeenWraps + 10; i++) 'w$i',
      ]);
      final seen = await store.seenWraps('me');
      expect(seen, hasLength(ChatStore.maxSeenWraps));
      expect(seen.contains('w0'), isFalse);
      expect(seen.contains('w${ChatStore.maxSeenWraps + 9}'), isTrue);
    });

    test('conversations group by peer with unread from read marks', () {
      final conversations = ChatConversation.group(
        [
          _msg('1', peer: 'p1', createdAt: 10, seq: 1),
          _msg('2', peer: 'p2', createdAt: 30, seq: 2),
          _msg('3', peer: 'p1', createdAt: 20, outgoing: true, seq: 3),
        ],
        {'p2': 2},
      );
      expect(conversations.map((c) => c.peer), ['p2', 'p1']);
      expect(conversations[0].unread, isFalse);
      expect(conversations[1].unread, isTrue);
      expect(conversations[1].unreadCount, 1);
      expect(conversations[1].last.id, '3');
    });
  });

  group('NostrDmService', () {
    final alicePub = pubOf(aliceKey);
    final bobPub = pubOf(bobKey);
    const bobInbox = ['wss://bob-inbox.example'];
    final listing = ListingRef(
      address: '30402:$bobPub:spark',
      title: 'Tecno Spark 10',
    );

    late FakeDmRelays net;
    late int nowSecs;

    NostrDmService service(
      String key, {
      ChatStore? store,
      ChatSettingsStore? settings,
    }) => NostrDmService(
      relays: net,
      identity: KeyDmIdentity(key),
      store: store ?? ChatStore(MemoryChatKeyValue()),
      settings: settings ?? MemoryChatSettingsStore(),
      now: () => DateTime.fromMillisecondsSinceEpoch(nowSecs * 1000),
    );

    setUp(() {
      net = FakeDmRelays();
      nowSecs = _t0;
      // Bob has a kind 10050 list on the default relays.
      net.seed(
        NostrEventSigner.signEventJson(
          privateKeyHex: bobKey,
          kind: kDmRelayListKind,
          tags: DmRelayList.buildTags(bobInbox),
          content: '',
        ),
        kMarketplaceRelays,
      );
    });

    test('send: wrap to the recipient\'s 10050 relays, self-copy to '
        'defaults, relay list published once', () async {
      final alice = service(aliceKey);
      final prepared = await alice.prepare(
        peer: bobPub,
        text: '  Hi! Is this still available?  ',
        listing: listing,
      );
      expect(prepared.status, ChatStatus.sending);
      expect(prepared.content, 'Hi! Is this still available?');
      expect((await alice.loadMessages()).single.status, ChatStatus.sending);

      final sent = await alice.deliver(prepared);
      expect(sent.status, ChatStatus.sent);
      expect(sent.rumor, isNull);

      final wraps = [
        for (final p in net.published)
          if (p.event['kind'] == kGiftWrapKind) p,
      ];
      expect(wraps, hasLength(2));
      final toBob = wraps.firstWhere(
        (p) => (p.event['tags'] as List).first[1] == bobPub,
      );
      final toSelf = wraps.firstWhere(
        (p) => (p.event['tags'] as List).first[1] == alicePub,
      );
      expect(toBob.relays, bobInbox);
      expect(toSelf.relays, kMarketplaceRelays);

      // Alice had no kind 10050 list: one is published with the defaults.
      final lists = [
        for (final e in net.publishedOfKind(kDmRelayListKind))
          if (e['pubkey'] == alicePub) e,
      ];
      expect(lists, hasLength(1));
      expect(DmRelayList.parse(lists, alicePub), kMarketplaceRelays);

      // Not again on the next message.
      await alice.deliver(await alice.prepare(peer: bobPub, text: 'Second'));
      expect(
        net
            .publishedOfKind(kDmRelayListKind)
            .where((e) => e['pubkey'] == alicePub),
        hasLength(1),
      );
    });

    test('recipient syncs the message with its listing reference; sender '
        'self-copy dedupes', () async {
      final aliceStore = ChatStore(MemoryChatKeyValue());
      final alice = service(aliceKey, store: aliceStore);
      final sent = await alice.deliver(
        await alice.prepare(
          peer: bobPub,
          text: 'Last price?',
          listing: listing,
        ),
      );

      final bob = service(bobKey);
      final result = await bob.sync();
      expect(result.offline, isFalse);
      expect(result.received, 1);
      final got = (await bob.loadMessages()).single;
      expect(got.id, sent.id);
      expect(got.peer, alicePub);
      expect(got.outgoing, isFalse);
      expect(got.status, ChatStatus.received);
      expect(got.content, 'Last price?');
      expect(got.listingAddress, listing.address);
      expect(got.listingTitle, 'Tecno Spark 10');
      // Bob read from his 10050 relays plus the defaults.
      expect(
        net.fetches.last.relays.toSet(),
        {...bobInbox, ...kMarketplaceRelays},
      );

      // Second sync: nothing new, uses since = last sync - 2 days.
      nowSecs += 60;
      expect((await bob.sync()).received, 0);
      expect(
        net.fetches.last.filter['since'],
        _t0 - kGiftWrapTimeJitter.inSeconds,
      );

      // Alice's own sync sees the self-copy but stores no duplicate.
      final aliceFresh = service(aliceKey, store: aliceStore);
      await aliceFresh.sync();
      final mine = await aliceFresh.loadMessages();
      expect(mine, hasLength(1));
      expect(mine.single.status, ChatStatus.sent);
    });

    test('a lost local copy is restored from the self-copy', () async {
      final alice = service(aliceKey);
      await alice.deliver(await alice.prepare(peer: bobPub, text: 'Hello'));
      // New device / reinstall: empty store.
      final restored = service(aliceKey);
      expect((await restored.sync()).received, 1);
      final m = (await restored.loadMessages()).single;
      expect(m.outgoing, isTrue);
      expect(m.peer, bobPub);
      expect(m.status, ChatStatus.sent);
    });

    test('offline send fails and can be retried', () async {
      final alice = service(aliceKey);
      net.offline = true;
      final failed = await alice.deliver(
        await alice.prepare(peer: bobPub, text: 'Hi'),
      );
      expect(failed.status, ChatStatus.failed);
      expect(failed.rumor, isNotNull);
      expect((await alice.loadMessages()).single.status, ChatStatus.failed);
      expect((await alice.sync()).offline, isTrue);

      net.offline = false;
      final retried = await alice.deliver(failed);
      expect(retried.status, ChatStatus.sent);
      expect(retried.id, failed.id);
      expect(await alice.loadMessages(), hasLength(1));
    });

    test('rejects invalid input', () async {
      final alice = service(aliceKey);
      expect(
        () => alice.prepare(peer: alicePub, text: 'me'),
        throwsA(isA<DmException>()),
      );
      expect(
        () => alice.prepare(peer: bobPub, text: '   '),
        throwsA(isA<DmException>()),
      );
      expect(
        () => alice.prepare(peer: 'npub-ish', text: 'x'),
        throwsA(isA<DmException>()),
      );
      expect(
        () => alice.prepare(
          peer: bobPub,
          text: 'x' * (NostrDmService.maxLength + 1),
        ),
        throwsA(isA<DmException>()),
      );
      final noKey = NostrDmService(
        relays: net,
        identity: KeyDmIdentity(null),
        store: ChatStore(MemoryChatKeyValue()),
        settings: MemoryChatSettingsStore(),
      );
      expect(
        () => noKey.prepare(peer: bobPub, text: 'x'),
        throwsA(isA<DmException>()),
      );
    });

    test('group messages and other kinds are not mapped to 1:1 chats', () {
      final carolPub = pubOf(carolKey);
      DmRumor rumor(List<String> receivers, {int kind = kChatMessageKind}) =>
          DmRumor.fromJson({
            'pubkey': alicePub,
            'created_at': _t0,
            'kind': kind,
            'tags': [
              for (final r in receivers) ['p', r],
            ],
            'content': 'hi',
          });
      expect(
        NostrDmService.messageFromRumor(bobPub, rumor([bobPub])),
        isNotNull,
      );
      expect(
        NostrDmService.messageFromRumor(bobPub, rumor([bobPub, carolPub])),
        isNull,
      );
      expect(
        NostrDmService.messageFromRumor(bobPub, rumor([bobPub], kind: 15)),
        isNull,
      );
      expect(
        NostrDmService.messageFromRumor(alicePub, rumor([alicePub])),
        isNull,
      );
    });
  });
}
