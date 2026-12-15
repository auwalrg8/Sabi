import 'package:breez_sdk_spark_flutter/breez_sdk_spark.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sabi_wallet/features/wallet/domain/onchain_rules.dart';
import 'package:sabi_wallet/features/wallet/domain/recipient_parser.dart';
import 'package:sabi_wallet/features/wallet/presentation/providers/onchain_deposits_provider.dart';
import 'package:sabi_wallet/features/wallet/presentation/screens/send_screen.dart';
import 'package:sabi_wallet/features/wallet/presentation/widgets/mempool_link_button.dart';
import 'package:sabi_wallet/l10n/app_localizations.dart';

const _txid =
    'f4184fc596403b9d638783cf57adfe4c75c605f6356fbc91338530e9831e9e16';

Widget _app(Widget child, {Locale locale = const Locale('en')}) =>
    ScreenUtilInit(
      designSize: const Size(390, 844),
      builder:
          (_, __) => MaterialApp(
            locale: locale,
            supportedLocales: AppLocalizations.supportedLocales,
            localizationsDelegates: const [
              AppLocalizations.delegate,
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            home: Scaffold(body: SingleChildScrollView(child: child)),
          ),
    );

DepositInfo _deposit({
  bool isMature = true,
  DepositClaimError? claimError,
  String? refundTxId,
}) => DepositInfo(
  txid: _txid,
  vout: 1,
  amountSats: BigInt.from(50000),
  isMature: isMature,
  claimError: claimError,
  refundTxId: refundTxId,
);

void main() {
  group('sabiDepositClaimFee', () {
    test(
      'lets the SDK auto-claim at the recommended fee + 1 sat/vB + 0.1%',
      () {
        final fee = sabiDepositClaimFee();
        expect(
          fee.onchain,
          MaxOnchainFee.networkRecommended(leewaySatPerVbyte: BigInt.one),
        );
        expect(fee.proportionalPpm, 1000);
      },
    );
  });

  group('autoClaimFeeCapSats', () {
    test('is 2% of the deposit, between 200 and 20,000 sats', () {
      expect(autoClaimFeeCapSats(1000), 200);
      expect(autoClaimFeeCapSats(50000), 1000);
      expect(autoClaimFeeCapSats(100000000), 20000);
    });
  });

  group('decideAutoClaim', () {
    const now = 10 * 60 * 60 * 1000;

    test('leaves deposits the SDK has not failed to the SDK', () {
      expect(
        decideAutoClaim(isMature: true, sdkClaimFailed: false, nowMs: now),
        AutoClaimAction.skip,
      );
    });

    test('waits for 3 confirmations', () {
      expect(
        decideAutoClaim(isMature: false, sdkClaimFailed: true, nowMs: now),
        AutoClaimAction.skip,
      );
    });

    test('claims a mature deposit the SDK gave up on', () {
      expect(
        decideAutoClaim(isMature: true, sdkClaimFailed: true, nowMs: now),
        AutoClaimAction.claim,
      );
    });

    test('never claims twice or while a claim is running', () {
      expect(
        decideAutoClaim(
          isMature: true,
          sdkClaimFailed: true,
          meta: {'state': 'claimed'},
          nowMs: now,
        ),
        AutoClaimAction.skip,
      );
      expect(
        decideAutoClaim(
          isMature: true,
          sdkClaimFailed: true,
          nowMs: now,
          inProgress: true,
        ),
        AutoClaimAction.skip,
      );
    });

    test('re-checks a deposit over the fee cap after 10 minutes', () {
      // Before: "needs_approval" was final, so the deposit stayed unclaimed
      // even after fees dropped.
      Map<String, Object> meta(int agoMs) => {
        'state': 'needs_approval',
        'lastAttemptMs': now - agoMs,
      };
      expect(
        decideAutoClaim(
          isMature: true,
          sdkClaimFailed: true,
          meta: meta(60 * 1000),
          nowMs: now,
        ),
        AutoClaimAction.skip,
      );
      expect(
        decideAutoClaim(
          isMature: true,
          sdkClaimFailed: true,
          meta: meta(autoClaimRetryAfter.inMilliseconds),
          nowMs: now,
        ),
        AutoClaimAction.claim,
      );
    });

    test('retries a failed claim after 10 minutes, however many attempts', () {
      expect(
        decideAutoClaim(
          isMature: true,
          sdkClaimFailed: true,
          meta: {'state': 'failed', 'attempts': 5, 'lastAttemptMs': 0},
          nowMs: now,
        ),
        AutoClaimAction.claim,
      );
    });
  });

  group('OnchainDeposit', () {
    test('records whether the SDK failed to claim and any refund', () {
      final plain = OnchainDeposit.fromDepositInfo(_deposit());
      expect(plain.sdkClaimFailed, isFalse);
      expect(plain.refundTxId, isNull);

      final failed = OnchainDeposit.fromDepositInfo(
        _deposit(
          claimError: DepositClaimError.maxDepositClaimFeeExceeded(
            tx: _txid,
            vout: 1,
            requiredFeeSats: BigInt.from(900),
          ),
          refundTxId: 'abc',
        ),
      );
      expect(failed.sdkClaimFailed, isTrue);
      expect(failed.refundTxId, 'abc');

      final roundTrip = OnchainDeposit.fromMap(failed.toMap());
      expect(roundTrip.sdkClaimFailed, isTrue);
      expect(roundTrip.refundTxId, 'abc');
    });

    test('reads deposits saved by older versions', () {
      final old = OnchainDeposit.fromMap({
        'txid': _txid,
        'vout': 0,
        'amountSats': 1000,
        'isMature': true,
        'firstSeenMs': 1,
      });
      expect(old.sdkClaimFailed, isFalse);
      expect(old.refundTxId, isNull);
    });
  });

  group('txid and fee quote helpers', () {
    test('only 64-hex ids are Bitcoin txids', () {
      expect(isBitcoinTxid(_txid), isTrue);
      expect(isBitcoinTxid('pay-1'), isFalse);
      expect(isBitcoinTxid(null), isFalse);
      expect(mempoolTxUri(_txid).toString(), 'https://mempool.space/tx/$_txid');
    });

    test('fee quote expiry (seconds or milliseconds)', () {
      final now = DateTime.fromMillisecondsSinceEpoch(1700000000000);
      expect(isOnchainFeeQuoteExpired(BigInt.from(1699999999), now), isTrue);
      expect(isOnchainFeeQuoteExpired(BigInt.from(1700000060), now), isFalse);
      expect(
        isOnchainFeeQuoteExpired(BigInt.from(1700000060000), now),
        isFalse,
      );
      expect(isOnchainFeeQuoteExpired(BigInt.zero, now), isFalse);
    });
  });

  group('recipient parser: Bitcoin addresses', () {
    test('accepts real address shapes', () {
      for (final a in [
        'bc1qar0srrr7xfkvy5l643lydnw9re59gtzzwf5mdq',
        'BC1QAR0SRRR7XFKVY5L643LYDNW9RE59GTZZWF5MDQ',
        'bc1p5d7rjq7g6rdk2yhzks9smlaqtedr4dekq08ge8ztwac72sfr9rusxg3297',
        '1BvBMSEYstWetqTFn5Au4m4GFg7xJaNVN2',
        '3J98t1WpEZ73CNmQviecrnyiWrnqRhWNLy',
      ]) {
        expect(parseRecipient(a).isBitcoinAddress, isTrue, reason: a);
      }
    });

    test(
      'no longer treats words starting with m, n, 1, 2 or 3 as addresses',
      () {
        for (final s in ['nathan', 'musa', '123abc', 'mama-put']) {
          expect(parseRecipient(s).isBitcoinAddress, isFalse, reason: s);
        }
      },
    );
  });

  group('widgets', () {
    testWidgets('MempoolLinkButton opens the tx on mempool.space', (
      tester,
    ) async {
      Uri? opened;
      await tester.pumpWidget(
        _app(MempoolLinkButton(txid: _txid, onOpen: (u) => opened = u)),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('View on mempool.space'));
      expect(opened, mempoolTxUri(_txid));
    });

    testWidgets('MempoolLinkButton hides for non-txids', (tester) async {
      await tester.pumpWidget(_app(const MempoolLinkButton(txid: 'pay-1')));
      await tester.pumpAndSettle();
      expect(find.text('View on mempool.space'), findsNothing);
    });

    testWidgets('OnchainSendHint suggests Lightning for Sabi-to-Sabi', (
      tester,
    ) async {
      await tester.pumpWidget(_app(const OnchainSendHint()));
      await tester.pumpAndSettle();
      expect(find.text('Sending to another Sabi wallet?'), findsOneWidget);
      expect(find.textContaining('Lightning address'), findsOneWidget);
    });

    test('new on-chain strings exist in Hausa and Yoruba', () {
      final en = lookupAppLocalizations(const Locale('en'));
      for (final code in ['ha', 'yo']) {
        final l = lookupAppLocalizations(Locale(code));
        expect(l.onchainSendHintTitle, isNot(en.onchainSendHintTitle));
        expect(l.depositRefundConfirmBody('1', 'bc1q', '2'), contains('bc1q'));
      }
    });
  });
}
