import 'package:flutter_test/flutter_test.dart';
import 'package:sabi_wallet/features/cashu/domain/cashu_wallet.dart';
import 'package:sabi_wallet/features/cashu/domain/ecash_history.dart';
import 'package:sabi_wallet/features/cashu/domain/ecash_mints.dart';
import 'package:sabi_wallet/features/cashu/presentation/providers/cashu_providers.dart';

import 'ecash_test_fakes.dart';

void main() {
  group('Lightning address (npubx.cash)', () {
    test('receives at the default mint (Minibits), not the active one', () {
      final h = EcashHarness(); // active mint: realMintUrl
      expect(h.service.lightningAddressMintUrl, EcashMintList.defaultMintUrl);
      final address = h.service.lightningAddress;
      expect(address, isNotNull);
      expect(address, endsWith('@npubx.cash'));
    });

    test('a test-mint wallet still receives at the real default mint', () {
      final h = EcashHarness(testMint: true);
      expect(h.service.lightningAddressMintUrl, EcashMintList.defaultMintUrl);
    });

    test('claim credits the receiving mint and records it once', () async {
      final h = EcashHarness();
      final minibits = h.walletAt(EcashMintList.defaultMintUrl);
      minibits.lightningAddressInbox = 2100;

      expect(await h.service.claimLightningAddress(), 2100);
      expect(await minibits.balance(), 2100);
      expect(await h.service.balance(), 0, reason: 'active mint untouched');

      final history = await h.service.history();
      expect(history, hasLength(1));
      expect(history.single.type, EcashTxType.receive);
      expect(history.single.status, EcashTxStatus.completed);
      expect(history.single.amountSats, 2100);
      expect(history.single.mintUrl, EcashMintList.defaultMintUrl);
      expect(history.single.note, 'Received to your Lightning address');

      // Nothing new waiting: no second entry.
      expect(await h.service.claimLightningAddress(), 0);
      expect(await h.service.history(), hasLength(1));
    });

    test('concurrent claims share one run', () async {
      final h = EcashHarness();
      final minibits = h.walletAt(EcashMintList.defaultMintUrl);
      minibits.lightningAddressInbox = 500;
      final results = await Future.wait([
        h.service.claimLightningAddress(),
        h.service.claimLightningAddress(),
      ]);
      expect(results, [500, 500]);
      expect(minibits.lightningAddressClaims, 1);
      expect(await h.service.history(), hasLength(1));
    });

    test('npubx.cash unreachable: throws, records nothing, quiet helper '
        'returns 0', () async {
      final h = EcashHarness();
      final minibits = h.walletAt(EcashMintList.defaultMintUrl);
      minibits
        ..lightningAddressInbox = 300
        ..failLightningAddressClaim = true;

      await expectLater(
        h.service.claimLightningAddress(),
        throwsA(
          isA<CashuException>().having(
            (e) => e.code,
            'code',
            CashuErrorCode.network,
          ),
        ),
      );
      expect(await claimLightningAddressQuietly(h.service), 0);
      expect(await h.service.history(), isEmpty);

      // Back online: the payment is still claimable.
      minibits.failLightningAddressClaim = false;
      expect(await h.service.claimLightningAddress(), 300);
    });
  });
}
