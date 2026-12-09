import 'dart:io' show InternetAddress, InternetAddressType;

/// Result of [EcashMintUrl.parse]: either a normalised [url] or a short
/// [error] for the user.
class EcashMintUrlResult {
  const EcashMintUrlResult._(this.url, this.error);

  const EcashMintUrlResult.ok(String url) : this._(url, null);
  const EcashMintUrlResult.invalid(String error) : this._(null, error);

  /// Normalised URL: `https://host[:port][/path]`, lower-case scheme and
  /// host, no trailing slash, no query or fragment.
  final String? url;
  final String? error;

  bool get isValid => url != null;
}

/// Checks and normalises a mint URL typed by the user (pure, no network).
///
/// Rules: `https://` only (a missing scheme gets `https://`; `http://` and
/// other schemes are refused), no user name or password, no query or
/// fragment, a real public host name or public IP (no `localhost`, `.local`,
/// `.internal`, single-label hosts, private, loopback, link-local, CGNAT or
/// other reserved addresses). The default port 443 and trailing slashes
/// are dropped.
///
/// This does not resolve DNS; the network fetcher checks the resolved
/// addresses again with [isPublicAddress].
class EcashMintUrl {
  EcashMintUrl._();

  static const _blockedSuffixes = [
    '.localhost',
    '.local',
    '.internal',
    '.lan',
    '.home',
    '.arpa',
    '.invalid',
    '.test',
    '.example',
    '.onion',
  ];

  static EcashMintUrlResult parse(String input) {
    var text = input.trim();
    if (text.isEmpty) {
      return const EcashMintUrlResult.invalid('Enter the mint address.');
    }
    if (text.contains(RegExp(r'\s'))) {
      return const EcashMintUrlResult.invalid(
        'A mint address cannot contain spaces.',
      );
    }
    final schemeMatch = RegExp(r'^([a-zA-Z][a-zA-Z0-9+.-]*):').firstMatch(text);
    final hasAuthority = text.contains('://');
    if (!hasAuthority) {
      if (schemeMatch != null && !RegExp(r'^[^:/]+:\d+(/|$)').hasMatch(text)) {
        return const EcashMintUrlResult.invalid(
          'Enter a web address starting with https://',
        );
      }
      text = 'https://$text';
    }
    final Uri uri;
    try {
      uri = Uri.parse(text);
    } on FormatException {
      return const EcashMintUrlResult.invalid('That is not a valid address.');
    }
    final scheme = uri.scheme.toLowerCase();
    if (scheme == 'http') {
      return const EcashMintUrlResult.invalid(
        'Only secure mints (https://) can be added.',
      );
    }
    if (scheme != 'https') {
      return const EcashMintUrlResult.invalid(
        'Enter a web address starting with https://',
      );
    }
    if (uri.userInfo.isNotEmpty || uri.authority.contains('@')) {
      return const EcashMintUrlResult.invalid(
        'The mint address must not contain a user name or password.',
      );
    }
    if (uri.hasQuery || uri.hasFragment) {
      return const EcashMintUrlResult.invalid(
        'The mint address must not contain ? or #.',
      );
    }
    final host = uri.host.toLowerCase();
    if (host.isEmpty) {
      return const EcashMintUrlResult.invalid('That is not a valid address.');
    }
    final hostError = _hostError(host);
    if (hostError != null) return EcashMintUrlResult.invalid(hostError);

    final port = uri.hasPort && uri.port != 443 ? ':${uri.port}' : '';
    final path = uri.path.replaceAll(RegExp(r'/+$'), '');
    final hostPart = host.contains(':') ? '[$host]' : host;
    return EcashMintUrlResult.ok('https://$hostPart$port$path');
  }

  static const _privateHostError =
      'Local and private network addresses cannot be used as a mint.';

  static String? _hostError(String host) {
    final ip = InternetAddress.tryParse(host);
    if (ip != null) return isPublicAddress(ip) ? null : _privateHostError;
    if (host == 'localhost' ||
        _blockedSuffixes.any(
          (s) => host.endsWith(s) || host == s.substring(1),
        )) {
      return _privateHostError;
    }
    final labels = host.split('.');
    if (labels.length < 2 || labels.any((l) => l.isEmpty)) {
      return 'Enter the full mint address, e.g. https://…';
    }
    // Numeric-looking hosts that are not dotted quads (e.g. "2130706433",
    // "0x7f.1") can still resolve to private addresses: refuse them.
    if (RegExp(r'^(0x[0-9a-f]+|\d+)$').hasMatch(labels.last)) {
      return _privateHostError;
    }
    if (!RegExp(r'^[a-z0-9-]+$').hasMatch(labels.join())) {
      return 'That is not a valid address.';
    }
    return null;
  }

  /// False for loopback, private, link-local, CGNAT, multicast, unspecified,
  /// documentation and other reserved IPv4/IPv6 addresses.
  static bool isPublicAddress(InternetAddress ip) {
    final b = ip.rawAddress;
    if (ip.type == InternetAddressType.IPv4) return _publicV4(b);
    if (ip.type != InternetAddressType.IPv6 || b.length != 16) return false;
    // IPv4-mapped (::ffff:a.b.c.d) and IPv4-compatible (::a.b.c.d).
    final first10Zero = b.take(10).every((x) => x == 0);
    if (first10Zero && b[10] == 0xff && b[11] == 0xff) {
      return _publicV4(b.sublist(12));
    }
    if (b.take(12).every((x) => x == 0)) return false; // ::, ::1, ::a.b.c.d
    if (b[0] & 0xfe == 0xfc) return false; // fc00::/7 unique local
    if (b[0] == 0xfe && b[1] & 0xc0 == 0x80) return false; // fe80::/10
    if (b[0] == 0xfe && b[1] & 0xc0 == 0xc0) return false; // fec0::/10
    if (b[0] == 0xff) return false; // multicast
    if (b[0] == 0x20 && b[1] == 0x01 && b[2] == 0x0d && b[3] == 0xb8) {
      return false; // 2001:db8::/32 documentation
    }
    if (b[0] == 0x00 && b[1] == 0x64 && b[2] == 0xff && b[3] == 0x9b) {
      return _publicV4(b.sublist(12)); // 64:ff9b::/96 NAT64
    }
    return true;
  }

  static bool _publicV4(List<int> b) {
    final a = b[0], c = b[1];
    if (a == 0 || a == 10 || a == 127) return false;
    if (a == 100 && c >= 64 && c <= 127) return false; // CGNAT
    if (a == 169 && c == 254) return false;
    if (a == 172 && c >= 16 && c <= 31) return false;
    if (a == 192 && c == 168) return false;
    if (a == 192 && c == 0 && (b[2] == 0 || b[2] == 2)) return false;
    if (a == 198 && (c == 18 || c == 19)) return false;
    if (a == 198 && c == 51 && b[2] == 100) return false;
    if (a == 203 && c == 0 && b[2] == 113) return false;
    if (a >= 224) return false; // multicast, reserved, broadcast
    return true;
  }
}
