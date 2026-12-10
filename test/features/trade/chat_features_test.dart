import 'package:flutter_test/flutter_test.dart';
import 'package:sabi_wallet/features/trade/data/chat_background_sync.dart';
import 'package:sabi_wallet/features/trade/data/chat_notifications.dart';
import 'package:sabi_wallet/features/trade/data/chat_settings.dart';
import 'package:sabi_wallet/features/trade/data/chat_store.dart';
import 'package:sabi_wallet/features/trade/data/dm_service.dart';
import 'package:sabi_wallet/features/trade/data/marketplace_service.dart';
import 'package:sabi_wallet/features/trade/domain/chat_message.dart';
import 'package:sabi_wallet/features/trade/domain/phone_number.dart';
import 'package:sabi_wallet/features/trade/data/marketplace_prefs.dart';
import 'package:sabi_wallet/features/trade/presentation/providers/chat_providers.dart';
import 'package:sabi_wallet/features/trade/presentation/providers/marketplace_providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sabi_wallet/services/nostr/nip17_gift_wrap.dart';
import 'package:sabi_wallet/services/nostr/nostr_event_signer.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../services/nostr/dm_test_helpers.dart';
import 'fake_dm_service.dart';

const _t0 = 1765000000;
final _peerA = 'a' * 64;
final _peerB = 'b' * 64;

ChatMessage _in(
  String id, {
  String? peer,
  int createdAt = _t0,
  String content = 'hello',
  int seq = 0,
}) => ChatMessage(
  id: id,
  peer: peer ?? _peerA,
  sender: peer ?? _peerA,
  content: content,
  createdAt: createdAt,
  outgoing: false,
  status: ChatStatus.received,
  seq: seq,
);

ChatMessage _out(String id, {String? peer, int createdAt = _t0, int seq = 0}) =>
    ChatMessage(
      id: id,
      peer: peer ?? _peerA,
      sender: 'me',
      content: 'mine $id',
      createdAt: createdAt,
      outgoing: true,
      status: ChatStatus.sent,
      seq: seq,
    );

Future<int> _unread(ChatStore store, String peer) async {
  final c = ChatConversation.group(
    await store.messages('me'),
    await store.readState('me'),
  );
  return c
      .where((x) => x.peer == peer)
      .fold<int>(0, (s, x) => s + x.unreadCount);
}

void main() {
  group('Read state (local seq)', () {
    test('seq increases monotonically in arrival order', () async {
      final store = ChatStore(MemoryChatKeyValue());
      final a = await store.insert('me', _in('a', createdAt: _t0 + 100));
      final b = await store.insert('me', _in('b', createdAt: _t0)); // older
      expect(a!.seq, 1);
      expect(b!.seq, 2);
      expect(await store.insert('me', _in('a')), isNull); // dedupe
      final c = await store.put('me', _out('c'));
      expect(c.seq, 3);
    });

    test('a late-arriving message with an older timestamp is unread', () async {
      final store = ChatStore(MemoryChatKeyValue());
      final first = await store.insert('me', _in('new', createdAt: _t0 + 500));
      await store.markRead('me', _peerA, first!.seq);
      expect(await _unread(store, _peerA), 0);

      // Arrives later (e.g. relay delay / gift wrap jitter) but was written
      // earlier: a timestamp-based read mark would hide it.
      await store.insert('me', _in('late', createdAt: _t0 - 3600));
      expect(await _unread(store, _peerA), 1);
      final conv =
          ChatConversation.group(
            await store.messages('me'),
            await store.readState('me'),
          ).single;
      expect(conv.messages.first.id, 'late'); // still shown in time order
    });

    test('opening a thread marks everything stored so far as read', () async {
      final dm = FakeDmService(
        myPubkey: 'me',
        messages: [
          _in('1', createdAt: _t0),
          _in('2', createdAt: _t0 + 1),
          _in('3', peer: _peerB),
        ],
      );
      final container = ProviderContainer(
        overrides: [
          dmServiceProvider.overrideWithValue(dm),
          chatSettingsStoreProvider.overrideWithValue(
            MemoryChatSettingsStore(),
          ),
          marketplacePrefsProvider.overrideWithValue(
            MemoryMarketplacePrefs(accepted: true),
          ),
          marketplaceIdentityProvider.overrideWith(
            (ref) async =>
                const MarketplaceIdentity(pubkey: 'me', canSign: true),
          ),
        ],
      );
      addTearDown(container.dispose);
      // The controller is rebuilt once the identity has loaded.
      await container.read(marketplaceIdentityProvider.future);
      container.read(chatControllerProvider);
      await Future<void>.delayed(Duration.zero);
      final chat = container.read(chatControllerProvider.notifier);
      await chat.load();
      expect(container.read(chatUnreadCountProvider), 3);
      await chat.markRead(_peerA);
      expect(dm.read[_peerA], 2);
      expect(container.read(chatUnreadCountProvider), 1);
    });

    test('sent messages are never unread', () async {
      final store = ChatStore(MemoryChatKeyValue());
      await store.put('me', _out('o1'));
      await store.insert('me', _out('o2', createdAt: _t0 + 5));
      expect(await _unread(store, _peerA), 0);
      expect(
        buildChatNotifications(
          newMessages: await store.messages('me'),
          readUpToSeq: const {},
          names: const {},
          previews: true,
        ),
        isEmpty,
      );
    });

    test(
      'migrates schema 1 data: seqs assigned, read timestamps kept',
      () async {
        final kv = MemoryChatKeyValue();
        // Old layout: no seq, per-peer read timestamp (seconds).
        for (final m in [
          _in('old1', createdAt: _t0),
          _in('old2', createdAt: _t0 + 10),
          _in('old3', createdAt: _t0 + 20),
          _in('b1', peer: _peerB, createdAt: _t0 + 5),
        ]) {
          kv.data['msg|me|${m.id}'] = m.toJson();
        }
        kv.data['meta|me|read'] = {_peerA: _t0 + 10};

        final store = ChatStore(kv);
        final all = await store.messages('me');
        expect(all.map((m) => m.seq).toSet(), {1, 2, 3, 4});
        expect(kv.data['meta|me|schema'], ChatStore.schemaVersion);
        final read = await store.readState('me');
        // old1 and old2 were read (<= timestamp), old3 was not.
        final old2 = all.firstWhere((m) => m.id == 'old2');
        expect(read[_peerA], old2.seq);
        expect(await _unread(store, _peerA), 1);
        expect(await _unread(store, _peerB), 1);
        // New messages continue after the migrated ones.
        final next = await store.insert('me', _in('n', createdAt: _t0 - 99));
        expect(next!.seq, 5);
        // Running again does not reassign.
        final again = await ChatStore(kv).messages('me');
        expect(
          {for (final m in again) m.id: m.seq},
          {
            for (final m in [...all, next]) m.id: m.seq,
          },
        );
      },
    );
  });

  group('Notification text', () {
    final msgs = [
      _in('1', content: 'Is the phone still available?', seq: 1),
      _in('2', content: 'I can pay 50k', seq: 2),
    ];

    test('without previews: who it is from, never the content', () {
      final n =
          buildChatNotifications(
            newMessages: msgs,
            readUpToSeq: const {},
            names: {_peerA: 'Musa'},
            previews: false,
          ).single;
      expect(n.title, 'New message from Musa');
      expect(n.body, isNot(contains('available')));
      expect(n.body, isNot(contains('50k')));
      expect(n.body, contains('2 new messages'));
      expect(n.id, chatNotificationId(_peerA));
    });

    test('unknown name falls back to a short npub', () {
      final n =
          buildChatNotifications(
            newMessages: [msgs.first],
            readUpToSeq: const {},
            names: const {},
            previews: false,
          ).single;
      expect(n.title, startsWith('New message from npub1'));
      expect(n.title, contains('…'));
      expect(n.title.length, lessThan(40));
      expect(n.body, 'Tap to read it.');
    });

    test('with previews: newest message text', () {
      final n =
          buildChatNotifications(
            newMessages: msgs,
            readUpToSeq: const {},
            names: const {},
            previews: true,
          ).single;
      expect(n.body, '(2) I can pay 50k');
    });

    test('read, outgoing and muted messages are skipped', () {
      expect(
        buildChatNotifications(
          newMessages: [msgs.first, _out('o', seq: 3)],
          readUpToSeq: {_peerA: 1},
          names: const {},
          previews: true,
        ),
        isEmpty,
      );
      expect(
        buildChatNotifications(
          newMessages: msgs,
          readUpToSeq: const {},
          names: const {},
          previews: false,
          muted: {_peerA},
        ),
        isEmpty,
      );
    });

    test('one notification per conversation; payload opens Messages', () {
      final out = buildChatNotifications(
        newMessages: [...msgs, _in('3', peer: _peerB, seq: 3)],
        readUpToSeq: const {},
        names: const {},
        previews: false,
      );
      expect(out, hasLength(2));
      expect(out.map((n) => n.id).toSet(), hasLength(2));
      expect(isOpenMessagesPayload({'action': kOpenMessagesAction}), isTrue);
      expect(chatNotificationPayload(), isNot(contains(_peerA)));
    });

    test('background check: only new unread incoming messages', () async {
      final dm = FakeDmService(myPubkey: 'me');
      dm.incoming.add(_in('x', content: 'secret text'));
      final out = await ChatBackgroundSync.check(
        service: dm,
        store: ChatStore(MemoryChatKeyValue()),
        me: 'me',
        settings: const ChatSettings(notificationsChoice: true),
      );
      expect(out.single.body, isNot(contains('secret')));
      // Nothing new on the next run.
      expect(
        await ChatBackgroundSync.check(
          service: dm,
          store: ChatStore(MemoryChatKeyValue()),
          me: 'me',
          settings: const ChatSettings(notificationsChoice: true),
        ),
        isEmpty,
      );
    });
  });

  group('Chat settings', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    test('defaults: notifications off until first DM, previews off, '
        'publish relays on', () async {
      final s = await SharedPrefsChatSettingsStore().load();
      expect(s.notificationsEnabled, isFalse);
      expect(s.previews, isFalse);
      expect(s.publishDmRelays, isTrue);
      await SharedPrefsChatSettingsStore().markActivity();
      expect(
        (await SharedPrefsChatSettingsStore().load()).notificationsEnabled,
        isTrue,
      );
    });

    test('choices persist across store instances', () async {
      final store = SharedPrefsChatSettingsStore();
      await store.markActivity();
      await store.setNotifications(false);
      await store.setPreviews(true);
      await store.setPublishDmRelays(false);
      await store.setMutedPeers({_peerB, _peerA});
      final s = await SharedPrefsChatSettingsStore().load();
      expect(s.notificationsEnabled, isFalse, reason: 'explicit off wins');
      expect(s.previews, isTrue);
      expect(s.publishDmRelays, isFalse);
      expect(s.mutedPeers, {_peerA, _peerB});
    });

    test('controller applies the schedule and asks permission when turned '
        'on', () async {
      final store = MemoryChatSettingsStore();
      final scheduler = FakeChatScheduler();
      final container = ProviderContainer(
        overrides: [
          chatSettingsStoreProvider.overrideWithValue(store),
          chatBackgroundSchedulerProvider.overrideWithValue(scheduler),
        ],
      );
      addTearDown(container.dispose);
      final c = container.read(chatSettingsControllerProvider.notifier);
      await c.load();
      expect(scheduler.applied.last, isFalse);
      await c.setNotifications(true);
      expect(scheduler.applied.last, isTrue);
      expect(scheduler.permissionRequests, 1);
      await c.setPreviews(true);
      await c.setPublishDmRelays(false);
      expect(store.value.previews, isTrue);
      expect(store.value.publishDmRelays, isFalse);
      expect(container.read(chatSettingsControllerProvider)!.previews, isTrue);
    });
  });

  group('NostrDmService relay list opt-out and NIP-42', () {
    late FakeDmRelays net;
    final bobPub = pubOf(bobKey);
    final alicePub = pubOf(aliceKey);

    setUp(() {
      net = FakeDmRelays();
      net.seed(
        NostrEventSigner.signEventJson(
          privateKeyHex: bobKey,
          kind: kDmRelayListKind,
          tags: DmRelayList.buildTags(const ['wss://bob-inbox.example']),
          content: '',
        ),
        kMarketplaceRelays,
      );
    });

    NostrDmService alice(ChatSettingsStore settings) => NostrDmService(
      relays: net,
      identity: KeyDmIdentity(aliceKey),
      store: ChatStore(MemoryChatKeyValue()),
      settings: settings,
    );

    test(
      '"Publish my DM relays automatically" off: no kind 10050 ever',
      () async {
        final settings = MemoryChatSettingsStore(
          const ChatSettings(publishDmRelays: false),
        );
        final svc = alice(settings);
        for (final text in ['one', 'two']) {
          final sent = await svc.deliver(
            await svc.prepare(peer: bobPub, text: text),
          );
          expect(sent.status, ChatStatus.sent);
        }
        expect(
          net
              .publishedOfKind(kDmRelayListKind)
              .where((e) => e['pubkey'] == alicePub),
          isEmpty,
        );
        expect(settings.value.hasActivity, isTrue);
      },
    );

    test('on (default): published once', () async {
      final svc = alice(MemoryChatSettingsStore());
      await svc.deliver(await svc.prepare(peer: bobPub, text: 'one'));
      expect(
        net
            .publishedOfKind(kDmRelayListKind)
            .where((e) => e['pubkey'] == alicePub),
        hasLength(1),
      );
    });

    test('every DM relay fetch and publish opts into NIP-42 auth', () async {
      final svc = alice(MemoryChatSettingsStore());
      await svc.deliver(await svc.prepare(peer: bobPub, text: 'hi'));
      await svc.sync();
      expect(net.fetchAuth, isNotEmpty);
      expect(net.publishAuth, isNotEmpty);
      expect(net.fetchAuth, everyElement(isTrue));
      expect(net.publishAuth, everyElement(isTrue));
    });
  });

  group('PhoneNumber.findAll (typed numbers in chat)', () {
    List<String> found(String text) =>
        PhoneNumber.findAll(text).map((m) => m.e164).toList();

    test('finds common Nigerian and international forms', () {
      expect(found('Call me on 0803 123 4567 pls'), ['+2348031234567']);
      expect(found('08031234567'), ['+2348031234567']);
      expect(found('0803-123-4567.'), ['+2348031234567']);
      expect(found('WhatsApp +234 803 123 4567'), ['+2348031234567']);
      expect(found('2348031234567'), ['+2348031234567']);
      expect(found('+234 (0) 803 123 4567'), ['+2348031234567']);
      expect(found('UK: +44 7700 900123'), ['+447700900123']);
      expect(found('0803 123 4567 or 0701 234 5678'), [
        '+2348031234567',
        '+2347012345678',
      ]);
    });

    test('positions cover the number exactly', () {
      const text = 'Call 0803 123 4567 now';
      final m = PhoneNumber.findAll(text).single;
      expect(text.substring(m.start, m.end), '0803 123 4567');
    });

    test('no false positives on amounts, ids and other digit runs', () {
      for (final text in [
        'Price is 25000 naira',
        'I can pay ₦80312345 for it',
        'N 08031234567', // currency before
        '08031234567 sats',
        'Send 12,500,000 NGN',
        'Order #08031234567',
        'Ref ABC08031234567',
        'Invoice 080312345678901234',
        'Date 2025-12-01, room 1203',
        '1.0803123456',
        'lnbc08031234567',
        'Version 0803.123.4567.8',
        '12345',
        '+0 803 123 4567',
      ]) {
        expect(found(text), isEmpty, reason: text);
      }
    });
  });
}
