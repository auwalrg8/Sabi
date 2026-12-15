import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:sako/sako.dart';
import 'package:sako/src/base64url.dart';
import 'package:test/test.dart';

/// Independent, deliberately naive septet/segment counter used as an oracle.
({String encoding, int units, int segments}) naive(String text) {
  const ext = '\f^{}\\[~]|€';
  final gsm = text.runes.every(
    (r) =>
        Gsm7.basicTable.runes.contains(r) && r != 0x1B || ext.runes.contains(r),
  );
  final costs =
      gsm
          ? text.runes.map((r) => ext.runes.contains(r) ? 2 : 1).toList()
          : text.runes.map((r) => r > 0xFFFF ? 2 : 1).toList();
  final total = costs.fold(0, (a, b) => a + b);
  final single = gsm ? 160 : 70;
  final part = gsm ? 153 : 67;
  if (total == 0) return (encoding: 'gsm7', units: 0, segments: 0);
  if (total <= single) {
    return (encoding: gsm ? 'gsm7' : 'ucs2', units: total, segments: 1);
  }
  final segs = <int>[0];
  for (final c in costs) {
    if (segs.last + c > part) segs.add(0);
    segs[segs.length - 1] += c;
  }
  return (encoding: gsm ? 'gsm7' : 'ucs2', units: total, segments: segs.length);
}

void main() {
  test('tables: 127 basic characters (+ escape slot) and 10 extension', () {
    expect(Gsm7.basicTable.runes.length, 128);
    expect(Gsm7.basicTable.runes.toSet().length, 128);
    expect(Gsm7.extensionTable.runes.length, 10);
    expect(Gsm7.isSafe('\u001B'), isFalse, reason: 'escape is not a char');
    expect(Gsm7.basicTable.codeUnitAt(0x24), '¤'.codeUnitAt(0));
    expect(Gsm7.basicTable.codeUnitAt(0x02), r'$'.codeUnitAt(0));
  });

  test('every character Sako puts into a frame is basic GSM-7', () {
    expect(Gsm7.isBasic('${base64UrlAlphabet}SAKO1.0123456789'), isTrue);
    expect(Gsm7.isBasic('https://sabiwallet.online/s#'), isTrue);
  });

  final ref =
      jsonDecode(File('test/vectors/gsm7_reference.json').readAsStringSync())
          as Map<String, dynamic>;
  for (final c in (ref['cases'] as List).cast<Map<String, dynamic>>()) {
    test('reference: ${c['name']}', () {
      final text =
          [
            for (final p in (c['parts'] as List).cast<Map<String, dynamic>>())
              (p['text'] as String) * (p['count'] as int),
          ].join();
      final info = Gsm7.analyze(text);
      expect(info.encoding.name, c['encoding']);
      expect(info.units, c['units']);
      expect(info.segments, c['segments']);
      expect(Gsm7.segments(text), c['segments']);
      expect(Gsm7.isSafe(text), c['encoding'] == 'gsm7');
      expect(Gsm7.needsUcs2(text), c['encoding'] == 'ucs2');
      if (c['encoding'] == 'gsm7') expect(Gsm7.septetCount(text), c['units']);
    });
  }

  test('random strings agree with the naive oracle (seeded)', () {
    final r = Random(7);
    final pool = [
      ...Gsm7.basicTable.runes.where((x) => x != 0x1B),
      ...Gsm7.extensionTable.runes,
      0xEA,
      0x2019,
      0x0199,
      0x1F600,
      0x20AC,
    ];
    for (var i = 0; i < 3000; i++) {
      final gsmOnly = r.nextInt(3) != 0;
      final len = r.nextInt(500);
      final runes = [
        for (var k = 0; k < len; k++)
          gsmOnly
              ? pool[r.nextInt(pool.length - 5)]
              : pool[r.nextInt(pool.length)],
      ];
      final text = String.fromCharCodes(runes);
      final want = naive(text);
      final got = Gsm7.analyze(text);
      expect(
        (got.encoding.name, got.units, got.segments),
        (want.encoding, want.units, want.segments),
        reason: 'case $i',
      );
    }
  });

  test('ensureSafe / firstUnsafeOffset', () {
    expect(Gsm7.firstUnsafeOffset('abc'), isNull);
    expect(Gsm7.firstUnsafeOffset('ab\u{1F600}c’'), 2);
    expect(Gsm7.firstUnsafeOffset('\u{1F600}’'), 0);
    expect(Gsm7.firstUnsafeOffset('a\u{1F600}'), 1);
    expect(
      () => Gsm7.ensureSafe('ok “quoted”'),
      throwsA(isA<SakoNotGsmSafe>().having((e) => e.offset, 'offset', 3)),
    );
    Gsm7.ensureSafe('plain [text] {ok} €5');
  });

  test('SmsInfo limits', () {
    expect(Gsm7.analyze('a').singleLimit, 160);
    expect(Gsm7.analyze('a').partLimit, 153);
    expect(Gsm7.analyze('ê').singleLimit, 70);
    expect(Gsm7.analyze('ê').partLimit, 67);
  });
}
