import 'dart:convert';

import 'package:sako/sako.dart';
import 'package:test/test.dart';

String _resp(Map<String, String> states) => jsonEncode({
  'states': [
    for (final e in states.entries) {'Y': e.key, 'state': e.value},
  ],
});

void main() {
  group('SakoNut07', () {
    test('request body is {"Ys": [...]}', () {
      expect(jsonDecode(SakoNut07.requestBody(['02aa', '03bb'])), {
        'Ys': ['02aa', '03bb'],
      });
    });

    test('states are matched to Ys in the order asked, not answered', () {
      final s = SakoNut07.parseResponse(
        _resp({'03bb': 'SPENT', '02aa': 'UNSPENT'}),
        ['02aa', '03bb'],
      );
      expect(s.states, [SakoSpendState.unspent, SakoSpendState.spent]);
      expect(s.overall, SakoSpendState.spent);
      expect(s.allSpent, isFalse);
    });

    test('Y matching ignores case', () {
      final s = SakoNut07.parseResponse(_resp({'02AA': 'UNSPENT'}), ['02aa']);
      expect(s.overall, SakoSpendState.unspent);
    });

    test('all unspent is unspent; all spent is spent', () {
      expect(
        SakoNut07.parseResponse(_resp({'a': 'UNSPENT', 'b': 'UNSPENT'}), [
          'a',
          'b',
        ]).overall,
        SakoSpendState.unspent,
      );
      final spent = SakoNut07.parseResponse(
        _resp({'a': 'SPENT', 'b': 'SPENT'}),
        ['a', 'b'],
      );
      expect(spent.allSpent, isTrue);
    });

    test('pending beats unspent, spent beats pending', () {
      expect(
        SakoNut07.parseResponse(_resp({'a': 'UNSPENT', 'b': 'PENDING'}), [
          'a',
          'b',
        ]).overall,
        SakoSpendState.pending,
      );
      expect(
        SakoNut07.parseResponse(_resp({'a': 'PENDING', 'b': 'SPENT'}), [
          'a',
          'b',
        ]).overall,
        SakoSpendState.spent,
      );
    });

    test('an unanswered proof or an odd state is unknown, never unspent', () {
      final missing = SakoNut07.parseResponse(_resp({'a': 'UNSPENT'}), [
        'a',
        'b',
      ]);
      expect(missing.overall, SakoSpendState.unknown);
      final odd = SakoNut07.parseResponse(_resp({'a': 'MAYBE'}), ['a']);
      expect(odd.overall, SakoSpendState.unknown);
    });

    test('an empty summary is unknown', () {
      expect(const SakoSpendSummary([]).overall, SakoSpendState.unknown);
    });

    test('garbage is a FormatException', () {
      expect(
        () => SakoNut07.parseResponse('nope', ['a']),
        throwsFormatException,
      );
      expect(
        () => SakoNut07.parseResponse('{"x":1}', ['a']),
        throwsFormatException,
      );
    });
  });
}
