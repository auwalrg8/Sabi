import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:sabi_wallet/services/nostr/nostr_event_signer.dart';
import 'package:sabi_wallet/services/nostr/relay_pool_manager.dart';

import 'dm_test_helpers.dart';

const _url = 'wss://auth-relay.example';

/// Scripted in-memory relay socket. [onMessage] sees every client frame
/// (decoded) and can answer with [send].
class FakeRelaySocket implements RelaySocket {
  FakeRelaySocket({this.challenge});

  final String? challenge;
  final _incoming = StreamController<dynamic>();
  final List<List<dynamic>> sent = [];
  void Function(FakeRelaySocket socket, List<dynamic> msg)? onMessage;

  @override
  Stream<dynamic> get stream => _incoming.stream;

  void send(List<dynamic> msg) => _incoming.add(jsonEncode(msg));

  @override
  void add(String data) {
    final msg = jsonDecode(data) as List<dynamic>;
    sent.add(msg);
    onMessage?.call(this, msg);
  }

  @override
  Future<void> close() => _incoming.close();

  List<List<dynamic>> framesOf(String type) => [
    for (final m in sent)
      if (m.first == type) m,
  ];
}

/// Relay that requires NIP-42 auth by [authedPubkey] for everything: REQ and
/// EVENT before auth are refused with `auth-required:`.
void Function(FakeRelaySocket, List<dynamic>) _strictRelay(
  Map<String, dynamic> stored, {
  List<String>? authed,
}) {
  final ok = authed ?? <String>[];
  return (socket, msg) {
    switch (msg.first) {
      case 'AUTH':
        final ev = msg[1] as Map<String, dynamic>;
        final valid =
            NostrEventSigner.verify(ev) &&
            ev['kind'] == kRelayAuthKind &&
            (ev['tags'] as List).any(
              (t) => t[0] == 'challenge' && t[1] == socket.challenge,
            );
        if (valid) ok.add(ev['pubkey'] as String);
        scheduleMicrotask(() => socket.send(['OK', ev['id'], valid, '']));
      case 'REQ':
        final subId = msg[1];
        if (subId.toString().startsWith('ping_')) return;
        scheduleMicrotask(() {
          if (ok.isEmpty) {
            socket.send(['CLOSED', subId, 'auth-required: DMs need auth']);
          } else {
            socket
              ..send(['EVENT', subId, stored])
              ..send(['EOSE', subId]);
          }
        });
      case 'EVENT':
        final ev = msg[1] as Map<String, dynamic>;
        scheduleMicrotask(
          () => socket.send(
            ok.isEmpty
                ? ['OK', ev['id'], false, 'auth-required: sign in first']
                : ['OK', ev['id'], true, ''],
          ),
        );
    }
  };
}

Future<void> _settle() async {
  for (var i = 0; i < 20; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  final alicePub = pubOf(aliceKey);
  final alice = KeyDmIdentity(aliceKey);
  final stored = NostrEventSigner.signEventJson(
    privateKeyHex: bobKey,
    kind: 1059,
    tags: [
      ['p', alicePub],
    ],
    content: 'wrapped',
  );

  late FakeRelaySocket socket;
  late RelayPoolManager pool;

  void setUpRelay({String? challenge = 'challenge-123'}) {
    socket = FakeRelaySocket(challenge: challenge);
    pool = RelayPoolManager.withConnector((url) async {
      expect(url, _url);
      // Relays send the challenge right after the connection opens.
      if (challenge != null) {
        scheduleMicrotask(() => socket.send(['AUTH', challenge]));
      }
      return socket;
    });
  }

  tearDown(() => pool.disconnect());

  test('challenge -> signed kind 22242 event with relay and challenge '
      'tags, sent before the REQ', () async {
    setUpRelay();
    socket.onMessage = _strictRelay(stored);
    await pool.connectRelays([_url]);
    await _settle();
    expect(socket.framesOf('AUTH'), isEmpty); // nothing without opt-in

    final events = await pool.fetch(
      filter: {
        'kinds': [1059],
        '#p': [alicePub],
      },
      relayUrls: [_url],
      waitForEose: true,
      timeoutSeconds: 3,
      auth: alice.signEvent,
    );

    final auth = socket.framesOf('AUTH').single[1] as Map<String, dynamic>;
    expect(auth['kind'], kRelayAuthKind);
    expect(auth['pubkey'], alicePub);
    expect(auth['content'], '');
    expect(auth['tags'], [
      ['relay', _url],
      ['challenge', 'challenge-123'],
    ]);
    expect(NostrEventSigner.verify(auth), isTrue);
    final types = socket.sent.map((m) => m.first).toList();
    expect(types.indexOf('AUTH'), lessThan(types.indexOf('REQ')));
    expect(events.single.id, stored['id']);
    expect(pool.getRelay(_url)!.authenticatedPubkey, alicePub);
  });

  test('auth-required CLOSED -> authenticate, then the REQ is retried '
      'once', () async {
    // The challenge comes only after the refused REQ.
    socket = FakeRelaySocket(challenge: 'late-challenge');
    final relay = _strictRelay(stored);
    socket.onMessage = (s, msg) {
      relay(s, msg);
      if (msg.first == 'REQ' && s.framesOf('REQ').length == 1) {
        scheduleMicrotask(() => s.send(['AUTH', 'late-challenge']));
      }
    };
    pool = RelayPoolManager.withConnector((_) async => socket);

    final events = await pool.fetch(
      filter: {
        'kinds': [1059],
      },
      relayUrls: [_url],
      waitForEose: true,
      timeoutSeconds: 3,
      auth: alice.signEvent,
    );

    final reqs = socket.framesOf('REQ');
    expect(reqs, hasLength(2));
    expect(reqs[0][1], reqs[1][1]); // same subscription id
    expect(socket.framesOf('AUTH'), hasLength(1));
    expect((socket.framesOf('AUTH').single[1] as Map)['tags'], [
      ['relay', _url],
      ['challenge', 'late-challenge'],
    ]);
    expect(events.single.id, stored['id']);
  });

  test('publish: OK false auth-required -> authenticate and re-send the '
      'event once', () async {
    socket = FakeRelaySocket(challenge: 'pub-challenge');
    final relay = _strictRelay(stored);
    socket.onMessage = (s, msg) {
      relay(s, msg);
      if (msg.first == 'EVENT' && s.framesOf('EVENT').length == 1) {
        scheduleMicrotask(() => s.send(['AUTH', 'pub-challenge']));
      }
    };
    pool = RelayPoolManager.withConnector((_) async => socket);

    final event = NostrEventSigner.signEventJson(
      privateKeyHex: aliceKey,
      kind: 1059,
      tags: const [],
      content: 'x',
    );
    final sent = await pool.publish(
      event,
      relayUrls: [_url],
      auth: alice.signEvent,
    );
    expect(sent, 1);
    expect(socket.framesOf('EVENT'), hasLength(2));
    expect(socket.framesOf('AUTH'), hasLength(1));
  });

  test('without the opt-in no AUTH is ever sent', () async {
    setUpRelay();
    socket.onMessage = _strictRelay(stored);

    final events = await pool.fetch(
      filter: {
        'kinds': [1059],
      },
      relayUrls: [_url],
      waitForEose: true,
      timeoutSeconds: 2,
    );
    expect(events, isEmpty); // refused, treated as end of stored events
    final sent = await pool.publish(stored, relayUrls: [_url]);
    expect(sent, 1); // written to the socket (OK not awaited without auth)
    await _settle();
    expect(socket.framesOf('AUTH'), isEmpty);
    expect(socket.framesOf('REQ'), hasLength(1)); // no retry
    expect(socket.framesOf('EVENT'), hasLength(1));
  });

  test('a rejected AUTH ends the waiting request', () async {
    setUpRelay();
    socket.onMessage = (s, msg) {
      if (msg.first == 'AUTH') {
        final ev = msg[1] as Map<String, dynamic>;
        scheduleMicrotask(
          () => s.send(['OK', ev['id'], false, 'restricted: not allowed']),
        );
      } else if (msg.first == 'REQ') {
        scheduleMicrotask(
          () => s.send(['CLOSED', msg[1], 'auth-required: sign in']),
        );
      }
    };
    final events = await pool.fetch(
      filter: {
        'kinds': [1059],
      },
      relayUrls: [_url],
      waitForEose: true,
      timeoutSeconds: 3,
      auth: alice.signEvent,
    );
    expect(events, isEmpty);
    expect(socket.framesOf('AUTH'), hasLength(1));
    expect(socket.framesOf('REQ'), hasLength(1));
  });
}
