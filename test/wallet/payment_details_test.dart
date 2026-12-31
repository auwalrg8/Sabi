import 'package:breez_sdk_spark_flutter/breez_sdk_spark.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sabi_wallet/features/wallet/domain/payment_detail_rows.dart';
import 'package:sabi_wallet/services/breez_spark_service.dart';
import 'package:sabi_wallet/services/mempool_service.dart';

const _txid =
    'f4184fc596403b9d638783cf57adfe4c75c605f6356fbc91338530e9831e9e16';
const _hash =
    'aa00000000000000000000000000000000000000000000000000000000000001';
const _preimage =
    'bb00000000000000000000000000000000000000000000000000000000000002';

PaymentRecord _record({
  PaymentDetails? details,
  PaymentMethod? method,
  int amount = 2165,
  int fee = 8,
  bool incoming = false,
  PaymentStatus status = PaymentStatus.completed,
  String? txid,
  BigInt? rawAmount,
  BigInt? rawFees,
  String description = '',
}) => PaymentRecord(
  id: 'pay-1',
  amountSats: amount,
  feeSats: fee,
  paymentTime: DateTime.utc(2026, 2, 3, 9, 21).millisecondsSinceEpoch,
  description: description,
  txid: txid,
  isIncoming: incoming,
  status: status,
  method: method,
  details: details,
  rawAmount: rawAmount,
  rawFees: rawFees,
);

Map<String, String> _map(List<PaymentDetailRow> rows) => {
  for (final r in rows) r.label: r.value,
};

PaymentDetailRow _row(List<PaymentDetailRow> rows, String label) =>
    rows.firstWhere((r) => r.label == label);

void main() {
  test('Spark transfer: type, amount, fee and total kept separate', () {
    final rows = paymentDetailRows(
      _record(
        details: const PaymentDetails.spark(),
        method: PaymentMethod.spark,
      ),
    );
    final m = _map(rows);
    expect(m['Type'], 'Spark transfer');
    expect(m['Status'], 'Completed');
    expect(m['Amount'], '2,165 sats');
    expect(m['Network fee'], '8 sats');
    expect(m['Total'], '2,173 sats');
    expect(m['Date & time'], isNotEmpty);
    expect(_row(rows, 'Payment ID').copyValue, 'pay-1');
  });

  test('Lightning: invoice, node, hash, memo; preimage stays off receipts', () {
    final rows = paymentDetailRows(
      _record(
        description: 'Suya',
        details: PaymentDetails.lightning(
          description: 'Suya',
          invoice: 'lnbc21650n1pfakeinvoicefakeinvoicefakeinvoice',
          destinationPubkey: '02abcdef0123456789abcdef0123456789',
          htlcDetails: SparkHtlcDetails(
            paymentHash: _hash,
            preimage: _preimage,
            expiryTime: BigInt.zero,
            status: SparkHtlcStatus.preimageShared,
          ),
          lnurlPayInfo: const LnurlPayInfo(lnAddress: 'musa@sabiwallet.xyz'),
        ),
      ),
    );
    final m = _map(rows);
    expect(m['Type'], 'Lightning');
    expect(m['Description'], 'Suya');
    expect(m['To'], 'musa@sabiwallet.xyz');
    expect(_row(rows, 'Invoice').copyValue, startsWith('lnbc21650n1'));
    expect(_row(rows, 'Destination node').copyValue, startsWith('02abc'));
    expect(_row(rows, 'Payment hash').copyValue, _hash);
    final pre = _row(rows, 'Preimage');
    expect(pre.copyValue, _preimage);
    expect(pre.receipt, isFalse);
    expect(
      rows.where((r) => r.receipt).map((r) => r.copyValue),
      isNot(contains(_preimage)),
    );
  });

  test('on-chain withdrawal: address, txid, confirmations', () {
    final details = PaymentDetails.withdraw(
      txId: _txid,
      vout: 0,
      destinationAddress: 'bc1qar0srrr7xfkvy5l643lydnw9re59gtzzwf5mdq',
    );
    final pending = paymentDetailRows(
      _record(details: details, txid: _txid, status: PaymentStatus.pending),
      confirmations: 0,
    );
    final m = _map(pending);
    expect(m['Type'], 'Bitcoin on-chain (withdrawal)');
    expect(m['Status'], 'Pending (confirming on-chain)');
    expect(_row(pending, 'To address').copyValue, startsWith('bc1qar0'));
    expect(_row(pending, 'Transaction ID').copyValue, _txid);
    expect(m['Confirmations'], 'Unconfirmed (in mempool)');

    final done = paymentDetailRows(
      _record(details: details, txid: _txid),
      confirmations: 4,
    );
    expect(_map(done)['Confirmations'], '4');
  });

  test('token payment is shown in token units, not sats', () {
    final rows = paymentDetailRows(
      _record(
        amount: 1500000,
        fee: 0,
        rawAmount: BigInt.from(1500000),
        rawFees: BigInt.zero,
        details: PaymentDetails.token(
          metadata: PaymentTokenMetadata(
            identifier: 'btkn1usdb',
            issuerPublicKey: '02issuer',
            name: 'USDB',
            ticker: 'USDB',
            decimals: 6,
            maxSupply: BigInt.from(1000000000000),
            isFreezable: false,
          ),
          txHash: 'deadbeef',
          txType: TokenTransactionType.transfer,
        ),
      ),
    );
    final m = _map(rows);
    expect(m['Type'], 'Token (USDB)');
    expect(m['Amount'], '1.50 USDB');
    expect(m['Fee'], 'Free');
    expect(m.values.any((v) => v.contains('sats')), isFalse);
    expect(_row(rows, 'Token ID').copyValue, 'btkn1usdb');
  });

  test('cross-chain conversion details', () {
    final rows = paymentDetailRows(
      _record(
        details: PaymentDetails.spark(
          conversionInfo: ConversionInfo.orchestra(
            chain: 'arbitrum',
            asset: 'USDT',
            recipientAddress: '0x1234567890abcdef1234567890abcdef12345678',
            estimatedOut: BigInt.from(990000),
            deliveredAmount: BigInt.from(985000),
            status: ConversionStatus.completed,
            assetDecimals: 6,
            orderId: 'o1',
            quoteId: 'q1',
            externalTxHash: '0xabc',
          ),
        ),
      ),
    );
    final m = _map(rows);
    expect(m['Conversion'], 'USDT on arbitrum');
    expect(m['Delivered'], '0.985 USDT');
    expect(m['Conversion status'], 'Completed');
    expect(_row(rows, 'Recipient address').copyValue, startsWith('0x1234'));
    expect(_row(rows, 'arbitrum transaction').copyValue, '0xabc');
  });

  test('older records without SDK details still show the basics', () {
    final m = _map(paymentDetailRows(_record(txid: _txid, incoming: true)));
    expect(m['Type'], 'Bitcoin on-chain');
    expect(m.containsKey('Total'), isFalse); // receives have no total
    expect(m['Transaction ID'], isNotNull);
  });

  test('SDK amounts are sats: no msat guess above 999,999', () {
    expect(BreezSparkService.toSatsForTest(BigInt.from(2000000)), 2000000);
    expect(BreezSparkService.toSatsForTest(BigInt.from(2165)), 2165);
    expect(BreezSparkService.toSatsForTest(BigInt.from(-1)), 0);
  });

  test('description comes from the SDK details', () {
    expect(
      BreezSparkService.extractDescriptionForTest(
        PaymentDetails.lightning(
          description: ' Rent ',
          invoice: 'lnbc1',
          destinationPubkey: '02',
          htlcDetails: SparkHtlcDetails(
            paymentHash: _hash,
            expiryTime: BigInt.zero,
            status: SparkHtlcStatus.waitingForPreimage,
          ),
        ),
      ),
      'Rent',
    );
    expect(BreezSparkService.extractDescriptionForTest(null), '');
  });

  group('MempoolService', () {
    tearDown(() => MempoolService.debugClient = null);

    test('counts confirmations from the tip height', () async {
      MempoolService.debugClient = MockClient((req) async {
        if (req.url.path.endsWith('/status')) {
          return http.Response('{"confirmed":true,"block_height":100}', 200);
        }
        return http.Response('105', 200);
      });
      expect(await MempoolService.confirmations(_txid), 6);
    });

    test('0 while in the mempool, null when unknown', () async {
      MempoolService.debugClient = MockClient(
        (_) async => http.Response('{"confirmed":false}', 200),
      );
      expect(await MempoolService.confirmations(_txid), 0);
      MempoolService.debugClient = MockClient(
        (_) async => http.Response('Transaction not found', 404),
      );
      expect(await MempoolService.confirmations(_txid), isNull);
    });
  });
}
