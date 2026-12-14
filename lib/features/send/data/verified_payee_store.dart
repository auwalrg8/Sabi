import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sabi_wallet/core/services/logger_service.dart';
import 'package:sabi_wallet/services/breez_spark_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The payee Branta verified for a send, saved at send time.
@immutable
class VerifiedPayee {
  const VerifiedPayee({
    required this.name,
    this.logoUrl,
    this.logoLightUrl,
    required this.verifiedAt,
  });

  final String name;
  final String? logoUrl;
  final String? logoLightUrl;
  final DateTime verifiedAt;

  Map<String, dynamic> toJson() => {
    'name': name,
    if (logoUrl != null) 'logo': logoUrl,
    if (logoLightUrl != null) 'logoLight': logoLightUrl,
    'at': verifiedAt.millisecondsSinceEpoch,
  };

  static VerifiedPayee? fromJson(Object? json) {
    if (json is! Map) return null;
    final name = json['name'];
    if (name is! String || name.isEmpty) return null;
    final at = json['at'];
    return VerifiedPayee(
      name: name,
      logoUrl: json['logo'] as String?,
      logoLightUrl: json['logoLight'] as String?,
      verifiedAt: DateTime.fromMillisecondsSinceEpoch(at is int ? at : 0),
    );
  }
}

/// Verified payees by payment, kept on the device only.
///
/// A payment is found by its SDK id, its bolt11 invoice or its on-chain
/// txid, whichever the history record carries.
class VerifiedPayeeStore {
  static const _prefsKey = 'verified_payees_v1';

  /// Oldest entries are dropped beyond this many.
  static const maxEntries = 500;

  static String _idKey(String id) => 'id:$id';
  static String _invoiceKey(String bolt11) => 'ln:${bolt11.toLowerCase()}';
  static String _txidKey(String txid) => 'tx:${txid.toLowerCase()}';

  Future<Map<String, VerifiedPayee>> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_prefsKey);
      if (raw == null) return {};
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return {};
      return {
        for (final e in decoded.entries)
          if (VerifiedPayee.fromJson(e.value) case final payee?)
            e.key as String: payee,
      };
    } catch (e) {
      LoggerService.warn('Could not read verified payees: ${e.runtimeType}');
      return {};
    }
  }

  /// Saves [payee] under every identifier the send produced.
  Future<void> save(
    VerifiedPayee payee, {
    String? paymentId,
    String? bolt11,
    String? txid,
  }) async {
    final keys = [
      if (paymentId != null && paymentId.isNotEmpty) _idKey(paymentId),
      if (bolt11 != null && bolt11.isNotEmpty) _invoiceKey(bolt11),
      if (txid != null && txid.isNotEmpty) _txidKey(txid),
    ];
    if (keys.isEmpty) return;
    final all = await load();
    for (final k in keys) {
      all[k] = payee;
    }
    final kept =
        all.entries.toList()
          ..sort((a, b) => b.value.verifiedAt.compareTo(a.value.verifiedAt));
    final trimmed = Map.fromEntries(kept.take(maxEntries));
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _prefsKey,
      jsonEncode(trimmed.map((k, v) => MapEntry(k, v.toJson()))),
    );
  }

  /// The verified payee for a history [payment], if any.
  static VerifiedPayee? lookup(
    Map<String, VerifiedPayee> payees,
    PaymentRecord payment,
  ) {
    if (payees.isEmpty || payment.isIncoming) return null;
    final bolt11 = payment.bolt11;
    final txid = payment.txid;
    return payees[_idKey(payment.id)] ??
        (bolt11 != null && bolt11.isNotEmpty
            ? payees[_invoiceKey(bolt11)]
            : null) ??
        (txid != null && txid.isNotEmpty ? payees[_txidKey(txid)] : null);
  }
}

final verifiedPayeeStoreProvider = Provider<VerifiedPayeeStore>(
  (ref) => VerifiedPayeeStore(),
);

/// All saved verified payees. Invalidate after saving one.
final verifiedPayeesProvider = FutureProvider<Map<String, VerifiedPayee>>(
  (ref) => ref.watch(verifiedPayeeStoreProvider).load(),
);
