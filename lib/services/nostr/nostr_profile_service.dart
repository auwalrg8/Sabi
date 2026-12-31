import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:bech32/bech32.dart';
import 'models/models.dart';
import 'relay_pool_manager.dart';
import 'event_cache_service.dart';
import 'package:sabi_wallet/core/services/logger_service.dart';
import 'nip44.dart';
import 'nostr_event_signer.dart';
import 'nostr_keys.dart';
import 'media_upload_service.dart';

/// Profile service for managing Nostr identity (Kind 0)
/// Includes lud16 Lightning address and photo upload (see MediaUploadService)
class NostrProfileService {
  static final NostrProfileService _instance = NostrProfileService._internal();
  factory NostrProfileService() => _instance;
  NostrProfileService._internal();

  static const _npubKey = 'nostr_npub';
  static const _nsecKey = 'nostr_nsec';
  static const _hexPubKey = 'nostr_hex_pubkey';
  static const _hexPrivKey = 'nostr_hex_privkey';
  // Quick-cache keys for instant home screen display
  static const _quickCacheNameKey = 'nostr_quick_name';
  static const _quickCachePictureKey = 'nostr_quick_picture';

  final FlutterSecureStorage _secureStorage = const FlutterSecureStorage();

  // Static cached values for instant access (loaded on app start)
  static String? _cachedDisplayName;
  static String? _cachedPicture;

  /// Get cached display name instantly (no async)
  static String? get cachedDisplayName => _cachedDisplayName;

  /// Get cached picture URL instantly (no async)
  static String? get cachedPicture => _cachedPicture;
  final RelayPoolManager _relayPool = RelayPoolManager();
  final EventCacheService _cache = EventCacheService();

  NostrProfile? _currentProfile;
  String? _hexPrivateKey;
  String? _hexPublicKey;
  bool _initialized = false;

  bool get isInitialized => _initialized;
  bool get hasKeys => _hexPrivateKey != null;
  NostrProfile? get currentProfile => _currentProfile;
  String? get currentPubkey => _hexPublicKey;
  String? get currentNpub => _currentProfile?.npub;

  /// Load quick cache synchronously at app startup for instant display
  /// Call this early in main() before any UI builds
  static Future<void> loadQuickCache() async {
    try {
      const storage = FlutterSecureStorage();
      _cachedDisplayName = await storage.read(key: _quickCacheNameKey);
      _cachedPicture = await storage.read(key: _quickCachePictureKey);
      LoggerService.debug(
        'Quick cache loaded: hasName=${_cachedDisplayName != null}, pic=${_cachedPicture != null}',
      );
    } catch (e) {
      LoggerService.warn('Failed to load quick cache: $e');
    }
  }

  /// Update quick cache when profile changes
  Future<void> _updateQuickCache(NostrProfile profile) async {
    try {
      final name = profile.displayNameOrFallback;
      final picture = profile.picture;

      // Only update if changed
      if (name != _cachedDisplayName || picture != _cachedPicture) {
        _cachedDisplayName = name;
        _cachedPicture = picture;
        await _secureStorage.write(key: _quickCacheNameKey, value: name);
        if (picture != null) {
          await _secureStorage.write(
            key: _quickCachePictureKey,
            value: picture,
          );
        } else {
          await _secureStorage.delete(key: _quickCachePictureKey);
        }
        LoggerService.debug('Quick cache updated');
      }
    } catch (e) {
      LoggerService.warn('Failed to update quick cache: $e');
    }
  }

  /// Reset initialization state (for app lifecycle handling)
  void resetInitState() {
    _initialized = false;
    LoggerService.debug('NostrProfileService: Init state reset for app resume');
  }

  /// Initialize the profile service
  /// Set [force] to true to re-check keys even if already initialized
  Future<void> init({bool force = false}) async {
    if (_initialized && !force) {
      LoggerService.debug('NostrProfileService: Already initialized, skipping');
      return;
    }

    try {
      // Load keys from secure storage
      _hexPrivateKey = await _secureStorage.read(key: _hexPrivKey);
      _hexPublicKey = await _secureStorage.read(key: _hexPubKey);

      // If hex keys not found, check for legacy bech32 keys from NostrService
      if (_hexPrivateKey == null) {
        final legacyNsec = await _secureStorage.read(key: _nsecKey);
        final legacyNpub = await _secureStorage.read(key: _npubKey);

        if (legacyNsec != null && legacyNsec.startsWith('nsec1')) {
          LoggerService.debug('Found legacy nsec, converting to hex...');
          _hexPrivateKey = _nsecToHex(legacyNsec);
          if (_hexPrivateKey != null) {
            _hexPublicKey = NostrKeys.publicKey(_hexPrivateKey!);
            // Store hex versions for future use
            await _secureStorage.write(key: _hexPrivKey, value: _hexPrivateKey);
            await _secureStorage.write(key: _hexPubKey, value: _hexPublicKey);
            LoggerService.info('Converted legacy keys to hex format');
          }
        } else if (legacyNpub != null && legacyNpub.startsWith('npub1')) {
          // Read-only mode - only public key available
          LoggerService.debug('Found legacy npub, converting to hex...');
          _hexPublicKey = npubToHex(legacyNpub);
          if (_hexPublicKey != null) {
            await _secureStorage.write(key: _hexPubKey, value: _hexPublicKey);
            LoggerService.info('Converted legacy npub to hex format');
          }
        }
      }

      // Older builds derived the pubkey with nostr_dart, which drops leading
      // zero hex digits (about 1 key in 16): re-derive it and repair the
      // stored pubkey / npub. The private key itself is never changed.
      if (_hexPrivateKey != null) await _repairDerivedKeys();

      // If we have hex keys, try to load/fetch profile
      if (_hexPublicKey != null) {
        LoggerService.debug(
          'Loaded pubkey: ${LoggerService.mask(_hexPublicKey)}',
        );

        // Try cache first
        _currentProfile = await _cache.getCachedProfile(_hexPublicKey!);

        // Update quick cache for instant display on next app start
        if (_currentProfile != null) {
          await _updateQuickCache(_currentProfile!);
        }

        // Fetch fresh in background
        if (_currentProfile != null) {
          _fetchProfileInBackground(_hexPublicKey!);
        } else {
          // No cache, fetch now
          _currentProfile = await fetchProfile(_hexPublicKey!);

          // CRITICAL: For newly generated keys, no profile exists on relays yet.
          // Create a basic local profile so the UI doesn't show empty/broken state.
          if (_currentProfile == null) {
            final npub = hexToNpub(_hexPublicKey!);
            if (npub != null) {
              LoggerService.debug('Creating local profile for new identity');
              _currentProfile = NostrProfile(
                pubkey: _hexPublicKey!,
                npub: npub,
              );
              // Cache it so it persists across app restarts
              await _cache.cacheProfile(_currentProfile!);
            }
          }
        }
      }

      _initialized = true;
      LoggerService.info('NostrProfileService initialized');
    } catch (e) {
      LoggerService.error('Failed to initialize NostrProfileService: $e');
      _initialized = true; // Mark as initialized even on error to prevent loops
    }
  }

  /// Generate new Nostr keys
  Future<Map<String, String>> generateKeys() async {
    // Generate private key (hex)
    _hexPrivateKey = NostrKeys.generatePrivateKey();
    // Derive public key (hex)
    _hexPublicKey = NostrKeys.publicKey(_hexPrivateKey!);

    // Convert to bech32
    final nsec = _hexToNsec(_hexPrivateKey!);
    final npub = hexToNpub(_hexPublicKey!);

    if (nsec == null || npub == null) {
      throw Exception('Failed to encode keys to bech32');
    }

    // Store securely
    await _secureStorage.write(key: _hexPrivKey, value: _hexPrivateKey);
    await _secureStorage.write(key: _hexPubKey, value: _hexPublicKey);
    await _secureStorage.write(key: _nsecKey, value: nsec);
    await _secureStorage.write(key: _npubKey, value: npub);

    // Create initial profile
    _currentProfile = NostrProfile(pubkey: _hexPublicKey!, npub: npub);

    LoggerService.info('Generated new Nostr keys');
    return {'npub': npub, 'nsec': nsec};
  }

  /// Import existing Nostr keys
  Future<void> importKeys({String? nsec, String? npub}) async {
    if (nsec != null && nsec.startsWith('nsec1')) {
      // Import private key
      _hexPrivateKey = _nsecToHex(nsec);
      if (_hexPrivateKey == null) {
        throw Exception('Invalid nsec format');
      }
      _hexPublicKey = NostrKeys.publicKey(_hexPrivateKey!);
      final derivedNpub = hexToNpub(_hexPublicKey!);

      // Store
      await _secureStorage.write(key: _hexPrivKey, value: _hexPrivateKey);
      await _secureStorage.write(key: _hexPubKey, value: _hexPublicKey);
      await _secureStorage.write(key: _nsecKey, value: nsec);
      await _secureStorage.write(key: _npubKey, value: derivedNpub);

      // Fetch profile
      _currentProfile = await fetchProfile(_hexPublicKey!);

      LoggerService.info('Imported nsec');
    } else if (npub != null && npub.startsWith('npub1')) {
      // Import public key only (read-only mode)
      _hexPublicKey = npubToHex(npub);
      if (_hexPublicKey == null) {
        throw Exception('Invalid npub format');
      }
      _hexPrivateKey = null;

      await _secureStorage.write(key: _hexPubKey, value: _hexPublicKey);
      await _secureStorage.write(key: _npubKey, value: npub);
      await _secureStorage.delete(key: _hexPrivKey);
      await _secureStorage.delete(key: _nsecKey);

      // Fetch profile
      _currentProfile = await fetchProfile(_hexPublicKey!);

      LoggerService.info('Imported npub (read-only mode)');
    } else {
      throw Exception('Please provide a valid nsec or npub');
    }
  }

  /// Clear all keys and profile
  Future<void> clearKeys() async {
    await _secureStorage.delete(key: _hexPrivKey);
    await _secureStorage.delete(key: _hexPubKey);
    await _secureStorage.delete(key: _nsecKey);
    await _secureStorage.delete(key: _npubKey);
    await _secureStorage.delete(key: _quickCacheNameKey);
    await _secureStorage.delete(key: _quickCachePictureKey);
    _hexPrivateKey = null;
    _hexPublicKey = null;
    _conversationKeys.clear();
    _currentProfile = null;
    _cachedDisplayName = null;
    _cachedPicture = null;
    LoggerService.info('Nostr keys cleared');
  }

  /// Normalises the loaded private key (64 hex chars) and makes the stored
  /// hex pubkey / npub match it. Drops the key when it is not a valid
  /// secp256k1 secret (the identity then behaves as read-only).
  Future<void> _repairDerivedKeys() async {
    final raw = _hexPrivateKey!;
    final String priv;
    try {
      priv = NostrKeys.normalizePrivateKey(raw);
    } on ArgumentError {
      LoggerService.error('Stored Nostr private key is invalid');
      _hexPrivateKey = null;
      return;
    }
    _hexPrivateKey = priv;
    final pub = NostrKeys.publicKey(priv);
    if (pub == _hexPublicKey) return;
    _hexPublicKey = pub;
    try {
      if (priv != raw) await _secureStorage.write(key: _hexPrivKey, value: priv);
      await _secureStorage.write(key: _hexPubKey, value: pub);
      final npub = hexToNpub(pub);
      if (npub != null) await _secureStorage.write(key: _npubKey, value: npub);
      LoggerService.info('Repaired stored Nostr public key');
    } catch (e) {
      LoggerService.warn('Could not store repaired pubkey: ${e.runtimeType}');
    }
  }

  /// The stored private key (64 hex chars), read straight from secure
  /// storage without initialising the service (relays, caches). For the
  /// background isolate. Null when there is none or it is invalid. Never
  /// log the result.
  static Future<String?> readStoredPrivateKey() async {
    const storage = FlutterSecureStorage();
    String? hex = await storage.read(key: _hexPrivKey);
    if (hex == null || hex.isEmpty) {
      final nsec = await storage.read(key: _nsecKey);
      if (nsec != null && nsec.startsWith('nsec1')) hex = nsecToHex(nsec);
    }
    if (hex == null || hex.isEmpty) return null;
    try {
      return NostrKeys.normalizePrivateKey(hex);
    } on ArgumentError {
      return null;
    }
  }

  /// Fetch a profile from relays
  Future<NostrProfile?> fetchProfile(String pubkey) async {
    LoggerService.debug('Fetching profile for ${LoggerService.mask(pubkey)}');

    final events = await _relayPool.fetch(
      filter: {
        'kinds': [0],
        'authors': [pubkey],
        'limit': 1,
      },
      timeoutSeconds: 5,
      maxEvents: 1,
    );

    if (events.isEmpty) {
      LoggerService.debug('No profile found');
      return null;
    }

    final event = events.first;
    final npub = hexToNpub(pubkey) ?? pubkey;

    try {
      final profile = NostrProfile.fromEventContent(
        pubkey,
        npub,
        event.content,
        createdAt: event.createdAt,
      );

      // Cache
      await _cache.cacheProfile(profile);

      // Update quick cache if this is current user's profile
      if (pubkey == _hexPublicKey) {
        await _updateQuickCache(profile);
      }

      LoggerService.debug('Profile fetched');
      return profile;
    } catch (e) {
      LoggerService.error('Failed to parse profile: $e');
      return null;
    }
  }

  void _fetchProfileInBackground(String pubkey) {
    Future(() async {
      final profile = await fetchProfile(pubkey);
      if (profile != null) {
        _currentProfile = profile;
      }
    });
  }

  /// Whether a profile whose Lightning address (lud16) is [current] should
  /// switch to [address]: only when it has none or still uses the lapsed
  /// sabiwallet.xyz domain. An address the user chose elsewhere is kept.
  static bool shouldAdoptLightningAddress(String? current, String address) {
    final c = (current ?? '').trim().toLowerCase();
    if (c == address.trim().toLowerCase()) return false;
    return c.isEmpty || c.endsWith('@sabiwallet.xyz');
  }

  /// Relays that must confirm (EOSE, no event) that a key has no profile
  /// before a first profile is published for it.
  static const int minRelaysConfirmingNoProfile = 3;

  /// Whether a key with this many relays confirming "no profile" out of
  /// [asked] may get a first profile published.
  static bool noProfileConfirmed(int responded, int asked) =>
      asked > 0 && responded >= minRelaysConfirmingNoProfile;

  /// True only when enough relays answered (EOSE) and none has a profile
  /// for [pubkey]. False when relays are unreachable or slow: then we don't
  /// know, and must not publish over a profile we could not see.
  Future<bool> _confirmedNoProfile(String pubkey) async {
    var responded = 0;
    var asked = 0;
    final events = await _relayPool.fetch(
      filter: {
        'kinds': [0],
        'authors': [pubkey],
        'limit': 1,
      },
      timeoutSeconds: 8,
      maxEvents: 1,
      waitForEose: true,
      onDone: (r, a) {
        responded = r;
        asked = a;
      },
    );
    return events.isEmpty && noProfileConfirmed(responded, asked);
  }

  /// Publishes [address] as the profile's Lightning address when
  /// [shouldAdoptLightningAddress] says so. Builds on the profile just
  /// fetched from relays. A key with no profile yet (a new identity) gets a
  /// first profile with the address, but only when several relays confirm
  /// there is none, so a profile we failed to fetch is never overwritten.
  /// Offline it does nothing. Returns true when it published. Never throws.
  Future<bool> adoptLightningAddress(String address) async {
    try {
      await init();
      final pubkey = _hexPublicKey;
      if (_hexPrivateKey == null || pubkey == null) return false;
      final fetched = await fetchProfile(pubkey);
      if (fetched == null) {
        if (!await _confirmedNoProfile(pubkey)) return false;
        return await updateProfile(lud16: address);
      }
      if (!shouldAdoptLightningAddress(fetched.lud16, address)) return false;
      _currentProfile = fetched;
      return await updateProfile(lud16: address);
    } catch (e) {
      LoggerService.warn('Lightning address not published: ${e.runtimeType}');
      return false;
    }
  }

  /// Update the current user's profile
  /// Returns true if successful
  Future<bool> updateProfile({
    String? name,
    String? displayName,
    String? about,
    String? picture,
    String? banner,
    String? nip05,
    String? lud16,
    String? website,
  }) async {
    // Ensure service is initialized before updating
    if (!_initialized || _hexPrivateKey == null) {
      LoggerService.warn(
        'NostrProfileService not initialized, initializing now...',
      );
      await init(force: true);
    }

    if (_hexPrivateKey == null || _hexPublicKey == null) {
      LoggerService.error(
        'NostrProfileService: No private key available after init',
      );
      LoggerService.error('_hexPrivateKey is null: ${_hexPrivateKey == null}');
      LoggerService.error('_hexPublicKey is null: ${_hexPublicKey == null}');
      throw Exception(
        'No private key available - cannot update profile. Please set up Nostr keys first.',
      );
    }

    LoggerService.debug(
      'Updating profile for ${LoggerService.mask(_hexPublicKey)}',
    );

    // Get current profile or create new one
    final current =
        _currentProfile ??
        NostrProfile(
          pubkey: _hexPublicKey!,
          npub: hexToNpub(_hexPublicKey!) ?? '',
        );

    // Create updated profile
    final updated = current.copyWith(
      name: name,
      displayName: displayName,
      about: about,
      picture: picture,
      banner: banner,
      nip05: nip05,
      lud16: lud16,
    );

    // Build event content
    final content = jsonEncode(updated.toEventContent());

    // Create and sign event
    final event = _createSignedEvent(kind: 0, content: content, tags: []);

    if (event == null) {
      throw Exception('Failed to sign event');
    }

    // Publish to relays
    final successCount = await _relayPool.publish(event);

    if (successCount > 0) {
      _currentProfile = updated;
      await _cache.cacheProfile(updated);
      LoggerService.info(
        'Profile updated successfully (published to $successCount relays)',
      );
      return true;
    }

    LoggerService.error('Failed to publish profile update');
    return false;
  }

  MediaUploadService? _mediaUploader;

  /// Media uploads (NIP-96 + NIP-98, Blossom fallback), signed with the
  /// current identity. See [MediaUploadService].
  MediaUploadService get mediaUploader =>
      _mediaUploader ??= MediaUploadService(signer: signEvent);

  /// Prepares (resize, JPEG, strip EXIF/GPS) and uploads a photo. Returns
  /// the URL and server, or a typed error. Never throws.
  /// [filename] is unused by the servers (the file is always re-encoded as
  /// JPEG) and kept for the [uploadImageBytes] signature.
  Future<MediaUploadResult> uploadMedia(
    Uint8List bytes,
    String filename, {
    String? caption,
  }) async {
    if (!_initialized || _hexPrivateKey == null) {
      try {
        await init(force: true);
      } catch (e) {
        LoggerService.warn('Nostr init before upload failed: $e');
      }
    }
    return mediaUploader.uploadImage(bytes, caption: caption);
  }

  /// Uploads an image file and returns its URL, or null on failure.
  /// Prefer [uploadMedia] for the failure reason.
  Future<String?> uploadImage(File imageFile) async {
    try {
      final bytes = await imageFile.readAsBytes();
      return (await uploadMedia(bytes, 'photo.jpg')).url;
    } catch (e) {
      LoggerService.error('Upload error: ${e.runtimeType}');
      return null;
    }
  }

  /// Uploads image bytes (picker results) and returns the URL, or null on
  /// failure. Prefer [uploadMedia] for the failure reason.
  Future<String?> uploadImageBytes(Uint8List bytes, String filename) async =>
      (await uploadMedia(bytes, filename)).url;

  /// Builds and signs an event with the current identity (id, sig and
  /// created_at all set consistently). Returns null when there is no private
  /// key (read-only identity) or signing fails. The key never leaves this
  /// service.
  ///
  /// [createdAt] (unix seconds) overrides the timestamp, e.g. for NIP-59
  /// seals, which use a randomized time in the past.
  Map<String, dynamic>? signEvent({
    required int kind,
    required String content,
    List<List<String>> tags = const [],
    int? createdAt,
  }) => _createSignedEvent(
    kind: kind,
    content: content,
    tags: tags,
    createdAt: createdAt,
  );

  // NIP-44 conversation keys derived from the current private key, per peer
  // pubkey. Kept in memory only and dropped whenever the keys change.
  final Map<String, Uint8List> _conversationKeys = {};
  String? _conversationKeysOwner;

  Uint8List? _conversationKey(String peerPubkey) {
    final priv = _hexPrivateKey;
    if (priv == null) return null;
    if (_conversationKeysOwner != _hexPublicKey) {
      _conversationKeys.clear();
      _conversationKeysOwner = _hexPublicKey;
    }
    if (_conversationKeys.length > 200) _conversationKeys.clear();
    return _conversationKeys[peerPubkey] ??= Nip44.conversationKey(
      priv,
      peerPubkey,
    );
  }

  /// NIP-44 v2 encrypts [plaintext] from the current identity to
  /// [peerPubkey] (hex). Returns null without a private key. The key and the
  /// derived conversation key never leave this service.
  /// Throws [Nip44Exception] for an invalid peer key or plaintext.
  String? nip44Encrypt(String peerPubkey, String plaintext) {
    final key = _conversationKey(peerPubkey);
    return key == null ? null : Nip44.encrypt(plaintext, key);
  }

  /// NIP-44 v2 decrypts [payload] sent between the current identity and
  /// [peerPubkey]. Returns null without a private key; throws
  /// [Nip44Exception] when the payload is invalid or not for us.
  String? nip44Decrypt(String peerPubkey, String payload) {
    final key = _conversationKey(peerPubkey);
    return key == null ? null : Nip44.decrypt(payload, key);
  }

  /// Create a signed Nostr event
  Map<String, dynamic>? _createSignedEvent({
    required int kind,
    required String content,
    required List<List<String>> tags,
    int? createdAt,
  }) {
    if (_hexPrivateKey == null || _hexPublicKey == null) return null;

    try {
      // Compute id + Schnorr signature (NIP-01) with the user's key.
      final event = NostrEventSigner.signEventJson(
        privateKeyHex: _hexPrivateKey!,
        kind: kind,
        tags: tags,
        content: content,
        createdAt: createdAt,
      );

      LoggerService.info(
        'Event signed with pubkey: ${LoggerService.mask(_hexPublicKey)}',
      );

      return event;
    } catch (e) {
      LoggerService.error('Failed to sign event: $e');
      return null;
    }
  }

  /// Follow a user
  Future<bool> follow(String pubkey) async {
    // Get current follows
    final follows = await _cache.getCachedFollows(_hexPublicKey ?? '');

    if (follows.contains(pubkey)) {
      return true; // Already following
    }

    final newFollows = [...follows, pubkey];
    return await _publishFollowList(newFollows);
  }

  /// Unfollow a user
  Future<bool> unfollow(String pubkey) async {
    final follows = await _cache.getCachedFollows(_hexPublicKey ?? '');

    if (!follows.contains(pubkey)) {
      return true; // Not following anyway
    }

    final newFollows = follows.where((p) => p != pubkey).toList();
    return await _publishFollowList(newFollows);
  }

  /// Publish updated follow list (kind 3)
  Future<bool> _publishFollowList(List<String> follows) async {
    if (_hexPrivateKey == null) {
      throw Exception('No private key - cannot update follows');
    }

    final tags = follows.map((p) => ['p', p]).toList();

    final event = _createSignedEvent(kind: 3, content: '', tags: tags);

    if (event == null) return false;

    final successCount = await _relayPool.publish(event);

    if (successCount > 0) {
      await _cache.cacheFollows(_hexPublicKey!, follows);
      LoggerService.info('Follow list updated ($successCount relays)');
      return true;
    }

    return false;
  }

  /// Check if following a user
  Future<bool> isFollowing(String pubkey) async {
    final follows = await _cache.getCachedFollows(_hexPublicKey ?? '');
    return follows.contains(pubkey);
  }

  // ==================== Bech32 Utilities ====================

  /// Convert hex public key to npub (bech32)
  static String? hexToNpub(String hexPubKey) {
    try {
      final bytes = <int>[];
      for (var i = 0; i < hexPubKey.length; i += 2) {
        bytes.add(int.parse(hexPubKey.substring(i, i + 2), radix: 16));
      }

      final converted = _convertBits(bytes, 8, 5, true);
      if (converted == null) return null;

      return const Bech32Codec().encode(Bech32('npub', converted));
    } catch (e) {
      return null;
    }
  }

  /// Convert npub (bech32) to hex public key
  static String? npubToHex(String npub) {
    try {
      if (!npub.startsWith('npub1')) return null;

      final decoded = const Bech32Codec().decode(npub);
      final data = _convertBits(decoded.data, 5, 8, false);
      if (data == null) return null;

      return data.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    } catch (e) {
      return null;
    }
  }

  /// Convert hex private key to nsec (bech32)
  String? _hexToNsec(String hexPrivKey) {
    try {
      final bytes = <int>[];
      for (var i = 0; i < hexPrivKey.length; i += 2) {
        bytes.add(int.parse(hexPrivKey.substring(i, i + 2), radix: 16));
      }

      final converted = _convertBits(bytes, 8, 5, true);
      if (converted == null) return null;

      return const Bech32Codec().encode(Bech32('nsec', converted));
    } catch (e) {
      return null;
    }
  }

  String? _nsecToHex(String nsec) => nsecToHex(nsec);

  /// Convert nsec (bech32) to hex private key
  static String? nsecToHex(String nsec) {
    try {
      if (!nsec.startsWith('nsec1')) return null;

      final decoded = const Bech32Codec().decode(nsec);
      final data = _convertBits(decoded.data, 5, 8, false);
      if (data == null) return null;

      return data.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    } catch (e) {
      return null;
    }
  }

  /// Convert bits between different bases (for bech32)
  static List<int>? _convertBits(
    List<int> data,
    int fromBits,
    int toBits,
    bool pad,
  ) {
    var acc = 0;
    var bits = 0;
    final result = <int>[];
    final maxv = (1 << toBits) - 1;

    for (final value in data) {
      if (value < 0 || (value >> fromBits) != 0) return null;
      acc = (acc << fromBits) | value;
      bits += fromBits;
      while (bits >= toBits) {
        bits -= toBits;
        result.add((acc >> bits) & maxv);
      }
    }

    if (pad) {
      if (bits > 0) {
        result.add((acc << (toBits - bits)) & maxv);
      }
    } else if (bits >= fromBits || ((acc << (toBits - bits)) & maxv) != 0) {
      return null;
    }

    return result;
  }

  /// Get stored npub
  Future<String?> getNpub() async {
    return await _secureStorage.read(key: _npubKey);
  }

  /// Get stored nsec (be careful!)
  Future<String?> getNsec() async {
    return await _secureStorage.read(key: _nsecKey);
  }

  /// Check if Nostr is configured
  Future<bool> isConfigured() async {
    final npub = await getNpub();
    return npub != null && npub.isNotEmpty;
  }
}
