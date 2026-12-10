import 'package:flutter_test/flutter_test.dart';
import 'package:sabi_wallet/features/trade/domain/marketplace_listing.dart';
import 'package:sabi_wallet/features/trade/domain/phone_number.dart';

import 'marketplace_listing_test.dart' show sampleListing;
import 'marketplace_test_helpers.dart';

// Test numbers only (not real subscribers).
const _ng = '+2348031234567';

void main() {
  group('PhoneNumber.normalise: Nigerian formats', () {
    const inputs = [
      '08031234567',
      '0803 123 4567',
      '0803-123-4567',
      '(0803) 123 4567',
      '0803.123.4567',
      '8031234567',
      '803 123 4567',
      '2348031234567',
      '234 803 123 4567',
      '23408031234567',
      '+2348031234567',
      '+234 803 123 4567',
      '+234-803-123-4567',
      '+234 (0) 803 123 4567',
      '+234(803)1234567',
      '002348031234567',
      '  +234 803 123 4567  ',
    ];
    for (final input in inputs) {
      test('"$input"', () => expect(PhoneNumber.normalise(input), _ng));
    }

    test('other Nigerian prefixes', () {
      expect(PhoneNumber.normalise('0701 234 5678'), '+2347012345678');
      expect(PhoneNumber.normalise('0905 555 0000'), '+2349055550000');
      expect(PhoneNumber.normalise('8101234567'), '+2348101234567');
    });
  });

  group('PhoneNumber.normalise: international', () {
    test('accepts +<country> numbers (E.164, 8-15 digits)', () {
      expect(PhoneNumber.normalise('+44 7700 900123'), '+447700900123');
      expect(PhoneNumber.normalise('+1 (415) 555-0100'), '+14155550100');
      expect(PhoneNumber.normalise('+233 24 123 4567'), '+233241234567');
      expect(PhoneNumber.normalise('0044 7700 900123'), '+447700900123');
      expect(PhoneNumber.normalise('+12345678'), '+12345678'); // 8 digits
      expect(
        PhoneNumber.normalise('+123456789012345'),
        '+123456789012345',
      ); // 15 digits
    });

    test('rejects out-of-range or malformed international numbers', () {
      expect(PhoneNumber.normalise('+1234567'), isNull); // 7 digits
      expect(PhoneNumber.normalise('+1234567890123456'), isNull); // 16
      expect(PhoneNumber.normalise('+0441234567'), isNull); // leading 0
      expect(PhoneNumber.normalise('++2348031234567'), isNull);
      expect(PhoneNumber.normalise('+234 803 123 456'), isNull); // NG too short
      expect(PhoneNumber.normalise('+234 803 123 45678'), isNull); // too long
    });
  });

  group('PhoneNumber.normalise: invalid', () {
    const invalid = [
      null,
      '',
      '   ',
      '+',
      'abc',
      '0803 123 456', // 10 digits with trunk 0
      '080312345678', // 12 digits
      '803123456', // 9 digits
      '0000000000',
      '00000000000',
      '447700900123', // foreign without + is not guessed
      '0803 123 4567 ext 2',
      '0803/123/4567',
      'call me: 0803 123 4567',
      '1234567890123456789012345',
    ];
    for (final input in invalid) {
      test('"$input"', () => expect(PhoneNumber.normalise(input), isNull));
    }
  });

  group('links', () {
    test('wa.me uses digits without + and encodes the message', () {
      final uri = PhoneNumber.whatsAppUri(
        '0803 123 4567',
        message: 'Hi, I\'m interested in "Tecno & case" ₦25k? nostr:naddr1x',
      );
      expect(
        uri.toString(),
        'https://wa.me/2348031234567?text='
        '${Uri.encodeComponent('Hi, I\'m interested in "Tecno & case" ₦25k? nostr:naddr1x')}',
      );
      expect(uri!.queryParameters['text'],
          'Hi, I\'m interested in "Tecno & case" ₦25k? nostr:naddr1x');
      expect(uri.toString(), contains('%26')); // & is encoded
      expect(uri.toString(), contains('%20')); // spaces, not +
      expect(uri.host, 'wa.me');
      expect(uri.path, '/2348031234567');
    });

    test('wa.me without a message has no query', () {
      expect(
        PhoneNumber.whatsAppUri('+447700900123').toString(),
        'https://wa.me/447700900123',
      );
      expect(
        PhoneNumber.whatsAppUri(_ng, message: '  ').toString(),
        'https://wa.me/2348031234567',
      );
    });

    test('tel: URI keeps the +', () {
      expect(PhoneNumber.telUri('0803 123 4567').toString(), 'tel:$_ng');
      expect(PhoneNumber.telUri('+1 415 555 0100').toString(),
          'tel:+14155550100');
    });

    test('invalid numbers give no link', () {
      expect(PhoneNumber.whatsAppUri('123'), isNull);
      expect(PhoneNumber.telUri('nope'), isNull);
    });

    test('display groups Nigerian numbers', () {
      expect(PhoneNumber.display('08031234567'), '+234 803 123 4567');
      expect(PhoneNumber.display('+447700900123'), '+447700900123');
      expect(PhoneNumber.display('xyz'), 'xyz');
    });
  });

  group('shared in chat', () {
    test('share message round trip', () {
      final text = PhoneNumber.shareMessage(_ng);
      expect(text, 'My phone / WhatsApp: $_ng');
      expect(PhoneNumber.parseShared(text), _ng);
    });

    test('tolerates surrounding text and spacing', () {
      expect(
        PhoneNumber.parseShared('Sure.\nmy phone / whatsapp:  +234 803 123 4567'),
        _ng,
      );
    });

    test('ignores ordinary messages and invalid numbers', () {
      expect(PhoneNumber.parseShared('Call me on 08031234567'), isNull);
      expect(PhoneNumber.parseShared('My phone / WhatsApp: +12'), isNull);
      expect(PhoneNumber.parseShared('Is it still available?'), isNull);
    });
  });

  group('phone tag on listings', () {
    test('opted in: published normalised and parsed back', () {
      final listing = sampleListing().copyWith(phone: '0803 123 4567');
      final tags = listing.toEventTags();
      expect(tags, anyElement(equals(['phone', _ng])));

      final event = signedEvent(priv: sellerKey, kind: 30402, tags: tags);
      expect(MarketplaceListing.fromEvent(event)!.phone, _ng);
    });

    test('opt-out: no phone tag at all', () {
      final listing = sampleListing();
      expect(listing.phone, isNull);
      expect(listing.toEventTags().where((t) => t[0] == 'phone'), isEmpty);

      // Editing with the switch off removes a previously published number.
      final edited = listing.copyWith(phone: _ng).copyWith(clearPhone: true);
      expect(edited.phone, isNull);
      expect(edited.toEventTags().where((t) => t[0] == 'phone'), isEmpty);
    });

    test('invalid numbers are never published', () {
      final listing = sampleListing().copyWith(phone: '12345');
      expect(listing.toEventTags().where((t) => t[0] == 'phone'), isEmpty);
    });

    test('parsing is tolerant: other formats, invalid ignored', () {
      MarketplaceListing? parse(List<String> phoneTag) =>
          MarketplaceListing.fromEvent(
            signedEvent(
              priv: sellerKey,
              kind: 30402,
              tags: [
                ['d', 'x'],
                ['title', 'Fridge'],
                ['price', '1000', 'NGN'],
                phoneTag,
              ],
            ),
          );
      expect(parse(['phone', '0803-123-4567'])!.phone, _ng);
      expect(parse(['phone', '+44 7700 900123'])!.phone, '+447700900123');
      // Invalid or empty: the listing is still shown, without a number.
      final bad = parse(['phone', 'call me']);
      expect(bad, isNotNull);
      expect(bad!.phone, isNull);
      expect(parse(['phone'])!.phone, isNull);
      expect(parse(['phone', ''])!.phone, isNull);
    });
  });
}
