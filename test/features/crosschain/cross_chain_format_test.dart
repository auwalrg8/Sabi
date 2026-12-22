import 'package:flutter_test/flutter_test.dart';
import 'package:sabi_wallet/features/crosschain/domain/cross_chain_format.dart';

void main() {
  test('looksLikeCrossChainAddress spots EVM, Tron, Solana and URIs only', () {
    expect(
      looksLikeCrossChainAddress('0x833589fCD6eDb6E08f4c7C32D4f71b54bdA02913'),
      isTrue,
    );
    expect(
      looksLikeCrossChainAddress('TJRabPrwbZy45sbavfcjinPJC18kjpRTv8'),
      isTrue,
    );
    expect(
      looksLikeCrossChainAddress(
        '9WzDXwBbmkg8ZTbNMqUxvQRAyrZzDsGYdLVL9zYtAWWM',
      ),
      isTrue,
    );
    expect(
      looksLikeCrossChainAddress(
        'solana:9WzDXwBbmkg8ZTbNMqUxvQRAyrZzDsGYdLVL9zYtAWWM',
      ),
      isTrue,
    );
    expect(looksLikeCrossChainAddress('amaka@sabiwallet.xyz'), isFalse);
    expect(looksLikeCrossChainAddress('08012345678'), isFalse);
    expect(looksLikeCrossChainAddress('lnbc150n1pjexample'), isFalse);
    expect(looksLikeCrossChainAddress(''), isFalse);
  });

  test('parseDecimalToBase is exact and strict', () {
    expect(parseDecimalToBase('5', 6), BigInt.from(5000000));
    expect(parseDecimalToBase('5.25', 6), BigInt.from(5250000));
    expect(parseDecimalToBase('.5', 6), BigInt.from(500000));
    expect(parseDecimalToBase('5.', 6), BigInt.from(5000000));
    expect(parseDecimalToBase('0.0000001', 6), isNull);
    expect(parseDecimalToBase('', 6), isNull);
    expect(parseDecimalToBase('.', 6), isNull);
    expect(parseDecimalToBase('-1', 6), isNull);
    expect(parseDecimalToBase('1e3', 6), isNull);
  });

  test('USD and sats conversions round to the nearest unit', () {
    expect(satsForUsd(BigInt.from(5000000), 100000), BigInt.from(5000));
    expect(usdBase6ForSats(BigInt.from(5000), 100000), BigInt.from(5000000));
  });

  test('formatUsdt rounds half up to two decimals', () {
    expect(formatUsdt(BigInt.from(4912345), 6), '4.91');
    expect(formatUsdt(BigInt.from(4915000), 6), '4.92');
    expect(formatUsdt(BigInt.from(100000), 6), '0.10');
    expect(formatUsdt(BigInt.from(5000000), 6), '5.00');
  });

  test('labels and countdown', () {
    expect(formatUsdCents(BigInt.from(5910000)), r'$59,100.00');
    expect(formatUsdCents(BigInt.from(80)), r'$0.80');
    expect(formatCountdown(const Duration(seconds: 65)), '1:05');
    expect(formatCountdown(const Duration(seconds: -3)), '0:00');
    expect(chainLabel('tron'), 'Tron');
  });
}
