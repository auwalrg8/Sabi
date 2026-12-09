import 'package:hive_flutter/hive_flutter.dart';
import 'package:sabi_wallet/core/services/logger_service.dart';

/// Device-only bookmarks ("Saved") for marketplace listings.
///
/// Stores only [MarketplaceListing.dedupeKey] values (`pubkey:d`), newest
/// first. Nothing is published to Nostr.
abstract class SavedListingsStore {
  Future<List<String>> load();
  Future<void> save(List<String> keys);
}

/// [SavedListingsStore] in the Hive box `marketplace_saved`.
class HiveSavedListingsStore implements SavedListingsStore {
  static const String boxName = 'marketplace_saved';
  static const String _key = 'saved_keys_v1';

  Box? _box;

  Future<Box> _open() async => _box ??= await Hive.openBox(boxName);

  @override
  Future<List<String>> load() async {
    try {
      final raw = (await _open()).get(_key);
      if (raw is List) return raw.whereType<String>().toList();
    } catch (e) {
      LoggerService.warn('Saved listings unreadable: $e');
    }
    return <String>[];
  }

  @override
  Future<void> save(List<String> keys) async =>
      (await _open()).put(_key, List<String>.from(keys));
}

/// In-memory [SavedListingsStore] (tests).
class MemorySavedListingsStore implements SavedListingsStore {
  MemorySavedListingsStore([List<String>? keys]) : keys = keys ?? [];

  List<String> keys;

  @override
  Future<List<String>> load() async => List<String>.from(keys);

  @override
  Future<void> save(List<String> keys) async =>
      this.keys = List<String>.from(keys);
}
