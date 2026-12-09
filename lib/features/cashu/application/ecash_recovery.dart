import 'package:bip39/bip39.dart' as bip39;
// The English word list is not exported from the package's public API.
// ignore: implementation_imports
import 'package:bip39/src/wordlists/english.dart' as bip39_english;
import 'package:sabi_wallet/features/cashu/data/ecash_seed_store.dart';
import 'package:sabi_wallet/features/cashu/domain/cashu_wallet.dart';

/// Number of recovery words of the ecash key.
const ecashWordCount = 12;

final Set<String> _wordSet = bip39_english.WORDLIST.toSet();

/// Result of [EcashWalletRestorer.restoreInto].
class EcashRestoredWallet {
  const EcashRestoredWallet({required this.walletId, required this.sats});

  /// Id of the new wallet files (see [ecashWalletFileNames]).
  final String walletId;

  /// Unspent sats the mint returned for the words.
  final int sats;
}

/// Builds a wallet from recovery words and asks the mint for its ecash
/// (NUT-09 restore of NUT-13 deterministic secrets). The real one is
/// `CdkEcashWalletRestorer`; tests use a fake.
abstract class EcashWalletRestorer {
  /// Create a **new** wallet (new files, the active wallet is untouched) for
  /// [mnemonic] and restore its proofs from every mint in [mintUrls] (the
  /// user's list; the first is the test mint). On failure at any mint
  /// nothing is left behind.
  Future<EcashRestoredWallet> restoreInto({
    required String mnemonic,
    required List<String> mintUrls,
  });

  /// Delete the files of wallet [walletId] (best effort).
  Future<void> deleteWallet(String? walletId);
}

/// Why a restore is refused.
enum EcashRestoreBlock {
  /// Not 12 valid BIP-39 words.
  invalidWords,

  /// The current wallet holds sats and the user did not confirm replacing it.
  needsConfirmation,

  /// The current wallet holds sats and its words were never backed up, so
  /// replacing it would lose them.
  currentNotBackedUp,
}

class EcashRestoreException implements Exception {
  const EcashRestoreException(this.block, this.message);

  final EcashRestoreBlock block;
  final String message;

  @override
  String toString() => 'EcashRestoreException(${block.name}): $message';
}

/// Backup and restore of the ecash wallet's own 12 recovery words.
///
/// The words are only read for the backup screen (after the device lock /
/// app PIN check, done by the UI) and are never logged.
class EcashRecovery {
  EcashRecovery({
    required EcashSeedStore seedStore,
    required EcashWalletStateStore stateStore,
    required EcashWalletRestorer restorer,
    required List<String> Function() mintUrls,
    DateTime Function()? clock,
  }) : _seeds = seedStore,
       _state = stateStore,
       _restorer = restorer,
       _mintUrls = mintUrls,
       _now = clock ?? DateTime.now;

  final EcashSeedStore _seeds;
  final EcashWalletStateStore _state;
  final EcashWalletRestorer _restorer;
  final DateTime Function() _now;

  final List<String> Function() _mintUrls;

  /// The mints restores are made at: the user's current mint list. A mint
  /// that is not in the list is not searched; re-add it and restore again
  /// (restoring the same words needs no confirmation).
  List<String> get mintUrls => _mintUrls();

  /// The current recovery words. Only call after the user passed the device
  /// lock / PIN check.
  Future<List<String>> revealWords() async {
    final m = await _seeds.read();
    if (m == null || m.trim().isEmpty) {
      throw StateError('The ecash wallet has no recovery words yet');
    }
    return normalizeMnemonic(m).split(' ');
  }

  /// When the words were confirmed as written down; null = not backed up.
  Future<DateTime?> backedUpAt() => _state.readBackedUpAt();

  /// Record that the user passed the backup check.
  Future<void> markBackedUp() => _state.writeBackedUpAt(_now());

  /// Lower-case words separated by single spaces.
  static String normalizeMnemonic(String input) => input
      .trim()
      .toLowerCase()
      .split(RegExp(r'\s+'))
      .where((w) => w.isNotEmpty)
      .join(' ');

  /// Null when [input] is 12 valid English BIP-39 words with a correct
  /// checksum, else a short message for the user (never echoes the words).
  static String? validateWords(String input) {
    final normalized = normalizeMnemonic(input);
    final words = normalized.isEmpty ? <String>[] : normalized.split(' ');
    if (words.length != ecashWordCount) {
      return 'Enter all $ecashWordCount recovery words '
          '(you entered ${words.length}).';
    }
    final unknown = [
      for (var i = 0; i < words.length; i++)
        if (!_wordSet.contains(words[i])) i + 1,
    ];
    if (unknown.isNotEmpty) {
      final list = unknown.join(', ');
      return unknown.length == 1
          ? 'Word $list is not a recovery word. Check the spelling.'
          : 'Words $list are not recovery words. Check the spelling.';
    }
    if (!bip39.validateMnemonic(normalized)) {
      return 'These words are not a valid recovery phrase. Check the order '
          'and spelling.';
    }
    return null;
  }

  /// Why restoring over a wallet with [currentBalance] sats would be
  /// refused (before the user confirms), or null when it can go ahead
  /// without asking.
  Future<EcashRestoreBlock?> restoreGate(int currentBalance) async {
    if (currentBalance <= 0) return null;
    if (await _state.readBackedUpAt() == null) {
      return EcashRestoreBlock.currentNotBackedUp;
    }
    return EcashRestoreBlock.needsConfirmation;
  }

  /// Replace the ecash wallet on this device with the one behind [input]
  /// and restore its ecash from the mint. Returns the sats restored.
  ///
  /// If the current wallet holds sats ([currentBalance] > 0), its words
  /// must have been backed up and [confirmedReplace] must be true. Restoring
  /// the same words as the current wallet loses nothing and needs neither.
  Future<int> restore(
    String input, {
    required int currentBalance,
    bool confirmedReplace = false,
  }) async {
    final error = validateWords(input);
    if (error != null) {
      throw EcashRestoreException(EcashRestoreBlock.invalidWords, error);
    }
    final mnemonic = normalizeMnemonic(input);
    final current = await _seeds.read();
    final same = current != null && normalizeMnemonic(current) == mnemonic;
    if (!same && currentBalance > 0) {
      final gate = await restoreGate(currentBalance);
      if (gate == EcashRestoreBlock.currentNotBackedUp) {
        throw const EcashRestoreException(
          EcashRestoreBlock.currentNotBackedUp,
          'Your current ecash words are not backed up. Back them up first, '
          'or the sats in this wallet will be lost.',
        );
      }
      if (!confirmedReplace) {
        throw const EcashRestoreException(
          EcashRestoreBlock.needsConfirmation,
          'Confirm that you want to replace the ecash wallet on this device.',
        );
      }
    }

    final oldId = await _state.readWalletId();
    final restored = await _restorer.restoreInto(
      mnemonic: mnemonic,
      mintUrls: mintUrls,
    );
    // Key first, then the files that go with it: if the app dies in
    // between, the new key opens the old files, whose proofs stay
    // spendable, and restoring again finds the new ones.
    await _seeds.write(mnemonic);
    if (await _seeds.read() != mnemonic) {
      await _restorer.deleteWallet(restored.walletId);
      throw const CashuException(
        CashuErrorCode.unknown,
        'Could not save the restored ecash wallet key',
      );
    }
    await _state.writeWalletId(restored.walletId);
    await _state.writeBackedUpAt(_now());
    if (oldId != restored.walletId) await _restorer.deleteWallet(oldId);
    return restored.sats;
  }
}
