import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:sabi_wallet/features/shorguard/application/exposure_checker.dart';
import 'package:sabi_wallet/features/shorguard/data/fake_shorguard_service.dart';
import 'package:sabi_wallet/features/shorguard/data/shorguard_service.dart';
import 'package:sabi_wallet/features/shorguard/domain/exposure_report.dart';
import 'package:sabi_wallet/features/shorguard/domain/exposure_request.dart';

import 'shorguard_vectors.dart';

void main() {
  group('ExposureReport.parse', () {
    test('reads outputs, levels, actions and totals', () {
      final json = fakeReportJson(
        outputs: [
          fakeOutput(
            address: genesisP2pkh,
            level: 'EXPOSED_AT_REST',
            outputType: 'p2pkh',
            reasons: ['own_spend'],
            valueSat: 5000000000,
          ),
          fakeOutput(address: segwitV0, level: 'UNDETERMINED'),
          fakeOutput(address: taproot, level: 'EXPOSED_AT_REST', outputType: 'p2tr'),
        ],
        version: '0.2.0',
      );
      final report = ExposureReport.parse(json);

      expect(report.schemaVersion, '0.1.0');
      expect(report.toolVersion, '0.2.0');
      expect(report.bip362DraftVersion, '0.8.0');
      expect(report.network, 'bitcoin');
      expect(report.outputs, hasLength(3));
      expect(report.counted, isNotEmpty);
      expect(report.notCounted, isNotEmpty);
      expect(report.disclaimer, contains('cannot break Bitcoin today'));
      expect(report.rawJson, json);

      final first = report.outputs.first;
      expect(first.address, genesisP2pkh);
      expect(first.level, ExposureLevel.exposedAtRest);
      expect(first.action, ExposureAction.migrate);
      expect(first.typeLabel, 'Legacy (P2PKH)');
      expect(first.valueSat, 5000000000);
      expect(first.reasonTexts.single, contains('spend'));

      expect(report.outputs[1].level, ExposureLevel.undetermined);
      // The core fails closed: UNDETERMINED carries MIGRATE.
      expect(report.outputs[1].action, ExposureAction.migrate);
      expect(report.outputs[2].typeLabel, 'Taproot (P2TR)');

      expect(report.byLevel[ExposureLevel.exposedAtRest]!.count, 2);
      expect(report.byLevel[ExposureLevel.exposedAtRest]!.valueSat, 5000000000);
      expect(report.byLevel[ExposureLevel.undetermined]!.count, 1);
      expect(report.byLevel[ExposureLevel.notExposed]!.count, 0);
    });

    test('reads the outpoint of a raw-transaction output', () {
      final output = {
        ...fakeOutput(address: null, level: 'EXPOSED_AT_REST', outputType: 'p2pk'),
        'outpoint': {'txid': 'ab' * 32, 'vout': 0},
      };
      final report = ExposureReport.parse(fakeReportJson(outputs: [output]));
      expect(report.outputs.single.address, isNull);
      expect(report.outputs.single.txid, 'ab' * 32);
      expect(report.outputs.single.vout, 0);
      expect(report.outputs.single.typeLabel, contains('P2PK'));
    });

    test('unknown codes degrade gracefully', () {
      final output = {
        ...fakeOutput(address: segwitV0, level: 'SOMETHING_NEW'),
        'action_key': 'NEW_ACTION',
        'output_type': 'p2xyz',
        'reasons': ['brand_new_reason'],
      };
      final o = ExposureReport.parse(fakeReportJson(outputs: [output])).outputs.single;
      expect(o.level, ExposureLevel.undetermined);
      expect(o.action, ExposureAction.none);
      expect(o.typeLabel, 'Unknown script');
      expect(o.reasonTexts, ['brand_new_reason']);
    });

    test('every level and action has text', () {
      for (final l in ExposureLevel.values) {
        expect(l.label, isNotEmpty);
        expect(l.meaning, isNotEmpty);
        expect(ExposureLevel.fromWire(l.wire), l);
      }
      for (final a in ExposureAction.values) {
        expect(a.advice, isNotEmpty);
        expect(ExposureAction.fromWire(a.wire), a);
      }
    });

    test('rejects something that is not a report', () {
      for (final bad in ['', 'not json', '[]', '{}', '{"outputs": 3}']) {
        expect(
          () => ExposureReport.parse(bad),
          throwsFormatException,
          reason: bad,
        );
      }
    });
  });

  group('ExposureChecker', () {
    test('sends the parsed request and parses the report', () async {
      final fake = FakeShorguardService(level: 'EXPOSED_ON_SPEND');
      final report = await ExposureChecker(fake).check('$segwitV0 $p2sh');

      expect(fake.requests, hasLength(1));
      expect(jsonDecode(fake.requests.single), {
        'network': 'bitcoin',
        'addresses': [segwitV0, p2sh],
      });
      expect(report.outputs.map((o) => o.level), [
        ExposureLevel.exposedOnSpend,
        ExposureLevel.exposedOnSpend,
      ]);
    });

    test('secrets are refused before the service is called', () async {
      final fake = FakeShorguardService();
      for (final secret in [mnemonic12, xprv, wifCompressed]) {
        await expectLater(
          ExposureChecker(fake).check(secret),
          throwsA(isA<ExposureInputException>()),
        );
      }
      expect(fake.requests, isEmpty);
    });

    test('service failures surface as ShorguardException', () async {
      final fake = FakeShorguardService(
        failure: ShorguardFailure.invalidInput,
      );
      await expectLater(
        ExposureChecker(fake).check(segwitV0),
        throwsA(
          isA<ShorguardException>().having(
            (e) => e.failure,
            'failure',
            ShorguardFailure.invalidInput,
          ),
        ),
      );
    });

    test('a broken report is a FormatException', () async {
      final fake = FakeShorguardService(report: 'oops');
      await expectLater(
        ExposureChecker(fake).check(segwitV0),
        throwsFormatException,
      );
    });
  });

  group('classifyShorguardError', () {
    test('maps core messages to categories', () {
      expect(
        classifyShorguardError(
          Exception(
            'invalid input: private keys are not accepted; supply public '
            'descriptors or extended public keys only',
          ),
        ),
        ShorguardFailure.privateKeyRefused,
      );
      expect(
        classifyShorguardError(Exception('invalid input: address: bad checksum')),
        ShorguardFailure.invalidInput,
      );
      expect(
        classifyShorguardError(Exception('request: unknown field `adresses`')),
        ShorguardFailure.invalidInput,
      );
      expect(
        classifyShorguardError(
          Exception('invalid input: address is not for network bitcoin'),
        ),
        ShorguardFailure.invalidInput,
      );
      expect(
        classifyShorguardError(StateError('Failed to load dynamic library')),
        ShorguardFailure.unavailable,
      );
    });

    test('exception text never carries the original message', () {
      const e = ShorguardException(ShorguardFailure.invalidInput);
      expect(e.toString(), 'ShorguardException(invalidInput)');
      for (final f in ShorguardFailure.values) {
        final m = ShorguardException(f).message;
        expect(m, isNotEmpty);
        expect(m, isNot(contains('xpub6')));
      }
    });
  });
}
