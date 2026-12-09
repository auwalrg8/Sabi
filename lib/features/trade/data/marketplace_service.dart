import 'dart:math';

import 'package:nostr_dart/nostr_dart.dart' as nostr;
import 'package:sabi_wallet/core/services/logger_service.dart';
import 'package:sabi_wallet/features/trade/domain/marketplace_listing.dart';
import 'package:sabi_wallet/services/nostr/event_cache_service.dart';
import 'package:sabi_wallet/services/nostr/models/models.dart';
import 'package:sabi_wallet/services/nostr/nostr_profile_service.dart';
import 'package:sabi_wallet/services/nostr/relay_pool_manager.dart';

/// Small curated relay set for marketplace reads and writes (issue #71:
/// 3-5 reliable free relays instead of the whole pool).
const List<String> kMarketplaceRelays = [
  'wss://relay.damus.io',
  'wss://nos.lol',
  'wss://relay.primal.net',
  'wss://relay.nostr.band',
];

/// NIP-09 deletion request kind.
const int kDeletionKind = 5;

/// Thrown by marketplace write operations.
class MarketplaceException implements Exception {
  final String message;
  const MarketplaceException(this.message);
  @override
  String toString() => 'MarketplaceException: $message';
}

// ---------------------------------------------------------------------------
// Injectable dependencies (faked in tests, so no network is touched).
// ---------------------------------------------------------------------------

/// Transport used by [MarketplaceService].
abstract class MarketplaceRelayClient {
  /// One-shot query. Returns null when no relay could be reached (offline),
  /// an empty list when relays answered with nothing.
  Future<List<NostrEvent>?> fetch(
    Map<String, dynamic> filter, {
    Duration timeout,
  });

  /// Publishes a signed event. Returns the number of relays it was sent to.
  Future<int> publish(Map<String, dynamic> event);
}

/// Signs events with the user's identity. The private key stays inside the
/// implementation.
abstract class MarketplaceSigner {
  /// Hex pubkey of the current identity, or null if none.
  String? get pubkey;

  /// Returns a signed NIP-01 event JSON, or null if signing is not possible.
  Map<String, dynamic>? sign({
    required int kind,
    required String content,
    required List<List<String>> tags,
  });
}

/// Persists raw listing events so the Trade tab works offline.
abstract class MarketplaceListingCache {
  Future<List<Map<String, dynamic>>> load();
  Future<void> save(List<Map<String, dynamic>> events);
}

typedef SellerProfileFetcher = Future<NostrProfile?> Function(String pubkey);

/// [MarketplaceRelayClient] on top of the app's [RelayPoolManager], using the
/// curated marketplace relays with fallback to the pool.
class RelayPoolMarketplaceClient implements MarketplaceRelayClient {
  final RelayPoolManager _pool;
  final List<String> relays;

  RelayPoolMarketplaceClient({
    RelayPoolManager? pool,
    this.relays = kMarketplaceRelays,
  }) : _pool = pool ?? RelayPoolManager();

  @override
  Future<List<NostrEvent>?> fetch(
    Map<String, dynamic> filter, {
    Duration timeout = const Duration(seconds: 8),
  }) async {
    final reachable = await _pool.connectRelays(relays);
    if (reachable.isEmpty && _pool.connectedCount == 0) return null;
    final limit = filter['limit'];
    return _pool.fetch(
      filter: filter,
      timeoutSeconds: timeout.inSeconds.clamp(1, 60),
      maxEvents: limit is int ? max(limit * 2, 50) : 500,
      relayUrls: relays,
      waitForEose: true,
    );
  }

  @override
  Future<int> publish(Map<String, dynamic> event) =>
      _pool.publish(event, relayUrls: relays);
}

/// [MarketplaceSigner] backed by [NostrProfileService].
class ProfileServiceMarketplaceSigner implements MarketplaceSigner {
  final NostrProfileService _profile;
  ProfileServiceMarketplaceSigner([NostrProfileService? profile])
    : _profile = profile ?? NostrProfileService();

  @override
  String? get pubkey => _profile.currentPubkey;

  @override
  Map<String, dynamic>? sign({
    required int kind,
    required String content,
    required List<List<String>> tags,
  }) => _profile.signEvent(kind: kind, content: content, tags: tags);
}

/// [MarketplaceListingCache] stored in [EventCacheService]'s metadata box.
class EventCacheMarketplaceCache implements MarketplaceListingCache {
  static const String _key = 'marketplace_listings_v1';
  final EventCacheService _cache;
  EventCacheMarketplaceCache([EventCacheService? cache])
    : _cache = cache ?? EventCacheService();

  @override
  Future<List<Map<String, dynamic>>> load() async {
    try {
      final raw = await _cache.getMetadata<List<dynamic>>(_key);
      if (raw == null) return [];
      return raw.whereType<Map>().map(Map<String, dynamic>.from).toList();
    } catch (e) {
      LoggerService.warn('Marketplace cache unreadable: $e');
      return [];
    }
  }

  @override
  Future<void> save(List<Map<String, dynamic>> events) =>
      _cache.setMetadata(_key, events);
}

// ---------------------------------------------------------------------------
// Service
// ---------------------------------------------------------------------------

/// NIP-99 marketplace: browse, publish, mark sold and delete listings.
///
/// Built on the existing Nostr stack (relay pool, profile service for keys
/// and signing, event cache). No backend.
class MarketplaceService {
  final MarketplaceRelayClient _relays;
  final MarketplaceSigner _signer;
  final MarketplaceListingCache _cache;
  final SellerProfileFetcher _fetchProfile;
  final DateTime Function() _now;
  final bool verifySignatures;

  /// Max raw listings kept in the offline cache.
  static const int maxCached = 300;

  MarketplaceService({
    MarketplaceRelayClient? relays,
    MarketplaceSigner? signer,
    MarketplaceListingCache? cache,
    SellerProfileFetcher? fetchProfile,
    DateTime Function()? now,
    this.verifySignatures = true,
  }) : _relays = relays ?? RelayPoolMarketplaceClient(),
       _signer = signer ?? ProfileServiceMarketplaceSigner(),
       _cache = cache ?? EventCacheMarketplaceCache(),
       _fetchProfile = fetchProfile ?? NostrProfileService().fetchProfile,
       _now = now ?? DateTime.now;

  // ------------------------------ reads -----------------------------------

  /// Fetches active listings, newest first.
  ///
  /// [category] adds a `#t` filter; [search] is matched client-side.
  /// Falls back to the offline cache when no relay is reachable.
  Future<List<MarketplaceListing>> fetchListings({
    String? category,
    String? search,
    int limit = 100,
    DateTime? since,
  }) async {
    final cat = category?.trim().toLowerCase();
    final filter = <String, dynamic>{
      'kinds': [ListingKind.active],
      'limit': limit,
      if (cat != null && cat.isNotEmpty) '#t': MarketplaceCategory.tagsFor(cat),
      if (since != null) 'since': since.millisecondsSinceEpoch ~/ 1000,
    };

    List<NostrEvent>? events;
    try {
      events = await _relays.fetch(filter);
    } catch (e) {
      LoggerService.warn('Marketplace fetch failed: $e');
    }
    if (events == null) {
      LoggerService.info('Marketplace offline, using cached listings');
      _lastFetchFromCache = true;
      return loadCachedListings(category: cat, search: search, limit: limit);
    }
    _lastFetchFromCache = false;

    _rawById.clear();
    final candidates = _latestVersions(_parse(events));
    final deletions = await _fetchDeletions(candidates);
    final visible = filterListings(
      candidates,
      deletions: deletions,
      now: _now(),
    );

    await _updateCache(visible: visible, all: candidates);

    return applyQuery(visible, category: cat, search: search, limit: limit);
  }

  /// True when the last [fetchListings] call could not reach any relay and
  /// returned cached listings instead (the UI shows an offline notice).
  bool get lastFetchFromCache => _lastFetchFromCache;
  bool _lastFetchFromCache = false;

  /// All listings authored by [pubkey] (active and sold, newest first), for
  /// the "My listings" screen. Listings the author asked to delete (any
  /// NIP-09 request for the address, even one older than the sold
  /// placeholder [deleteListing] republishes) are left out. Returns null
  /// when no relay is reachable.
  Future<List<MarketplaceListing>?> fetchListingsByAuthor(
    String pubkey,
  ) async {
    final events = await _relays.fetch({
      'kinds': [ListingKind.active, ListingKind.inactive],
      'authors': [pubkey],
      'limit': 200,
    });
    if (events == null) return null;
    final listings = _latestVersions(
      _parse(events).where((l) => l.pubkey == pubkey),
    );
    final deletions = await _fetchDeletions(listings);
    final deletedAddresses = <String>{
      for (final del in deletions)
        if (del.kind == kDeletionKind && del.pubkey == pubkey)
          for (final t in del.tags)
            if (t.length >= 2 && t[0] == 'a') t[1],
    };
    return applyQuery(
      listings.where(
        (l) =>
            !deletedAddresses.contains(l.activeAddress) &&
            !_isDeleted(l, deletions),
      ),
    );
  }

  /// Cached listings (for instant display / offline), filtered the same way.
  Future<List<MarketplaceListing>> loadCachedListings({
    String? category,
    String? search,
    int limit = 100,
  }) async {
    final raw = await _cache.load();
    final listings = _latestVersions(
      _parse(raw.map(NostrEvent.fromJson).toList(), verify: false),
    );
    final visible = filterListings(listings, now: _now());
    return applyQuery(
      visible,
      category: category,
      search: search,
      limit: limit,
    );
  }

  /// Fetches one listing by author and `d` tag (newest version, any status).
  /// Returns null if not found or deleted by its author.
  Future<MarketplaceListing?> fetchListing(String pubkey, String d) async {
    final events = await _relays.fetch({
      'kinds': [ListingKind.active, ListingKind.inactive],
      'authors': [pubkey],
      '#d': [d],
    });
    if (events == null) {
      final cached = await loadCachedListings(limit: maxCached);
      for (final l in cached) {
        if (l.pubkey == pubkey && l.d == d) return l;
      }
      return null;
    }
    final versions =
        _parse(events).where((l) => l.pubkey == pubkey && l.d == d).toList();
    if (versions.isEmpty) return null;
    final latest = _latestVersions(versions).first;
    final deletions = await _fetchDeletions([latest]);
    if (_isDeleted(latest, deletions)) return null;
    return latest;
  }

  /// Seller's kind-0 profile (name, picture, nip05, lud16).
  Future<NostrProfile?> fetchSellerProfile(String pubkey) =>
      _fetchProfile(pubkey);

  // ------------------------------ writes ----------------------------------

  /// Builds, signs and publishes a kind 30402 listing for the current user.
  /// Generates a `d` tag if empty and keeps `published_at` stable.
  Future<MarketplaceListing> publishListing(MarketplaceListing listing) async {
    final pubkey = _requireSigner();
    _validateForPublish(listing);
    final toPublish = listing.copyWith(
      d: listing.d.isEmpty ? generateListingId() : listing.d,
      pubkey: pubkey,
      kind: ListingKind.active,
      publishedAt: listing.publishedAt ?? _now(),
      isSabiListing: true,
    );
    return _signAndPublishListing(toPublish);
  }

  /// Republishes the same `d` with `status=sold`.
  Future<MarketplaceListing> markSold(MarketplaceListing listing) async {
    _requireOwn(listing);
    return _signAndPublishListing(
      listing.copyWith(status: ListingStatus.sold, kind: ListingKind.active),
    );
  }

  /// NIP-09 deletion request for the listing, plus a `status=sold`
  /// replacement with the description, images and phone removed, so clients
  /// and relays that ignore deletions still hide it. Relays are not obliged to
  /// honour deletions.
  Future<void> deleteListing(MarketplaceListing listing) async {
    _requireOwn(listing);
    final deletion = _signer.sign(
      kind: kDeletionKind,
      content: 'Listing removed by seller',
      tags: buildDeletionTags(listing),
    );
    if (deletion == null) {
      throw const MarketplaceException('Could not sign deletion request');
    }
    final sent = await _relays.publish(deletion);
    if (sent == 0) {
      throw const MarketplaceException('No relay accepted the deletion');
    }
    await _signAndPublishListing(
      listing.copyWith(
        status: ListingStatus.sold,
        kind: ListingKind.active,
        content: '',
        images: const [],
        clearPhone: true,
      ),
    );
    await _removeFromCache(listing);
  }

  /// Tags of a NIP-09 deletion request for [listing].
  static List<List<String>> buildDeletionTags(MarketplaceListing listing) => [
    ['a', listing.activeAddress],
    if (listing.eventId.isNotEmpty) ['e', listing.eventId],
    ['k', '${ListingKind.active}'],
  ];

  /// Random 128-bit hex id for new listings' `d` tag.
  static String generateListingId() {
    final rnd = Random.secure();
    return List.generate(
      16,
      (_) => rnd.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
  }

  // --------------------------- pure helpers -------------------------------

  /// Keeps only the newest version of each addressable listing
  /// (pubkey + d), by `created_at`, ties broken by lowest event id (NIP-01).
  static List<MarketplaceListing> dedupe(Iterable<MarketplaceListing> all) =>
      _latestVersions(all);

  /// Removes deleted, expired, non-active and incomplete listings.
  static List<MarketplaceListing> filterListings(
    Iterable<MarketplaceListing> listings, {
    Iterable<NostrEvent> deletions = const [],
    DateTime? now,
  }) {
    final t = now ?? DateTime.now();
    final dels = deletions.toList();
    return listings
        .where(
          (l) =>
              l.isActive &&
              !l.isExpired(t) &&
              l.title.trim().isNotEmpty &&
              !_isDeleted(l, dels),
        )
        .toList();
  }

  /// Category (aliases accepted) + text + location filter, newest first,
  /// capped at [limit].
  static List<MarketplaceListing> applyQuery(
    Iterable<MarketplaceListing> listings, {
    String? category,
    String? search,
    String? location,
    int? limit,
  }) {
    final cat = category?.trim().toLowerCase();
    var out =
        listings
            .where(
              (l) =>
                  cat == null ||
                  cat.isEmpty ||
                  MarketplaceCategory.matches(l.categories, cat),
            )
            .where((l) => search == null || l.matchesSearch(search))
            .where((l) => location == null || l.matchesLocation(location))
            .toList()
          ..sort((a, b) => _createdSecs(b).compareTo(_createdSecs(a)));
    if (limit != null && out.length > limit) out = out.sublist(0, limit);
    return out;
  }

  // ------------------------------ internals -------------------------------

  List<MarketplaceListing> _parse(Iterable<NostrEvent> events, {bool? verify}) {
    final out = <MarketplaceListing>[];
    for (final e in events) {
      if ((verify ?? verifySignatures) && !isAuthentic(e)) {
        LoggerService.debug('Dropping listing with invalid id/signature');
        continue;
      }
      final l = MarketplaceListing.fromEvent(e);
      if (l != null) {
        out.add(l);
        _rawById[e.id] = e.toJson();
      }
    }
    return out;
  }

  /// True if the event id matches its content and the signature verifies.
  static bool isAuthentic(NostrEvent e) {
    try {
      final ev = nostr.Event.fromJson(e.toJson());
      return ev.isValid && ev.isSigned;
    } catch (_) {
      return false;
    }
  }

  static int _createdSecs(MarketplaceListing l) =>
      (l.createdAt?.millisecondsSinceEpoch ?? 0) ~/ 1000;

  static List<MarketplaceListing> _latestVersions(
    Iterable<MarketplaceListing> all,
  ) {
    final best = <String, MarketplaceListing>{};
    for (final l in all) {
      final cur = best[l.dedupeKey];
      if (cur == null) {
        best[l.dedupeKey] = l;
        continue;
      }
      final c = _createdSecs(l).compareTo(_createdSecs(cur));
      if (c > 0 || (c == 0 && l.eventId.compareTo(cur.eventId) < 0)) {
        best[l.dedupeKey] = l;
      }
    }
    return best.values.toList();
  }

  /// A listing is deleted when its author published a kind-5 event that
  /// references its address (`a`, at or after this version) or this exact
  /// event id (`e`).
  static bool _isDeleted(MarketplaceListing l, List<NostrEvent> deletions) {
    for (final del in deletions) {
      if (del.kind != kDeletionKind || del.pubkey != l.pubkey) continue;
      for (final t in del.tags) {
        if (t.length < 2) continue;
        if (t[0] == 'a' &&
            (t[1] == l.address || t[1] == l.activeAddress) &&
            del.createdAt >= _createdSecs(l)) {
          return true;
        }
        if (t[0] == 'e' && l.eventId.isNotEmpty && t[1] == l.eventId) {
          return true;
        }
      }
    }
    return false;
  }

  Future<List<NostrEvent>> _fetchDeletions(
    List<MarketplaceListing> listings,
  ) async {
    if (listings.isEmpty) return const [];
    try {
      final events = await _relays.fetch({
        'kinds': [kDeletionKind],
        'authors': listings.map((l) => l.pubkey).toSet().toList(),
        '#a': listings.map((l) => l.activeAddress).toSet().toList(),
      }, timeout: const Duration(seconds: 5));
      return (events ?? const [])
          .where((e) => !verifySignatures || isAuthentic(e))
          .toList();
    } catch (e) {
      LoggerService.warn('Could not fetch deletions: $e');
      return const [];
    }
  }

  String _requireSigner() {
    final pk = _signer.pubkey;
    if (pk == null || pk.isEmpty) {
      throw const MarketplaceException('No Nostr identity set up');
    }
    return pk;
  }

  void _requireOwn(MarketplaceListing listing) {
    final pk = _requireSigner();
    if (listing.pubkey != pk) {
      throw const MarketplaceException('You can only change your own listings');
    }
    if (listing.d.isEmpty) {
      throw const MarketplaceException('Listing has no identifier');
    }
  }

  void _validateForPublish(MarketplaceListing l) {
    if (l.title.trim().isEmpty) {
      throw const MarketplaceException('Title is required');
    }
    if (l.title.length > MarketplaceListing.maxTitleLength) {
      throw const MarketplaceException('Title is too long');
    }
    if (l.content.length > MarketplaceListing.maxContentLength) {
      throw const MarketplaceException('Description is too long');
    }
    if (l.location.trim().isEmpty) {
      throw const MarketplaceException('Location is required');
    }
    if (l.price.amount < 0 || l.price.currency.isEmpty) {
      throw const MarketplaceException('A valid price is required');
    }
    if (l.categories.isEmpty ||
        !l.categories.every(MarketplaceCategory.isValid)) {
      throw const MarketplaceException('Pick a category from the list');
    }
    if (l.images.length > MarketplaceListing.maxImages ||
        l.images.any((u) => Uri.tryParse(u)?.scheme != 'https')) {
      throw const MarketplaceException('Images must be https links (max 10)');
    }
  }

  Future<MarketplaceListing> _signAndPublishListing(
    MarketplaceListing listing,
  ) async {
    final signed = _signer.sign(
      kind: listing.kind,
      content: listing.content,
      tags: listing.toEventTags(),
    );
    if (signed == null) {
      throw const MarketplaceException('Could not sign listing');
    }
    final sent = await _relays.publish(signed);
    if (sent == 0) {
      throw const MarketplaceException('No relay accepted the listing');
    }
    final published =
        MarketplaceListing.fromEvent(NostrEvent.fromJson(signed)) ??
        listing.copyWith(eventId: signed['id'] as String?);
    await _upsertCache(signed, published);
    LoggerService.info('Published listing (${published.status.name})');
    return published;
  }

  Future<void> _updateCache({
    required List<MarketplaceListing> visible,
    required List<MarketplaceListing> all,
  }) async {
    try {
      final byKey = <String, Map<String, dynamic>>{};
      for (final raw in await _cache.load()) {
        final l = MarketplaceListing.fromEvent(NostrEvent.fromJson(raw));
        if (l != null) byKey[l.dedupeKey] = raw;
      }
      // Versions seen on relays replace or evict cached ones.
      final visibleKeys = visible.map((l) => l.dedupeKey).toSet();
      for (final l in all) {
        if (!visibleKeys.contains(l.dedupeKey)) byKey.remove(l.dedupeKey);
      }
      for (final l in visible) {
        final raw = _rawById[l.eventId];
        if (raw != null) byKey[l.dedupeKey] = raw;
      }
      await _cache.save(_capCache(byKey.values));
    } catch (e) {
      LoggerService.warn('Failed to update marketplace cache: $e');
    }
  }

  Future<void> _upsertCache(
    Map<String, dynamic> signed,
    MarketplaceListing listing,
  ) async {
    try {
      final raws = await _cache.load();
      raws.removeWhere((raw) {
        final l = MarketplaceListing.fromEvent(NostrEvent.fromJson(raw));
        return l == null || l.dedupeKey == listing.dedupeKey;
      });
      if (listing.isActive) raws.add(signed);
      await _cache.save(_capCache(raws));
    } catch (e) {
      LoggerService.warn('Failed to update marketplace cache: $e');
    }
  }

  Future<void> _removeFromCache(MarketplaceListing listing) async {
    try {
      final raws = await _cache.load();
      raws.removeWhere((raw) {
        final l = MarketplaceListing.fromEvent(NostrEvent.fromJson(raw));
        return l == null || l.dedupeKey == listing.dedupeKey;
      });
      await _cache.save(raws);
    } catch (e) {
      LoggerService.warn('Failed to update marketplace cache: $e');
    }
  }

  // Raw events of the listings we last parsed, kept so the cache stores the
  // original signed JSON.
  final Map<String, Map<String, dynamic>> _rawById = {};

  List<Map<String, dynamic>> _capCache(Iterable<Map<String, dynamic>> raws) {
    final list =
        raws.toList()..sort(
          (a, b) => ((b['created_at'] as int?) ?? 0).compareTo(
            (a['created_at'] as int?) ?? 0,
          ),
        );
    return list.length > maxCached ? list.sublist(0, maxCached) : list;
  }
}
