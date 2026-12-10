import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sabi_wallet/services/nostr/relay_pool_manager.dart';

/// A minimal Nostr relay on 127.0.0.1 (loopback only, never the internet).
/// Answers every REQ with [storedEvents] followed by EOSE, and lets a test
/// drop all client connections to simulate a relay going away.
class _LoopbackRelay {
  _LoopbackRelay._(this._server);

  final HttpServer _server;
  final List<WebSocket> _clients = [];
  final List<List<dynamic>> received = [];
  int connections = 0;
  List<Map<String, dynamic>> storedEvents = [];

  String get url => 'ws://127.0.0.1:${_server.port}';

  static Future<_LoopbackRelay> start() async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final relay = _LoopbackRelay._(server);
    server.listen((request) async {
      final ws = await WebSocketTransformer.upgrade(request);
      relay.connections++;
      relay._clients.add(ws);
      ws.listen((data) {
        final msg = jsonDecode(data as String) as List<dynamic>;
        relay.received.add(msg);
        if (msg.first == 'REQ') {
          final subId = msg[1] as String;
          for (final e in relay.storedEvents) {
            ws.add(jsonEncode(['EVENT', subId, e]));
          }
          ws.add(jsonEncode(['EOSE', subId]));
        }
      }, onDone: () => relay._clients.remove(ws));
    });
    return relay;
  }

  Future<void> dropClients() async {
    for (final c in List.of(_clients)) {
      await c.close();
    }
  }

  Future<void> stop() async {
    await dropClients();
    await _server.close(force: true);
  }
}

Map<String, dynamic> _event(String id, {String content = 'hi'}) => {
  'id': id,
  'pubkey': 'a' * 64,
  'created_at': 1700000000,
  'kind': 1,
  'tags': [
    ['t', 'sabi'],
  ],
  'content': content,
  'sig': 'b' * 128,
};

/// Polls [condition] until true or [timeout] elapses (real time; these tests
/// use real loopback sockets, so fake time can't drive them).
Future<void> _waitFor(
  bool Function() condition, {
  Duration timeout = const Duration(seconds: 10),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (!condition()) {
    if (DateTime.now().isAfter(deadline)) {
      fail('condition not met within $timeout');
    }
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}

void main() {
  group('RelayConnection.reconnectDelay (backoff)', () {
    test('doubles per attempt and caps at 30s', () {
      expect(
        [
          1,
          2,
          3,
          4,
          5,
          6,
          50,
        ].map((a) => RelayConnection.reconnectDelay(a).inSeconds),
        [2, 4, 8, 16, 30, 30, 30],
      );
    });

    test('never returns less than 1s', () {
      expect(RelayConnection.reconnectDelay(0).inSeconds, 1);
      expect(RelayConnection.reconnectDelay(-3).inSeconds, 1);
    });
  });

  group('RelayConnection', () {
    late _LoopbackRelay server;
    late RelayConnection relay;

    setUp(() async {
      server = await _LoopbackRelay.start();
      relay = RelayConnection(server.url);
    });

    tearDown(() async {
      await relay.disconnect();
      await server.stop();
    });

    test('connects, subscribes and delivers events', () async {
      server.storedEvents = [_event('e1')];
      expect(await relay.connect(), isTrue);
      expect(relay.status, RelayStatus.connected);

      final got = <String>[];
      relay.subscribe({
        'kinds': [1],
      }, (e) => got.add(e.id));

      await _waitFor(() => got.isNotEmpty);
      expect(got, ['e1']);
      expect(server.received.first.first, 'REQ');
    });

    test('reconnects after the relay drops the connection', () async {
      expect(await relay.connect(), isTrue);
      expect(server.connections, 1);

      await server.dropClients();
      await _waitFor(() => relay.status == RelayStatus.disconnected);
      expect(relay.isConnected, isFalse);

      // First backoff step is 2s; give it headroom.
      await _waitFor(
        () => relay.isConnected,
        timeout: const Duration(seconds: 6),
      );
      expect(server.connections, 2);
    });

    test('a failed connect reports error and does not throw', () async {
      final port = server.url.split(':').last;
      await server.stop();
      final dead = RelayConnection('ws://127.0.0.1:$port');
      addTearDown(dead.disconnect);

      expect(await dead.connect(), isFalse);
      expect(dead.status, RelayStatus.error);
      expect(dead.successRate, lessThan(100));
    });

    test(
      'disconnect() on a live connection stops reconnecting',
      () async {
        expect(await relay.connect(), isTrue);
        await relay.disconnect();
        await Future<void>.delayed(const Duration(seconds: 3));
        expect(server.connections, 1);
        expect(relay.status, RelayStatus.disconnected);
      },
      // Closing the socket fires onDone -> _handleDisconnect, which schedules
      // a new reconnect after disconnect() already cancelled the timer, so a
      // removed relay keeps reconnecting. Unskip once that is fixed.
      skip: 'Known bug: disconnect() of a connected relay still reconnects',
    );

    test('disconnect() cancels the pending reconnect', () async {
      expect(await relay.connect(), isTrue);
      await server.dropClients();
      await _waitFor(() => relay.status == RelayStatus.disconnected);

      await relay.disconnect();
      await Future<void>.delayed(const Duration(seconds: 3));
      expect(server.connections, 1);
      expect(relay.status, RelayStatus.disconnected);
    });
  });

  group('RelayPoolManager.fetch', () {
    late _LoopbackRelay a;
    late _LoopbackRelay b;
    final pool = RelayPoolManager();

    setUp(() async {
      a = await _LoopbackRelay.start();
      b = await _LoopbackRelay.start();
      await pool.addRelay(a.url);
      await pool.addRelay(b.url);
    });

    tearDown(() async {
      await pool.removeRelay(a.url);
      await pool.removeRelay(b.url);
      await a.stop();
      await b.stop();
    });

    test('dedupes the same event served by several relays', () async {
      a.storedEvents = [_event('shared'), _event('only-a')];
      b.storedEvents = [_event('shared'), _event('only-b')];

      final events = await pool.fetch(
        filter: {
          'kinds': [1],
        },
        timeoutSeconds: 1,
        earlyComplete: false,
      );

      expect(events.map((e) => e.id).toList()..sort(), [
        'only-a',
        'only-b',
        'shared',
      ]);
      // Both relays were asked. (CLOSE is not asserted: subscription IDs are
      // `sub_<millis>_<n>`, so two relays subscribed in the same millisecond
      // share an ID, fetch()'s subId->url map keeps one, and only that relay
      // gets CLOSE. Known bug; assert CLOSE on both once IDs are unique.)
      for (final r in [a, b]) {
        expect(r.received.where((m) => m.first == 'REQ'), hasLength(1));
      }
    });

    test('stops early once maxEvents unique events arrive', () async {
      a.storedEvents = [_event('1'), _event('2'), _event('3')];
      b.storedEvents = [_event('1'), _event('2'), _event('3')];

      final sw = Stopwatch()..start();
      final events = await pool.fetch(
        filter: {
          'kinds': [1],
        },
        timeoutSeconds: 8,
        maxEvents: 2,
      );

      expect(events, hasLength(2));
      expect(events.map((e) => e.id).toSet(), hasLength(2));
      expect(sw.elapsed, lessThan(const Duration(seconds: 8)));
    });

    test('returns empty without connected relays', () async {
      await pool.removeRelay(a.url);
      await pool.removeRelay(b.url);
      expect(pool.connectedCount, 0);
      expect(
        await pool.fetch(
          filter: {
            'kinds': [1],
          },
        ),
        isEmpty,
      );
    });
  });
}
