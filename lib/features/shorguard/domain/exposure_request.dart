import 'dart:convert';

/// Bitcoin network of a Shorguard request. Serialized lowercase, as the Rust
/// core expects.
enum ExposureNetwork { bitcoin, testnet, regtest }

/// Why user input could not be turned into a request.
enum ExposureInputProblem {
  /// Nothing to check.
  empty,

  /// Looks like a recovery phrase, private key or other secret. Never sent
  /// to Shorguard.
  secret,

  /// A piece of the input is not an address, descriptor, xpub or raw tx.
  unrecognized,

  /// Addresses or keys for different networks in one check.
  mixedNetworks,

  /// More items than one check accepts.
  tooMany,
}

/// Input rejected before it reached Shorguard. The message is safe to show:
/// it never repeats what the user typed.
class ExposureInputException implements Exception {
  const ExposureInputException(this.problem);

  final ExposureInputProblem problem;

  String get message => switch (problem) {
    ExposureInputProblem.empty =>
      'Paste or scan a Bitcoin address, xpub, descriptor or raw transaction.',
    ExposureInputProblem.secret =>
      'That looks like a recovery phrase or private key. Never paste those '
          'anywhere. This check only needs public data like an address or '
          'xpub.',
    ExposureInputProblem.unrecognized =>
      'Some of that isn\'t a Bitcoin address, xpub, descriptor or raw '
          'transaction. Check it and try again.',
    ExposureInputProblem.mixedNetworks =>
      'Check mainnet and testnet items separately.',
    ExposureInputProblem.tooMany =>
      'That\'s too much for one check. Try up to '
          '${ExposureRequest.maxItems} items.',
  };

  @override
  String toString() => 'ExposureInputException(${problem.name})';
}

/// A Shorguard `ReportRequest`: only public data.
class ExposureRequest {
  const ExposureRequest({
    this.network = ExposureNetwork.bitcoin,
    this.addresses = const [],
    this.descriptors = const [],
    this.rawTxs = const [],
  });

  /// Upper bound on items in one request, to keep a check fast on a phone.
  static const maxItems = 50;

  final ExposureNetwork network;
  final List<String> addresses;

  /// Descriptors or bare extended public keys. Shorguard derives addresses
  /// from them locally and never writes them to the report.
  final List<String> descriptors;
  final List<String> rawTxs;

  bool get isEmpty => addresses.isEmpty && descriptors.isEmpty && rawTxs.isEmpty;

  /// The JSON Shorguard's `classifyJson` takes. Empty lists are omitted
  /// (every field is optional; unknown fields are rejected).
  String toJson() => jsonEncode({
    'network': network.name,
    if (addresses.isNotEmpty) 'addresses': addresses,
    if (descriptors.isNotEmpty) 'descriptors': descriptors,
    if (rawTxs.isNotEmpty) 'raw_txs': rawTxs,
  });

  /// A request for a single address, such as the wallet's receive address.
  factory ExposureRequest.forAddress(String address) =>
      ExposureRequest.parse(address);

  /// Builds a request from free text: one or more addresses, descriptors,
  /// extended public keys or raw transactions, separated by whitespace,
  /// commas or new lines. A `bitcoin:` URI from a QR code is reduced to its
  /// address.
  ///
  /// Throws [ExposureInputException]. Anything that looks like a secret is
  /// refused here, before Shorguard sees it.
  factory ExposureRequest.parse(String input) {
    final text = input.trim();
    if (text.isEmpty) {
      throw const ExposureInputException(ExposureInputProblem.empty);
    }
    if (looksSecret(text)) {
      throw const ExposureInputException(ExposureInputProblem.secret);
    }

    final addresses = <String>[];
    final descriptors = <String>[];
    final rawTxs = <String>[];
    final networks = <ExposureNetwork>{};

    for (final raw in _split(text)) {
      final token = _stripUri(raw);
      if (token.isEmpty) continue;
      if (_isDescriptor(token)) {
        descriptors.add(token);
        final n = _descriptorNetwork(token);
        if (n != null) networks.add(n);
      } else if (_xpub.hasMatch(token)) {
        descriptors.add(token);
        networks.add(
          token.startsWith(RegExp('[xyz]pub'))
              ? ExposureNetwork.bitcoin
              : ExposureNetwork.testnet,
        );
      } else if (_isRawTx(token)) {
        rawTxs.add(token.toLowerCase());
      } else {
        final n = addressNetwork(token);
        if (n == null) {
          throw const ExposureInputException(
            ExposureInputProblem.unrecognized,
          );
        }
        addresses.add(token);
        networks.add(n);
      }
    }

    final count = addresses.length + descriptors.length + rawTxs.length;
    if (count == 0) {
      throw const ExposureInputException(ExposureInputProblem.empty);
    }
    if (count > maxItems) {
      throw const ExposureInputException(ExposureInputProblem.tooMany);
    }
    if (networks.length > 1) {
      throw const ExposureInputException(ExposureInputProblem.mixedNetworks);
    }
    return ExposureRequest(
      network: networks.isEmpty ? ExposureNetwork.bitcoin : networks.first,
      addresses: List.unmodifiable(addresses),
      descriptors: List.unmodifiable(descriptors),
      rawTxs: List.unmodifiable(rawTxs),
    );
  }

  // ---------------------------------------------------------------------------
  // Recognizers. Loose on purpose: Shorguard does the real decoding and
  // checksum checks. These only route input and keep secrets out.
  // ---------------------------------------------------------------------------

  static final _xpub = RegExp(r'^[xyztuv]pub[1-9A-HJ-NP-Za-km-z]{100,112}$');
  static final _hex = RegExp(r'^[0-9a-fA-F]+$');
  static final _bech32 = RegExp(
    r'^(bc|tb|bcrt)1[02-9ac-hj-np-z]{8,87}$',
    caseSensitive: false,
  );
  static final _base58 = RegExp(r'^[1-9A-HJ-NP-Za-km-z]{25,35}$');

  /// Extended private key (xprv, tprv, …): prefix plus a long base58 body.
  static final _xprv = RegExp(r'[xyztuv]prv[1-9A-HJ-NP-Za-km-z]{100,}');
  static final _nsec = RegExp(r'\b(nsec|ncryptsec)1', caseSensitive: false);
  static final _words = RegExp(r'^[a-z]{3,8}$');

  /// WIF private key, checked against base58 fragments of the text so a key
  /// inside a descriptor (`wpkh(L1…)`) is caught too. Shorguard itself only
  /// refuses extended private keys.
  static final _wif = RegExp(r'^[5KLc9][1-9A-HJ-NP-Za-km-z]{50,51}$');
  static final _nonBase58 = RegExp(r'[^1-9A-HJ-NP-Za-km-z]+');

  static bool _isWif(String fragment) =>
      _wif.hasMatch(fragment) &&
      // Real WIF keys mix cases. Hex (raw transactions) and bech32 addresses
      // are single-case, so a random 51-character run inside them can't
      // trip this.
      fragment.contains(RegExp('[A-Z]')) &&
      fragment.contains(RegExp('[a-z]'));

  /// True when [text] contains something that must never leave the user's
  /// hands: a private key, a Nostr secret or a run of lowercase words that
  /// reads like a recovery phrase.
  static bool looksSecret(String text) {
    if (_xprv.hasMatch(text) || _nsec.hasMatch(text)) return true;
    if (text.split(_nonBase58).any(_isWif)) return true;
    // Recovery phrase: 12 or more short lowercase words in a row.
    final words = text.toLowerCase().split(RegExp(r'[\s,;]+'));
    var run = 0;
    for (final w in words) {
      run = _words.hasMatch(w) ? run + 1 : 0;
      if (run >= 12) return true;
    }
    return false;
  }

  /// Network of an address by its prefix, or null if it isn't one.
  static ExposureNetwork? addressNetwork(String token) {
    final lower = token.toLowerCase();
    if (_bech32.hasMatch(token)) {
      // Bech32 must be all one case.
      if (token != lower && token != token.toUpperCase()) return null;
      if (lower.startsWith('bcrt1')) return ExposureNetwork.regtest;
      if (lower.startsWith('tb1')) return ExposureNetwork.testnet;
      return ExposureNetwork.bitcoin;
    }
    if (_base58.hasMatch(token)) {
      return switch (token[0]) {
        '1' || '3' => ExposureNetwork.bitcoin,
        'm' || 'n' || '2' => ExposureNetwork.testnet,
        _ => null,
      };
    }
    return null;
  }

  static Iterable<String> _split(String text) =>
      text.split(RegExp(r'[\s,;]+')).where((t) => t.isNotEmpty);

  /// `bitcoin:ADDR?amount=…` → `ADDR`.
  static String _stripUri(String token) {
    var t = token;
    if (t.toLowerCase().startsWith('bitcoin:')) {
      t = t.substring('bitcoin:'.length);
      final q = t.indexOf('?');
      if (q >= 0) t = t.substring(0, q);
    }
    return t.trim();
  }

  static bool _isDescriptor(String token) =>
      token.contains('(') && token.endsWith(')') ||
      // Descriptor with checksum: `wpkh(...)#abcd1234`.
      RegExp(r'\)#[0-9a-z]{8}$').hasMatch(token);

  static ExposureNetwork? _descriptorNetwork(String token) {
    if (RegExp('[xyz]pub').hasMatch(token)) return ExposureNetwork.bitcoin;
    if (RegExp('[tuv]pub').hasMatch(token)) return ExposureNetwork.testnet;
    return null;
  }

  /// Raw transactions are long even-length hex. The shortest valid one is
  /// well over 100 hex characters.
  static bool _isRawTx(String token) =>
      token.length >= 120 && token.length.isEven && _hex.hasMatch(token);
}
