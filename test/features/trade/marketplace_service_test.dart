import 'package:flutter_test/flutter_test.dart';
import 'package:nostr_dart/nostr_dart.dart' as nostr;
import 'package:sabi_wallet/features/trade/data/marketplace_service.dart';
import 'package:sabi_wallet/features/trade/domain/marketplace_listing.dart';
import 'package:sabi_wallet/services/nostr/models/models.dart';

import 'marketplace_test_helpers.dart';

const t0 = 1700000000; // fixed "now"-ish base for created_at
final now = DateTime.fromMillisecondsSinceEpoch((t0 + 10000) * 1000);

NostrEvent listingEvent({
  String priv = sellerKey,
  String d = 'item',
  String title = 'Item',
  List<String> price = const ['1000', 'NGN'],
  List<String> t = const ['electronics', 'sabi'],
  String? status = 'active',
  int createdAt = t0,
  int kind = 30402,
  int? expiration,
  String content = '',
  String summary = '',
}) => signedEvent(
  priv: priv,
  kind: kind,
  createdAt: createdAt,
  content: content,
  tags: [
    ['d', d],
    ['title', title],
    ['summary', summary],
    ['price', ...price],
    ['location', 'Lagos'],
    for (final x in t) ['t', x],
    if (status != null) ['status', status],
    if (expiration != null) ['expiration', '$expiration'],
  ],
);

MarketplaceService makeService(
  FakeRelayClient relays, {
  String? signerKey = sellerKey,
  MemoryCache? cache,
}) => MarketplaceService(
  relays: relays,
  signer: KeySigner(signerKey),
  cache: cache ?? MemoryCache(),
  fetchProfile: (_) async => null,
  now: () => now,
);

MarketplaceListing newListing() => MarketplaceListing(
  d: '',
  pubkey: '',
  title: 'Generator',
  summary: '2.5kVA',
  content: 'Barely used',
  price: const ListingPrice(amount: 250000, currency: 'NGN'),
  location: 'Abuja',
  categories: const ['electronics'],
  images: const ['https://cdn.example/gen.jpg'],
);

void main() {
  group('fetchListings', () {
    test(
      'sends kind 30402 REQ with #t only when a category is given',
      () async {
        final relays = FakeRelayClient();
        final svc = makeService(relays);
        await svc.fetchListings();
        expect(relays.filters.first['kinds'], [30402]);
        expect(relays.filters.first.containsKey('#t'), isFalse);

        relays.filters.clear();
        await svc.fetchListings(
          category: 'Food',
          limit: 20,
          since: DateTime.fromMillisecondsSinceEpoch(t0 * 1000),
        );
        final f = relays.filters.first;
        // Aliases used by other clients are queried too.
        expect(f['#t'], ['food', 'agriculture', 'farming']);
        expect(f['limit'], 20);
        expect(f['since'], t0);
      },
    );

    test('category and search filtering', () async {
      final relays = FakeRelayClient(
        stored: [
          listingEvent(d: 'a', title: 'Samsung TV', t: ['electronics', 'sabi']),
          listingEvent(d: 'b', title: 'Jollof catering', t: ['food', 'sabi']),
          listingEvent(
            d: 'c',
            title: 'Laptop',
            content: 'HP EliteBook, 16GB',
            t: ['electronics'],
            createdAt: t0 + 5,
          ),
        ],
      );
      final svc = makeService(relays);

      final all = await svc.fetchListings();
      expect(all.length, 3);
      expect(all.first.d, 'c', reason: 'newest first');

      final food = await svc.fetchListings(category: 'food');
      expect(food.map((l) => l.d), ['b']);

      final search = await svc.fetchListings(search: 'elitebook');
      expect(search.map((l) => l.d), ['c']);

      final both = await svc.fetchListings(
        category: 'electronics',
        search: 'samsung',
      );
      expect(both.map((l) => l.d), ['a']);

      final none = await svc.fetchListings(search: 'bicycle');
      expect(none, isEmpty);
    });

    test('dedupes addressable events keeping the newest created_at', () async {
      final relays = FakeRelayClient(
        stored: [
          listingEvent(d: 'x', title: 'Old price', createdAt: t0),
          listingEvent(d: 'x', title: 'New price', createdAt: t0 + 100),
          listingEvent(d: 'x', title: 'Middle', createdAt: t0 + 50),
          // Same d, different author: a separate listing.
          listingEvent(priv: otherKey, d: 'x', title: 'Other seller'),
        ],
      );
      final listings = await makeService(relays).fetchListings();
      expect(listings.length, 2);
      final mine = listings.firstWhere((l) => l.pubkey == pubOf(sellerKey));
      expect(mine.title, 'New price');
    });

    test('newer sold version hides an older active one', () async {
      final relays = FakeRelayClient(
        stored: [
          listingEvent(d: 'x', createdAt: t0),
          listingEvent(d: 'x', status: 'sold', createdAt: t0 + 1),
        ],
      );
      expect(await makeService(relays).fetchListings(), isEmpty);
    });

    test('filters expired, sold, malformed and forged listings', () async {
      final forged = listingEvent(d: 'forged', title: 'Real');
      final tampered = NostrEvent.fromJson(
        forged.toJson()..['content'] = 'tampered',
      );
      final relays = FakeRelayClient(
        stored: [
          listingEvent(d: 'ok', title: 'Fine'),
          listingEvent(d: 'expired', expiration: t0 + 5000),
          listingEvent(d: 'future', expiration: t0 + 50000),
          listingEvent(d: 'sold', status: 'sold'),
          listingEvent(d: 'no-status', status: null),
          listingEvent(d: 'no-title', title: ''),
          listingEvent(d: 'bad-price', price: ['call me', 'NGN']),
          tampered,
        ],
      );
      final listings = await makeService(relays).fetchListings();
      expect(listings.map((l) => l.d).toSet(), {'ok', 'future', 'no-status'});
    });

    test('hides listings deleted by their author (kind 5 a-tag)', () async {
      final seller = pubOf(sellerKey);
      final relays = FakeRelayClient(
        stored: [
          listingEvent(d: 'gone'),
          listingEvent(d: 'stays'),
          listingEvent(priv: otherKey, d: 'gone'),
          signedEvent(
            priv: sellerKey,
            kind: 5,
            createdAt: t0 + 1,
            tags: [
              ['a', '30402:$seller:gone'],
              ['k', '30402'],
            ],
          ),
          // A deletion by someone else must be ignored.
          signedEvent(
            priv: otherKey,
            kind: 5,
            createdAt: t0 + 1,
            tags: [
              ['a', '30402:$seller:stays'],
            ],
          ),
        ],
      );
      final listings = await makeService(relays).fetchListings();
      expect(
        listings.map((l) => '${l.pubkey == seller ? 'me' : 'other'}:${l.d}'),
        unorderedEquals(['me:stays', 'other:gone']),
      );
    });

    test(
      'a deletion older than a republished version does not hide it',
      () async {
        final seller = pubOf(sellerKey);
        final relays = FakeRelayClient(
          stored: [
            listingEvent(d: 'x', createdAt: t0 + 10),
            signedEvent(
              priv: sellerKey,
              kind: 5,
              createdAt: t0,
              tags: [
                ['a', '30402:$seller:x'],
              ],
            ),
          ],
        );
        expect((await makeService(relays).fetchListings()).length, 1);
      },
    );

    test('caches results and serves them offline', () async {
      final cache = MemoryCache();
      final relays = FakeRelayClient(
        stored: [
          listingEvent(d: 'a', title: 'Cached TV'),
          listingEvent(d: 'b', title: 'Rice', t: ['food', 'sabi']),
        ],
      );
      final svc = makeService(relays, cache: cache);
      expect((await svc.fetchListings()).length, 2);
      expect(cache.data.length, 2);

      relays.offline = true;
      final offline = await svc.fetchListings(category: 'food');
      expect(offline.map((l) => l.title), ['Rice']);
      expect((await svc.loadCachedListings(search: 'tv')).single.d, 'a');
    });

    test('evicts cached listings that are now sold', () async {
      final cache = MemoryCache();
      final relays = FakeRelayClient(stored: [listingEvent(d: 'a')]);
      final svc = makeService(relays, cache: cache);
      await svc.fetchListings();
      expect(cache.data.length, 1);

      relays.stored.add(
        listingEvent(d: 'a', status: 'sold', createdAt: t0 + 1),
      );
      await svc.fetchListings();
      expect(cache.data, isEmpty);
    });
  });

  group('fetchListing', () {
    test('returns newest version of pubkey+d, null when deleted', () async {
      final seller = pubOf(sellerKey);
      final relays = FakeRelayClient(
        stored: [
          listingEvent(d: 'x', title: 'v1', createdAt: t0),
          listingEvent(d: 'x', title: 'v2', status: 'sold', createdAt: t0 + 1),
          listingEvent(d: 'y', title: 'other'),
        ],
      );
      final svc = makeService(relays);
      final l = await svc.fetchListing(seller, 'x');
      expect(l!.title, 'v2');
      expect(l.status, ListingStatus.sold);
      expect(relays.filters.first['#d'], ['x']);
      expect(relays.filters.first['authors'], [seller]);

      relays.stored.add(
        signedEvent(
          priv: sellerKey,
          kind: 5,
          createdAt: t0 + 2,
          tags: [
            ['a', '30402:$seller:x'],
          ],
        ),
      );
      expect(await svc.fetchListing(seller, 'x'), isNull);
      expect(await svc.fetchListing(seller, 'missing'), isNull);
    });
  });

  group('publishListing', () {
    test(
      'publishes a signed kind 30402 with valid id/sig and sabi tags',
      () async {
        final relays = FakeRelayClient();
        final svc = makeService(relays);
        final published = await svc.publishListing(newListing());

        final json = relays.published.single;
        expect(json['kind'], 30402);
        expect(json['pubkey'], pubOf(sellerKey));
        final ev = nostr.Event.fromJson(json);
        expect(ev.isValid, isTrue, reason: 'id matches created_at/content');
        expect(ev.isSigned, isTrue, reason: 'BIP-340 signature verifies');

        final tags = (json['tags'] as List).map((t) => List<String>.from(t));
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
          ]),
        );
        expect(tags, anyElement(equals(['t', 'sabi'])));
        expect(tags, anyElement(equals(['t', 'electronics'])));
        expect(tags, anyElement(equals(['price', '250000', 'NGN'])));
        expect(
          tags.firstWhere((t) => t[0] == 'published_at')[1],
          '${now.millisecondsSinceEpoch ~/ 1000}',
        );
        expect(published.d, hasLength(32));
        expect(published.eventId, json['id']);
        expect(published.isSabiListing, isTrue);
      },
    );

    test('keeps d and published_at when editing', () async {
      final relays = FakeRelayClient();
      final svc = makeService(relays);
      final first = await svc.publishListing(newListing());
      final edited = await svc.publishListing(
        first.copyWith(title: 'Generator (price drop)'),
      );
      expect(edited.d, first.d);
      expect(edited.publishedAt, first.publishedAt);
    });

    test('validation and identity errors', () async {
      final relays = FakeRelayClient();
      expect(
        () => makeService(relays, signerKey: null).publishListing(newListing()),
        throwsA(isA<MarketplaceException>()),
      );
      final svc = makeService(relays);
      for (final bad in [
        newListing().copyWith(title: ' '),
        newListing().copyWith(location: ''),
        newListing().copyWith(categories: ['weapons']),
        newListing().copyWith(categories: []),
        newListing().copyWith(images: ['http://insecure.example/a.jpg']),
        newListing().copyWith(
          price: const ListingPrice(amount: 5, currency: ''),
        ),
      ]) {
        await expectLater(
          svc.publishListing(bad),
          throwsA(isA<MarketplaceException>()),
        );
      }
      expect(relays.published, isEmpty);

      relays.relaysAccepting = 0;
      await expectLater(
        svc.publishListing(newListing()),
        throwsA(isA<MarketplaceException>()),
      );
    });
  });

  group('markSold / deleteListing', () {
    test('markSold republishes same d with status=sold', () async {
      final relays = FakeRelayClient();
      final svc = makeService(relays);
      final l = await svc.publishListing(newListing());
      final sold = await svc.markSold(l);
      final json = relays.published.last;
      final tags = (json['tags'] as List).map((t) => List<String>.from(t));
      expect(json['kind'], 30402);
      expect(tags, anyElement(equals(['d', l.d])));
      expect(tags, anyElement(equals(['status', 'sold'])));
      expect(sold.status, ListingStatus.sold);
      expect(nostr.Event.fromJson(json).isSigned, isTrue);
    });

    test('deleteListing publishes kind 5 with a/k tags plus a sold '
        'replacement without description or images', () async {
      final relays = FakeRelayClient();
      final cache = MemoryCache();
      final svc = makeService(relays, cache: cache);
      final l = await svc.publishListing(newListing());
      expect(cache.data.length, 1);
      relays.published.clear();

      await svc.deleteListing(l);

      expect(relays.published.length, 2);
      final del = relays.published.first;
      expect(del['kind'], 5);
      final delTags = (del['tags'] as List).map((t) => List<String>.from(t));
      expect(
        delTags,
        anyElement(equals(['a', '30402:${pubOf(sellerKey)}:${l.d}'])),
      );
      expect(delTags, anyElement(equals(['k', '30402'])));
      expect(delTags, anyElement(equals(['e', l.eventId])));
      final delEv = nostr.Event.fromJson(del);
      expect(delEv.isValid && delEv.isSigned, isTrue);

      final replacement = relays.published.last;
      expect(replacement['kind'], 30402);
      expect(replacement['content'], '');
      final repTags = (replacement['tags'] as List).map(
        (t) => List<String>.from(t),
      );
      expect(repTags, anyElement(equals(['status', 'sold'])));
      expect(repTags.any((t) => t[0] == 'image'), isFalse);
      expect(cache.data, isEmpty);

      // And the listing no longer shows up when browsing.
      expect(await svc.fetchListings(), isEmpty);
    });

    test('buildDeletionTags shape', () {
      final l = MarketplaceListing(
        d: 'abc',
        pubkey: 'p' * 64,
        title: 'T',
        price: const ListingPrice(amount: 1, currency: 'SAT'),
      );
      expect(MarketplaceService.buildDeletionTags(l), [
        ['a', '30402:${'p' * 64}:abc'],
        ['k', '30402'],
      ]);
    });

    test("refuses to change someone else's listing", () async {
      final relays = FakeRelayClient(stored: [listingEvent(priv: otherKey)]);
      final svc = makeService(relays);
      final theirs = (await svc.fetchListings()).single;
      await expectLater(
        svc.markSold(theirs),
        throwsA(isA<MarketplaceException>()),
      );
      await expectLater(
        svc.deleteListing(theirs),
        throwsA(isA<MarketplaceException>()),
      );
      expect(relays.published, isEmpty);
    });
  });

  group('static helpers', () {
    test('dedupe breaks created_at ties by lowest event id', () {
      MarketplaceListing l(String id) => MarketplaceListing(
        d: 'x',
        pubkey: 'p' * 64,
        title: id,
        price: const ListingPrice(amount: 1, currency: 'SAT'),
        createdAt: DateTime.fromMillisecondsSinceEpoch(t0 * 1000),
        eventId: id,
      );
      final out = MarketplaceService.dedupe([l('bbb'), l('aaa'), l('ccc')]);
      expect(out.single.eventId, 'aaa');
    });
  });
}
