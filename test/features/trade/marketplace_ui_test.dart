import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sabi_wallet/features/trade/data/marketplace_prefs.dart';
import 'package:sabi_wallet/features/trade/data/marketplace_service.dart';
import 'package:sabi_wallet/features/trade/domain/marketplace_listing.dart';
import 'package:sabi_wallet/features/trade/presentation/providers/marketplace_providers.dart';
import 'package:sabi_wallet/features/trade/presentation/screens/create_edit_listing_screen.dart';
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
}) => signedEvent(
  priv: otherKey,
  kind: 30402,
  createdAt: createdAt,
  tags: [
    ['d', d],
    ['title', title],
    ['summary', ''],
    ['price', price, 'NGN'],
    ['location', 'Kaduna, Nigeria'],
    ['t', category],
    ['t', 'sabi'],
    ['status', 'active'],
  ],
);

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

/// Scrolls the horizontal category list until [label] is on screen, then taps.
Future<void> _tapChip(WidgetTester tester, String label, double delta) async {
  final chip = find.text(label);
  await tester.scrollUntilVisible(
    chip,
    delta,
    scrollable: find.descendant(
      of: find.byKey(const ValueKey('marketplace_categories')),
      matching: find.byType(Scrollable),
    ),
  );
  await tester.ensureVisible(chip);
  await _pumpFrames(tester, 3);
  await tester.tap(chip);
}

void main() {
  group('MarketplaceScreen', () {
    testWidgets('renders listing cards with Naira and sats prices', (
      tester,
    ) async {
      await _pumpApp(
        tester,
        home: const MarketplaceScreen(),
        service: _service([
          _listing('a', 'Samsung TV', 'electronics'),
          _listing('b', 'Jollof catering', 'food', createdAt: _t0 + 5),
        ]),
      );

      expect(find.byType(ListingCard), findsNWidgets(2));
      expect(find.text('Samsung TV'), findsOneWidget);
      expect(find.text('Jollof catering'), findsOneWidget);
      expect(find.text('₦25,000'), findsNWidgets(2));
      // 25,000 NGN at 150,000,000 NGN/BTC = 16,667 sats.
      expect(find.text('≈ 16,667 sats'), findsNWidgets(2));
      expect(find.text('Kaduna, Nigeria'), findsNWidgets(2));
      expect(find.text('Sell'), findsOneWidget);
      expect(find.text(kMarketplaceDisclaimer), findsNothing);
    });

    testWidgets('category chip filters the list', (tester) async {
      await _pumpApp(
        tester,
        home: const MarketplaceScreen(),
        service: _service([
          _listing('a', 'Samsung TV', 'electronics'),
          _listing('b', 'Jollof catering', 'food'),
        ]),
      );
      expect(find.byType(ListingCard), findsNWidgets(2));

      await _tapChip(tester, 'Food', 80);
      await _pumpFrames(tester);
      expect(find.text('Jollof catering'), findsOneWidget);
      expect(find.text('Samsung TV'), findsNothing);

      await _tapChip(tester, 'All', -80);
      await _pumpFrames(tester);
      expect(find.byType(ListingCard), findsNWidgets(2));
    });

    testWidgets('search filters after the debounce', (tester) async {
      await _pumpApp(
        tester,
        home: const MarketplaceScreen(),
        service: _service([
          _listing('a', 'Samsung TV', 'electronics'),
          _listing('b', 'Jollof catering', 'food'),
        ]),
      );
      await tester.enterText(find.byType(TextField).first, 'jollof');
      await _pumpFrames(tester);
      expect(find.text('Samsung TV'), findsNothing);
      expect(find.text('Jollof catering'), findsOneWidget);
    });

    testWidgets('blocked sellers are hidden', (tester) async {
      await _pumpApp(
        tester,
        home: const MarketplaceScreen(),
        service: _service([_listing('a', 'Samsung TV', 'electronics')]),
        prefs: MemoryMarketplacePrefs(
          accepted: true,
          blocked: {pubOf(otherKey)},
        ),
      );
      expect(find.byType(ListingCard), findsNothing);
      expect(find.text('No listings found'), findsOneWidget);
    });

    testWidgets('empty state when there are no listings', (tester) async {
      await _pumpApp(tester, home: const MarketplaceScreen());
      expect(find.byType(ListingCard), findsNothing);
      expect(find.text('No listings found'), findsOneWidget);
    });

    testWidgets('offline with nothing cached shows the offline notice', (
      tester,
    ) async {
      await _pumpApp(
        tester,
        home: const MarketplaceScreen(),
        service: MarketplaceService(
          relays: FakeRelayClient(offline: true),
          signer: KeySigner(sellerKey),
          cache: MemoryCache(),
          fetchProfile: (_) async => null,
        ),
      );
      expect(find.textContaining('You are offline'), findsOneWidget);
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
