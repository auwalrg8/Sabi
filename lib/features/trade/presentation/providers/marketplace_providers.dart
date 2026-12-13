import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sabi_wallet/core/services/logger_service.dart';
import 'package:sabi_wallet/features/trade/data/marketplace_prefs.dart';
import 'package:sabi_wallet/features/trade/data/marketplace_service.dart';
import 'package:sabi_wallet/features/trade/data/saved_listings_store.dart';
import 'package:sabi_wallet/features/trade/domain/marketplace_listing.dart';
import 'package:sabi_wallet/services/nostr/models/models.dart';
import 'package:sabi_wallet/services/nostr/media_upload_service.dart';
import 'package:sabi_wallet/services/nostr/nostr_profile_service.dart';

/// The marketplace data layer. Overridden with fakes in tests.
final marketplaceServiceProvider = Provider<MarketplaceService>(
  (ref) => MarketplaceService(),
);

/// Local disclaimer flag, mute list and reports (Hive).
final marketplacePrefsProvider = Provider<MarketplacePrefs>(
  (ref) => HiveMarketplacePrefs(),
);

/// The user's Nostr identity as far as the marketplace is concerned.
class MarketplaceIdentity {
  /// Hex pubkey, or null when no Nostr identity is set up.
  final String? pubkey;

  /// False for read-only identities (npub without private key).
  final bool canSign;

  const MarketplaceIdentity({this.pubkey, this.canSign = false});

  bool get hasIdentity => pubkey != null && pubkey!.isNotEmpty;
}

/// The user's Nostr identity as Trade sees it, read from the same
/// [NostrProfileService] the Profile tab uses. Cached for the session: call
/// [syncNostrIdentity] whenever keys are created, imported or changed.
final marketplaceIdentityProvider = FutureProvider<MarketplaceIdentity>((
  ref,
) async {
  final profile = NostrProfileService();
  await profile.init();
  return MarketplaceIdentity(
    pubkey: profile.currentPubkey,
    canSign: profile.hasKeys,
  );
});

/// Reloads the Nostr keys from secure storage and refreshes
/// [marketplaceIdentityProvider], so Trade (Sell, chat, "my listings") sees an
/// identity created or imported anywhere else in the app, e.g. in Profile.
Future<MarketplaceIdentity> syncNostrIdentity(WidgetRef ref) async {
  await NostrProfileService().init(force: true);
  ref.invalidate(marketplaceIdentityProvider);
  return ref.read(marketplaceIdentityProvider.future);
}

/// Seller kind-0 profile (name, picture, NIP-05, lud16), cached per pubkey
/// for the session.
final sellerProfileProvider = FutureProvider.family<NostrProfile?, String>((
  ref,
  pubkey,
) async {
  try {
    return await ref.watch(marketplaceServiceProvider).fetchSellerProfile(pubkey);
  } catch (e) {
    LoggerService.warn('Seller profile fetch failed: $e');
    return null;
  }
});

/// Prepares and uploads a listing photo: the result has the public https
/// URL and server host, or a typed error. Default:
/// [NostrProfileService.uploadMedia] (nostr.build over NIP-96 + NIP-98, then
/// Blossom fallbacks; see `kDefaultMediaServers`).
typedef ListingImageUploader =
    Future<MediaUploadResult> Function(Uint8List bytes, String filename);

final listingImageUploaderProvider = Provider<ListingImageUploader>(
  (ref) => NostrProfileService().uploadMedia,
);

// ---------------------------------------------------------------------------
// Browse
// ---------------------------------------------------------------------------

class MarketplaceBrowseState {
  /// Selected category, null for "All" / "Latest".
  final String? category;
  final String search;

  /// Free-text location filter (substring of the listing's `location`).
  final String location;

  /// Listings to show: fetched for [category], minus blocked sellers and
  /// reported listings, filtered by [search], newest first.
  final List<MarketplaceListing> listings;
  final bool loading;

  /// The last fetch reached no relay; [listings] come from the cache.
  final bool offline;
  final String? error;

  /// A fetch (or cache read) has completed at least once.
  final bool loaded;

  const MarketplaceBrowseState({
    this.category,
    this.search = '',
    this.location = '',
    this.listings = const [],
    this.loading = false,
    this.offline = false,
    this.error,
    this.loaded = false,
  });

  MarketplaceBrowseState copyWith({
    String? category,
    bool clearCategory = false,
    String? search,
    String? location,
    List<MarketplaceListing>? listings,
    bool? loading,
    bool? offline,
    String? error,
    bool clearError = false,
    bool? loaded,
  }) => MarketplaceBrowseState(
    category: clearCategory ? null : (category ?? this.category),
    search: search ?? this.search,
    location: location ?? this.location,
    listings: listings ?? this.listings,
    loading: loading ?? this.loading,
    offline: offline ?? this.offline,
    error: clearError ? null : (error ?? this.error),
    loaded: loaded ?? this.loaded,
  );
}

class MarketplaceBrowseNotifier extends StateNotifier<MarketplaceBrowseState> {
  MarketplaceBrowseNotifier(
    this._service,
    this._prefs, {
    this.searchDebounce = const Duration(milliseconds: 350),
  }) : super(const MarketplaceBrowseState()) {
    refresh();
  }

  final MarketplaceService _service;
  final MarketplacePrefs _prefs;
  final Duration searchDebounce;

  List<MarketplaceListing> _fetched = const [];
  Set<String> _blocked = const {};
  Set<String> _reported = const {};
  Timer? _debounce;
  int _requestId = 0;

  /// Loads cached listings first (instant on slow networks), then relays.
  Future<void> refresh() async {
    final id = ++_requestId;
    final category = state.category;
    state = state.copyWith(loading: true, clearError: true);

    try {
      _blocked = await _prefs.blockedSellers();
      _reported = await _prefs.reportedListings();
    } catch (e) {
      LoggerService.warn('Marketplace prefs unavailable: $e');
    }

    if (_fetched.isEmpty) {
      try {
        final cached = await _service.loadCachedListings(category: category);
        if (!mounted || id != _requestId) return;
        if (cached.isNotEmpty) {
          _fetched = cached;
          state = state.copyWith(listings: _visible(), loaded: true);
        }
      } catch (e) {
        LoggerService.warn('Marketplace cache read failed: $e');
      }
    }

    try {
      final fresh = await _service.fetchListings(category: category);
      if (!mounted || id != _requestId) return;
      _fetched = fresh;
      state = state.copyWith(
        listings: _visible(),
        loading: false,
        offline: _service.lastFetchFromCache,
        loaded: true,
      );
    } catch (e) {
      LoggerService.warn('Marketplace refresh failed: $e');
      if (!mounted || id != _requestId) return;
      state = state.copyWith(
        loading: false,
        offline: true,
        loaded: true,
        error: 'Could not load listings. Check your connection and try again.',
      );
    }
  }

  /// Switches category (null = All): filters what is loaded immediately,
  /// then fetches that category from the relays.
  Future<void> setCategory(String? category) async {
    if (category == state.category) return;
    state = state.copyWith(category: category, clearCategory: category == null);
    if (category != null) {
      _fetched = MarketplaceService.applyQuery(_fetched, category: category);
    }
    state = state.copyWith(listings: _visible());
    await refresh();
  }

  /// Updates the search text; the list is re-filtered after a short pause.
  void setSearch(String query) {
    _debounce?.cancel();
    _debounce = Timer(searchDebounce, () {
      if (!mounted) return;
      state = state.copyWith(search: query);
      state = state.copyWith(listings: _visible());
    });
  }

  /// Sets the free-text location filter (empty clears it). Client-side only.
  void setLocation(String location) {
    final value = location.trim();
    if (value == state.location) return;
    state = state.copyWith(location: value);
    state = state.copyWith(listings: _visible());
  }

  /// Hides a listing locally and remembers the report.
  Future<void> reportListing(MarketplaceListing listing) async {
    await _prefs.reportListing(listing.dedupeKey);
    _reported = {..._reported, listing.dedupeKey};
    if (mounted) state = state.copyWith(listings: _visible());
  }

  /// Adds the seller to the local mute list; their listings disappear.
  Future<void> blockSeller(String pubkey) async {
    await _prefs.blockSeller(pubkey);
    _blocked = {..._blocked, pubkey};
    if (mounted) state = state.copyWith(listings: _visible());
  }

  List<MarketplaceListing> _visible() => MarketplaceService.applyQuery(
    _fetched.where(
      (l) => !_blocked.contains(l.pubkey) && !_reported.contains(l.dedupeKey),
    ),
    category: state.category,
    search: state.search.trim().isEmpty ? null : state.search,
    location: state.location.isEmpty ? null : state.location,
  );

  @override
  void dispose() {
    _debounce?.cancel();
    super.dispose();
  }
}

final marketplaceBrowseProvider =
    StateNotifierProvider<MarketplaceBrowseNotifier, MarketplaceBrowseState>(
      (ref) => MarketplaceBrowseNotifier(
        ref.watch(marketplaceServiceProvider),
        ref.watch(marketplacePrefsProvider),
      ),
    );

// ---------------------------------------------------------------------------
// My listings
// ---------------------------------------------------------------------------

/// The current user's listings (active and sold). Throws when offline;
/// empty when there is no identity.
final myListingsProvider = FutureProvider.autoDispose<List<MarketplaceListing>>((
  ref,
) async {
  final identity = await ref.watch(marketplaceIdentityProvider.future);
  if (!identity.hasIdentity) return const [];
  final service = ref.watch(marketplaceServiceProvider);
  final listings = await service.fetchListingsByAuthor(identity.pubkey!);
  if (listings == null) {
    throw const MarketplaceException('Could not reach any relay');
  }
  return listings;
});

// ---------------------------------------------------------------------------
// Browse layout (grid / list), persisted in MarketplacePrefs
// ---------------------------------------------------------------------------

class BrowseGridNotifier extends StateNotifier<bool> {
  BrowseGridNotifier(this._prefs) : super(true) {
    _load();
  }

  final MarketplacePrefs _prefs;

  Future<void> _load() async {
    try {
      final grid = await _prefs.gridView();
      if (mounted) state = grid;
    } catch (e) {
      LoggerService.warn('Browse layout pref unreadable: $e');
    }
  }

  Future<void> set(bool grid) async {
    state = grid;
    try {
      await _prefs.setGridView(grid);
    } catch (e) {
      LoggerService.warn('Browse layout pref not saved: $e');
    }
  }
}

/// True for the 2-column grid, false for the list layout.
final browseGridProvider = StateNotifierProvider<BrowseGridNotifier, bool>(
  (ref) => BrowseGridNotifier(ref.watch(marketplacePrefsProvider)),
);

// ---------------------------------------------------------------------------
// Saved (local bookmarks)
// ---------------------------------------------------------------------------

/// Local bookmark storage (Hive). Overridden with an in-memory store in tests.
final savedListingsStoreProvider = Provider<SavedListingsStore>(
  (ref) => HiveSavedListingsStore(),
);

/// Saved listing keys (`pubkey:d`), newest first.
class SavedListingsNotifier extends StateNotifier<List<String>> {
  SavedListingsNotifier(this._store) : super(const []) {
    _load();
  }

  final SavedListingsStore _store;
  bool _touched = false;

  Future<void> _load() async {
    try {
      final keys = await _store.load();
      if (mounted && !_touched) state = keys;
    } catch (e) {
      LoggerService.warn('Saved listings unreadable: $e');
    }
  }

  bool isSaved(String key) => state.contains(key);

  Future<void> toggle(MarketplaceListing listing) =>
      isSaved(listing.dedupeKey)
          ? remove(listing.dedupeKey)
          : add(listing.dedupeKey);

  Future<void> add(String key) async {
    if (state.contains(key)) return;
    _touched = true;
    state = [key, ...state];
    await _persist();
  }

  Future<void> remove(String key) async {
    if (!state.contains(key)) return;
    _touched = true;
    state = state.where((k) => k != key).toList();
    await _persist();
  }

  Future<void> _persist() async {
    try {
      await _store.save(state);
    } catch (e) {
      LoggerService.warn('Saved listings not stored: $e');
    }
  }
}

final savedListingsProvider =
    StateNotifierProvider<SavedListingsNotifier, List<String>>(
      (ref) => SavedListingsNotifier(ref.watch(savedListingsStoreProvider)),
    );

/// A saved bookmark and the listing it points to (null when it could not be
/// found in the cache or on the relays, e.g. deleted or offline).
class SavedListingEntry {
  final String key;
  final MarketplaceListing? listing;
  const SavedListingEntry(this.key, this.listing);
}

/// Resolves saved keys: cached listings first, then a relay lookup for the
/// rest (which itself falls back to the cache when offline).
final savedListingEntriesProvider =
    FutureProvider.autoDispose<List<SavedListingEntry>>((ref) async {
      final keys = ref.watch(savedListingsProvider);
      if (keys.isEmpty) return const [];
      final service = ref.watch(marketplaceServiceProvider);

      final byKey = <String, MarketplaceListing>{};
      try {
        for (final l in await service.loadCachedListings(
          limit: MarketplaceService.maxCached,
        )) {
          byKey[l.dedupeKey] = l;
        }
      } catch (e) {
        LoggerService.warn('Saved: cache read failed: $e');
      }

      Future<void> lookup(String key) async {
        final i = key.indexOf(':');
        if (i <= 0 || i == key.length - 1) return;
        try {
          final l = await service.fetchListing(
            key.substring(0, i),
            key.substring(i + 1),
          );
          if (l != null) byKey[key] = l;
        } catch (e) {
          LoggerService.warn('Saved: lookup failed: $e');
        }
      }

      await Future.wait([
        for (final k in keys)
          if (!byKey.containsKey(k)) lookup(k),
      ]);
      return [for (final k in keys) SavedListingEntry(k, byKey[k])];
    });
