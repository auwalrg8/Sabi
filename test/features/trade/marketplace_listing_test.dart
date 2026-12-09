import 'package:flutter_test/flutter_test.dart';
import 'package:nostr_dart/nostr_dart.dart' as nostr;
import 'package:sabi_wallet/features/trade/domain/marketplace_listing.dart';
import 'package:sabi_wallet/services/nostr/models/models.dart';

import 'marketplace_test_helpers.dart';

MarketplaceListing sampleListing({String? pubkey}) => MarketplaceListing(
  d: 'abc123',
  pubkey: pubkey ?? pubOf(sellerKey),
  title: 'Infinix Hot 40',
  summary: 'Used, good condition',
  content: '# Phone\n\n128GB, **no scratches**',
  price: const ListingPrice(amount: 150000, currency: 'NGN'),
  location: 'Kaduna, Nigeria',
  geohash: 's1z0gs3y',
  categories: const ['electronics'],
  images: const ['https://example.com/a.jpg', 'https://example.com/b.jpg'],
  publishedAt: DateTime.fromMillisecondsSinceEpoch(1700000000 * 1000),
  expiration: DateTime.fromMillisecondsSinceEpoch(4102444800 * 1000),
);

Matcher hasTag(List<String> tag) => anyElement(equals(tag));

void main() {
  group('toEventTags', () {
    test('emits all required tags, sabi marker, and nothing private', () {
      final tags = sampleListing().toEventTags();
      final names = tags.map((t) => t[0]).toSet();
      expect(
        names,
        containsAll([
          'd',
          'title',
          'summary',
          'published_at',
          'price',
          'location',
          't',
          'image',
          'status',
          'expiration',
        ]),
      );
      // Whitelist: no other tag names may ever appear.
      expect(
        names.difference({
          'd',
          'title',
          'summary',
          'published_at',
          'price',
          'location',
          'g',
          't',
          'image',
          'status',
          'expiration',
        }),
        isEmpty,
      );
      expect(tags, hasTag(['price', '150000', 'NGN']));
      expect(tags, hasTag(['t', 'electronics']));
      expect(tags, hasTag(['t', 'sabi']));
      expect(tags, hasTag(['status', 'active']));
      expect(tags, hasTag(['published_at', '1700000000']));
      expect(tags, hasTag(['expiration', '4102444800']));
      expect(tags, hasTag(['g', 's1z0g']), reason: 'geohash kept coarse');
      expect(tags.where((t) => t[0] == 'image').length, 2);
    });

    test('defaults category to other and omits optional expiration', () {
      final tags =
          sampleListing()
              .copyWith(categories: const [], clearExpiration: true)
              .toEventTags();
      expect(tags, hasTag(['t', 'other']));
      expect(tags.any((t) => t[0] == 'expiration'), isFalse);
    });

    test('price with frequency', () {
      final tags =
          sampleListing()
              .copyWith(
                price: const ListingPrice(
                  amount: 50000,
                  currency: 'SAT',
                  frequency: 'month',
                ),
              )
              .toEventTags();
      expect(tags, hasTag(['price', '50000', 'SAT', 'month']));
    });
  });

  group('round trip listing -> tags -> signed event -> listing', () {
    test('preserves all fields', () {
      final original = sampleListing();
      final event = signedEvent(
        priv: sellerKey,
        kind: ListingKind.active,
        tags: original.toEventTags(),
        content: original.content,
      );
      final parsed = MarketplaceListing.fromEvent(event)!;

      expect(parsed.d, original.d);
      expect(parsed.pubkey, original.pubkey);
      expect(parsed.title, original.title);
      expect(parsed.summary, original.summary);
      expect(parsed.content, original.content);
      expect(parsed.price, original.price);
      expect(parsed.location, original.location);
      expect(parsed.geohash, 's1z0g');
      expect(parsed.categories, ['electronics']);
      expect(parsed.images, original.images);
      expect(parsed.status, ListingStatus.active);
      expect(parsed.publishedAt, original.publishedAt);
      expect(parsed.expiration, original.expiration);
      expect(parsed.eventId, event.id);
      expect(parsed.kind, ListingKind.active);
      expect(parsed.isSabiListing, isTrue);
      expect(parsed.isActive, isTrue);
      expect(parsed.address, '30402:${original.pubkey}:abc123');

      // Re-emitting gives the same tags.
      expect(parsed.toEventTags(), original.toEventTags());

      final verified = nostr.Event.fromJson(event.toJson());
      expect(verified.isValid && verified.isSigned, isTrue);
    });
  });

  group('fromEvent with foreign / minimal / malformed events', () {
    NostrEvent ev(
      List<List<String>> tags, {
      int kind = 30402,
      String content = '',
      String? pubkey,
    }) => NostrEvent(
      id: 'f' * 64,
      pubkey: pubkey ?? pubOf(otherKey),
      createdAt: 1700000100,
      kind: kind,
      tags: tags,
      content: content,
      sig: '',
    );

    test('minimal listing: only d, title, price', () {
      final l =
          MarketplaceListing.fromEvent(
            ev([
              ['d', 'x'],
              ['title', 'Bike'],
              ['price', '20', 'USD'],
            ]),
          )!;
      expect(l.title, 'Bike');
      expect(l.price.currency, 'USD');
      expect(l.price.isKnownCurrency, isFalse);
      expect(l.status, ListingStatus.active, reason: 'status is optional');
      expect(l.summary, '');
      expect(l.location, '');
      expect(l.categories, isEmpty);
      expect(l.primaryCategory, 'other');
      expect(l.images, isEmpty);
      expect(l.isSabiListing, isFalse);
      expect(l.publishedAt, isNull);
      expect(l.createdAt, DateTime.fromMillisecondsSinceEpoch(1700000100000));
    });

    test('foreign listing with extra tags, image dims, mixed-case t', () {
      final l =
          MarketplaceListing.fromEvent(
            ev([
              ['d', 'shoes-1'],
              ['title', 'Sneakers'],
              ['price', '15,000', 'ngn'],
              ['t', 'Fashion'],
              ['t', 'shoes'],
              ['image', 'https://img.example/1.png', '256x256'],
              ['image', 'javascript:alert(1)'],
              ['image', 'not a url'],
              ['e', 'a' * 64],
              ['r', 'https://shop.example'],
              ['published_at', '1700000000000'], // milliseconds
              ['status', 'ACTIVE'],
            ], content: 'size 42'),
          )!;
      expect(l.price, const ListingPrice(amount: 15000, currency: 'NGN'));
      expect(l.categories, containsAll(['fashion', 'shoes']));
      expect(l.primaryCategory, 'fashion');
      expect(l.images, ['https://img.example/1.png']);
      expect(l.publishedAt, DateTime.fromMillisecondsSinceEpoch(1700000000000));
      expect(l.isActive, isTrue);
      expect(l.content, 'size 42');
    });

    test('kind 30403 parses but is not active', () {
      final l =
          MarketplaceListing.fromEvent(
            ev([
              ['d', 'x'],
              ['title', 'Draft'],
              ['price', '1', 'SAT'],
            ], kind: 30403),
          )!;
      expect(l.kind, ListingKind.inactive);
      expect(l.isActive, isFalse);
    });

    test('sold and unknown statuses are not active', () {
      for (final s in ['sold', 'paused']) {
        final l =
            MarketplaceListing.fromEvent(
              ev([
                ['d', 'x'],
                ['title', 'T'],
                ['price', '1', 'SAT'],
                ['status', s],
              ]),
            )!;
        expect(l.isActive, isFalse, reason: s);
      }
    });

    test('malformed events return null', () {
      final bad = <List<List<String>>>[
        [
          ['title', 'no d'],
          ['price', '1', 'SAT'],
        ],
        [
          ['d', ''],
          ['title', 'empty d'],
          ['price', '1', 'SAT'],
        ],
        [
          ['d', 'x'],
          ['price', '1', 'SAT'],
        ],
        [
          ['d', 'x'],
          ['title', '   '],
          ['price', '1', 'SAT'],
        ],
        [
          ['d', 'x'],
          ['title', 'no price'],
        ],
        [
          ['d', 'x'],
          ['title', 'bad price'],
          ['price', 'free', 'SAT'],
        ],
        [
          ['d', 'x'],
          ['title', 'negative'],
          ['price', '-5', 'SAT'],
        ],
        [
          ['d', 'x'],
          ['title', 'short price tag'],
          ['price'],
        ],
        [
          ['d'],
          ['title'],
        ],
      ];
      for (final tags in bad) {
        expect(MarketplaceListing.fromEvent(ev(tags)), isNull, reason: '$tags');
      }
    });

    test('wrong kind or bad pubkey returns null', () {
      final tags = [
        ['d', 'x'],
        ['title', 'T'],
        ['price', '1', 'SAT'],
      ];
      expect(MarketplaceListing.fromEvent(ev(tags, kind: 1)), isNull);
      expect(
        MarketplaceListing.fromEvent(ev(tags, pubkey: 'npub1xyz')),
        isNull,
      );
    });

    test('caps images and content length', () {
      final l =
          MarketplaceListing.fromEvent(
            ev([
              ['d', 'x'],
              ['title', 'T'],
              ['price', '1', 'SAT'],
              for (var i = 0; i < 30; i++) ['image', 'https://e.x/$i.jpg'],
            ], content: 'a' * 20000),
          )!;
      expect(l.images.length, MarketplaceListing.maxImages);
      expect(l.content.length, MarketplaceListing.maxContentLength);
    });
  });

  group('price / currency parsing', () {
    ListingPrice? p(List<String> rest) =>
        ListingPrice.fromTag(['price', ...rest]);

    test('NGN variants', () {
      expect(p(['1500', 'NGN'])!.currency, 'NGN');
      expect(p(['1500', 'ngn'])!.currency, 'NGN');
      expect(p(['1500', 'Naira'])!.currency, 'NGN');
      expect(p(['₦1,500'])!, const ListingPrice(amount: 1500, currency: 'NGN'));
      expect(
        p(['1500 NGN'])!,
        const ListingPrice(amount: 1500, currency: 'NGN'),
      );
      expect(p(['1500', 'NGN'])!.isNaira, isTrue);
    });

    test('sat variants', () {
      for (final c in ['SAT', 'sat', 'sats', 'SATS', 'satoshis']) {
        final price = p(['21000', c])!;
        expect(price.currency, 'SAT', reason: c);
        expect(price.amountInSats, 21000);
      }
      expect(p(['21000sats'])!.currency, 'SAT');
    });

    test('BTC converts to sats', () {
      final price = p(['0.0005', 'btc'])!;
      expect(price.currency, 'BTC');
      expect(price.amountInSats, 50000);
      expect(price.isKnownCurrency, isTrue);
    });

    test('unknown currencies are kept as-is (upper-cased)', () {
      final usd = p(['12.5', 'usd', 'hour'])!;
      expect(usd.currency, 'USD');
      expect(usd.amount, 12.5);
      expect(usd.frequency, 'hour');
      expect(usd.isKnownCurrency, isFalse);
      expect(usd.amountInSats, isNull);
      expect(usd.toTag(), ['price', '12.5', 'USD', 'hour']);
      expect(p(['10', 'KES'])!.currency, 'KES');
    });

    test('missing currency gives empty code, not a failure', () {
      expect(p(['10'])!.currency, '');
    });

    test('invalid amounts return null', () {
      expect(p(['abc', 'NGN']), isNull);
      expect(p(['', 'NGN']), isNull);
      expect(p(['-1', 'NGN']), isNull);
      expect(p([]), isNull);
      expect(ListingPrice.fromTag(['cost', '1', 'NGN']), isNull);
    });

    test('whole amounts serialise without decimals', () {
      expect(
        const ListingPrice(amount: 1500.0, currency: 'NGN').amountString,
        '1500',
      );
    });
  });

  group('search', () {
    test('matches all terms across fields, case-insensitive', () {
      final l = sampleListing();
      expect(l.matchesSearch('infinix'), isTrue);
      expect(l.matchesSearch('KADUNA phone'), isTrue);
      expect(l.matchesSearch('scratches'), isTrue);
      expect(l.matchesSearch('electronics'), isTrue);
      expect(l.matchesSearch('infinix lagos'), isFalse);
      expect(l.matchesSearch('   '), isTrue);
    });
  });

  group('condition tag', () {
    test('round trips new / used through a signed event', () {
      for (final c in ListingCondition.values) {
        final original = sampleListing().copyWith(condition: c);
        final tags = original.toEventTags();
        expect(tags, hasTag(['condition', c.tagValue]));
        final parsed = MarketplaceListing.fromEvent(
          signedEvent(
            priv: sellerKey,
            kind: ListingKind.active,
            tags: tags,
            content: original.content,
          ),
        )!;
        expect(parsed.condition, c);
        expect(parsed.toEventTags(), tags);
      }
    });

    test('no condition means no tag and null on parse', () {
      final l = sampleListing();
      expect(l.condition, isNull);
      expect(l.toEventTags().any((t) => t.first == 'condition'), isFalse);
      final parsed = MarketplaceListing.fromEvent(
        signedEvent(
          priv: sellerKey,
          kind: ListingKind.active,
          tags: l.toEventTags(),
        ),
      )!;
      expect(parsed.condition, isNull);
      // clearCondition drops it again.
      expect(
        l
            .copyWith(condition: ListingCondition.used)
            .copyWith(clearCondition: true)
            .condition,
        isNull,
      );
    });

    test('parsing is lenient and ignores unknown values', () {
      expect(ListingCondition.parse(' NEW '), ListingCondition.newItem);
      expect(ListingCondition.parse('Brand New'), ListingCondition.newItem);
      expect(ListingCondition.parse('used'), ListingCondition.used);
      expect(ListingCondition.parse('second_hand'), ListingCondition.used);
      expect(ListingCondition.parse('Pre-owned'), ListingCondition.used);
      expect(ListingCondition.parse('refurbished'), isNull);
      expect(ListingCondition.parse(''), isNull);
      expect(ListingCondition.parse(null), isNull);
    });
  });

  group('categories and aliases', () {
    test('keeps the original Sabi tags valid', () {
      for (final c in [
        'electronics',
        'fashion',
        'food',
        'services',
        'jobs',
        'housing',
        'vehicles',
        'digital',
        'other',
      ]) {
        expect(MarketplaceCategory.isValid(c), isTrue, reason: c);
      }
      expect(MarketplaceCategory.isValid('seeking-work'), isTrue);
      expect(MarketplaceCategory.isValid('sabi'), isFalse);
      expect(MarketplaceCategory.isValid('property'), isFalse);
    });

    test('aliases resolve to their category', () {
      expect(MarketplaceCategory.canonical('property'), 'housing');
      expect(MarketplaceCategory.canonical('Real-Estate'), 'housing');
      expect(MarketplaceCategory.canonical('farming'), 'food');
      expect(MarketplaceCategory.canonical('agriculture'), 'food');
      expect(MarketplaceCategory.canonical('phones'), 'phones');
      expect(MarketplaceCategory.canonical('crypto'), isNull);
      expect(MarketplaceCategory.tagsFor('housing'), [
        'housing',
        'property',
        'real-estate',
      ]);
      expect(MarketplaceCategory.tagsFor('jobs'), ['jobs']);
    });

    test('matches listing t-tags by category or alias', () {
      expect(MarketplaceCategory.matches(['property'], 'housing'), isTrue);
      expect(MarketplaceCategory.matches(['farming', 'x'], 'food'), isTrue);
      expect(MarketplaceCategory.matches(['housing'], 'food'), isFalse);
      expect(MarketplaceCategory.matches(const [], 'food'), isFalse);
    });

    test('primary category and extra tags for foreign listings', () {
      final l = sampleListing().copyWith(
        categories: ['bitcoin', 'real-estate', 'abuja'],
      );
      expect(l.primaryCategory, 'housing');
      expect(l.extraTags, ['bitcoin', 'abuja']);
      expect(
        sampleListing().copyWith(categories: ['crypto']).primaryCategory,
        'other',
      );
    });
  });

  group('location', () {
    test('free-text, case-insensitive substring match', () {
      final l = sampleListing();
      expect(l.matchesLocation('kaduna'), isTrue);
      expect(l.matchesLocation(' Nigeria '), isTrue);
      expect(l.matchesLocation(''), isTrue);
      expect(l.matchesLocation('Lagos'), isFalse);
    });
  });
}
