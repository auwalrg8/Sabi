import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'models/models.dart';
import 'package:sabi_wallet/core/services/logger_service.dart';

/// Relay connection status
enum RelayStatus { connecting, connected, disconnected, error }

/// Signs a Nostr event with the user's identity (same shape as
/// `NostrProfileService.signEvent` / `NostrDmIdentity.signEvent`). Passed per
/// call to opt into NIP-42 relay authentication; returns null when signing is
/// not possible.
typedef RelayAuthSigner =
    Map<String, dynamic>? Function({
      required int kind,
      required String content,
      required List<List<String>> tags,
      int? createdAt,
    });

/// NIP-42 client authentication event kind.
const int kRelayAuthKind = 22242;

/// Minimal websocket used by [RelayConnection] (a real [WebSocket] in the
/// app, a fake in tests).
abstract class RelaySocket {
  Stream<dynamic> get stream;
  void add(String data);
  Future<void> close();
}

/// Opens a [RelaySocket] to a relay URL.
typedef RelaySocketConnector = Future<RelaySocket> Function(String url);

class _IoRelaySocket implements RelaySocket {
  _IoRelaySocket(this._ws);
  final WebSocket _ws;
  @override
  Stream<dynamic> get stream => _ws;
  @override
  void add(String data) => _ws.add(data);
  @override
  Future<void> close() => _ws.close();
}

Future<RelaySocket> _ioConnect(String url) async => _IoRelaySocket(
  await WebSocket.connect(url).timeout(
    const Duration(seconds: 5),
    onTimeout: () => throw TimeoutException('Connection timeout'),
  ),
);

/// An auth-enabled subscription (kept so it can be re-sent after NIP-42
/// authentication).
class _AuthSub {
  _AuthSub(this.filter, this.signer);
  final Map<String, dynamic> filter;
  final RelayAuthSigner signer;
  bool retried = false;

  /// Closed with `auth-required:`, waiting for authentication.
  bool waiting = false;
}

/// An auth-enabled publish waiting for the relay's OK.
class _AuthPublish {
  _AuthPublish(this.event, this.signer);
  final Map<String, dynamic> event;
  final RelayAuthSigner signer;
  final Completer<bool> result = Completer<bool>();
  bool retried = false;
  bool waiting = false;
}

/// Individual relay connection with health monitoring
class RelayConnection {
  final String url;
  final RelaySocketConnector _connector;
  RelaySocket? _socket;
  RelayStatus _status = RelayStatus.disconnected;
  DateTime? _lastConnected;
  DateTime? _lastMessageReceived;
  int _reconnectAttempts = 0;
  int _successfulRequests = 0;
  int _failedRequests = 0;
  final List<int> _latencyMs = [];
  Timer? _pingTimer;
  Timer? _reconnectTimer;

  // Subscription management
  final Map<String, Function(NostrEvent)> _subscriptions = {};
  final Map<String, void Function()> _eoseHandlers = {};
  final StreamController<NostrEvent> _eventController =
      StreamController.broadcast();

  // NIP-42 state. Authentication happens only for calls that pass a
  // [RelayAuthSigner] (opt-in, e.g. the DM relays), never automatically.
  String? _challenge;
  String? _authedPubkey;
  String? _authEventId;
  Timer? _authTimeout;
  final Map<String, _AuthSub> _authSubs = {};
  final Map<String, _AuthPublish> _authPublishes = {};

  /// How long to wait for the relay's OK to our AUTH event before retrying
  /// the pending requests anyway.
  static Duration authOkTimeout = const Duration(seconds: 4);

  /// How long an auth-enabled publish waits for the relay's OK. Without an
  /// answer the event counts as sent (same as publishes without auth).
  static Duration publishOkTimeout = const Duration(seconds: 6);

  RelayConnection(this.url, {RelaySocketConnector? connector})
    : _connector = connector ?? _ioConnect;

  /// Pubkey this connection authenticated as (NIP-42), if any.
  String? get authenticatedPubkey => _authedPubkey;

  /// Exponential reconnect backoff for the given 1-based [attempt]:
  /// 2s, 4s, 8s, 16s, then capped at 30s.
  static Duration reconnectDelay(int attempt) =>
      Duration(seconds: (1 << attempt.clamp(0, 5)).clamp(1, 30));

  RelayStatus get status => _status;
  bool get isConnected => _status == RelayStatus.connected && _socket != null;
  Stream<NostrEvent> get eventStream => _eventController.stream;
  DateTime? get lastConnected => _lastConnected;
  DateTime? get lastMessageReceived => _lastMessageReceived;

  /// Average latency in milliseconds
  double get avgLatencyMs {
    if (_latencyMs.isEmpty) return 999;
    return _latencyMs.reduce((a, b) => a + b) / _latencyMs.length;
  }

  /// Success rate (0-100)
  double get successRate {
    final total = _successfulRequests + _failedRequests;
    if (total == 0) return 100;
    return (_successfulRequests / total) * 100;
  }

  /// Health score (0-100) based on latency and success rate
  double get healthScore {
    final latencyScore = (1000 - avgLatencyMs.clamp(0, 1000)) / 10; // 0-100
    return (latencyScore + successRate) / 2;
  }

  /// Connect to the relay
  Future<bool> connect() async {
    if (isConnected) return true;
    _closing = false;

    _status = RelayStatus.connecting;
    final startTime = DateTime.now();

    try {
      _socket = await _connector(url);
      _challenge = null;
      _authedPubkey = null;
      _authEventId = null;

      _status = RelayStatus.connected;
      _lastConnected = DateTime.now();
      _reconnectAttempts = 0;

      // Record connection latency
      final latency = DateTime.now().difference(startTime).inMilliseconds;
      _recordLatency(latency);

      LoggerService.info('Connected to $url (${latency}ms)');

      // Listen for messages
      _socket!.stream.listen(
        _handleMessage,
        onError: (error) {
          LoggerService.error('Relay error ($url): $error');
          _handleDisconnect();
        },
        onDone: () {
          LoggerService.debug('Relay disconnected: $url');
          _handleDisconnect();
        },
        cancelOnError: false,
      );

      // Start ping timer to keep connection alive
      _startPingTimer();

      return true;
    } catch (e) {
      _status = RelayStatus.error;
      _failedRequests++;
      LoggerService.error('Failed to connect to $url: $e');
      _scheduleReconnect();
      return false;
    }
  }

  /// Set by [disconnect] (until the next [connect]) so closing the socket
  /// does not schedule a reconnect.
  bool _closing = false;

  /// Disconnect from the relay
  Future<void> disconnect() async {
    _closing = true;
    _pingTimer?.cancel();
    _reconnectTimer?.cancel();
    _authTimeout?.cancel();
    _subscriptions.clear();
    _eoseHandlers.clear();
    _authSubs.clear();
    for (final p in _authPublishes.values) {
      if (!p.result.isCompleted) p.result.complete(false);
    }
    _authPublishes.clear();

    if (_socket != null) {
      try {
        await _socket!.close();
      } catch (_) {}
      _socket = null;
    }
    _status = RelayStatus.disconnected;
    _reconnectTimer?.cancel();
  }

  static int _subCounter = 0;

  /// Send a REQ message to subscribe to events.
  ///
  /// [onEose] is called once when the relay sends EOSE (end of stored events)
  /// for this subscription.
  ///
  /// With [auth], the connection answers NIP-42 challenges with that signer
  /// for this subscription: it authenticates first if the relay already sent
  /// a challenge, and re-sends the REQ once after a `CLOSED` with an
  /// `auth-required:` reason. Without it, no AUTH is ever sent.
  String subscribe(
    Map<String, dynamic> filter,
    Function(NostrEvent) onEvent, {
    void Function()? onEose,
    RelayAuthSigner? auth,
  }) {
    final subId =
        'sub_${DateTime.now().millisecondsSinceEpoch}_${_subCounter++}';
    _subscriptions[subId] = onEvent;
    if (onEose != null) _eoseHandlers[subId] = onEose;
    if (auth != null) {
      _authSubs[subId] = _AuthSub(filter, auth);
      if (isConnected && _challenge != null && _authedPubkey == null) {
        _authenticate(auth);
      }
    }

    if (isConnected) {
      final req = jsonEncode(['REQ', subId, filter]);
      _socket!.add(req);
    }

    return subId;
  }

  /// Unsubscribe from a subscription
  void unsubscribe(String subId) {
    _subscriptions.remove(subId);
    _eoseHandlers.remove(subId);
    _authSubs.remove(subId);

    if (isConnected) {
      final close = jsonEncode(['CLOSE', subId]);
      _socket!.add(close);
    }
  }

  /// Publish an event.
  ///
  /// Without [auth] this returns true once the event was written to the
  /// socket (the relay's OK is not awaited). With [auth] (NIP-42 opt-in) it
  /// authenticates first when the relay sent a challenge, waits for the OK
  /// (up to [publishOkTimeout]; no answer counts as sent), and after an
  /// `auth-required:` rejection authenticates and re-sends the event once.
  Future<bool> publish(
    Map<String, dynamic> event, {
    RelayAuthSigner? auth,
  }) async {
    if (!isConnected) return false;
    if (auth != null) return _publishWithAuth(event, auth);

    try {
      final eventMsg = jsonEncode(['EVENT', event]);
      _socket!.add(eventMsg);
      _successfulRequests++;
      return true;
    } catch (e) {
      _failedRequests++;
      LoggerService.error('Failed to publish to $url: $e');
      return false;
    }
  }

  Future<bool> _publishWithAuth(
    Map<String, dynamic> event,
    RelayAuthSigner auth,
  ) async {
    final id = event['id'];
    if (id is! String) return false;
    final pending = _AuthPublish(event, auth);
    _authPublishes[id] = pending;
    if (_challenge != null && _authedPubkey == null) _authenticate(auth);
    try {
      _socket!.add(jsonEncode(['EVENT', event]));
    } catch (e) {
      _authPublishes.remove(id);
      _failedRequests++;
      LoggerService.error('Failed to publish to $url: $e');
      return false;
    }
    final ok = await pending.result.future.timeout(
      publishOkTimeout,
      onTimeout: () => true,
    );
    _authPublishes.remove(id);
    ok ? _successfulRequests++ : _failedRequests++;
    return ok;
  }

  /// Sends a signed kind 22242 event for the current challenge (NIP-42).
  /// Returns false when there is no challenge or signing failed.
  bool _authenticate(RelayAuthSigner signer) {
    final challenge = _challenge;
    if (challenge == null || !isConnected) return false;
    if (_authEventId != null) return true; // already in flight
    final Map<String, dynamic>? event;
    try {
      event = signer(
        kind: kRelayAuthKind,
        content: '',
        tags: [
          ['relay', url],
          ['challenge', challenge],
        ],
      );
    } catch (e) {
      LoggerService.warn('NIP-42 auth signing failed ($url): ${e.runtimeType}');
      return false;
    }
    if (event == null || event['id'] is! String) {
      LoggerService.warn('NIP-42 auth not possible for $url (no signer)');
      return false;
    }
    _authEventId = event['id'] as String;
    _socket!.add(jsonEncode(['AUTH', event]));
    LoggerService.debug('NIP-42 AUTH sent to $url');
    _authTimeout?.cancel();
    _authTimeout = Timer(authOkTimeout, () {
      if (_authEventId == event!['id']) {
        _authEventId = null;
        _retryAfterAuth();
      }
    });
    _pendingAuthPubkey = event['pubkey'] as String?;
    return true;
  }

  String? _pendingAuthPubkey;

  /// Re-sends requests that were refused with `auth-required:`.
  void _retryAfterAuth() {
    if (!isConnected) return;
    for (final e in _authSubs.entries) {
      if (!e.value.waiting) continue;
      e.value.waiting = false;
      _socket!.add(jsonEncode(['REQ', e.key, e.value.filter]));
    }
    for (final p in _authPublishes.values) {
      if (!p.waiting) continue;
      p.waiting = false;
      _socket!.add(jsonEncode(['EVENT', p.event]));
    }
  }

  /// Gives up on requests waiting for authentication.
  void _failWaiting() {
    for (final id in [
      for (final e in _authSubs.entries)
        if (e.value.waiting) e.key,
    ]) {
      _authSubs.remove(id);
      _subscriptions.remove(id);
      _eoseHandlers.remove(id)?.call();
    }
    for (final p in _authPublishes.values) {
      if (p.waiting && !p.result.isCompleted) p.result.complete(false);
    }
  }

  static bool _isAuthRequired(Object? reason) =>
      reason is String && reason.startsWith('auth-required:');

  void _handleMessage(dynamic data) {
    _lastMessageReceived = DateTime.now();

    try {
      final message = jsonDecode(data as String) as List<dynamic>;
      if (message.isEmpty) return;

      final messageType = message[0] as String;

      switch (messageType) {
        case 'EVENT':
          if (message.length >= 3) {
            final subId = message[1] as String;
            final eventData = message[2] as Map<String, dynamic>;
            final event = NostrEvent.fromJson(eventData, relay: url);

            // Notify specific subscription
            if (_subscriptions.containsKey(subId)) {
              _subscriptions[subId]!(event);
            }

            // Broadcast to stream
            _eventController.add(event);
            _successfulRequests++;
          }
          break;

        case 'EOSE':
          // End of stored events - subscription caught up
          if (message.length >= 2) {
            _eoseHandlers.remove(message[1] as String)?.call();
          }
          break;

        case 'CLOSED':
          // Relay refused or ended the subscription (NIP-01): no more
          // stored events will come, so treat it like EOSE - unless it asks
          // for NIP-42 auth on an auth-enabled subscription that was not
          // retried yet: authenticate, then re-send the REQ once.
          if (message.length >= 2) {
            final subId = message[1] as String;
            final reason = message.length > 2 ? message[2] : null;
            final pending = _authSubs[subId];
            if (pending != null &&
                !pending.retried &&
                _isAuthRequired(reason)) {
              pending
                ..retried = true
                ..waiting = true;
              if (_authedPubkey != null) {
                // Authenticated already (e.g. the REQ raced the AUTH): retry.
                _retryAfterAuth();
              } else {
                // Without a challenge yet, the next AUTH message triggers it.
                _authenticate(pending.signer);
              }
              break;
            }
            _authSubs.remove(subId);
            _subscriptions.remove(subId);
            _eoseHandlers.remove(subId)?.call();
          }
          break;

        case 'OK':
          if (message.length >= 3) {
            final id = message[1];
            final accepted = message[2] == true;
            final reason = message.length > 3 ? message[3] : null;
            if (id is String && id == _authEventId) {
              _authTimeout?.cancel();
              _authEventId = null;
              if (accepted) {
                _authedPubkey = _pendingAuthPubkey;
                LoggerService.debug('NIP-42 authenticated to $url');
                _retryAfterAuth();
              } else {
                LoggerService.warn('NIP-42 auth rejected by $url');
                _failWaiting();
              }
              break;
            }
            final pending = id is String ? _authPublishes[id] : null;
            if (pending != null) {
              if (!accepted &&
                  !pending.retried &&
                  _isAuthRequired(reason)) {
                pending
                  ..retried = true
                  ..waiting = true;
                if (_authedPubkey != null) {
                  _retryAfterAuth();
                } else {
                  _authenticate(pending.signer);
                }
              } else if (!pending.result.isCompleted) {
                pending.result.complete(accepted);
              }
              break;
            }
          }
          _successfulRequests++;
          break;

        case 'NOTICE':
          LoggerService.debug(
            'Relay notice ($url): ${message.length > 1 ? message[1] : ""}',
          );
          break;

        case 'AUTH':
          // NIP-42 challenge. Remembered; answered only for auth-enabled
          // requests (opt-in per call).
          if (message.length >= 2 && message[1] is String) {
            _challenge = message[1] as String;
            _authedPubkey = null;
            _authEventId = null;
            RelayAuthSigner? signer;
            for (final sub in _authSubs.values) {
              signer ??= sub.signer;
            }
            for (final p in _authPublishes.values) {
              signer ??= p.signer;
            }
            if (signer != null) _authenticate(signer);
          }
          break;
      }
    } catch (e) {
      LoggerService.warn('Failed to parse message from $url: $e');
    }
  }

  void _handleDisconnect() {
    _status = RelayStatus.disconnected;
    _socket = null;
    _authTimeout?.cancel();
    _challenge = null;
    _authedPubkey = null;
    _authEventId = null;
    _pingTimer?.cancel();
    if (!_closing) _scheduleReconnect();
  }

  void _scheduleReconnect() {
    if (_reconnectTimer?.isActive ?? false) return;

    _reconnectAttempts++;
    final delay = reconnectDelay(_reconnectAttempts);

    LoggerService.debug(
      'Scheduling reconnect to $url in ${delay.inSeconds}s (attempt $_reconnectAttempts)',
    );

    _reconnectTimer = Timer(delay, () {
      if (_status != RelayStatus.connected) {
        connect();
      }
    });
  }

  void _startPingTimer() {
    _pingTimer?.cancel();
    _pingTimer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (isConnected) {
        // Send a simple REQ that will get EOSE quickly to keep connection alive
        final pingFilter = {
          'kinds': [0],
          'limit': 1,
          'since': 9999999999,
        };
        final pingId = 'ping_${DateTime.now().millisecondsSinceEpoch}';
        _socket!.add(jsonEncode(['REQ', pingId, pingFilter]));

        // Close immediately
        Future.delayed(const Duration(milliseconds: 100), () {
          if (isConnected) {
            _socket!.add(jsonEncode(['CLOSE', pingId]));
          }
        });
      }
    });
  }

  void _recordLatency(int ms) {
    _latencyMs.add(ms);
    if (_latencyMs.length > 10) {
      _latencyMs.removeAt(0);
    }
  }

  @override
  String toString() =>
      'RelayConnection($url, status: $_status, health: ${healthScore.toStringAsFixed(1)})';
}

/// High-performance relay pool manager with comprehensive relay list
class RelayPoolManager {
  static final RelayPoolManager _instance = RelayPoolManager._internal();
  factory RelayPoolManager() => _instance;
  RelayPoolManager._internal() : _connector = null;

  /// A separate pool (not the app singleton) whose connections use
  /// [connector], e.g. a fake relay in tests.
  @visibleForTesting
  RelayPoolManager.withConnector(RelaySocketConnector connector)
    : _connector = connector;

  final RelaySocketConnector? _connector;

  RelayConnection _newConnection(String url) =>
      RelayConnection(url, connector: _connector);

  /// Comprehensive relay list (55+ relays) for maximum DM coverage
  /// Organized by tier for intelligent connection management
  /// Curated list of reliable, high-performance relays
  /// Reduced from 55+ to 20 to avoid rate limiting. Checked 31 Dec 2026
  /// from two networks: relay.nostr.band, nostr.fmt.wiz.biz,
  /// nostr-pub.wellorder.net, relay.nostr.ch and nostr.swiss were down (no
  /// DNS, 503 or timeout) and are removed: retrying them every 30 s only
  /// cost battery and log noise.
  static const List<String> primalRelays = [
    // ========== TIER 1: Core High-Performance Relays ==========
    'wss://relay.primal.net', // Primal's main relay - excellent uptime
    'wss://relay.damus.io', // Damus relay - very popular
    'wss://relay.snort.social', // Snort relay - high performance
    'wss://nos.lol', // Fast and reliable
    'wss://nostr.wine', // Premium relay
    'wss://purplepag.es', // NIP-65 discovery relay
    // ========== TIER 2: Popular Relays ==========
    'wss://nostr.oxtr.dev', // Reliable community relay
    'wss://eden.nostr.land', // Good performance
    'wss://nostr.bitcoiner.social', // Bitcoin-focused
    'wss://offchain.pub', // Reliable
    // ========== TIER 3: DM & Inbox Relays ==========
    'wss://inbox.nostr.wine', // DM-focused (requires NIP-42 for some)
    'wss://nostr.land', // Good for DMs
    // ========== TIER 4: Regional Diversity ==========
    'wss://relay.nostr.wirednet.jp', // Asia
    'wss://nostr.einundzwanzig.space', // German community
  ];

  final Map<String, RelayConnection> _relays = {};
  final StreamController<NostrEvent> _globalEventController =
      StreamController.broadcast();
  bool _initialized = false;
  Timer? _healthCheckTimer;

  bool get isInitialized => _initialized;
  Stream<NostrEvent> get eventStream => _globalEventController.stream;

  /// Get the count of connected relays
  int get connectedCount => _relays.values.where((r) => r.isConnected).length;

  /// Get all connected relays sorted by health
  List<RelayConnection> get connectedRelays {
    return _relays.values.where((r) => r.isConnected).toList()
      ..sort((a, b) => b.healthScore.compareTo(a.healthScore));
  }

  /// Get relay status summary
  Map<String, dynamic> get statusSummary {
    final connected = _relays.values.where((r) => r.isConnected).length;
    final total = _relays.length;
    final avgHealth =
        _relays.values.isEmpty
            ? 0.0
            : _relays.values.map((r) => r.healthScore).reduce((a, b) => a + b) /
                _relays.length;

    return {
      'connected': connected,
      'total': total,
      'avgHealth': avgHealth,
      'relays': _relays.map(
        (url, relay) => MapEntry(url, {
          'status': relay.status.name,
          'health': relay.healthScore,
          'latency': relay.avgLatencyMs,
        }),
      ),
    };
  }

  /// Initialize the relay pool and connect to all relays
  Future<void> init({List<String>? customRelays}) async {
    if (_initialized) return;

    final relays = customRelays ?? primalRelays;
    LoggerService.debug(
      'Initializing relay pool with ${relays.length} relays...',
    );

    // Create relay connections
    for (final url in relays) {
      _relays[url] = _newConnection(url);
    }

    // Connect to all relays in parallel
    await Future.wait(
      _relays.values.map((relay) async {
        await relay.connect();
        // Forward events to global stream
        relay.eventStream.listen((event) {
          _globalEventController.add(event);
        });
      }),
    );

    // Start health check timer
    _startHealthCheckTimer();

    _initialized = true;
    LoggerService.info(
      'Relay pool initialized. ${connectedRelays.length}/${_relays.length} connected.',
    );
  }

  /// Reconnect to all relays
  Future<void> reconnect() async {
    LoggerService.debug('Reconnecting all relays...');
    await Future.wait(_relays.values.map((r) => r.connect()));
  }

  /// Subscribe to events across all connected relays
  /// Returns a map of subId -> relay URL
  Map<String, String> subscribe(
    Map<String, dynamic> filter,
    Function(NostrEvent) onEvent, {
    int maxRelays = 5,
  }) {
    final results = <String, String>{};
    final relays = connectedRelays.take(maxRelays);

    for (final relay in relays) {
      final subId = relay.subscribe(filter, onEvent);
      results[subId] = relay.url;
    }

    return results;
  }

  /// Unsubscribe from all relays
  void unsubscribeAll(Map<String, String> subscriptions) {
    for (final entry in subscriptions.entries) {
      final relay = _relays[entry.value];
      relay?.unsubscribe(entry.key);
    }
  }

  /// Connects (adding to the pool if needed) the given relays and returns
  /// the ones that are connected afterwards, sorted by health.
  Future<List<RelayConnection>> connectRelays(List<String> urls) async {
    await Future.wait(
      urls.map((url) async {
        final existing = _relays[url];
        if (existing == null) {
          await addRelay(url);
        } else if (!existing.isConnected) {
          await existing.connect();
        }
      }),
    );
    return connectedRelays.where((r) => urls.contains(r.url)).toList();
  }

  /// Picks the relays to use for a request: the connected subset of
  /// [relayUrls] when given (falling back to the whole pool if none of them
  /// is reachable), otherwise the whole pool.
  Future<List<RelayConnection>> _selectRelays(List<String>? relayUrls) async {
    if (relayUrls == null || relayUrls.isEmpty) return connectedRelays;
    final selected = await connectRelays(relayUrls);
    if (selected.isNotEmpty) return selected;
    LoggerService.warn('No preferred relay reachable, falling back to pool');
    return connectedRelays;
  }

  /// Publish an event to all connected relays, or to [relayUrls] if given
  /// (falling back to the pool when none of them is reachable).
  ///
  /// [auth] opts into NIP-42 authentication (see [RelayConnection.publish]),
  /// only towards the relays in [relayUrls], never the fallback pool.
  Future<int> publish(
    Map<String, dynamic> event, {
    List<String>? relayUrls,
    RelayAuthSigner? auth,
  }) async {
    int successCount = 0;
    final targets = await _selectRelays(relayUrls);

    await Future.wait(
      targets.map((relay) async {
        final relayAuth =
            auth != null && (relayUrls?.contains(relay.url) ?? false)
                ? auth
                : null;
        if (await relay.publish(event, auth: relayAuth)) {
          successCount++;
        }
      }),
    );

    LoggerService.debug(
      'Published event to $successCount/${targets.length} relays',
    );
    return successCount;
  }

  /// Fetch events with a filter (one-shot query) - OPTIMIZED for speed
  /// Queries relays with early completion when we have enough events.
  ///
  /// [relayUrls] restricts the query to those relays (connecting them if
  /// needed), falling back to the pool when none is reachable.
  /// With [waitForEose] a relay only counts as "responded" once it sent EOSE,
  /// and the fetch completes when every queried relay has (or on timeout),
  /// instead of the default 500 ms heuristic.
  ///
  /// [auth] opts into NIP-42 authentication (see
  /// [RelayConnection.subscribe]), only on the relays in [relayUrls].
  ///
  /// [onDone] receives how many relays responded and how many were asked
  /// (with [waitForEose], "responded" means sent EOSE: a relay that
  /// confirmed it has nothing more). Lets a caller tell "no such event"
  /// from "no relay answered".
  Future<List<NostrEvent>> fetch({
    required Map<String, dynamic> filter,
    int timeoutSeconds = 8,
    int maxEvents = 50,
    int maxRelays = 50,
    bool earlyComplete = true, // Complete early when we have enough events
    List<String>? relayUrls,
    bool waitForEose = false,
    RelayAuthSigner? auth,
    void Function(int responded, int asked)? onDone,
  }) async {
    final events = <String, NostrEvent>{};
    final completer = Completer<List<NostrEvent>>();
    final subscriptions = <String, String>{};
    int relaysResponded = 0;

    // Subscribe to connected relays (up to maxRelays)
    final relays = (await _selectRelays(relayUrls)).take(maxRelays).toList();
    final targetRelays = relays.length;

    if (targetRelays == 0) {
      LoggerService.warn('No connected relays for fetch');
      onDone?.call(0, 0);
      return [];
    }

    LoggerService.debug('Fetching from $targetRelays relays...');

    // Set up timeout
    final timeoutTimer = Timer(Duration(seconds: timeoutSeconds), () {
      if (!completer.isCompleted) {
        LoggerService.warn(
          'Fetch timeout: ${events.length} events from $relaysResponded/$targetRelays relays',
        );
        completer.complete(events.values.toList());
      }
    });

    // Early completion check - complete when:
    // 1. We have enough events, OR
    // 2. Most relays have responded
    void checkEarlyComplete() {
      if (completer.isCompleted || !earlyComplete) return;

      // Complete early if we have enough events
      if (events.length >= maxEvents) {
        LoggerService.debug('Early complete: got $maxEvents events');
        timeoutTimer.cancel();
        completer.complete(events.values.toList());
        return;
      }

      // Complete early if 60% of relays responded (don't wait for slow ones),
      // or all of them when waiting for EOSE.
      final needed = waitForEose ? targetRelays : (targetRelays * 0.6).ceil();
      if (relaysResponded >= needed) {
        LoggerService.debug(
          'Early complete: $relaysResponded/$targetRelays relays, ${events.length} events',
        );
        timeoutTimer.cancel();
        completer.complete(events.values.toList());
      }
    }

    for (final relay in relays) {
      final subId = relay.subscribe(
        filter,
        (event) {
          if (!events.containsKey(event.id) && !completer.isCompleted) {
            events[event.id] = event;
            if (!waitForEose) checkEarlyComplete();
          }
        },
        onEose:
            waitForEose
                ? () {
                  relaysResponded++;
                  checkEarlyComplete();
                }
                : null,
        auth:
            auth != null && (relayUrls?.contains(relay.url) ?? false)
                ? auth
                : null,
      );
      subscriptions[subId] = relay.url;

      if (!waitForEose) {
        // Count as "responded" after a small delay (legacy heuristic)
        Future.delayed(const Duration(milliseconds: 500), () {
          relaysResponded++;
          checkEarlyComplete();
        });
      }
    }

    // Wait for completion
    final result = await completer.future;

    // Clean up subscriptions
    unsubscribeAll(subscriptions);

    onDone?.call(relaysResponded, targetRelays);
    return result;
  }

  /// Disconnect from all relays
  Future<void> disconnect() async {
    _healthCheckTimer?.cancel();
    await Future.wait(_relays.values.map((r) => r.disconnect()));
    _initialized = false;
  }

  void _startHealthCheckTimer() {
    _healthCheckTimer?.cancel();
    _healthCheckTimer = Timer.periodic(const Duration(minutes: 1), (_) {
      // Reconnect any disconnected relays
      for (final relay in _relays.values) {
        if (!relay.isConnected) {
          relay.connect();
        }
      }
    });
  }

  /// Get relay by URL
  RelayConnection? getRelay(String url) => _relays[url];

  /// Add a custom relay
  Future<void> addRelay(String url) async {
    if (_relays.containsKey(url)) return;

    final relay = _newConnection(url);
    _relays[url] = relay;
    await relay.connect();

    relay.eventStream.listen((event) {
      _globalEventController.add(event);
    });
  }

  /// Remove a relay
  Future<void> removeRelay(String url) async {
    final relay = _relays.remove(url);
    await relay?.disconnect();
  }
}
