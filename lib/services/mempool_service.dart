import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

/// Reads a Bitcoin transaction's confirmation count from mempool.space.
/// The Breez SDK does not give confirmations for withdrawals or deposits.
class MempoolService {
  MempoolService._();

  static const _base = 'https://mempool.space/api';

  /// Test hook: replaces the HTTP client.
  @visibleForTesting
  static http.Client? debugClient;

  /// Confirmations of [txid]: 0 while in the mempool, null when unknown
  /// (not found, offline, or the explorer failed).
  static Future<int?> confirmations(String txid) async {
    final client = debugClient ?? http.Client();
    try {
      final statusRes = await client
          .get(Uri.parse('$_base/tx/$txid/status'))
          .timeout(const Duration(seconds: 10));
      if (statusRes.statusCode != 200) return null;
      final status = jsonDecode(statusRes.body) as Map<String, dynamic>;
      if (status['confirmed'] != true) return 0;
      final height = status['block_height'];
      if (height is! int) return null;
      final tipRes = await client
          .get(Uri.parse('$_base/blocks/tip/height'))
          .timeout(const Duration(seconds: 10));
      if (tipRes.statusCode != 200) return null;
      final tip = int.tryParse(tipRes.body.trim());
      if (tip == null) return null;
      return tip - height + 1;
    } catch (_) {
      return null;
    } finally {
      if (debugClient == null) client.close();
    }
  }
}
