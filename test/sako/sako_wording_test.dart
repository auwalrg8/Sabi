import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Wording rules for Sako text: honest about what is and is not known, and
/// no em dashes anywhere.
void main() {
  final en =
      jsonDecode(File('lib/l10n/app_en.arb').readAsStringSync())
          as Map<String, dynamic>;
  final sako = {
    for (final e in en.entries)
      if (e.key.startsWith('sako') && e.value is String)
        e.key: e.value as String,
  };

  test('there are Sako strings to check', () {
    expect(sako.length, greaterThan(60));
  });

  test('no Sako string uses an em dash, in any locale file', () {
    for (final f in ['en', 'ha', 'yo', 'ig', 'pcm']) {
      final j =
          jsonDecode(File('lib/l10n/app_$f.arb').readAsStringSync())
              as Map<String, dynamic>;
      for (final e in j.entries) {
        if (e.key.startsWith('sako') || e.key.startsWith('@sako')) {
          expect(
            jsonEncode(e.value),
            isNot(contains('\u2014')),
            reason: '$f ${e.key}',
          );
        }
      }
    }
  });

  test('claim, waiting, offline and spent-state texts never say received', () {
    final guarded = sako.entries.where(
      (e) =>
          e.key == 'sakoClaim' ||
          e.key == 'sakoClaimedSats' ||
          e.key.startsWith('sakoStatus') ||
          e.key.startsWith('sakoSpend') ||
          e.key.startsWith('sakoReplay') ||
          e.key.startsWith('sakoDleq') ||
          e.key.startsWith('sakoWaiting') ||
          e.key.startsWith('sakoSent') ||
          e.key.startsWith('sakoReclaim'),
    );
    expect(guarded, isNotEmpty);
    for (final e in guarded) {
      expect(e.value.toLowerCase(), isNot(contains('received')), reason: e.key);
      expect(e.value.toLowerCase(), isNot(contains('you got')), reason: e.key);
    }
  });

  test('the only text that says Claimed is the post-claim one', () {
    final claimed = sako.entries.where(
      (e) => e.value.toLowerCase().contains('claimed'),
    );
    for (final e in claimed) {
      // Allowed: the success line, the replay warning, spent and status
      // lines that talk about someone else claiming, and sender status.
      final ok =
          const {
            'sakoClaimedSats',
            'sakoReplayClaimed',
            'sakoSpendUnspent',
            'sakoWaitingTitle',
            'sakoUnderstandBody',
            'sakoWarnPlain',
            'sakoStopped',
            'sakoUnknownMint',
          }.contains(e.key) ||
          e.key.startsWith('sakoSent') ||
          e.key.startsWith('sakoReclaim');
      expect(ok, isTrue, reason: 'unexpected claimed in ' + e.key);
    }
  });
}
