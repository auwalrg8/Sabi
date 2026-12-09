import 'package:flutter_test/flutter_test.dart';
import 'package:sabi_wallet/features/trade/data/marketplace_prefs.dart';
import 'package:sabi_wallet/features/trade/data/marketplace_service.dart';
import 'package:sabi_wallet/features/trade/domain/marketplace_listing.dart';
import 'package:sabi_wallet/features/trade/domain/naddr.dart';
import 'package:sabi_wallet/features/trade/presentation/marketplace_format.dart';
import 'package:sabi_wallet/features/trade/presentation/providers/marketplace_providers.dart';
import 'package:sabi_wallet/features/trade/presentation/widgets/contact_seller_sheet.dart';
import 'package:sabi_wallet/features/trade/presentation/widgets/listing_description.dart';

import 'marketplace_test_helpers.dart';

const _t0 = 1700000000;

void main() {
  group('Naddr', () {
    test('round-trips d, author, kind and relays', () {
      final pk = pubOf(sellerKey);
      final naddr = Naddr.encode(
        identifier: 'abc123',
        pubkeyHex: pk,
        kind: 30402,
        relays: ['wss://nos.lol'],
      )!;
      expect(naddr, startsWith('naddr1'));
      final d = Naddr.decode(naddr)!;
      expect(d.identifier, 'abc123');
      expect(d.pubkeyHex, pk);
      expect(d.kind, 30402);
      expect(d.relays, ['wss://nos.lol']);
    });

    test('rejects a bad pubkey', () {
      expect(
        Naddr.encode(identifier: 'x', pubkeyHex: 'nothex', kind: 30402),
        isNull,
      );
    });

    test('contact message references the listing', () {
      final listing = MarketplaceListing(
        d: 'item1',
        pubkey: pubOf(sellerKey),
        title: 'Blue phone',
        price: const ListingPrice(amount: 1000, currency: 'NGN'),
      );
      final msg = contactMessage(listing);
      expect(msg, contains('"Blue phone"'));
      expect(msg, contains('nostr:naddr1'));
    });
  });

  group('price formatting', () {
    const rate = 150000000.0; // NGN per BTC

    test('Naira price shows sats equivalent', () {
      final p = formatListingPrice(
        const ListingPrice(amount: 15000, currency: 'NGN'),
        rate,
      );
      expect(p.primary, '₦15,000');
      expect(p.secondary, '≈ ${'10,000'} sats');
    });

    test('sats price shows Naira equivalent', () {
      final p = formatListingPrice(
        const ListingPrice(amount: 10000, currency: 'SAT'),
        rate,
      );
      expect(p.primary, '10,000 sats');
      expect(p.secondary, '≈ ₦15,000');
    });

    test('unknown rate or currency shows the raw price only', () {
      expect(
        formatListingPrice(
          const ListingPrice(amount: 15000, currency: 'NGN'),
          null,
        ).secondary,
        isNull,
      );
      final usd = formatListingPrice(
        const ListingPrice(amount: 20, currency: 'USD', frequency: 'month'),
        rate,
      );
      expect(usd.primary, '20 USD / month');
      expect(usd.secondary, isNull);
    });

    test('priceInSats', () {
      expect(
        priceInSats(const ListingPrice(amount: 1, currency: 'BTC'), null),
        100000000,
      );
      expect(
        priceInSats(const ListingPrice(amount: 100, currency: 'USD'), rate),
        isNull,
      );
    });
  });

  group('Markdown description', () {
    test('parses blocks and strips HTML', () {
      final blocks = parseListingMarkdown(
        '# Phone\n\nGood <b>condition</b>.\nNo scratches.\n\n'
        '- charger\n- box\n1. first\n> quote\n'
        '[shop](https://x.example) ![pic](https://img.example/a.jpg)',
      );
      expect(blocks.map((b) => b.type), [
        MdBlockType.heading,
        MdBlockType.paragraph,
        MdBlockType.bullet,
        MdBlockType.bullet,
        MdBlockType.numbered,
        MdBlockType.quote,
        MdBlockType.paragraph,
      ]);
      expect(blocks[1].text, 'Good condition. No scratches.');
      expect(blocks[4].marker, '1.');
      expect(blocks.last.text, contains('shop (https://x.example)'));
      expect(blocks.last.text, contains('[image: pic]'));
      expect(blocks.any((b) => b.text.contains('<')), isFalse);
    });

    test('summary comes from the first line without markers', () {
      expect(summaryFromDescription('\n## **Great** phone\nmore'), 'Great phone');
      expect(summaryFromDescription('x' * 200).length, 140);
    });
  });

  group('fetchListingsByAuthor', () {
    listingEvent(String d, {String status = 'active', int at = _t0}) =>
        signedEvent(
          priv: sellerKey,
          kind: 30402,
          createdAt: at,
          tags: [
            ['d', d],
            ['title', 'Item $d'],
            ['price', '100', 'NGN'],
            ['t', 'other'],
            ['status', status],
          ],
        );

    test('returns own active and sold listings, minus deleted ones', () async {
      final pk = pubOf(sellerKey);
      final relays = FakeRelayClient(
        stored: [
          listingEvent('a'),
          listingEvent('b', status: 'sold', at: _t0 + 1),
          // Sold placeholder published one second after its deletion request.
          listingEvent('c', status: 'sold', at: _t0 + 3),
          signedEvent(
            priv: sellerKey,
            kind: 5,
            createdAt: _t0 + 2,
            tags: [
              ['a', '30402:$pk:c'],
              ['k', '30402'],
            ],
          ),
          signedEvent(
            priv: otherKey,
            kind: 30402,
            tags: [
              ['d', 'z'],
              ['title', 'Not mine'],
              ['price', '1', 'SAT'],
            ],
          ),
        ],
      );
      final svc = MarketplaceService(
        relays: relays,
        signer: KeySigner(sellerKey),
        cache: MemoryCache(),
        fetchProfile: (_) async => null,
      );
      final mine = await svc.fetchListingsByAuthor(pk);
      expect(mine!.map((l) => l.d), ['b', 'a']);
      expect(mine.first.status, ListingStatus.sold);

      relays.offline = true;
      expect(await svc.fetchListingsByAuthor(pk), isNull);
    });
  });

  group('MarketplaceBrowseNotifier', () {
    test('report hides a listing and persists it', () async {
      final relays = FakeRelayClient(
        stored: [
          signedEvent(
            priv: otherKey,
            kind: 30402,
            tags: [
              ['d', 'spam'],
              ['title', 'Spam'],
              ['price', '1', 'NGN'],
              ['t', 'other'],
            ],
          ),
        ],
      );
      final prefs = MemoryMarketplacePrefs(accepted: true);
      final notifier = MarketplaceBrowseNotifier(
        MarketplaceService(
          relays: relays,
          signer: KeySigner(sellerKey),
          cache: MemoryCache(),
          fetchProfile: (_) async => null,
        ),
        prefs,
      );
      addTearDown(notifier.dispose);
      await notifier.refresh();
      expect(notifier.state.listings.length, 1);
      expect(notifier.state.offline, isFalse);

      await notifier.reportListing(notifier.state.listings.first);
      expect(notifier.state.listings, isEmpty);
      expect(prefs.reported, {'${pubOf(otherKey)}:spam'});
    });

    test('offline fetch is flagged', () async {
      final notifier = MarketplaceBrowseNotifier(
        MarketplaceService(
          relays: FakeRelayClient(offline: true),
          signer: KeySigner(sellerKey),
          cache: MemoryCache(),
          fetchProfile: (_) async => null,
        ),
        MemoryMarketplacePrefs(),
      );
      addTearDown(notifier.dispose);
      await notifier.refresh();
      expect(notifier.state.offline, isTrue);
      expect(notifier.state.loading, isFalse);
    });
  });
}
