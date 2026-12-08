import 'package:flutter_test/flutter_test.dart';
import 'package:sabi_wallet/core/services/logger_service.dart';

void main() {
  group('LoggerService.redact', () {
    test('masks 12- and 24-word seed phrases', () {
      const twelve =
          'abandon ability able about above absent absorb abstract absurd abuse access accident';
      final out = LoggerService.redact('restoring with $twelve now');
      expect(out, isNot(contains('abandon')));
      expect(out, contains('[seed phrase redacted]'));

      final twentyFour = List.filled(24, 'zoo').join(' ');
      expect(LoggerService.redact(twentyFour), '[seed phrase redacted]');
    });

    test('leaves ordinary sentences alone', () {
      const msg = 'Fetched 12 posts for global feed from 3 relays';
      expect(LoggerService.redact(msg), msg);
    });

    test('masks 64+ char hex strings', () {
      final hex = 'a' * 64;
      final out = LoggerService.redact('privkey=$hex');
      expect(out, 'privkey=[hex redacted]');
      // Shorter hex (e.g. truncated ids) is kept.
      expect(LoggerService.redact('id abcdef12'), 'id abcdef12');
    });

    test('always masks nsec and shortens npub', () {
      const nsec =
          'nsec1vl029mgpspedva04g90vltkh6fvh240zqtv9k0t9af8935ke9laqsnlfe5';
      const npub =
          'npub10elfcs4fr0l0r8af98jlmgdh9c8tcxjvz9qkw038js35mp4dma8qzvjptg';
      final out = LoggerService.redact('keys $nsec $npub');
      expect(out, isNot(contains('vl029mgp')));
      expect(out, contains('[nsec redacted]'));
      expect(out, isNot(contains('0elfcs4fr0')));
      expect(out, contains('npub1…[redacted]'));
    });

    test('shortens lightning invoices', () {
      const invoice =
          'lnbc2500u1pvjluezpp5qqqsyqcyq5rqwzqfqqqsyqcyq5rqwzqfqqqsyqcyq5rqwzqfqypqdq5xysxxatsyp3k7enxv4jsxqzpuaztrnwngzn3kdzw5hydlzf03qdgm2hdq27cqv3agm2awhz5se903vruatfhq77w3ls4evs3ch9zw97j25emudupq63nyw24cg27h2rspfj9srp';
      final out = LoggerService.redact('pay $invoice');
      expect(out, startsWith('pay lnbc2500u1'));
      expect(out, contains('[invoice redacted]'));
      expect(out.length, lessThan(40));
    });

    test('masks email and lightning addresses', () {
      expect(
        LoggerService.redact('user alice@example.com'),
        'user a***@example.com',
      );
    });
  });

  group('LoggerService.mask', () {
    test('keeps at most 6 chars by default', () {
      expect(LoggerService.mask('0123456789abcdef'), '012345… (16)');
      expect(LoggerService.mask(null), 'null');
      expect(LoggerService.mask('abc'), '*** (3)');
      expect(LoggerService.mask('08031234567', keep: 4), '0803… (11)');
    });
  });

  group('LoggerService.isEnabled', () {
    test('release builds only emit warn and above', () {
      expect(LoggerService.isEnabled(LogLevel.debug, releaseMode: true), false);
      expect(LoggerService.isEnabled(LogLevel.info, releaseMode: true), false);
      expect(LoggerService.isEnabled(LogLevel.warn, releaseMode: true), true);
      expect(LoggerService.isEnabled(LogLevel.error, releaseMode: true), true);
      expect(
        LoggerService.isEnabled(LogLevel.critical, releaseMode: true),
        true,
      );
    });

    test('debug builds emit everything', () {
      for (final level in LogLevel.values) {
        expect(LoggerService.isEnabled(level, releaseMode: false), true);
      }
    });
  });
}
