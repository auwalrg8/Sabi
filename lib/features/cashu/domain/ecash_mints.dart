import 'dart:convert';

import 'package:sabi_wallet/features/cashu/domain/ecash_mint_profile.dart';
import 'package:sabi_wallet/features/cashu/domain/ecash_mint_url.dart';

/// A mint in the user's list.
class EcashMint {
  const EcashMint({required this.url, required this.name, this.addedAt});

  /// Normalised URL (see [EcashMintUrl.parse]).
  final String url;
  final String name;

  /// When the user added it; null for the built-in test mint.
  final DateTime? addedAt;

  EcashMintProfile get profile => EcashMintProfile.forUrl(url);

  String get host => profile.host;

  Map<String, Object?> toJson() => {
    'url': url,
    'name': name,
    if (addedAt != null) 'addedAt': addedAt!.toUtc().toIso8601String(),
  };
}

/// The mints the user approved, and which one is active.
///
/// The test mint ([defaultMintUrl]) is always first, can't be removed and
/// is active by default. User-added mints follow in the order they were
/// added. This list is the allow-list passed to the Rust wallet
/// ([allowList]); a mint not in it is never opened and its tokens are not
/// claimed.
class EcashMintList {
  EcashMintList._(this.mints, this.activeUrl);

  /// The beta's default (test) mint.
  static const String defaultMintUrl = 'https://testnut.cashudevkit.org';

  static const EcashMint defaultMint = EcashMint(
    url: defaultMintUrl,
    name: 'Test mint (testnut)',
  );

  /// Only the test mint, active.
  factory EcashMintList.initial() =>
      EcashMintList._(const [defaultMint], defaultMintUrl);

  /// From user-added [added] (invalid or duplicate URLs dropped) and the
  /// [active] URL (falls back to the test mint if unknown).
  factory EcashMintList.from(List<EcashMint> added, {String? active}) {
    final mints = <EcashMint>[defaultMint];
    for (final m in added) {
      final check = EcashMintUrl.parse(m.url);
      if (!check.isValid) continue;
      final url = check.url!;
      if (mints.any((x) => _same(x.url, url))) continue;
      mints.add(EcashMint(url: url, name: m.name, addedAt: m.addedAt));
    }
    final activeMint = active == null ? null : _find(mints, active);
    return EcashMintList._(
      List.unmodifiable(mints),
      activeMint?.url ?? defaultMintUrl,
    );
  }

  /// All mints, the test mint first.
  final List<EcashMint> mints;

  /// URL of the active mint (always one of [mints]).
  final String activeUrl;

  EcashMint get active => _find(mints, activeUrl)!;

  /// Mint URLs for the Rust allow-list.
  List<String> get allowList => [for (final m in mints) m.url];

  bool contains(String url) => _find(mints, url) != null;

  /// The mint in the list matching [url] (case/trailing-slash insensitive).
  EcashMint? find(String url) => _find(mints, url);

  bool isDefault(String url) => _same(url, defaultMintUrl);

  EcashMintList withMint(EcashMint mint, {bool makeActive = false}) {
    final added = [
      ...mints.skip(1).where((m) => !_same(m.url, mint.url)),
      mint,
    ];
    return EcashMintList.from(added, active: makeActive ? mint.url : activeUrl);
  }

  EcashMintList withoutMint(String url) {
    if (isDefault(url)) {
      throw ArgumentError.value(url, 'url', 'the test mint cannot be removed');
    }
    final added = mints.skip(1).where((m) => !_same(m.url, url)).toList();
    return EcashMintList.from(
      added,
      active: _same(url, activeUrl) ? defaultMintUrl : activeUrl,
    );
  }

  EcashMintList withActive(String url) {
    final m = _find(mints, url);
    if (m == null) throw ArgumentError.value(url, 'url', 'not in the list');
    return EcashMintList._(mints, m.url);
  }

  String encode() => jsonEncode({
    'version': 1,
    'active': activeUrl,
    'mints': [for (final m in mints.skip(1)) m.toJson()],
  });

  /// Decode what [encode] wrote; anything unreadable gives [initial].
  static EcashMintList decode(String? json) {
    if (json == null || json.trim().isEmpty) return EcashMintList.initial();
    try {
      final map = jsonDecode(json) as Map<String, dynamic>;
      final list = (map['mints'] as List? ?? const []).whereType<Map>().map(
        (m) => EcashMint(
          url: m['url'] as String,
          name: (m['name'] as String?) ?? '',
          addedAt:
              m['addedAt'] is String
                  ? DateTime.tryParse(m['addedAt'] as String)
                  : null,
        ),
      );
      return EcashMintList.from(
        list.toList(),
        active: map['active'] as String?,
      );
    } catch (_) {
      return EcashMintList.initial();
    }
  }

  static bool _same(String a, String b) =>
      EcashMintProfile.normalizeUrl(a) == EcashMintProfile.normalizeUrl(b);

  static EcashMint? _find(List<EcashMint> mints, String url) {
    for (final m in mints) {
      if (_same(m.url, url)) return m;
    }
    return null;
  }
}
