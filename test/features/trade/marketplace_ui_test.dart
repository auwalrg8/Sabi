import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sabi_wallet/features/trade/data/marketplace_prefs.dart';
import 'package:sabi_wallet/features/trade/data/marketplace_service.dart';
import 'package:sabi_wallet/features/trade/data/saved_listings_store.dart';
import 'package:sabi_wallet/features/trade/domain/marketplace_listing.dart';
import 'package:sabi_wallet/features/trade/presentation/providers/marketplace_providers.dart';
import 'package:sabi_wallet/features/trade/presentation/screens/create_edit_listing_screen.dart';
import 'package:sabi_wallet/features/trade/presentation/screens/listing_detail_screen.dart';
import 'package:sabi_wallet/features/trade/presentation/screens/marketplace_screen.dart';
import 'package:sabi_wallet/features/trade/presentation/widgets/listing_card.dart';
import 'package:sabi_wallet/features/trade/presentation/widgets/marketplace_disclaimer.dart';
import 'package:sabi_wallet/features/wallet/presentation/providers/rate_provider.dart';
import 'package:sabi_wallet/services/nostr/models/models.dart';

import 'marketplace_test_helpers.dart';

const _t0 = 1700000000;

NostrEvent _listing(
  String d,
  String title,
  String category, {
  int createdAt = _t0,
  String price = '25000',
  String location = 'Kaduna, Nigeria',
  String? condition,
  List<String> extraTags = const [],
}) => signedEvent(
  priv: otherKey,
  kind: 30402,
  createdAt: createdAt,
  tags: [
    ['d', d],
    ['title', title],
    ['summary', ''],
    ['price', price, 'NGN'],
    ['location', location],
    ['t', category],
    for (final t in extraTags) ['t', t],
    ['t', 'sabi'],
    if (condition != null) ['condition', condition],
    ['status', 'active'],
  ],
);

MarketplaceListing _parsed(NostrEvent e) => MarketplaceListing.fromEvent(e)!;

MarketplaceService _service(List<NostrEvent> events) => MarketplaceService(
  relays: FakeRelayClient(stored: events),
  signer: KeySigner(sellerKey),
  cache: MemoryCache(),
  fetchProfile: (_) async => null,
  now: () => DateTime.fromMillisecondsSinceEpoch((_t0 + 1000) * 1000),
);

Future<void> _pumpFrames(WidgetTester tester, [int frames = 10]) async {
  for (var i = 0; i < frames; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

Future<void> _pumpApp(
  WidgetTester tester, {
  required Widget home,
  MarketplaceService? service,
  MarketplacePrefs? prefs,
  SavedListingsStore? saved,
  Size physicalSize = const Size(1080, 2340),
}) async {
  tester.view.physicalSize = physicalSize;
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        marketplaceServiceProvider.overrideWithValue(service ?? _service([])),
        marketplacePrefsProvider.overrideWithValue(
          prefs ?? MemoryMarketplacePrefs(accepted: true),
        ),
        savedListingsStoreProvider.overrideWithValue(
          saved ?? MemorySavedListingsStore(),
        ),
        marketplaceIdentityProvider.overrideWith(
          (ref) async => MarketplaceIdentity(
            pubkey: pubOf(sellerKey),
            canSign: true,
          ),
        ),
        btcToNgnRateProvider.overrideWith((ref) async => 150000000.0),
      ],
      child: ScreenUtilInit(
        designSize: const Size(390, 844),
        builder: (_, __) => MaterialApp(home: home),
      ),
    ),
  );
  await _pumpFrames(tester);
}

/// Tall viewport so the category grid and the listings below it are built.
const _tall = Size(1080, 6000);

Future<void> _pumpBrowse(
  WidgetTester tester, {
  List<NostrEvent> events = const [],
  MarketplaceService? service,
  MarketplacePrefs? prefs,
  SavedListingsStore? saved,
}) => _pumpApp(
  tester,
  home: const MarketplaceScreen(),
  service: service ?? _service(events),
  prefs: prefs,
  saved: saved,
  physicalSize: _tall,
);

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await _pumpFrames(tester, 2);
  await tester.tap(finder);
  await _pumpFrames(tester);
}

void main() {
  group('MarketplaceScreen', () {
    testWidgets('grid cards show Naira and sats prices, location, condition', (
      tester,
    ) async {
      await _pumpBrowse(
        tester,
        events: [
          _listing('a', 'Samsung TV', 'electronics', condition: 'used'),
          _listing('b', 'Jollof catering', 'food', createdAt: _t0 + 5),
        ],
      );

      expect(find.byType(ListingGridCard), findsNWidgets(2));
      expect(find.text('Samsung TV'), findsOneWidget);
      expect(find.text('Jollof catering'), findsOneWidget);
      expect(find.text('₦25,000'), findsNWidgets(2));
      // 25,000 NGN at 150,000,000 NGN/BTC = 16,667 sats.
      expect(find.text('≈ 16,667 sats'), findsNWidgets(2));
      expect(find.text('Kaduna, Nigeria'), findsNWidgets(2));
      expect(find.textContaining('Used · '), findsOneWidget);
      expect(find.text('What are you looking for?'), findsOneWidget);
      expect(find.text('Latest'), findsWidgets);
      expect(find.byKey(const ValueKey('subnav_sell')), findsOneWidget);
      expect(find.text(kMarketplaceDisclaimer), findsNothing);
    });

    testWidgets('category grid has every category and a Latest tile', (
      tester,
    ) async {
      await _pumpBrowse(tester);
      expect(
        find.byKey(const ValueKey('category_tile_latest')),
        findsOneWidget,
      );
      for (final c in MarketplaceCategory.all) {
        expect(
          find.byKey(ValueKey('category_tile_$c')),
          findsOneWidget,
          reason: c,
        );
      }
      expect(find.text('Phones & Tablets'), findsOneWidget);
      expect(find.text('Seeking Work'), findsOneWidget);
    });

    testWidgets('tapping a category tile filters, chip clears it', (
      tester,
    ) async {
      await _pumpBrowse(
        tester,
        events: [
          _listing('a', 'Samsung TV', 'electronics'),
          _listing('b', 'Jollof catering', 'food'),
          // Foreign client alias for Food & Farming.
          _listing('c', 'Fresh yams', 'farming'),
          // Unknown tag: only under Latest.
          _listing('d', 'Mystery box', 'crypto-stuff'),
        ],
      );
      expect(find.byType(ListingGridCard), findsNWidgets(4));

      await _tap(tester, find.byKey(const ValueKey('category_tile_food')));
      expect(find.text('Jollof catering'), findsOneWidget);
      expect(find.text('Fresh yams'), findsOneWidget);
      expect(find.text('Samsung TV'), findsNothing);
      expect(find.text('Mystery box'), findsNothing);
      // The grid is replaced by the selected-category chip.
      expect(find.byKey(const ValueKey('marketplace_categories')), findsNothing);
      final chip = find.byKey(const ValueKey('selected_category_chip'));
      expect(
        find.descendant(of: chip, matching: find.text('Food & Farming')),
        findsOneWidget,
      );

      await _tap(tester, chip);
      expect(find.byKey(const ValueKey('selected_category_chip')), findsNothing);
      expect(find.byType(ListingGridCard), findsNWidgets(4));

      await _tap(
        tester,
        find.byKey(const ValueKey('category_tile_latest')),
      );
      expect(find.text('Mystery box'), findsOneWidget);
    });

    testWidgets('category with no listings shows the filtered empty state', (
      tester,
    ) async {
      await _pumpBrowse(
        tester,
        events: [_listing('a', 'Samsung TV', 'electronics')],
      );
      await _tap(tester, find.byKey(const ValueKey('category_tile_pets')));
      expect(find.byType(ListingGridCard), findsNothing);
      expect(find.text('No listings found'), findsOneWidget);
    });

    testWidgets('grid / list toggle switches layout and is persisted', (
      tester,
    ) async {
      final prefs = MemoryMarketplacePrefs(accepted: true);
      await _pumpBrowse(
        tester,
        prefs: prefs,
        events: [_listing('a', 'Samsung TV', 'electronics')],
      );
      expect(find.byType(ListingGridCard), findsOneWidget);
      expect(find.byType(ListingCard), findsNothing);

      await _tap(tester, find.byKey(const ValueKey('view_list')));
      expect(find.byType(ListingGridCard), findsNothing);
      expect(find.byType(ListingCard), findsOneWidget);
      expect(prefs.grid, isFalse);

      await _tap(tester, find.byKey(const ValueKey('view_grid')));
      expect(find.byType(ListingGridCard), findsOneWidget);
      expect(prefs.grid, isTrue);
    });

    testWidgets('saved list layout is restored on open', (tester) async {
      await _pumpBrowse(
        tester,
        prefs: MemoryMarketplacePrefs(accepted: true, grid: false),
        events: [_listing('a', 'Samsung TV', 'electronics')],
      );
      expect(find.byType(ListingCard), findsOneWidget);
      expect(find.byType(ListingGridCard), findsNothing);
    });

    testWidgets('location chip filters by free-text location', (tester) async {
      await _pumpBrowse(
        tester,
        events: [
          _listing('a', 'Samsung TV', 'electronics'),
          _listing('b', 'Lagos bike', 'vehicles', location: 'Ikeja, Lagos'),
        ],
      );
      await _tap(tester, find.byKey(const ValueKey('location_chip')));
      await tester.enterText(
        find.descendant(
          of: find.byKey(const ValueKey('location_input')),
          matching: find.byType(TextField),
        ),
        'lagos',
      );
      await _tap(tester, find.byKey(const ValueKey('location_apply')));
      expect(find.text('Lagos bike'), findsOneWidget);
      expect(find.text('Samsung TV'), findsNothing);
      expect(find.text('lagos'), findsOneWidget); // chip label
    });

    testWidgets('search filters after the debounce', (tester) async {
      await _pumpBrowse(
        tester,
        events: [
          _listing('a', 'Samsung TV', 'electronics'),
          _listing('b', 'Jollof catering', 'food'),
        ],
      );
      await tester.enterText(find.byType(TextField).first, 'jollof');
      await _pumpFrames(tester);
      expect(find.text('Samsung TV'), findsNothing);
      expect(find.text('Jollof catering'), findsOneWidget);
    });

    testWidgets('blocked sellers are hidden', (tester) async {
      await _pumpBrowse(
        tester,
        events: [_listing('a', 'Samsung TV', 'electronics')],
        prefs: MemoryMarketplacePrefs(
          accepted: true,
          blocked: {pubOf(otherKey)},
        ),
      );
      expect(find.byType(ListingGridCard), findsNothing);
      expect(find.text('No listings yet'), findsOneWidget);
    });

    testWidgets('empty state when there are no listings', (tester) async {
      await _pumpBrowse(tester);
      expect(find.byType(ListingGridCard), findsNothing);
      expect(find.text('No listings yet'), findsOneWidget);
      expect(find.text('Be the first to sell.'), findsOneWidget);
    });

    testWidgets('offline with nothing cached shows the offline notice', (
      tester,
    ) async {
      await _pumpBrowse(
        tester,
        service: MarketplaceService(
          relays: FakeRelayClient(offline: true),
          signer: KeySigner(sellerKey),
          cache: MemoryCache(),
          fetchProfile: (_) async => null,
        ),
      );
      expect(find.textContaining('You are offline'), findsOneWidget);
    });

    testWidgets('heart saves a listing; Saved tab lists it and removes it', (
      tester,
    ) async {
      final store = MemorySavedListingsStore();
      final tv = _listing('a', 'Samsung TV', 'electronics');
      final key = _parsed(tv).dedupeKey;
      await _pumpBrowse(tester, events: [tv], saved: store);

      // Saved is empty at first.
      await _tap(tester, find.byKey(const ValueKey('subnav_saved')));
      expect(find.text('No saved listings yet'), findsOneWidget);

      await _tap(tester, find.byKey(const ValueKey('subnav_browse')));
      await _tap(tester, find.byKey(ValueKey('save_$key')));
      expect(store.keys, [key]);

      await _tap(tester, find.byKey(const ValueKey('subnav_saved')));
      expect(find.byKey(ValueKey('saved_$key')), findsOneWidget);
      expect(find.text('Samsung TV'), findsOneWidget);

      await _tap(tester, find.byKey(ValueKey('save_$key')));
      expect(store.keys, isEmpty);
      expect(find.text('No saved listings yet'), findsOneWidget);
    });

    testWidgets('a saved listing that cannot be found is shown honestly', (
      tester,
    ) async {
      final store = MemorySavedListingsStore(['${pubOf(otherKey)}:gone']);
      await _pumpBrowse(tester, saved: store);
      await _tap(tester, find.byKey(const ValueKey('subnav_saved')));
      expect(find.textContaining('no longer available'), findsOneWidget);
      await _tap(tester, find.text('Remove'));
      expect(store.keys, isEmpty);
      expect(find.text('No saved listings yet'), findsOneWidget);
    });

    testWidgets('disclaimer shows on first open and is remembered', (
      tester,
    ) async {
      final prefs = MemoryMarketplacePrefs();
      await _pumpApp(tester, home: const MarketplaceScreen(), prefs: prefs);

      expect(find.text(kMarketplaceDisclaimer), findsOneWidget);
      expect(prefs.accepted, isFalse);

      await tester.tap(find.text('I understand'));
      await _pumpFrames(tester);
      expect(find.text(kMarketplaceDisclaimer), findsNothing);
      expect(prefs.accepted, isTrue);
    });

    test('disclaimer copy makes no protection claims', () {
      final text =
          '$kMarketplaceDisclaimer $kMarketplaceShortWarning'.toLowerCase();
      for (final banned in ['escrow', 'guarantee', 'buyer protection']) {
        expect(text.contains(banned), isFalse, reason: banned);
      }
      expect(text, contains('cannot reverse or refund'));
    });
  });

  group('ListingDetailScreen', () {
    final event = _listing(
      'a',
      'Samsung TV',
      'property',
      condition: 'used',
      extraTags: ['abuja'],
    );

    testWidgets('shows real attribute chips only, no call buttons', (
      tester,
    ) async {
      await _pumpApp(
        tester,
        physicalSize: _tall,
        home: ListingDetailScreen(listing: _parsed(event)),
      );
      expect(find.text('Used'), findsOneWidget);
      expect(find.text('Property'), findsOneWidget); // alias resolved
      expect(find.text('Active'), findsOneWidget);
      expect(find.text('#abuja'), findsOneWidget);
      expect(find.text('₦25,000'), findsOneWidget);
      expect(find.text('≈ 16,667 sats'), findsOneWidget);
      expect(find.text('Chat with the seller'), findsOneWidget);
      expect(find.textContaining('Call'), findsNothing);
      expect(find.text('Pay / Zap seller'), findsOneWidget);
      expect(find.text('Report'), findsOneWidget);
      expect(find.text('Block seller'), findsOneWidget);
    });

    testWidgets('quick reply chip prefills the message, Start chat uses it', (
      tester,
    ) async {
      await _pumpApp(
        tester,
        physicalSize: _tall,
        home: ListingDetailScreen(listing: _parsed(event)),
      );
      final field = find.descendant(
        of: find.byKey(const ValueKey('chat_message')),
        matching: find.byType(TextField),
      );
      expect(tester.widget<TextField>(field).controller!.text, isEmpty);

      await _tap(tester, find.byKey(const ValueKey('quick_reply_Last price?')));
      expect(
        tester.widget<TextField>(field).controller!.text,
        'Hi! What is your last price?',
      );

      await _tap(
        tester,
        find.byKey(const ValueKey('quick_reply_Is this available?')),
      );
      expect(
        tester.widget<TextField>(field).controller!.text,
        'Hi! Is this still available?',
      );

      await _tap(tester, find.byKey(const ValueKey('start_chat')));
      final sheetText =
          tester
              .widget<SelectableText>(
                find.byKey(const ValueKey('contact_message')),
              )
              .data!;
      expect(sheetText, startsWith('Hi! Is this still available?'));
      expect(sheetText, contains('nostr:naddr1'));
    });

    testWidgets('owner sees edit actions instead of the chat box', (
      tester,
    ) async {
      final own = signedEvent(
        priv: sellerKey,
        kind: 30402,
        createdAt: _t0,
        tags: [
          ['d', 'mine'],
          ['title', 'My generator'],
          ['price', '100000', 'NGN'],
          ['t', 'equipment'],
          ['status', 'active'],
        ],
      );
      await _pumpApp(
        tester,
        physicalSize: _tall,
        home: ListingDetailScreen(listing: _parsed(own)),
      );
      expect(find.text('Chat with the seller'), findsNothing);
      expect(find.text('Edit'), findsOneWidget);
      expect(find.text('Mark sold'), findsOneWidget);
      expect(find.text('Delete listing'), findsOneWidget);
    });

    testWidgets('heart on the detail page saves the listing', (tester) async {
      final store = MemorySavedListingsStore();
      final listing = _parsed(event);
      await _pumpApp(
        tester,
        physicalSize: _tall,
        saved: store,
        home: ListingDetailScreen(listing: listing),
      );
      await _tap(tester, find.byKey(ValueKey('save_${listing.dedupeKey}')));
      expect(store.keys, [listing.dedupeKey]);
    });
  });

  group('CreateEditListingScreen', () {
    testWidgets('shows validation errors and does not publish', (
      tester,
    ) async {
      final relays = FakeRelayClient();
      // Tall viewport so the whole (lazy) form is built at once.
      await _pumpApp(
        tester,
        physicalSize: const Size(1080, 7000),
        home: const CreateEditListingScreen(),
        service: MarketplaceService(
          relays: relays,
          signer: KeySigner(sellerKey),
          cache: MemoryCache(),
          fetchProfile: (_) async => null,
        ),
      );

      final publish = find.byKey(const ValueKey('listing_publish'));
      await tester.ensureVisible(publish);
      await tester.tap(publish);
      await _pumpFrames(tester);

      expect(find.text('Enter a title'), findsOneWidget);
      expect(find.text('Enter a price'), findsOneWidget);
      expect(find.text('Pick a category'), findsOneWidget);
      expect(find.text('Enter a town or area'), findsOneWidget);
      expect(relays.published, isEmpty);

      // Errors clear as fields are fixed.
      await tester.enterText(
        find.descendant(
          of: find.byKey(const ValueKey('listing_title')),
          matching: find.byType(TextField),
        ),
        'Generator 2.5kVA',
      );
      await tester.pump();
      expect(find.text('Enter a title'), findsNothing);
    });

    testWidgets('condition is published as a tag', (tester) async {
      final relays = FakeRelayClient();
      await _pumpApp(
        tester,
        physicalSize: const Size(1080, 7000),
        home: const CreateEditListingScreen(),
        service: MarketplaceService(
          relays: relays,
          signer: KeySigner(sellerKey),
          cache: MemoryCache(),
          fetchProfile: (_) async => null,
        ),
      );
      Finder field(String key) => find.descendant(
        of: find.byKey(ValueKey(key)),
        matching: find.byType(TextField),
      );
      await tester.enterText(field('listing_title'), 'Generator 2.5kVA');
      await tester.enterText(field('listing_price'), '250000');
      await tester.enterText(field('listing_location'), 'Kaduna');
      await _tap(tester, find.byKey(const ValueKey('listing_category')));
      await _tap(
        tester,
        find.byKey(const ValueKey('category_option_equipment')),
      );
      expect(find.text('Commercial Equipment'), findsOneWidget);
      await _tap(tester, find.byKey(const ValueKey('condition_Used')));
      await _tap(tester, find.byKey(const ValueKey('listing_publish')));

      expect(relays.published, hasLength(1));
      final tags = (relays.published.single['tags'] as List)
          .map((t) => (t as List).cast<String>())
          .toList();
      expect(tags, contains(equals(['condition', 'used'])));
      expect(tags, contains(equals(['t', 'equipment'])));
    });

    test('validateListingForm rules', () {
      ListingFormErrors v({
        String title = 'Generator',
        String price = '250,000',
        bool sats = false,
        String? category = 'electronics',
        String location = 'Abuja',
      }) => validateListingForm(
        title: title,
        description: '',
        price: price,
        priceInSats: sats,
        category: category,
        location: location,
      );

      expect(v().isValid, isTrue);
      expect(v(title: ' ').title, 'Enter a title');
      expect(v(price: '0').price, 'Enter a price above zero');
      expect(v(price: 'abc').price, 'Enter a price above zero');
      expect(v(price: '10.5', sats: true).price, 'Sats must be a whole number');
      expect(v(price: '10.5').price, isNull);
      expect(v(category: 'weapons').category, 'Pick a category');
      expect(v(location: '').location, 'Enter a town or area');
      expect(parsePriceInput('1,500'), 1500);
    });
  });

  test('MarketplaceListing used by the form keeps the d tag on edit', () {
    const existing = MarketplaceListing(
      d: 'abc',
      pubkey: 'x',
      title: 'Old',
      price: ListingPrice(amount: 1, currency: 'NGN'),
    );
    expect(existing.copyWith(title: 'New').d, 'abc');
  });
}
