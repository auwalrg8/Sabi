import 'dart:math';

import 'package:sako/sako.dart';
import 'package:sako/src/base64url.dart';
import 'package:test/test.dart';

import 'support/synthetic.dart';

const partsOpts = SakoOptions(mode: SakoMode.parts, transferId: 'Ab3_');

String token(int seed, int proofs) =>
    buildToken(Random(seed), simpleSpec(proofs));

SakoMessage parts(String t, [SakoOptions o = partsOpts]) =>
    SakoEncoder().encodeToken(t, options: o);

void main() {
  group('frame format', () {
    test('one-frame message: SAKO1.<payload>.<fcs>', () {
      final m = SakoEncoder().encodeToken(token(1, 1));
      expect(m.frames, hasLength(1));
      expect(m.transferId, isNull);
      final f = m.frames.single.split('.');
      expect(f, hasLength(3));
      expect(f[0], 'SAKO1');
      expect(f[2], hasLength(3));
    });

    test('parts: SAKO1.<id>.<i>.<n>.<chunk>.<fcs>, each <= 153 chars', () {
      final m = parts(token(2, 6));
      expect(m.transferId, 'Ab3_');
      expect(m.frames.length, greaterThan(1));
      for (var i = 0; i < m.frames.length; i++) {
        final f = m.frames[i].split('.');
        expect(f, hasLength(6));
        expect(f.sublist(0, 4), [
          'SAKO1',
          'Ab3_',
          '${i + 1}',
          '${m.frames.length}',
        ]);
        expect(m.frames[i].length, lessThanOrEqualTo(153));
        expect(Gsm7.segments(m.frames[i]), 1);
      }
      // All but the last frame are full.
      for (final f in m.frames.take(m.frames.length - 1)) {
        expect(f.length, 153);
      }
    });

    test('parts mode with a payload that fits uses the one-frame form', () {
      final m = parts(token(3, 1));
      expect(m.frames, hasLength(1));
      expect(m.frames.single.split('.'), hasLength(3));
    });

    test('two-digit part numbers keep every frame within the limit', () {
      final r = Random(4);
      final t = buildToken(r, simpleSpec(16, dleq: DleqLayout.map));
      final m = parts(
        t,
        const SakoOptions(
          mode: SakoMode.parts,
          includeDleq: true,
          maxFrameChars: 60,
          transferId: 'zzzz',
        ),
      );
      expect(m.frames.length, greaterThanOrEqualTo(10));
      for (final f in m.frames) {
        expect(f.length, lessThanOrEqualTo(60));
      }
      final asm = SakoAssembler();
      asm.add(m.frames.reversed.join('\n'));
      expect((asm.take() as SakoToken).token, t);
    });

    test('too large -> SakoTooLarge; bad options -> ArgumentError', () {
      final r = Random(5);
      final big = buildToken(
        r,
        TokenSpec(
          groups: [(randomBytes(r, 8), List.filled(120, 1))],
          dleq: DleqLayout.map,
        ),
      );
      expect(
        () => parts(
          big,
          const SakoOptions(
            mode: SakoMode.parts,
            includeDleq: true,
            maxFrameChars: 40,
          ),
        ),
        throwsA(isA<SakoTooLarge>()),
      );
      expect(
        () => parts(token(1, 1), const SakoOptions(maxFrameChars: 39)),
        throwsArgumentError,
      );
      expect(
        () => parts(token(1, 1), const SakoOptions(maxFrameChars: 161)),
        throwsArgumentError,
      );
      expect(
        () => parts(token(1, 1), const SakoOptions(transferId: 'abc')),
        throwsArgumentError,
      );
    });

    test('random transfer ids are 4 base64url chars and vary', () {
      final ids = <String>{};
      final enc = SakoEncoder(random: Random(6));
      for (var i = 0; i < 50; i++) {
        final m = enc.encodeToken(
          token(7, 6),
          options: const SakoOptions(mode: SakoMode.parts),
        );
        expect(m.transferId, matches(RegExp(r'^[A-Za-z0-9_-]{4}$')));
        ids.add(m.transferId!);
      }
      expect(ids.length, greaterThan(45));
    });

    test('link form carries the frame in the fragment', () {
      final m = SakoEncoder().encodeToken(token(8, 1));
      final link = m.linkFor(Uri.parse('https://sabiwallet.online/s'));
      expect(link, 'https://sabiwallet.online/s#${m.frames.single}');
      expect(Uri.parse(link).fragment, m.frames.single);
      expect(Gsm7.isBasic(link), isTrue);
      expect(
        () => parts(token(9, 6)).linkFor(Uri.parse('https://x/')),
        throwsStateError,
      );
      final back = SakoPayload.parse('Tap: $link') as SakoToken;
      expect(back.token, token(8, 1));
    });
  });

  group('assembler', () {
    test('out of order and duplicates', () {
      final t = token(10, 6);
      final m = parts(t);
      final asm = SakoAssembler();
      final order =
          [3, 1, 3, 2, 1, 4, 5].where((i) => i <= m.frames.length).toList();
      var dupes = 0;
      for (final i in order) {
        final res = asm.add(m.frames[i - 1]);
        expect(res.errors, isEmpty);
        dupes += res.duplicates;
      }
      expect(dupes, 2);
      expect(asm.isComplete, isTrue);
      expect(asm.progress.transferId, 'Ab3_');
      expect((asm.take() as SakoToken).token, t);
      expect(asm.progress.total, 0, reason: 'take() resets');
    });

    test('missing parts are listed', () {
      final m = parts(token(11, 8));
      final asm = SakoAssembler();
      asm.add(m.frames[0]);
      asm.add(m.frames[2]);
      final p = asm.progress;
      expect(p.total, m.frames.length);
      expect(p.received, [1, 3]);
      expect(p.missing, [2, for (var i = 4; i <= m.frames.length; i++) i]);
      expect(p.complete, isFalse);
      expect(
        asm.take,
        throwsA(
          isA<SakoIncomplete>().having((e) => e.missing, 'missing', p.missing),
        ),
      );
    });

    test('corrupted part is rejected with its number and stays missing', () {
      final m = parts(token(12, 6));
      final bad = m.frames[1].replaceRange(
        30,
        31,
        m.frames[1][30] == 'A' ? 'B' : 'A',
      );
      final asm = SakoAssembler();
      final res = asm.add([m.frames[0], bad, m.frames[2]].join('\n'));
      expect(res.accepted, 2);
      expect(
        res.errors.single,
        isA<SakoChecksumError>().having((e) => e.frameIndex, 'part', 2),
      );
      expect(asm.progress.missing, contains(2));
      asm.add(m.frames[1]); // a good copy arrives later
      for (final f in m.frames.skip(3)) {
        asm.add(f);
      }
      expect((asm.take() as SakoToken).token, token(12, 6));
    });

    test('frames from another transfer are rejected', () {
      final a = parts(token(13, 6));
      final b = parts(
        token(14, 6),
        const SakoOptions(mode: SakoMode.parts, transferId: 'OTHR'),
      );
      final single = SakoEncoder().encodeToken(token(15, 1));
      final asm = SakoAssembler();
      asm.add(a.frames[0]);
      final res = asm.add('${b.frames[1]}\n${single.frames.single}');
      expect(res.accepted, 0);
      expect(res.errors, hasLength(2));
      expect(res.errors.first, isA<SakoWrongTransfer>());
      final w = res.errors.first as SakoWrongTransfer;
      expect(w.expected, 'Ab3_/${a.frames.length}');
      expect(w.found, 'OTHR/${b.frames.length}');
      expect((res.errors[1] as SakoWrongTransfer).found, 'single');
    });

    test('same id, different part count -> wrong transfer', () {
      final a = parts(token(16, 6));
      final b = parts(token(17, 8)); // same fixed id Ab3_
      expect(a.frames.length, isNot(b.frames.length));
      final asm = SakoAssembler()..add(a.frames[0]);
      expect(asm.add(b.frames[0]).errors.single, isA<SakoWrongTransfer>());
    });

    test('same id and count, different content: conflict or payload CRC', () {
      final a = parts(token(18, 6));
      final b = parts(token(19, 6));
      expect(a.frames.length, b.frames.length);
      final asm = SakoAssembler();
      asm.add(a.frames[0]);
      expect(asm.add(b.frames[0]).errors.single, isA<SakoConflictingFrame>());
      // Mix the rest: frame checksums pass, the payload CRC-32 must not.
      for (var i = 1; i < b.frames.length; i++) {
        asm.add(b.frames[i]);
      }
      expect(asm.isComplete, isTrue);
      expect(
        asm.take,
        throwsA(
          isA<SakoChecksumError>().having(
            (e) => e.frameIndex,
            'payload',
            isNull,
          ),
        ),
      );
    });

    test('a second, different one-frame message is a wrong transfer', () {
      final asm = SakoAssembler();
      asm.add(SakoEncoder().encodeToken(token(20, 1)).frames.single);
      final res = asm.add(
        SakoEncoder().encodeToken(token(21, 1)).frames.single,
      );
      expect(res.errors.single, isA<SakoWrongTransfer>());
      expect((asm.take() as SakoToken).token, token(20, 1));
    });

    test('text without frames, and reset()', () {
      final asm = SakoAssembler();
      final res = asm.add('hello there');
      expect(res.errors.single, isA<SakoFormatError>());
      expect(asm.progress.transferId, isNull);
      expect(asm.take, throwsA(isA<SakoIncomplete>()));
      asm.add(parts(token(22, 6)).frames.first);
      asm.reset();
      expect(asm.progress.total, 0);
    });
  });

  group('user-paste friendly', () {
    final t = token(30, 6);
    final m = parts(t);

    SakoToken assemble(String text) {
      final asm = SakoAssembler();
      final res = asm.add(text);
      expect(res.errors, isEmpty, reason: res.errors.join('; '));
      return asm.take() as SakoToken;
    }

    test('whole block with quotes, labels, extra whitespace', () {
      final block = [
        for (var i = 0; i < m.frames.length; i++)
          '  Sako part ${i + 1}:  "${m.frames[i]}"  ',
      ].join('\n\n');
      expect(assemble('Hi! Here is your money:\n$block\nThanks.').token, t);
    });

    test('lowercase / mixed-case magic', () {
      final block = m.frames
          .map(
            (f) => f.replaceFirst(
              'SAKO1',
              ['sako1', 'Sako1', 'sAkO1'][f.length % 3],
            ),
          )
          .join(' ');
      expect(assemble(block).token, t);
    });

    test('line wraps and spaces inside frames, CRLF, NBSP, zero-width', () {
      final r = Random(31);
      final mangled = m.frames
          .map((f) {
            final sb = StringBuffer();
            for (var i = 0; i < f.length; i++) {
              sb.write(f[i]);
              if (r.nextInt(25) == 0) {
                sb.write(['\n', '\r\n', ' ', ' ', '​', '\n> '][r.nextInt(6)]);
              }
            }
            return sb.toString();
          })
          .join('\r\n');
      expect(assemble(mangled).token, t);
    });

    test('all frames glued on one line, and text glued after a frame', () {
      expect(assemble(m.frames.join(' ')).token, t);
      final glued = m.frames.map((f) => '$f\nthanks.bye').join('\n');
      expect(assemble(glued).token, t);
    });

    test('e-mail style quoting', () {
      final quoted = m.frames.map((f) => '> $f').join('\n');
      expect(assemble(quoted).token, t);
    });

    test('smart quotes and trailing punctuation around a frame', () {
      final s = SakoEncoder().encodeToken(token(32, 1)).frames.single;
      expect(assemble('“$s”, ok?').token, token(32, 1));
      expect(assemble('($s)').token, token(32, 1));
    });

    test('a case-changed chunk cannot be repaired and is reported', () {
      final f = m.frames.first;
      final lower = 'SAKO1${f.substring(5).toLowerCase()}';
      final asm = SakoAssembler();
      final res = asm.add(lower);
      expect(res.accepted, 0);
      expect(res.errors.single, isA<SakoException>());
    });

    test('SakoPayload.parse accepts frames, links, raw tokens and URIs', () {
      expect((SakoPayload.parse(m.frames.join('\n')) as SakoToken).token, t);
      final raw = SakoPayload.parse('token:\ncashu:$t\nbye') as SakoToken;
      expect(raw.token, 'cashu:$t');
      expect(raw.toCashuB(), t);
      final wrapped = '${t.substring(0, 50)}\n${t.substring(50)}';
      expect((SakoPayload.parse(wrapped) as SakoToken).token, t);
      expect(
        (SakoPayload.parse('pay me: creqAo2FpZGFiYw') as SakoRequest).request,
        'creqAo2FpZGFiYw',
      );
      expect(
        () => SakoPayload.parse('nothing here'),
        throwsA(isA<SakoFormatError>()),
      );
      expect(
        () => SakoPayload.parse(m.frames.first),
        throwsA(isA<SakoIncomplete>()),
      );
      final bad = m.frames.first.replaceRange(
        40,
        41,
        m.frames.first[40] == 'x' ? 'y' : 'x',
      );
      expect(() => SakoPayload.parse(bad), throwsA(isA<SakoChecksumError>()));
    });
  });

  group('findSakoFrames', () {
    test('returns frames of several transfers, damaged parts as errors', () {
      final a = parts(token(41, 4));
      final b = parts(
        token(42, 4),
        const SakoOptions(mode: SakoMode.parts, transferId: 'Zz9-'),
      );
      final single = SakoEncoder().encodeToken(token(43, 1)).frames.single;
      final damaged = a.frames[1].replaceRange(
        20,
        21,
        a.frames[1][20] == 'A' ? 'B' : 'A',
      );
      final text = [
        b.frames[0],
        a.frames[0],
        damaged,
        single,
        a.frames[0],
      ].join('\n');
      final scan = findSakoFrames(text);
      expect(scan.frames.map((f) => f.transferId), [
        'Zz9-',
        'Ab3_',
        null,
        'Ab3_',
      ]);
      expect(scan.frames[1].text, a.frames[0]);
      expect(scan.frames[2].text, single);
      expect(scan.frames[2].total, 1);
      expect(scan.errors.single, isA<SakoChecksumError>());
      expect((scan.errors.single as SakoChecksumError).frameIndex, 2);
      expect(scan.frames.first.toString(), isNot(contains(b.frames[0])));
    });

    test('nothing found: no frames, no errors', () {
      final scan = findSakoFrames('hello, no ecash here');
      expect(scan.frames, isEmpty);
      expect(scan.errors, isEmpty);
    });
  });

  group('property (seeded)', () {
    test('random drops, duplicates and shuffles', () {
      final r = Random(40);
      for (var i = 0; i < 400; i++) {
        final t = buildToken(r, randomCompactableSpec(r));
        final m = SakoEncoder(random: r).encodeToken(
          t,
          options: SakoOptions(
            mode: SakoMode.parts,
            includeDleq: true,
            maxFrameChars: 40 + r.nextInt(121),
          ),
        );
        final n = m.frames.length;
        final dropped = {
          for (var k = 0; k < n; k++)
            if (r.nextInt(4) == 0) k + 1,
        };
        final sent = [
          for (var k = 1; k <= n; k++)
            if (!dropped.contains(k))
              ...List.filled(1 + r.nextInt(2), m.frames[k - 1]),
        ]..shuffle(r);
        final asm = SakoAssembler();
        // Deliver in random-sized pasted blocks.
        var at = 0;
        while (at < sent.length) {
          final take = 1 + r.nextInt(3);
          final res = asm.add(sent.skip(at).take(take).join('\n'));
          expect(res.errors, isEmpty);
          at += take;
        }
        if (dropped.isEmpty) {
          expect((asm.take() as SakoToken).token, t, reason: 'case $i');
        } else if (dropped.length < n) {
          expect(asm.progress.missing, dropped.toList()..sort());
          expect(asm.take, throwsA(isA<SakoIncomplete>()));
        }
      }
    });

    test('every single-character substitution is detected, never accepted '
        'as a different token', () {
      final t = token(41, 3);
      final m = parts(t);
      const alphabet = '${base64UrlAlphabet}.';
      final r = Random(42);
      var checked = 0;
      for (var fi = 0; fi < m.frames.length; fi++) {
        final f = m.frames[fi];
        for (var pos = 0; pos < f.length; pos++) {
          // Three random replacement characters per position.
          for (var k = 0; k < 3; k++) {
            final c = alphabet[r.nextInt(alphabet.length)];
            if (c == f[pos] ||
                (pos < 5 && c.toUpperCase() == f[pos].toUpperCase())) {
              continue;
            }
            final damaged = [...m.frames];
            damaged[fi] = f.replaceRange(pos, pos + 1, c);
            final asm = SakoAssembler()..add(damaged.join('\n'));
            if (asm.isComplete) {
              // Only acceptable if the original token comes out unchanged.
              SakoPayload? p;
              try {
                p = asm.take();
              } on SakoException {
                p = null;
              }
              if (p != null) expect((p as SakoToken).token, t);
            }
            checked++;
          }
        }
      }
      expect(checked, greaterThan(500));
    });
  });
}
