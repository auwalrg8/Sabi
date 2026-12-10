import 'package:hive_flutter/hive_flutter.dart';
import 'package:sabi_wallet/core/services/logger_service.dart';

/// Local, device-only marketplace settings: whether the safety disclaimer was
/// accepted, blocked sellers (mute list), listings the user reported and the
/// user's default phone / WhatsApp number.
///
/// Nothing here is published to Nostr by itself (the phone number is only
/// published when the seller opts in on a listing, or sent in a private DM).
/// Never log the phone number. (Publishing the mute list as NIP-51
/// and reports as NIP-56 is a possible later step.)
abstract class MarketplacePrefs {
  Future<bool> disclaimerAccepted();
  Future<void> acceptDisclaimer();

  /// Hex pubkeys of blocked sellers.
  Future<Set<String>> blockedSellers();
  Future<void> blockSeller(String pubkey);
  Future<void> unblockSeller(String pubkey);

  /// `pubkey:d` keys ([MarketplaceListing.dedupeKey]) of reported listings.
  Future<Set<String>> reportedListings();
  Future<void> reportListing(String dedupeKey);

  /// Browse layout: true for the 2-column grid (default), false for list.
  Future<bool> gridView();
  Future<void> setGridView(bool grid);

  /// The user's default phone / WhatsApp number (E.164), or null.
  Future<String?> phoneNumber();

  /// Saves [e164] as the default number; null or empty clears it.
  Future<void> setPhoneNumber(String? e164);
}

/// [MarketplacePrefs] stored in a Hive box (Hive is initialised in main()).
class HiveMarketplacePrefs implements MarketplacePrefs {
  static const String boxName = 'marketplace_prefs';
  static const String _disclaimerKey = 'disclaimer_accepted_v1';
  static const String _blockedKey = 'blocked_sellers';
  static const String _reportedKey = 'reported_listings';
  static const String _gridKey = 'browse_grid_view';
  static const String _phoneKey = 'contact_phone_v1';

  Box? _box;

  Future<Box> _open() async => _box ??= await Hive.openBox(boxName);

  Future<Set<String>> _readSet(String key) async {
    try {
      final raw = (await _open()).get(key);
      if (raw is List) return raw.whereType<String>().toSet();
    } catch (e) {
      LoggerService.warn('Marketplace prefs unreadable: $e');
    }
    return <String>{};
  }

  Future<void> _writeSet(String key, Set<String> values) async =>
      (await _open()).put(key, values.toList());

  @override
  Future<bool> disclaimerAccepted() async {
    try {
      return (await _open()).get(_disclaimerKey, defaultValue: false) == true;
    } catch (e) {
      LoggerService.warn('Marketplace prefs unreadable: $e');
      return false;
    }
  }

  @override
  Future<void> acceptDisclaimer() async =>
      (await _open()).put(_disclaimerKey, true);

  @override
  Future<Set<String>> blockedSellers() => _readSet(_blockedKey);

  @override
  Future<void> blockSeller(String pubkey) async =>
      _writeSet(_blockedKey, (await blockedSellers())..add(pubkey));

  @override
  Future<void> unblockSeller(String pubkey) async =>
      _writeSet(_blockedKey, (await blockedSellers())..remove(pubkey));

  @override
  Future<Set<String>> reportedListings() => _readSet(_reportedKey);

  @override
  Future<void> reportListing(String dedupeKey) async =>
      _writeSet(_reportedKey, (await reportedListings())..add(dedupeKey));

  @override
  Future<bool> gridView() async {
    try {
      return (await _open()).get(_gridKey, defaultValue: true) != false;
    } catch (e) {
      LoggerService.warn('Marketplace prefs unreadable: $e');
      return true;
    }
  }

  @override
  Future<void> setGridView(bool grid) async =>
      (await _open()).put(_gridKey, grid);

  @override
  Future<String?> phoneNumber() async {
    try {
      final raw = (await _open()).get(_phoneKey);
      return raw is String && raw.isNotEmpty ? raw : null;
    } catch (e) {
      // Error type only: never log the number.
      LoggerService.warn('Marketplace prefs unreadable: ${e.runtimeType}');
      return null;
    }
  }

  @override
  Future<void> setPhoneNumber(String? e164) async {
    final box = await _open();
    if (e164 == null || e164.isEmpty) {
      await box.delete(_phoneKey);
    } else {
      await box.put(_phoneKey, e164);
    }
  }
}

/// In-memory [MarketplacePrefs] (tests).
class MemoryMarketplacePrefs implements MarketplacePrefs {
  bool accepted;
  bool grid;
  String? phone;
  final Set<String> blocked;
  final Set<String> reported;

  MemoryMarketplacePrefs({
    this.accepted = false,
    this.grid = true,
    this.phone,
    Set<String>? blocked,
    Set<String>? reported,
  }) : blocked = blocked ?? <String>{},
       reported = reported ?? <String>{};

  @override
  Future<bool> disclaimerAccepted() async => accepted;
  @override
  Future<void> acceptDisclaimer() async => accepted = true;
  @override
  Future<Set<String>> blockedSellers() async => {...blocked};
  @override
  Future<void> blockSeller(String pubkey) async => blocked.add(pubkey);
  @override
  Future<void> unblockSeller(String pubkey) async => blocked.remove(pubkey);
  @override
  Future<Set<String>> reportedListings() async => {...reported};
  @override
  Future<void> reportListing(String dedupeKey) async => reported.add(dedupeKey);
  @override
  Future<bool> gridView() async => grid;
  @override
  Future<void> setGridView(bool grid) async => this.grid = grid;
  @override
  Future<String?> phoneNumber() async => phone;
  @override
  Future<void> setPhoneNumber(String? e164) async =>
      phone = (e164 == null || e164.isEmpty) ? null : e164;
}
