import 'package:flutter_test/flutter_test.dart';
import 'package:sabi_wallet/features/trade/domain/listing_mention.dart';
import 'package:sabi_wallet/features/trade/domain/naddr.dart';

final _pubkey = 'ab' * 32;

String _naddr(String d) =>
    Naddr.encode(
      identifier: d,
      pubkeyHex: _pubkey,
      kind: 30402,
      relays: const ['wss://relay.example'],
    )!;

void main() {
  group('parseListingMentions', () {
    test('text without a reference is returned unchanged', () {
      const text = 'Hi, is it available?';
      final parsed = parseListingMentions(text);
      expect(parsed.text, text);
      expect(parsed.hasMentions, isFalse);
    });

    test('contact-seller message: link removed, listing decoded', () {
      final naddr = _naddr('phone-123');
      final text =
          'Hi! I saw your listing "Tecno Spark" on Sabi Wallet. '
          'Is it still available?\n\nnostr:$naddr';
      final parsed = parseListingMentions(text);
      expect(
        parsed.text,
        'Hi! I saw your listing "Tecno Spark" on Sabi Wallet. '
        'Is it still available?',
      );
      expect(parsed.mentions, hasLength(1));
      final m = parsed.mentions.single;
      expect(m.identifier, 'phone-123');
      expect(m.pubkeyHex, _pubkey);
      expect(m.kind, 30402);
      expect(m.relays, ['wss://relay.example']);
      expect(m.uri, 'nostr:$naddr');
    });

    test('colon that introduced the link is dropped with it', () {
      final text =
          'Still there?\n\nAbout your listing "Shoes" on Sabi Wallet:\n'
          'nostr:${_naddr('shoes')}';
      expect(
        parseListingMentions(text).text,
        'Still there?\n\nAbout your listing "Shoes" on Sabi Wallet',
      );
    });

    test('other colons in the message are kept', () {
      final text = 'Price: 5k\nnostr:${_naddr('x')}';
      expect(parseListingMentions(text).text, 'Price: 5k');
    });

    test('bare naddr (no scheme), upper case, duplicates', () {
      final naddr = _naddr('dup');
      final text = 'see $naddr and NOSTR:${naddr.toUpperCase()}';
      final parsed = parseListingMentions(text);
      expect(parsed.text, 'see and');
      expect(parsed.mentions, hasLength(1));
    });

    test('invalid or truncated naddr stays in the text', () {
      const text = 'look nostr:naddr1qqqqqq';
      final parsed = parseListingMentions(text);
      expect(parsed.text, text);
      expect(parsed.hasMentions, isFalse);
    });

    test('message that is only a link has empty text', () {
      final parsed = parseListingMentions('nostr:${_naddr('only')}');
      expect(parsed.text, isEmpty);
      expect(parsed.mentions, hasLength(1));
    });
  });
}
