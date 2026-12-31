import 'package:sabi_wallet/features/cashu/data/ecash_seed_store.dart';

/// Where a wallet stands on "one recovery phrase" (docs/ONE_RECOVERY_PHRASE.md).
class OneRecoveryPhraseStatus {
  const OneRecoveryPhraseStatus({
    required this.hasMainPhrase,
    required this.ecashDerived,
    required this.canSwitchEcash,
    required this.legacyPending,
    required this.nostrDerived,
    required this.nostrMissing,
  });

  /// The main wallet phrase could be read (false before a wallet exists).
  final bool hasMainPhrase;

  /// The ecash words are the ones derived from the main phrase.
  final bool ecashDerived;

  /// The ecash words are old random ones that can move to the main phrase.
  final bool canSwitchEcash;

  /// Old ecash words are kept while their ecash moves over.
  final bool legacyPending;

  /// The Nostr identity is the one derived from the main phrase (it is the
  /// Lightning address key).
  final bool nostrDerived;

  /// No Nostr identity on this phone yet.
  final bool nostrMissing;

  /// An imported identity: not covered by the recovery phrase.
  bool get nostrImported => !nostrMissing && !nostrDerived && hasMainPhrase;
}

/// Derives the ecash words and the Nostr identity from the main wallet
/// phrase, and moves wallets made before that onto it. Pure logic over
/// injected stores and derivation functions, so it runs in tests without
/// the native library.
///
/// Secrets pass through memory only; nothing here logs.
class OneRecoveryPhrase {
  OneRecoveryPhrase({
    required Future<String?> Function() readMainPhrase,
    required String Function(String mainPhrase) deriveEcash,
    required String Function(String ecashPhrase) deriveNostrHex,
    required EcashSeedStore seeds,
    required EcashWalletStateStore state,
    required EcashLegacyStore legacy,
    required Future<String?> Function() readNostrHex,
    required Future<void> Function(String hex) importNostrHex,
    required String Function() newWalletId,
    Future<void> Function(String? fromWalletId, String toWalletId)? copyHistory,
    DateTime Function()? now,
  }) : _readMain = readMainPhrase,
       _deriveEcash = deriveEcash,
       _deriveNostr = deriveNostrHex,
       _seeds = seeds,
       _state = state,
       _legacy = legacy,
       _readNostr = readNostrHex,
       _importNostr = importNostrHex,
       _newWalletId = newWalletId,
       _copyHistory = copyHistory,
       _now = now ?? DateTime.now;

  final Future<String?> Function() _readMain;
  final String Function(String) _deriveEcash;
  final String Function(String) _deriveNostr;
  final EcashSeedStore _seeds;
  final EcashWalletStateStore _state;
  final EcashLegacyStore _legacy;
  final Future<String?> Function() _readNostr;
  final Future<void> Function(String) _importNostr;
  final String Function() _newWalletId;
  final Future<void> Function(String?, String)? _copyHistory;
  final DateTime Function() _now;

  static String _norm(String s) => s.trim().split(RegExp(r'\s+')).join(' ');

  /// The ecash words for this wallet's main phrase, or null when there is no
  /// main phrase yet.
  Future<String?> derivedEcashPhrase() async {
    final main = await _readMain();
    if (main == null || main.trim().isEmpty) return null;
    return _deriveEcash(_norm(main));
  }

  Future<OneRecoveryPhraseStatus> status() async {
    final derived = await derivedEcashPhrase();
    final stored = await _seeds.read();
    final hasStored = stored != null && stored.trim().isNotEmpty;
    final nostr = await _readNostr();
    final nostrMissing = nostr == null || nostr.isEmpty;
    final ecashDerived =
        derived != null && hasStored && _norm(stored) == derived;
    return OneRecoveryPhraseStatus(
      hasMainPhrase: derived != null,
      ecashDerived: ecashDerived,
      canSwitchEcash: derived != null && hasStored && !ecashDerived,
      legacyPending: await _legacy.read() != null,
      nostrDerived:
          derived != null &&
          !nostrMissing &&
          nostr.toLowerCase() == _deriveNostr(derived),
      nostrMissing: nostrMissing,
    );
  }

  /// Creates the Nostr identity from the main phrase when the phone has
  /// none. An existing identity (derived or imported) is never replaced.
  /// Returns true when it created one.
  Future<bool> ensureNostrIdentity() async {
    final existing = await _readNostr();
    if (existing != null && existing.isNotEmpty) return false;
    final derived = await derivedEcashPhrase();
    if (derived == null) return false;
    await _importNostr(_deriveNostr(derived));
    return true;
  }

  /// Moves a wallet with old random ecash words onto the words derived from
  /// the main phrase:
  ///
  /// 1. keeps the old words and wallet id ([EcashLegacyStore]) first,
  /// 2. switches the ecash key to the derived words with a new wallet id
  ///    (history copied over), and asks for a restore at the next start.
  ///
  /// The next ecash start then moves the old ecash over and claims the old
  /// Lightning address (EcashService.moveFrom). Returns false when there is
  /// nothing to do. Throws when a secret could not be saved; the old key is
  /// still in place then.
  Future<bool> switchEcash() async {
    final derived = await derivedEcashPhrase();
    if (derived == null) {
      throw StateError('No recovery phrase on this phone');
    }
    final current = await _seeds.read();
    if (current == null || current.trim().isEmpty) {
      await _seeds.write(derived);
      await _state.writeNeedsRestore(true);
      return true;
    }
    if (_norm(current) == derived) return false;
    if (await _legacy.read() != null) {
      // A previous move has not finished: keep the first old key.
      throw StateError('A move from older Ecash words is still running');
    }

    final oldId = await _state.readWalletId();
    await _legacy.write(
      EcashLegacySeed(mnemonic: current, walletId: oldId, movedAt: _now()),
    );
    final newId = _newWalletId();
    await _copyHistory?.call(oldId, newId);
    await _state.writeNeedsRestore(true);
    await _seeds.write(derived);
    if (await _seeds.read() != derived) {
      throw StateError('Could not save the ecash key');
    }
    await _state.writeWalletId(newId);
    // Covered by the main recovery phrase from now on.
    await _state.writeBackedUpAt(_now());
    return true;
  }

  /// How long old ecash words are kept after a move, so payments to the old
  /// Lightning address can still be claimed and moved.
  static const legacyGrace = Duration(days: 30);

  /// Whether old words can be forgotten: their wallet is empty everywhere
  /// and [legacyGrace] has passed.
  bool canForgetLegacy(EcashLegacySeed seed, {required bool legacyEmpty}) =>
      legacyEmpty && _now().difference(seed.movedAt) >= legacyGrace;
}
