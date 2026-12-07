import 'package:flutter_test/flutter_test.dart';
import 'package:sabi_wallet/core/widgets/sabi/sabi_payment.dart';

void main() {
  group('sabiGroup', () {
    test('groups thousands', () {
      expect(sabiGroup(0), '0');
      expect(sabiGroup(999), '999');
      expect(sabiGroup(1000), '1,000');
      expect(sabiGroup(1248500), '1,248,500');
    });

    test('keeps decimals and sign', () {
      expect(sabiGroup(4875, decimals: 2), '4,875.00');
      expect(sabiGroup(-1234567.5, decimals: 2), '-1,234,567.50');
    });
  });

  test('sabiCompact shortens round thousands only', () {
    expect(sabiCompact(500), '500');
    expect(sabiCompact(5000), '5k');
    expect(sabiCompact(50000), '50k');
    expect(sabiCompact(2500), '2,500');
  });

  test('sabiSats pluralises', () {
    expect(sabiSats(1), '1 sat');
    expect(sabiSats(0), '0 sats');
    expect(sabiSats(16026), '16,026 sats');
  });
}
