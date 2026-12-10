import 'dart:math';

/// Outcome of one [EcashBackupQuiz.check].
enum EcashQuizResult {
  /// All asked words match: the words are backed up.
  correct,

  /// At least one word is wrong; the same positions are asked again.
  wrong,

  /// Wrong for the [EcashBackupQuiz.maxTriesPerSet]th time in a row on the
  /// same positions; new positions were picked.
  wrongNewPositions,
}

/// The "check your backup" step: asks for [askCount] words at random
/// positions of the recovery words. Pure logic (no UI, no storage) so it can
/// be tested with a seeded [Random].
///
/// Never log [words] or the answers.
class EcashBackupQuiz {
  EcashBackupQuiz(
    List<String> words, {
    Random? random,
    this.askCount = 3,
    this.maxTriesPerSet = 3,
  }) : words = List.unmodifiable(words.map(normalizeWord)),
       _random = random ?? Random.secure() {
    if (askCount < 1 || askCount > words.length) {
      throw ArgumentError.value(askCount, 'askCount');
    }
    if (maxTriesPerSet < 1) {
      throw ArgumentError.value(maxTriesPerSet, 'maxTriesPerSet');
    }
    _pick();
  }

  final List<String> words;
  final int askCount;

  /// Wrong answers allowed on one set of positions before new ones are
  /// picked.
  final int maxTriesPerSet;
  final Random _random;

  late List<int> _positions;
  int _failures = 0;

  /// 0-based word positions being asked, distinct, ascending.
  List<int> get positions => List.unmodifiable(_positions);

  /// Wrong answers on the current positions.
  int get failures => _failures;

  /// Trimmed, lower-case form used for comparing words.
  static String normalizeWord(String w) => w.trim().toLowerCase();

  void _pick() {
    final all = List<int>.generate(words.length, (i) => i)..shuffle(_random);
    _positions = all.take(askCount).toList()..sort();
    _failures = 0;
  }

  /// Compare [answers] (one per entry of [positions], same order).
  EcashQuizResult check(List<String> answers) {
    if (answers.length != _positions.length) {
      throw ArgumentError.value(answers.length, 'answers.length');
    }
    var ok = true;
    for (var i = 0; i < _positions.length; i++) {
      if (normalizeWord(answers[i]) != words[_positions[i]]) ok = false;
    }
    if (ok) return EcashQuizResult.correct;
    _failures++;
    if (_failures >= maxTriesPerSet) {
      _pick();
      return EcashQuizResult.wrongNewPositions;
    }
    return EcashQuizResult.wrong;
  }
}
