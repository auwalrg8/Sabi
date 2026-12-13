/// What a mint says about itself at `GET <url>/v1/info` (NUT-06), reduced
/// to what Sabi shows and checks before a user adds the mint.
library;

/// Fetches `<mintUrl>/v1/info`. The real one is `HttpEcashMintInfoFetcher`;
/// tests use a fake. Throws [EcashMintCheckException] with a user message
/// on failure.
abstract class EcashMintInfoFetcher {
  /// Decoded JSON body of `<mintUrl>/v1/info`. [mintUrl] is already
  /// normalised by `EcashMintUrl.parse`.
  Future<Object?> fetchInfo(String mintUrl);
}

/// Why a mint can't be added; [message] is written for the user.
class EcashMintCheckException implements Exception {
  const EcashMintCheckException(this.message);

  final String message;

  @override
  String toString() => 'EcashMintCheckException: $message';
}

/// One NUT a mint supports, for display as a chip.
class EcashNut {
  const EcashNut(this.number);

  final int number;

  static const Map<int, String> _names = {
    4: 'Mint',
    5: 'Melt',
    7: 'Token state',
    8: 'Fee return',
    9: 'Restore',
    10: 'Spending conditions',
    11: 'P2PK',
    12: 'DLEQ proofs',
    14: 'HTLC',
    15: 'Multi-path pay',
    17: 'Live updates',
    19: 'Cached responses',
    20: 'Signed quotes',
    21: 'Auth',
    22: 'Blind auth',
  };

  /// e.g. "NUT-09 Restore".
  String get label {
    final n = 'NUT-${number.toString().padLeft(2, '0')}';
    final name = _names[number];
    return name == null ? n : '$n $name';
  }

  @override
  bool operator ==(Object other) => other is EcashNut && other.number == number;

  @override
  int get hashCode => number.hashCode;
}

/// Parsed `/v1/info` of a mint.
class EcashMintInfo {
  const EcashMintInfo({
    required this.url,
    required this.name,
    required this.description,
    required this.version,
    required this.nuts,
    required this.mintUnits,
    required this.meltUnits,
    required this.bolt11SatMint,
    required this.bolt11SatMelt,
    this.descriptionLong = '',
    this.motd = '',
    this.iconUrl,
    this.tosUrl,
    this.contacts = const [],
    this.methods = const {},
  });

  static const int maxNameLength = 60;
  static const int maxDescriptionLength = 160;
  static const int maxLongDescriptionLength = 600;

  /// Longer description, including any warnings from the mint (e.g.
  /// "Do not use with large amounts"); empty if none.
  final String descriptionLong;

  /// Message of the day from the mint; empty if none.
  final String motd;

  /// https icon URL from the mint, or null.
  final String? iconUrl;

  /// https terms of service URL, or null.
  final String? tosUrl;

  /// How to reach the operator, e.g. `('email', 'support@…')`.
  final List<(String method, String info)> contacts;

  /// Payment methods for sats: e.g. `{'bolt11', 'onchain'}`.
  final Set<String> methods;

  /// Normalised mint URL (what the user entered, checked).
  final String url;

  /// Mint's name, cleaned and truncated; the host if it gives none.
  final String name;

  /// Short description, cleaned and truncated to [maxDescriptionLength];
  /// empty if none.
  final String description;

  /// Mint software version (e.g. "Nutshell/0.16.0"); empty if none.
  final String version;

  /// NUTs the mint says it supports, sorted.
  final List<EcashNut> nuts;

  /// Units the mint can mint / melt (NUT-04 / NUT-05 methods).
  final Set<String> mintUnits;
  final Set<String> meltUnits;

  /// Whether NUT-04 / NUT-05 offer `bolt11` with unit `sat` (and are not
  /// disabled).
  final bool bolt11SatMint;
  final bool bolt11SatMelt;

  /// All units the mint lists.
  Set<String> get units => {...mintUnits, ...meltUnits};

  bool supportsNut(int n) => nuts.any((x) => x.number == n);

  /// NUT-09 restore: needed for the recovery words to bring ecash back.
  bool get supportsRestore => supportsNut(9);

  /// Null when Sabi can use this mint, else why not (for the user).
  String? get unsupportedReason {
    if (!units.contains('sat')) {
      final list = units.isEmpty ? 'none' : (units.toList()..sort()).join(', ');
      return 'This mint does not use sats (units: $list). Sabi only '
          'supports sat mints.';
    }
    if (!bolt11SatMint && !bolt11SatMelt) {
      return 'This mint cannot take or pay Lightning invoices in sats, so '
          'Sabi cannot add or withdraw ecash there.';
    }
    if (!bolt11SatMint) {
      return 'This mint does not issue sat ecash for Lightning payments '
          '(NUT-04 bolt11), so you could not add ecash there.';
    }
    if (!bolt11SatMelt) {
      return 'This mint does not pay Lightning invoices from sat ecash '
          '(NUT-05 bolt11), so you could not withdraw from it.';
    }
    return null;
  }

  bool get isSupported => unsupportedReason == null;

  /// Parse the decoded JSON of `/v1/info`. Throws [EcashMintCheckException]
  /// if it is not a NUT-06 info object.
  static EcashMintInfo parse(String url, Object? json) {
    if (json is! Map) {
      throw const EcashMintCheckException(
        'This address did not answer like a Cashu mint.',
      );
    }
    final nutsJson = json['nuts'];
    if (nutsJson is! Map) {
      throw const EcashMintCheckException(
        'This address did not answer like a Cashu mint (no NUT list).',
      );
    }
    final nuts = <EcashNut>{};
    final mintUnits = <String>{};
    final meltUnits = <String>{};
    var satMint = false;
    var satMelt = false;
    final methodNames = <String>{};
    for (final entry in nutsJson.entries) {
      final n = int.tryParse('${entry.key}');
      final v = entry.value;
      if (n == null || n < 0 || n > 999 || v is! Map) continue;
      if (n == 4 || n == 5) {
        final disabled = v['disabled'] == true;
        final methods = v['methods'];
        var any = false;
        if (methods is List) {
          for (final m in methods) {
            if (m is! Map) continue;
            final unit = m['unit'];
            final method = m['method'];
            if (unit is! String || method is! String) continue;
            final u = unit.toLowerCase();
            (n == 4 ? mintUnits : meltUnits).add(u);
            any = true;
            if (!disabled && u == 'sat') {
              methodNames.add(method.toLowerCase());
            }
            if (!disabled && method.toLowerCase() == 'bolt11' && u == 'sat') {
              if (n == 4) {
                satMint = true;
              } else {
                satMelt = true;
              }
            }
          }
        }
        if (any && !disabled) nuts.add(EcashNut(n));
        continue;
      }
      final supported = v['supported'];
      final methods = v['methods'];
      if (supported == true ||
          (supported is List && supported.isNotEmpty) ||
          (supported == null && methods is List && methods.isNotEmpty)) {
        nuts.add(EcashNut(n));
      }
    }
    final host = url.replaceFirst(RegExp(r'^https://'), '');
    final name = _clean(json['name'], maxNameLength);
    return EcashMintInfo(
      url: url,
      name: name.isEmpty ? host : name,
      description: _clean(json['description'], maxDescriptionLength),
      version: _clean(json['version'], 40),
      nuts: nuts.toList()..sort((a, b) => a.number.compareTo(b.number)),
      mintUnits: mintUnits,
      meltUnits: meltUnits,
      bolt11SatMint: satMint,
      bolt11SatMelt: satMelt,
      descriptionLong: _clean(
        json['description_long'],
        maxLongDescriptionLength,
      ),
      motd: _clean(json['motd'], maxDescriptionLength),
      iconUrl: _httpsUrl(json['icon_url']),
      tosUrl: _httpsUrl(json['tos_url']),
      contacts: _contacts(json['contact']),
      methods: methodNames,
    );
  }

  /// A clean https URL, or null.
  static String? _httpsUrl(Object? v) {
    if (v is! String) return null;
    final uri = Uri.tryParse(v.trim());
    if (uri == null || uri.scheme != 'https' || uri.host.isEmpty) return null;
    if (v.length > 500) return null;
    return uri.toString();
  }

  static List<(String, String)> _contacts(Object? v) {
    if (v is! List) return const [];
    final out = <(String, String)>[];
    for (final c in v) {
      if (c is Map) {
        final method = _clean(c['method'], 20);
        final info = _clean(c['info'], 120);
        if (method.isNotEmpty && info.isNotEmpty) out.add((method, info));
      } else if (c is List && c.length == 2) {
        // Older mints: [method, info] pairs.
        final method = _clean(c[0], 20);
        final info = _clean(c[1], 120);
        if (method.isNotEmpty && info.isNotEmpty) out.add((method, info));
      }
      if (out.length >= 6) break;
    }
    return out;
  }

  // Control characters, zero-width and bidi-override characters.
  static final _unsafeChars = RegExp(
    '[\\u0000-\\u001f\\u007f-\\u009f\\u200b-\\u200f\\u202a-\\u202e'
    '\\u2066-\\u2069]',
  );

  /// Text from the mint: control characters removed, whitespace collapsed,
  /// truncated with "…".
  static String _clean(Object? v, int max) {
    if (v is! String) return '';
    final s =
        v.replaceAll(_unsafeChars, ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
    if (s.length <= max) return s;
    return '${s.substring(0, max - 1).trimRight()}…';
  }
}
