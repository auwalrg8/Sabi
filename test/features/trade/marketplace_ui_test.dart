import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sabi_wallet/core/widgets/sabi/sabi.dart';
import 'package:sabi_wallet/core/widgets/sabi/sabi_settings.dart';
import 'package:sabi_wallet/features/profile/presentation/screens/settings_screen.dart';
import 'package:sabi_wallet/features/trade/data/marketplace_prefs.dart';
import 'package:sabi_wallet/features/trade/data/marketplace_service.dart';
import 'package:sabi_wallet/features/trade/data/saved_listings_store.dart';
import 'package:sabi_wallet/features/trade/domain/chat_message.dart';
import 'package:sabi_wallet/features/trade/domain/marketplace_listing.dart';
import 'package:sabi_wallet/features/trade/presentation/providers/chat_providers.dart';
import 'package:sabi_wallet/features/trade/presentation/providers/contact_providers.dart';
import 'package:sabi_wallet/features/trade/presentation/providers/marketplace_providers.dart';
import 'package:sabi_wallet/features/trade/presentation/screens/chat_thread_screen.dart';
import 'package:sabi_wallet/features/trade/presentation/screens/create_edit_listing_screen.dart';
import 'package:sabi_wallet/features/trade/presentation/screens/listing_detail_screen.dart';
import 'package:sabi_wallet/features/trade/presentation/screens/marketplace_screen.dart';
import 'package:sabi_wallet/features/trade/presentation/widgets/contact_seller_sheet.dart';
import 'package:sabi_wallet/features/trade/presentation/widgets/listing_card.dart';
import 'package:sabi_wallet/features/trade/presentation/widgets/marketplace_disclaimer.dart';
import 'package:sabi_wallet/features/wallet/presentation/providers/rate_provider.dart';
import 'package:sabi_wallet/l10n/app_localizations.dart';
import 'package:sabi_wallet/services/nostr/models/models.dart';

import 'package:sabi_wallet/features/trade/data/chat_settings.dart';

import 'fake_dm_service.dart';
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
  String? phone,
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
    if (phone != null) ['phone', phone],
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
  FakeDmService? dm,
  ExternalLauncher? launcher,
  ChatSettingsStore? chatSettings,
  FakeChatScheduler? scheduler,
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
          (ref) async =>
              MarketplaceIdentity(pubkey: pubOf(sellerKey), canSign: true),
        ),
        btcToNgnRateProvider.overrideWith((ref) async => 150000000.0),
        dmServiceProvider.overrideWithValue(
          dm ?? FakeDmService(myPubkey: pubOf(sellerKey)),
        ),
        chatSettingsStoreProvider.overrideWithValue(
          chatSettings ?? MemoryChatSettingsStore(),
        ),
        chatBackgroundSchedulerProvider.overrideWithValue(
          scheduler ?? FakeChatScheduler(),
        ),
        externalLauncherProvider.overrideWithValue(
          launcher ?? (_) async => false,
        ),
      ],
      child: ScreenUtilInit(
        designSize: const Size(390, 844),
        builder:
            (_, __) => MaterialApp(
              // Settings (opened from the Messages gear) is localized.
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: home,
            ),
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
  FakeDmService? dm,
  ChatSettingsStore? chatSettings,
  FakeChatScheduler? scheduler,
}) => _pumpApp(
  tester,
  home: const MarketplaceScreen(),
  service: service ?? _service(events),
  prefs: prefs,
  saved: saved,
  dm: dm,
  chatSettings: chatSettings,
  scheduler: scheduler,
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
      expect(
        find.byKey(const ValueKey('marketplace_categories')),
        findsNothing,
      );
      final chip = find.byKey(const ValueKey('selected_category_chip'));
      expect(
        find.descendant(of: chip, matching: find.text('Food & Farming')),
        findsOneWidget,
      );

      await _tap(tester, chip);
      expect(
        find.byKey(const ValueKey('selected_category_chip')),
        findsNothing,
      );
      expect(find.byType(ListingGridCard), findsNWidgets(4));

      await _tap(tester, find.byKey(const ValueKey('category_tile_latest')));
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

    testWidgets('Messages tab lists conversations with an unread dot', (
      tester,
    ) async {
      final peer = pubOf(otherKey);
      final dm = FakeDmService(
        myPubkey: pubOf(sellerKey),
        messages: [
          ChatMessage(
            id: 'r1',
            peer: peer,
            sender: peer,
            content: 'Yes, still available',
            createdAt: _t0,
            outgoing: false,
            status: ChatStatus.received,
            listingAddress: '30402:$peer:spark',
            listingTitle: 'Tecno Spark 10',
          ),
        ],
      );
      await _pumpBrowse(tester, dm: dm);
      expect(find.byKey(const ValueKey('subnav_messages')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('messages_unread_badge')),
        findsOneWidget,
      );

      await _tap(tester, find.byKey(const ValueKey('subnav_messages')));
      expect(dm.syncs, 1); // fetched on open
      expect(find.byKey(ValueKey('conversation_$peer')), findsOneWidget);
      expect(find.text('Yes, still available'), findsOneWidget);
      expect(find.text('Tecno Spark 10'), findsOneWidget);
      expect(find.byKey(const ValueKey('unread_dot')), findsOneWidget);

      await _tap(tester, find.byKey(ValueKey('conversation_$peer')));
      expect(find.byType(ChatThreadScreen), findsOneWidget);
      expect(dm.read[peer], 1); // local sequence number of r1
      Navigator.of(tester.element(find.byType(ChatThreadScreen))).pop();
      await _pumpFrames(tester);
      expect(find.byKey(const ValueKey('unread_dot')), findsNothing);
      expect(find.byKey(const ValueKey('messages_unread_badge')), findsNothing);
    });

    testWidgets('Messages tab empty state', (tester) async {
      await _pumpBrowse(tester);
      await _tap(tester, find.byKey(const ValueKey('subnav_messages')));
      expect(find.text('No messages yet'), findsOneWidget);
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

    testWidgets('quick reply chip prefills the message; Share / copy keeps '
        'the old contact sheet', (tester) async {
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

      await _tap(tester, find.byKey(const ValueKey('share_copy')));
      final sheetText =
          tester
              .widget<SelectableText>(
                find.byKey(const ValueKey('contact_message')),
              )
              .data!;
      expect(sheetText, startsWith('Hi! Is this still available?'));
      expect(sheetText, contains('nostr:naddr1'));
    });

    testWidgets('Start chat sends a NIP-17 DM to the seller and opens the '
        'thread', (tester) async {
      final dm = FakeDmService(myPubkey: pubOf(sellerKey));
      final listing = _parsed(event);
      await _pumpApp(
        tester,
        physicalSize: _tall,
        dm: dm,
        home: ListingDetailScreen(listing: listing),
      );

      await _tap(tester, find.byKey(const ValueKey('quick_reply_Last price?')));
      await _tap(tester, find.byKey(const ValueKey('start_chat')));

      expect(dm.prepared, hasLength(1));
      final sent = dm.prepared.single;
      expect(sent.peer, listing.pubkey);
      expect(sent.text, startsWith('Hi! What is your last price?'));
      expect(sent.text, contains('nostr:naddr1'));
      expect(sent.listing!.address, listing.activeAddress);
      expect(sent.listing!.title, listing.title);
      expect(dm.delivered, ['msg1']);

      // Thread is open with the message, its status and the listing card.
      expect(find.byType(ChatThreadScreen), findsOneWidget);
      expect(find.byKey(const ValueKey('chat_listing_card')), findsOneWidget);
      expect(find.byKey(const ValueKey('bubble_msg1')), findsOneWidget);
      expect(find.byKey(const ValueKey('status_sent')), findsOneWidget);

      // Replies from the thread go to the same seller.
      await tester.enterText(
        find.descendant(
          of: find.byKey(const ValueKey('chat_compose')),
          matching: find.byType(TextField),
        ),
        'Can you do 20k?',
      );
      await _tap(tester, find.byKey(const ValueKey('chat_send')));
      expect(dm.prepared, hasLength(2));
      expect(dm.prepared.last.peer, listing.pubkey);
      expect(dm.prepared.last.text, 'Can you do 20k?');
      expect(find.byKey(const ValueKey('status_sent')), findsNWidgets(2));
    });

    testWidgets('a failed message can be retried', (tester) async {
      final dm = FakeDmService(myPubkey: pubOf(sellerKey), failDeliveries: 1);
      await _pumpApp(
        tester,
        physicalSize: _tall,
        dm: dm,
        home: ListingDetailScreen(listing: _parsed(event)),
      );
      await _tap(tester, find.byKey(const ValueKey('start_chat')));
      // Empty field: the default question is sent.
      expect(dm.prepared.single.text, startsWith('Hi! I saw your listing'));
      expect(find.text('Not sent · Tap to retry'), findsOneWidget);

      await _tap(tester, find.byKey(const ValueKey('retry_msg1')));
      expect(dm.delivered, ['msg1', 'msg1']);
      expect(find.text('Not sent · Tap to retry'), findsNothing);
      expect(find.byKey(const ValueKey('status_sent')), findsOneWidget);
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

    testWidgets('WhatsApp seller / Call shown only with a phone tag', (
      tester,
    ) async {
      final launched = <Uri>[];
      final withPhone = _parsed(
        _listing('p', 'Tecno Spark 10', 'phones', phone: '0803 123 4567'),
      );
      await _pumpApp(
        tester,
        physicalSize: _tall,
        launcher: (uri) async {
          launched.add(uri);
          return true;
        },
        home: ListingDetailScreen(listing: withPhone),
      );
      expect(withPhone.phone, '+2348031234567');
      expect(find.text('WhatsApp seller'), findsOneWidget);
      expect(find.text('Call'), findsOneWidget);
      // Next to the chat box, which is still there.
      expect(find.text('Chat with the seller'), findsOneWidget);

      await _tap(tester, find.byKey(const ValueKey('phone_whatsapp')));
      final wa = launched.single;
      expect(wa.host, 'wa.me');
      expect(wa.path, '/2348031234567');
      final ref = listingReference(withPhone);
      expect(ref, startsWith('nostr:naddr1'));
      expect(
        wa.queryParameters['text'],
        'Hi, I\'m interested in your listing "Tecno Spark 10" on Sabi '
        'Wallet: $ref',
      );

      await _tap(tester, find.byKey(const ValueKey('phone_call')));
      expect(launched.last.toString(), 'tel:+2348031234567');
    });

    testWidgets('Share / copy sheet opens the nostr: link in another app', (
      tester,
    ) async {
      final launched = <Uri>[];
      final listing = _parsed(event);
      await _pumpApp(
        tester,
        physicalSize: _tall,
        launcher: (uri) async {
          launched.add(uri);
          return true;
        },
        home: ListingDetailScreen(listing: listing),
      );
      await _tap(tester, find.byKey(const ValueKey('share_copy')));
      await _tap(tester, find.byKey(const ValueKey('open_nostr_app')));
      expect(launched.single.toString(), listingReference(listing));
      expect(launched.single.scheme, 'nostr');
    });

    testWidgets('no WhatsApp / Call for an invalid phone tag', (tester) async {
      await _pumpApp(
        tester,
        physicalSize: _tall,
        home: ListingDetailScreen(
          listing: _parsed(_listing('p', 'Fridge', 'home', phone: 'call me')),
        ),
      );
      expect(find.byKey(const ValueKey('phone_whatsapp')), findsNothing);
      expect(find.byKey(const ValueKey('phone_call')), findsNothing);
      expect(find.text('Chat with the seller'), findsOneWidget);
    });

    testWidgets('a failed launch shows a snackbar', (tester) async {
      await _pumpApp(
        tester,
        physicalSize: _tall,
        launcher: (_) async => false,
        home: ListingDetailScreen(
          listing: _parsed(
            _listing('p', 'Fridge', 'home', phone: '+2348031234567'),
          ),
        ),
      );
      await _tap(tester, find.byKey(const ValueKey('phone_whatsapp')));
      expect(
        find.text('Could not open WhatsApp. Is it installed?'),
        findsOneWidget,
      );
    });
  });

  group('ChatThreadScreen phone sharing', () {
    final peer = pubOf(otherKey);

    testWidgets('Share my phone number sends the saved number after '
        'confirmation', (tester) async {
      final dm = FakeDmService(myPubkey: pubOf(sellerKey));
      await _pumpApp(
        tester,
        dm: dm,
        prefs: MemoryMarketplacePrefs(accepted: true, phone: '+2348031234567'),
        home: ChatThreadScreen(peer: peer),
      );
      await _tap(tester, find.byKey(const ValueKey('share_phone')));
      expect(find.textContaining('will see this'), findsOneWidget);
      expect(find.textContaining('+234 803 123 4567'), findsOneWidget);
      expect(dm.prepared, isEmpty, reason: 'nothing sent before confirming');

      await _tap(tester, find.byKey(const ValueKey('share_phone_confirm')));
      expect(dm.prepared, hasLength(1));
      expect(dm.prepared.single.peer, peer);
      expect(dm.prepared.single.text, 'My phone / WhatsApp: +2348031234567');
      expect(dm.delivered, ['msg1']);
      // Own messages get no WhatsApp / Call chips.
      expect(find.byKey(const ValueKey('chat_phone_whatsapp')), findsNothing);
    });

    testWidgets('cancelling the confirmation sends nothing', (tester) async {
      final dm = FakeDmService(myPubkey: pubOf(sellerKey));
      await _pumpApp(
        tester,
        dm: dm,
        prefs: MemoryMarketplacePrefs(accepted: true, phone: '+2348031234567'),
        home: ChatThreadScreen(peer: peer),
      );
      await _tap(tester, find.byKey(const ValueKey('share_phone')));
      await _tap(tester, find.text('Cancel'));
      expect(dm.prepared, isEmpty);
    });

    testWidgets('without a saved number it asks for one and remembers it', (
      tester,
    ) async {
      final dm = FakeDmService(myPubkey: pubOf(sellerKey));
      final prefs = MemoryMarketplacePrefs(accepted: true);
      await _pumpApp(
        tester,
        dm: dm,
        prefs: prefs,
        home: ChatThreadScreen(peer: peer),
      );
      await _tap(tester, find.byKey(const ValueKey('share_phone')));
      final field = find.descendant(
        of: find.byKey(const ValueKey('phone_prompt_field')),
        matching: find.byType(TextField),
      );
      await tester.enterText(field, '12345');
      await _tap(tester, find.byKey(const ValueKey('phone_prompt_ok')));
      expect(find.textContaining('Enter a valid number'), findsOneWidget);

      await tester.enterText(field, '0803-123-4567');
      await _tap(tester, find.byKey(const ValueKey('phone_prompt_ok')));
      expect(prefs.phone, '+2348031234567');
      await _tap(tester, find.byKey(const ValueKey('share_phone_confirm')));
      expect(dm.prepared.single.text, 'My phone / WhatsApp: +2348031234567');
    });

    testWidgets('a received number shows WhatsApp / Call chips', (
      tester,
    ) async {
      final launched = <Uri>[];
      final dm = FakeDmService(
        myPubkey: pubOf(sellerKey),
        messages: [
          ChatMessage(
            id: 'in1',
            peer: peer,
            sender: peer,
            content: 'My phone / WhatsApp: +447700900123',
            createdAt: _t0,
            outgoing: false,
            status: ChatStatus.received,
          ),
          ChatMessage(
            id: 'in2',
            peer: peer,
            sender: peer,
            content: 'Call me on 0803 123 4567',
            createdAt: _t0 + 1,
            outgoing: false,
            status: ChatStatus.received,
          ),
        ],
      );
      await _pumpApp(
        tester,
        dm: dm,
        launcher: (uri) async {
          launched.add(uri);
          return true;
        },
        home: ChatThreadScreen(peer: peer),
      );
      // Only the recognised "My phone / WhatsApp:" message gets chips.
      expect(find.byKey(const ValueKey('chat_phone_whatsapp')), findsOneWidget);
      expect(find.byKey(const ValueKey('chat_phone_call')), findsOneWidget);
      await _tap(tester, find.byKey(const ValueKey('chat_phone_whatsapp')));
      expect(launched.single.toString(), 'https://wa.me/447700900123');
      await _tap(tester, find.byKey(const ValueKey('chat_phone_call')));
      expect(launched.last.toString(), 'tel:+447700900123');
    });
  });

  group('CreateEditListingScreen', () {
    testWidgets('shows validation errors and does not publish', (tester) async {
      final relays = FakeRelayClient();
      // Tall viewport so the whole (lazy) form is built at once.
      await _pumpApp(
        tester,
        physicalSize: const Size(1080, 9000),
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
        physicalSize: const Size(1080, 9000),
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
      final tags =
          (relays.published.single['tags'] as List)
              .map((t) => (t as List).cast<String>())
              .toList();
      expect(tags, contains(equals(['condition', 'used'])));
      expect(tags, contains(equals(['t', 'equipment'])));
    });

    Future<FakeRelayClient> pumpForm(
      WidgetTester tester, {
      MarketplacePrefs? prefs,
      MarketplaceListing? existing,
    }) async {
      final relays = FakeRelayClient();
      await _pumpApp(
        tester,
        physicalSize: const Size(1080, 9000),
        prefs: prefs,
        home: CreateEditListingScreen(existing: existing),
        service: MarketplaceService(
          relays: relays,
          signer: KeySigner(sellerKey),
          cache: MemoryCache(),
          fetchProfile: (_) async => null,
        ),
      );
      return relays;
    }

    Finder formField(String key) => find.descendant(
      of: find.byKey(ValueKey(key)),
      matching: find.byType(TextField),
    );

    Future<void> fillRequired(WidgetTester tester) async {
      await tester.enterText(formField('listing_title'), 'Generator 2.5kVA');
      await tester.enterText(formField('listing_price'), '250000');
      await tester.enterText(formField('listing_location'), 'Kaduna');
      await _tap(tester, find.byKey(const ValueKey('listing_category')));
      await _tap(
        tester,
        find.byKey(const ValueKey('category_option_equipment')),
      );
    }

    List<List<String>> publishedTags(FakeRelayClient relays) =>
        (relays.published.single['tags'] as List)
            .map((t) => (t as List).cast<String>())
            .toList();

    testWidgets('phone: prefilled from the saved number, not published '
        'unless opted in', (tester) async {
      final relays = await pumpForm(
        tester,
        prefs: MemoryMarketplacePrefs(accepted: true, phone: '+2348031234567'),
      );
      expect(find.text('+234 803 123 4567'), findsOneWidget);
      expect(find.textContaining(kPhonePublicWarning), findsOneWidget);
      final toggle = tester.widget<SwitchListTile>(
        find.byKey(const ValueKey('listing_show_phone')),
      );
      expect(toggle.value, isFalse, reason: 'off by default');

      await fillRequired(tester);
      await _tap(tester, find.byKey(const ValueKey('listing_publish')));
      expect(publishedTags(relays).where((t) => t[0] == 'phone'), isEmpty);
    });

    testWidgets('opted in: publishes the phone tag and can save it as '
        'default', (tester) async {
      final prefs = MemoryMarketplacePrefs(accepted: true);
      final relays = await pumpForm(tester, prefs: prefs);
      await fillRequired(tester);
      await tester.enterText(formField('listing_phone'), '0803-123-4567');
      await tester.pump();
      await _tap(tester, find.byKey(const ValueKey('listing_show_phone')));
      await _tap(tester, find.byKey(const ValueKey('listing_remember_phone')));
      await _tap(tester, find.byKey(const ValueKey('listing_publish')));

      expect(
        publishedTags(relays),
        contains(equals(['phone', '+2348031234567'])),
      );
      expect(prefs.phone, '+2348031234567');
    });

    testWidgets('opted in with an invalid number shows an error', (
      tester,
    ) async {
      final relays = await pumpForm(tester);
      await fillRequired(tester);
      await tester.enterText(formField('listing_phone'), '0803 12');
      await _tap(tester, find.byKey(const ValueKey('listing_show_phone')));
      await _tap(tester, find.byKey(const ValueKey('listing_publish')));
      expect(find.textContaining('Enter a valid number'), findsOneWidget);
      expect(relays.published, isEmpty);
    });

    testWidgets('edit: switching the number off removes the tag', (
      tester,
    ) async {
      final existing =
          MarketplaceListing.fromEvent(
            signedEvent(
              priv: sellerKey,
              kind: 30402,
              createdAt: _t0,
              tags: [
                ['d', 'gen'],
                ['title', 'Generator'],
                ['price', '100000', 'NGN'],
                ['location', 'Kaduna'],
                ['t', 'equipment'],
                ['status', 'active'],
                ['phone', '+2348031234567'],
              ],
            ),
          )!;
      final relays = await pumpForm(tester, existing: existing);
      expect(
        tester
            .widget<SwitchListTile>(
              find.byKey(const ValueKey('listing_show_phone')),
            )
            .value,
        isTrue,
      );
      await _tap(tester, find.byKey(const ValueKey('listing_show_phone')));
      await _tap(tester, find.byKey(const ValueKey('listing_publish')));
      final tags = publishedTags(relays);
      expect(tags, contains(equals(['d', 'gen'])));
      expect(tags.where((t) => t[0] == 'phone'), isEmpty);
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

  group('Chat: typed numbers, settings, badges', () {
    final peer = pubOf(otherKey);

    ChatMessage incoming(String id, String content, {int at = _t0}) =>
        ChatMessage(
          id: id,
          peer: peer,
          sender: peer,
          content: content,
          createdAt: at,
          outgoing: false,
          status: ChatStatus.received,
        );

    testWidgets('a typed number is tappable: WhatsApp / Call / Copy', (
      tester,
    ) async {
      final launched = <Uri>[];
      final dm = FakeDmService(
        myPubkey: pubOf(sellerKey),
        messages: [
          incoming('n1', 'Call me on 0803 123 4567 tomorrow'),
          incoming('n2', 'Price is 25000 naira', at: _t0 + 1),
        ],
      );
      await _pumpApp(
        tester,
        dm: dm,
        launcher: (uri) async {
          launched.add(uri);
          return true;
        },
        home: ChatThreadScreen(peer: peer),
      );
      // Only the message with a number gets rich text.
      expect(
        find.byKey(const ValueKey('chat_text_with_phone')),
        findsOneWidget,
      );
      final rich = tester.widget<RichText>(
        find.descendant(
          of: find.byKey(const ValueKey('chat_text_with_phone')),
          matching: find.byType(RichText),
        ),
      );
      TextSpan? phoneSpan;
      rich.text.visitChildren((span) {
        if (span is TextSpan && span.recognizer != null) phoneSpan = span;
        return true;
      });
      expect(phoneSpan!.text, '0803 123 4567');
      (phoneSpan!.recognizer! as TapGestureRecognizer).onTap!();
      await _pumpFrames(tester);
      expect(find.text('+234 803 123 4567'), findsOneWidget);
      expect(find.byKey(const ValueKey('phone_sheet_copy')), findsOneWidget);
      await _tap(tester, find.byKey(const ValueKey('phone_sheet_whatsapp')));
      expect(launched.single.toString(), 'https://wa.me/2348031234567');

      (phoneSpan!.recognizer! as TapGestureRecognizer).onTap!();
      await _pumpFrames(tester);
      await _tap(tester, find.byKey(const ValueKey('phone_sheet_call')));
      expect(launched.last.toString(), 'tel:+2348031234567');
    });

    testWidgets('Messages gear opens Settings at the Messages section; '
        'toggles persist and drive the schedule', (tester) async {
      FlutterSecureStorage.setMockInitialValues({});
      final settings = MemoryChatSettingsStore();
      final scheduler = FakeChatScheduler();
      await _pumpBrowse(tester, chatSettings: settings, scheduler: scheduler);
      await _tap(tester, find.byKey(const ValueKey('subnav_messages')));
      await _tap(tester, find.byKey(const ValueKey('chat_settings')));
      expect(
        tester
            .widget<SettingsScreen>(find.byType(SettingsScreen))
            .initialSection,
        SettingsSection.messages,
      );
      expect(find.text('MESSAGES'), findsOneWidget);

      SabiSwitch sw(String key) => tester.widget<SabiSwitch>(
        find.descendant(
          of: find.byKey(ValueKey(key)),
          matching: find.byType(SabiSwitch),
        ),
      );
      expect(sw('chat_setting_notifications').value, isFalse);
      expect(sw('chat_setting_previews').value, isFalse);
      expect(sw('chat_setting_previews').onChanged, isNull);
      expect(sw('chat_setting_publish_relays').value, isTrue);

      await _tap(
        tester,
        find.byKey(const ValueKey('chat_setting_notifications')),
      );
      expect(settings.value.notificationsChoice, isTrue);
      expect(scheduler.applied.last, isTrue);
      expect(scheduler.permissionRequests, 1);
      await _tap(tester, find.byKey(const ValueKey('chat_setting_previews')));
      expect(settings.value.previews, isTrue);
      await _tap(
        tester,
        find.byKey(const ValueKey('chat_setting_publish_relays')),
      );
      expect(settings.value.publishDmRelays, isFalse);
      expect(sw('chat_setting_publish_relays').value, isFalse);
      await _pumpFrames(tester, 40); // highlight fades out
    });

    testWidgets('Messages badge shows the total unread count', (tester) async {
      final dm = FakeDmService(
        myPubkey: pubOf(sellerKey),
        messages: [
          incoming('u1', 'one'),
          incoming('u2', 'two', at: _t0 + 1),
          ChatMessage(
            id: 'mine',
            peer: peer,
            sender: pubOf(sellerKey),
            content: 'my reply',
            createdAt: _t0 + 2,
            outgoing: true,
            status: ChatStatus.sent,
          ),
        ],
      );
      await _pumpBrowse(tester, dm: dm);
      final badge = find.byKey(const ValueKey('messages_unread_badge'));
      expect(badge, findsOneWidget);
      expect(
        find.descendant(of: badge, matching: find.text('2')),
        findsOneWidget,
      );
    });

    testWidgets('tab bar shows the badge count (Trade tab)', (tester) async {
      tester.view.physicalSize = const Size(1080, 2340);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ScreenUtilInit(
          designSize: const Size(390, 844),
          builder:
              (_, __) => MaterialApp(
                home: Scaffold(
                  bottomNavigationBar: SabiTabBar(
                    currentIndex: 0,
                    onTap: (_) {},
                    items: const [
                      SabiTabItem(icon: Icons.home, label: 'Home'),
                      SabiTabItem(
                        icon: Icons.store,
                        label: 'Trade',
                        badgeCount: 3,
                      ),
                    ],
                  ),
                ),
              ),
        ),
      );
      await tester.pump();
      final badge = find.byKey(const ValueKey('tab_badge_Trade'));
      expect(badge, findsOneWidget);
      expect(
        find.descendant(of: badge, matching: find.text('3')),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('tab_badge_Home')), findsNothing);
    });
  });
}
