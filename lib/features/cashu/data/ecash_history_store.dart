import 'dart:convert';
import 'dart:io';

import 'package:sabi_wallet/features/cashu/domain/ecash_history.dart';

/// Persists the ecash activity list (newest first).
abstract class EcashHistoryStore {
  Future<List<EcashHistoryEntry>> load();
  Future<void> save(List<EcashHistoryEntry> entries);
}

class InMemoryEcashHistoryStore implements EcashHistoryStore {
  List<EcashHistoryEntry> _entries = const [];

  @override
  Future<List<EcashHistoryEntry>> load() async => List.of(_entries);

  @override
  Future<void> save(List<EcashHistoryEntry> entries) async =>
      _entries = List.of(entries);
}

/// JSON file next to the ecash SQLite database (app support dir). Contains
/// amounts, times and states only; no tokens or keys.
class FileEcashHistoryStore implements EcashHistoryStore {
  FileEcashHistoryStore(this.file);

  final File file;

  @override
  Future<List<EcashHistoryEntry>> load() async {
    if (!await file.exists()) return [];
    try {
      final list = jsonDecode(await file.readAsString()) as List<dynamic>;
      return [
        for (final e in list)
          EcashHistoryEntry.fromJson((e as Map).cast<String, Object?>()),
      ];
    } catch (_) {
      // A corrupt history must not block the wallet; balances live in SQLite.
      return [];
    }
  }

  @override
  Future<void> save(List<EcashHistoryEntry> entries) async {
    await file.parent.create(recursive: true);
    final tmp = File('${file.path}.tmp');
    await tmp.writeAsString(jsonEncode([for (final e in entries) e.toJson()]));
    await tmp.rename(file.path);
  }
}
