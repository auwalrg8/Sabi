import 'dart:convert';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:sabi_wallet/core/services/logger_service.dart';
import 'breez_api_key.local.dart' as breez_local; // Local, gitignored
import 'breez_key_check.dart';

class BreezConfig {
  // Cloudflare Worker URL (100% safe to commit - key encrypted in Cloudflare)
  static const String _configUrl =
      "https://sabi-breez-config.sabibwallet.workers.dev";
  static const String _cacheKey = 'breez_api_key_cached';
  static const _secureStorage = FlutterSecureStorage();

  /// Enable Regtest network for testing (no API key required)
  /// Set to true for development/testing, false for production
  static const bool useRegtest = false; // Mainnet by default

  // Local override API key (gitignored file) or dart-define
  static const String localOverrideApiKey = breez_local.breezApiKey;

  // Build-time override from --dart-define=BREEZ_API_KEY=... (preferred for CI/local)
  static const String _dartDefineApiKey = String.fromEnvironment(
    'BREEZ_API_KEY',
    defaultValue: '',
  );

  /// Get network type based on useRegtest flag
  static String get networkType => useRegtest ? 'regtest' : 'mainnet';

  /// Fetches Breez API key from Cloudflare Worker with offline caching
  ///
  /// Strategy:
  /// 1. If useRegtest is true, return empty string (no API key needed)
  /// 2. Try to fetch from Cloudflare (online)
  /// 3. Cache successfully fetched key in secure storage
  /// 4. If offline/error, use cached key as fallback
  static Future<String> get apiKey async {
    // A valid embedded key (local file or dart-define) is used immediately.
    // A truncated or malformed one is skipped so the Worker / cache path
    // below can still supply a working key.
    final local = usableEmbeddedKey(
      localOverrideApiKey,
      source: 'local override',
    );
    if (local != null) {
      LoggerService.debug('Using local override Breez API key');
      return local;
    }
    final defined = usableEmbeddedKey(_dartDefineApiKey, source: 'dart-define');
    if (defined != null) {
      LoggerService.debug('Using dart-define Breez API key');
      return defined;
    }

    // Regtest doesn't require API key
    if (useRegtest) {
      LoggerService.debug('Using Regtest network - no API key required');
      return '';
    }
    try {
      // Attempt online fetch with 5-second timeout
      final res = await http
          .get(Uri.parse(_configUrl))
          .timeout(const Duration(seconds: 5));

      if (res.statusCode == 200) {
        final json = jsonDecode(res.body);
        final key = json['breezApiKey'] as String;

        // Cache successfully fetched key
        await _secureStorage.write(key: _cacheKey, value: key);
        LoggerService.info('Breez API key fetched from Cloudflare');
        return key;
      } else {
        LoggerService.warn(
          'Cloudflare returned ${res.statusCode}, using cache',
        );
      }
    } catch (e) {
      LoggerService.warn(
        'Network error fetching API key: $e - using cached key',
      );
    }

    // Fallback to cached key
    final cachedKey = await _secureStorage.read(key: _cacheKey);
    if (cachedKey != null && cachedKey.isNotEmpty) {
      LoggerService.debug('Using cached Breez API key (offline mode)');
      return cachedKey;
    }

    throw Exception(
      'No Breez API key available. '
      'Ensure you have internet connection on first app launch.',
    );
  }

  /// Returns [key] when it is a usable embedded Breez key, otherwise null.
  ///
  /// Null or empty means "not set" and returns null silently. A non-empty key
  /// that [BreezKeyCheck.problem] rejects (blank, not base64, or cut short)
  /// also returns null, with a warning that names only the reason, never the
  /// key. Pure apart from logging, so it can be unit tested without network.
  static String? usableEmbeddedKey(String? key, {String source = 'embedded'}) {
    if (key == null || key.isEmpty) return null;
    final problem = BreezKeyCheck.problem(key);
    if (problem != null) {
      LoggerService.warn(
        'Ignoring $source Breez API key: $problem. '
        'Falling back to the config Worker / cached key.',
      );
      return null;
    }
    return key;
  }

  static const String environment = 'production';
  static const String appName = 'Sabi Wallet';
}
