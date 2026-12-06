import 'package:bip39/bip39.dart' as bip39;
import 'package:breez_sdk_spark_flutter/breez_sdk_spark.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sabi_wallet/services/breez_spark_service.dart';

import '../helpers/fake_breez_sdk.dart';

// BIP-39 test vectors (public, never hold funds).
const _valid12 =
    'abandon abandon abandon abandon abandon abandon abandon abandon '
    'abandon abandon abandon about';
const _valid24 =
    'abandon abandon abandon abandon abandon abandon abandon abandon '
    'abandon abandon abandon abandon abandon abandon abandon abandon '
    'abandon abandon abandon abandon abandon abandon abandon art';

void main() {
  // SeedRecoveryScreen accepts a phrase only if bip39.validateMnemonic passes,
  // then hands it to BreezSparkService.initializeSparkSDK(isRestore: true).
  group('recovery phrase validation', () {
    test('accepts valid 12- and 24-word phrases', () {
      expect(bip39.validateMnemonic(_valid12), isTrue);
      expect(bip39.validateMnemonic(_valid24), isTrue);
    });

    test('rejects a bad checksum, a typo and a wrong length', () {
      expect(bip39.validateMnemonic(_valid12.replaceAll('about', 'abandon')),
          isFalse);
      expect(bip39.validateMnemonic(_valid12.replaceFirst('abandon', 'abandn')),
          isFalse);
      expect(bip39.validateMnemonic(_valid12.split(' ').take(11).join(' ')),
          isFalse);
    });
  });

  group('restored wallet state', () {
    late FakeBreezSdk sdk;

    setUp(() {
      // What the SDK reports once a restored wallet has synced.
      sdk = FakeBreezSdk(
        balanceSats: 84000,
        payments: [
          FakeBreezSdk.payment(
            id: 'dep-1',
            type: PaymentType.receive,
            amountSats: 50000,
            method: PaymentMethod.deposit,
            details: PaymentDetails.deposit(txId: 'a' * 64, vout: 0),
          ),
          FakeBreezSdk.payment(
            id: 'wd-1',
            amountSats: 10000,
            feeSats: 150,
            method: PaymentMethod.withdraw,
            details: PaymentDetails.withdraw(
              txId: 'b' * 64,
              vout: 1,
              destinationAddress: 'bc1qfakeaddress',
            ),
          ),
          FakeBreezSdk.payment(
            id: 'ln-1',
            type: PaymentType.receive,
            amountSats: 44000,
            method: PaymentMethod.lightning,
            details: PaymentDetails.lightning(
              invoice: 'lnbc440u1pfake',
              destinationPubkey: '02fake',
              htlcDetails: SparkHtlcDetails(
                paymentHash: 'c' * 64,
                expiryTime: BigInt.from(1700003600),
                status: SparkHtlcStatus.preimageShared,
              ),
            ),
          ),
        ],
      );
      BreezSparkService.debugSetSdk(sdk);
    });

    tearDown(() => BreezSparkService.debugSetSdk(null));

    test('balance is restored from the SDK', () async {
      expect(await BreezSparkService.getBalance(), 84000);
    });

    test('history is restored with on-chain txids where they exist', () async {
      final records = {
        for (final r in await BreezSparkService.listPayments()) r.id: r,
      };
      expect(records.keys, containsAll(['dep-1', 'wd-1', 'ln-1']));

      expect(records['dep-1']!.txid, 'a' * 64);
      expect(records['dep-1']!.isIncoming, isTrue);
      expect(records['wd-1']!.txid, 'b' * 64);
      expect(records['wd-1']!.feeSats, 150);
      // A Lightning payment hash must never be shown as a Bitcoin txid.
      expect(records['ln-1']!.txid, isNull);
    });
  });
}
