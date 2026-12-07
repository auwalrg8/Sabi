import 'package:flutter_test/flutter_test.dart';
import 'package:sabi_wallet/features/vtu/data/models/models.dart';
import 'package:sabi_wallet/features/vtu/presentation/widgets/bill_widgets.dart';
import 'package:sabi_wallet/features/vtu/presentation/widgets/phone_input_with_contacts.dart';

VtuOrder _order({
  VtuServiceType type = VtuServiceType.airtime,
  String? networkCode,
  String? electricityProvider,
  String? cableTvProvider,
  String? token,
}) => VtuOrder(
  id: 'id',
  serviceType: type,
  recipient: '08031234567',
  amountNaira: 1000,
  amountSats: 700,
  status: VtuOrderStatus.completed,
  createdAt: DateTime(2026, 1, 1),
  networkCode: networkCode,
  electricityProvider: electricityProvider,
  cableTvProvider: cableTvProvider,
  token: token,
);

void main() {
  group('NetworkProviderExtension.detectFromPhone', () {
    test('detects local numbers', () {
      expect(
        NetworkProviderExtension.detectFromPhone('08031234567'),
        NetworkProvider.mtn,
      );
      expect(
        NetworkProviderExtension.detectFromPhone('0805'),
        NetworkProvider.glo,
      );
    });

    test('detects international and formatted numbers', () {
      expect(
        NetworkProviderExtension.detectFromPhone('+234 802 123 4567'),
        NetworkProvider.airtel,
      );
      expect(
        NetworkProviderExtension.detectFromPhone('2349091234567'),
        NetworkProvider.nineMobile,
      );
    });

    test('returns null for short or unknown prefixes', () {
      expect(NetworkProviderExtension.detectFromPhone('080'), isNull);
      expect(NetworkProviderExtension.detectFromPhone('+23'), isNull);
      expect(NetworkProviderExtension.detectFromPhone('01234567890'), isNull);
    });
  });

  test('PhoneInputWithContacts.normalize converts to local format', () {
    expect(
      PhoneInputWithContacts.normalize('+234 803 123 4567'),
      '08031234567',
    );
    expect(PhoneInputWithContacts.normalize('0803-123-4567'), '08031234567');
  });

  group('display labels', () {
    // The built-in Enum.name used to shadow these, showing "nineMobile",
    // "cableTv" and "prepaid" in the UI.
    test('enum labels are human readable', () {
      expect(VtuServiceType.cableTv.label, 'Cable TV');
      expect(VtuOrderStatus.completed.label, 'Completed');
      expect(MeterType.prepaid.label, 'Prepaid');
      expect(NetworkProvider.nineMobile.label, isNot('nineMobile'));
    });

    test('built-in enum names are unchanged for serialisation', () {
      expect(VtuServiceType.cableTv.name, 'cableTv');
      expect(MeterType.prepaid.name, 'prepaid');
    });

    test('VtuOrder.serviceName maps provider codes to names', () {
      expect(
        _order(networkCode: 'etisalat').serviceName,
        '${NetworkProvider.nineMobile.label} Airtime',
      );
      expect(
        _order(
          type: VtuServiceType.electricity,
          electricityProvider: ElectricityProvider.ikedc.code,
        ).serviceName,
        'IKEDC Electricity',
      );
      expect(
        _order(
          type: VtuServiceType.cableTv,
          cableTvProvider: 'dstv',
        ).serviceName,
        'DStv Cable TV',
      );
      expect(_order().serviceName, 'Airtime');
    });
  });

  group('formatters', () {
    test('billNaira', () {
      expect(billNaira(1500), '₦1,500');
      expect(billNaira(1499.5), '₦1,499.50');
    });

    test('billFormatToken groups digits in fours', () {
      expect(
        billFormatToken('12345678901234567890'),
        '1234 5678 9012 3456 7890',
      );
      expect(billFormatToken('TXN-123'), 'TXN-123');
    });

    test('billRelativeDate', () {
      final now = DateTime(2026, 12, 6, 12);
      expect(billRelativeDate(now, now: now), 'Just now');
      expect(
        billRelativeDate(now.subtract(const Duration(minutes: 5)), now: now),
        '5m ago',
      );
      expect(
        billRelativeDate(now.subtract(const Duration(hours: 3)), now: now),
        '3h ago',
      );
      expect(billRelativeDate(DateTime(2026, 11, 20), now: now), '20 Nov');
    });
  });

  test('billHasMeterToken only accepts 20-digit electricity tokens', () {
    expect(
      billHasMeterToken(
        _order(
          type: VtuServiceType.electricity,
          token: '1234-5678-9012-3456-7890',
        ),
      ),
      isTrue,
    );
    expect(
      billHasMeterToken(
        _order(type: VtuServiceType.electricity, token: '88123401'),
      ),
      isFalse,
    );
    expect(billHasMeterToken(_order(token: '12345678901234567890')), isFalse);
  });
}
