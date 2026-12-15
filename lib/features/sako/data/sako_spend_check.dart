import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:sabi_wallet/core/services/logger_service.dart';
import 'package:sabi_wallet/features/sako/domain/sako_dleq.dart';
import 'package:sako/sako.dart';

/// Asks a mint whether the proofs of a token are spent (NUT-07).
abstract class SakoSpendCheck {
  /// The mint's answer for [token], or null when it could not be asked
  /// (unreadable token, offline, mint error). Null proves nothing.
  Future<SakoSpendSummary?> check(String token);
}

/// NUT-07 over HTTPS, in Dart. The Rust CDK has `check_proofs_spent` but the
/// Sabi bridge does not expose it; doing this in Dart avoids regenerating
/// the bridge and needs only each proof's Y (hash_to_curve of its secret,
/// already implemented for the DLEQ check).
///
/// The request carries only the Ys, never secrets, but it does tell the
/// mint which proofs you are asking about, so call it only for mints the
/// user approved.
class HttpSakoSpendCheck implements SakoSpendCheck {
  /// Creates the checker. [client] is for tests.
  HttpSakoSpendCheck({
    http.Client? client,
    this.timeout = const Duration(seconds: 8),
  }) : _client = client ?? http.Client();

  final http.Client _client;

  /// How long to wait for the mint.
  final Duration timeout;

  /// The Y of a proof secret: compressed secp256k1 point, hex.
  static String yOf(String secret) {
    final Uint8List enc = SakoDleqVerifier.hashToCurve(
      Uint8List.fromList(utf8.encode(secret)),
    ).getEncoded(true);
    return enc.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  }

  @override
  Future<SakoSpendSummary?> check(String token) async {
    final view = parseCashuToken(token.trim());
    if (view == null || view.proofs.isEmpty) return null;
    final ys = [for (final p in view.proofs) yOf(p.secret)];
    return checkYs(view.mint, ys);
  }

  /// Asks [mintUrl] about already computed [ys]. Null on any failure.
  Future<SakoSpendSummary?> checkYs(String mintUrl, List<String> ys) async {
    try {
      final base = mintUrl.trim().replaceAll(RegExp(r'/+$'), '');
      final res = await _client
          .post(
            Uri.parse('$base/v1/checkstate'),
            headers: const {'Content-Type': 'application/json'},
            body: SakoNut07.requestBody(ys),
          )
          .timeout(timeout);
      if (res.statusCode != 200) return null;
      return SakoNut07.parseResponse(res.body, ys);
    } catch (e) {
      LoggerService.debug('Sako spend check unavailable: ${e.runtimeType}');
      return null;
    }
  }
}
