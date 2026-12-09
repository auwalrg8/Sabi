import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:sabi_wallet/features/cashu/domain/ecash_mint_info.dart';
import 'package:sabi_wallet/features/cashu/domain/ecash_mint_url.dart';

/// [EcashMintInfoFetcher] over HTTPS with `package:http`.
///
/// Resolves the host first and refuses private/loopback addresses
/// ([EcashMintUrl.isPublicAddress]), does not follow redirects, gives up
/// after [timeout] and reads at most [maxBytes] of the body.
class HttpEcashMintInfoFetcher implements EcashMintInfoFetcher {
  HttpEcashMintInfoFetcher({
    http.Client? client,
    this.timeout = const Duration(seconds: 10),
    this.maxBytes = 256 * 1024,
    Future<List<InternetAddress>> Function(String host)? lookup,
  }) : _client = client,
       _lookup = lookup ?? InternetAddress.lookup;

  final http.Client? _client;
  final Duration timeout;
  final int maxBytes;
  final Future<List<InternetAddress>> Function(String host) _lookup;

  static const _unreachable = EcashMintCheckException(
    'Could not reach this mint. Check the address and your connection.',
  );

  @override
  Future<Object?> fetchInfo(String mintUrl) async {
    final uri = Uri.parse('$mintUrl/v1/info');
    if (uri.scheme != 'https') {
      throw const EcashMintCheckException('Only https mints can be added.');
    }
    final client = _client ?? http.Client();
    try {
      return await _fetch(client, uri).timeout(timeout);
    } on EcashMintCheckException {
      rethrow;
    } on TimeoutException {
      throw const EcashMintCheckException(
        'The mint did not answer within 10 seconds.',
      );
    } on FormatException {
      throw const EcashMintCheckException(
        'This address did not answer like a Cashu mint.',
      );
    } catch (_) {
      throw _unreachable;
    } finally {
      if (_client == null) client.close();
    }
  }

  Future<Object?> _fetch(http.Client client, Uri uri) async {
    if (InternetAddress.tryParse(uri.host) == null) {
      final addresses = await _lookup(uri.host);
      if (addresses.isEmpty) throw _unreachable;
      if (addresses.any((a) => !EcashMintUrl.isPublicAddress(a))) {
        throw const EcashMintCheckException(
          'This mint address points to a local or private network.',
        );
      }
    }
    final request =
        http.Request('GET', uri)
          ..followRedirects = false
          ..headers['Accept'] = 'application/json';
    final response = await client.send(request);
    if (response.statusCode != 200) {
      throw EcashMintCheckException(
        response.statusCode >= 300 && response.statusCode < 400
            ? 'The mint address redirects elsewhere. Enter the final address.'
            : 'The mint answered with an error (HTTP ${response.statusCode}).',
      );
    }
    final bytes = <int>[];
    await for (final chunk in response.stream) {
      bytes.addAll(chunk);
      if (bytes.length > maxBytes) {
        throw const EcashMintCheckException(
          'The mint sent too much data for its info.',
        );
      }
    }
    return jsonDecode(utf8.decode(bytes));
  }
}
