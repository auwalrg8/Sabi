import 'dart:convert';

import 'package:sabi_wallet/features/cashu/domain/ecash_mint_profile.dart';
import 'package:sabi_wallet/features/cashu/domain/ecash_mint_url.dart';

/// A mint in the user's list.
class EcashMint {
  const EcashMint({required this.url, required this.name, this.addedAt});

  /// Normalised URL (see [EcashMintUrl.parse]).
  final String url;
  final String name;

  /// When the user added it; null for the built-in mints.
  final DateTime? addedAt;

  EcashMintProfile get profile => EcashMintProfile.forUrl(url);

  String get host => profile.host;

  /// One of Sabi's built-in mints ([EcashMintList.builtInMints]).
  bool get isBuiltIn => EcashMintList.isBuiltInUrl(url);

  Map<String, Object?> toJson() => {
    'url': url,
    'name': name,
    if (addedAt != null) 'addedAt': addedAt!.toUtc().toIso8601String(),
  };
}

/// The mints the user approved, and which one is the default.
///
/// Every list starts with Sabi's built-in mints ([builtInMints], Minibits
/// first and the default). The user can add mints by URL and remove any
/// mint except the current default; a removed built-in mint stays removed.
/// This list is the allow-list passed to the Rust wallet ([allowList]); a
/// mint not in it is never opened and its tokens are not claimed.
///
/// Mint URLs were checked against `GET /v1/info` (sat over bolt11).
class EcashMintList {
  EcashMintList._(this.mints, this.activeUrl, this.removedBuiltIns);

  static const String minibitsUrl = 'https://mint.minibits.cash/Bitcoin';
  static const String kashuUrl = 'https://kashu.me';
  static const String cashuChatUrl = 'https://mint.cashu.chat';

  /// CDK FakeWallet test mint. No longer built in; kept for lists saved by
  /// the beta, which always contained it.
  static const String testMintUrl = 'https://testnut.cashudevkit.org';

  /// The mint new and migrated users start with.
  static const String defaultMintUrl = minibitsUrl;

  static const List<EcashMint> builtInMints = [
    EcashMint(url: minibitsUrl, name: 'Minibits'),
    EcashMint(url: kashuUrl, name: 'Kashu'),
    EcashMint(url: cashuChatUrl, name: 'cashu.chat'),
  ];

  static const EcashMint defaultMint = EcashMint(
    url: minibitsUrl,
    name: 'Minibits',
  );

  static const EcashMint _testMint = EcashMint(
    url: testMintUrl,
    name: 'Test mint (testnut)',
  );

  static bool isBuiltInUrl(String url) =>
      builtInMints.any((m) => _same(m.url, url));

  /// The built-in mints, Minibits the default.
  factory EcashMintList.initial() => EcashMintList.from(const []);

  /// Built-in mints (minus [removed]) followed by user-added [added]
  /// (invalid or duplicate URLs dropped). [active] falls back to the first
  /// mint, preferring [defaultMintUrl].
  factory EcashMintList.from(
    List<EcashMint> added, {
    String? active,
    Iterable<String> removed = const [],
  }) {
    final removedSet = {
      for (final r in removed)
        if (isBuiltInUrl(r)) EcashMintProfile.normalizeUrl(r),
    };
    final mints = <EcashMint>[
      for (final b in builtInMints)
        if (!removedSet.contains(EcashMintProfile.normalizeUrl(b.url))) b,
    ];
    for (final m in added) {
      final check = EcashMintUrl.parse(m.url);
      if (!check.isValid) continue;
      final url = check.url!;
      if (mints.any((x) => _same(x.url, url))) continue;
      mints.add(EcashMint(url: url, name: m.name, addedAt: m.addedAt));
    }
    if (mints.isEmpty) {
      // Never empty: bring the default back.
      mints.add(defaultMint);
      removedSet.remove(EcashMintProfile.normalizeUrl(defaultMintUrl));
    }
    final activeMint =
        (active == null ? null : _find(mints, active)) ??
        _find(mints, defaultMintUrl) ??
        mints.first;
    return EcashMintList._(
      List.unmodifiable(mints),
      activeMint.url,
      Set.unmodifiable(removedSet),
    );
  }

  /// All mints: built-ins first, then user-added in the order added.
  final List<EcashMint> mints;

  /// URL of the default (active) mint, always one of [mints]. Add, Send and
  /// Withdraw use it.
  final String activeUrl;

  /// Built-in mints the user removed (normalised URLs).
  final Set<String> removedBuiltIns;

  EcashMint get active => _find(mints, activeUrl)!;

  /// Mint URLs for the Rust allow-list.
  List<String> get allowList => [for (final m in mints) m.url];

  List<EcashMint> get _added => mints.where((m) => !m.isBuiltIn).toList();

  bool contains(String url) => _find(mints, url) != null;

  /// The mint in the list matching [url] (case/trailing-slash insensitive).
  EcashMint? find(String url) => _find(mints, url);

  /// Whether [url] is the default (active) mint.
  bool isDefault(String url) => _same(url, activeUrl);

  EcashMintList withMint(EcashMint mint, {bool makeActive = false}) {
    final key = EcashMintProfile.normalizeUrl(mint.url);
    final added = [
      ..._added.where((m) => !_same(m.url, mint.url)),
      if (!isBuiltInUrl(mint.url)) mint,
    ];
    return EcashMintList.from(
      added,
      active: makeActive ? mint.url : activeUrl,
      removed: removedBuiltIns.where((r) => r != key),
    );
  }

  /// Without [url]. The default mint can't be removed: make another mint
  /// the default first.
  EcashMintList withoutMint(String url) {
    if (isDefault(url)) {
      throw ArgumentError.value(url, 'url', 'the default mint');
    }
    return EcashMintList.from(
      _added.where((m) => !_same(m.url, url)).toList(),
      active: activeUrl,
      removed: {
        ...removedBuiltIns,
        if (isBuiltInUrl(url)) EcashMintProfile.normalizeUrl(url),
      },
    );
  }

  EcashMintList withActive(String url) {
    final m = _find(mints, url);
    if (m == null) throw ArgumentError.value(url, 'url', 'not in the list');
    return EcashMintList._(mints, m.url, removedBuiltIns);
  }

  String encode() => jsonEncode({
    'version': 2,
    'active': activeUrl,
    'mints': [for (final m in _added) m.toJson()],
    if (removedBuiltIns.isNotEmpty) 'removed': removedBuiltIns.toList(),
  });

  /// Decode what [encode] wrote; anything unreadable gives [initial].
  ///
  /// Version 1 lists (the beta) always held the test mint and the user's
  /// mints. Both are kept, and the default moves to Minibits.
  static EcashMintList decode(String? json) {
    if (json == null || json.trim().isEmpty) return EcashMintList.initial();
    try {
      final map = jsonDecode(json) as Map<String, dynamic>;
      final list =
          (map['mints'] as List? ?? const [])
              .whereType<Map>()
              .map(
                (m) => EcashMint(
                  url: m['url'] as String,
                  name: (m['name'] as String?) ?? '',
                  addedAt:
                      m['addedAt'] is String
                          ? DateTime.tryParse(m['addedAt'] as String)
                          : null,
                ),
              )
              .toList();
      final version = map['version'];
      if (version is! int || version < 2) {
        return EcashMintList.from([_testMint, ...list]);
      }
      return EcashMintList.from(
        list,
        active: map['active'] as String?,
        removed: (map['removed'] as List? ?? const []).whereType<String>(),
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
