import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iconsax/iconsax.dart';
import 'package:sabi_wallet/core/constants/colors.dart';
import 'package:sabi_wallet/core/theme/app_theme.dart';
import 'package:sabi_wallet/core/widgets/sabi/sabi.dart';
import 'package:sabi_wallet/features/trade/domain/naddr.dart';
import 'package:sabi_wallet/features/trade/presentation/providers/marketplace_providers.dart';
import 'package:sabi_wallet/features/trade/presentation/widgets/chat_listing_preview.dart';
import 'package:sabi_wallet/features/trade/presentation/widgets/chat_message_text.dart';
import 'package:sabi_wallet/features/trade/presentation/widgets/identity_gate.dart';

Future<void> _pump(
  WidgetTester tester,
  Widget child, {
  List<Override> overrides = const [],
}) async {
  tester.view.physicalSize = const Size(1080, 2340);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: overrides,
      child: ScreenUtilInit(
        designSize: const Size(390, 844),
        builder:
            (_, __) => MaterialApp(
              // InkSparkle's shader can't load in the test runner.
              theme: AppTheme.dark.copyWith(
                splashFactory: InkRipple.splashFactory,
              ),
              home: Scaffold(body: child),
            ),
      ),
    ),
  );
  await tester.pump();
}

Color? _textColor(WidgetTester tester, String text) =>
    tester.widget<Text>(find.text(text)).style?.color;

void main() {
  group('design tokens', () {
    test('palette matches the Phase 1 spec', () {
      expect(AppColors.bgCanvas, const Color(0xFF0F0F0F));
      expect(AppColors.surfaceCard, const Color(0xFF1E1F24));
      expect(AppColors.surfaceElevated, const Color(0xFF2A2B30));
      expect(AppColors.surfacePressed, const Color(0xFF2D2E33));
      expect(AppColors.ctaPrimaryBg, const Color(0xFFFFFFFF));
      expect(AppColors.ctaPrimaryFg, const Color(0xFF0F0F0F));
      expect(AppColors.accentOrange, const Color(0xFFF7931A));
      expect(AppColors.textSecondary, const Color(0xFF8E8E93));
      expect(AppColors.statusSuccess, const Color(0xFF22C55E));
      expect(AppColors.statusDanger, const Color(0xFFEF4444));
      // Legacy names follow the new palette.
      expect(AppColors.background, AppColors.bgCanvas);
      expect(AppColors.surface, AppColors.surfaceCard);
      expect(AppRadius.card, 24);
      expect(AppRadius.nested, 18);
      expect(AppRadius.pill, 999);
    });

    test('theme: canvas background, transparent dividers, 24px sheets', () {
      final theme = AppTheme.dark;
      expect(theme.scaffoldBackgroundColor, AppColors.bgCanvas);
      expect(theme.dividerColor, Colors.transparent);
      expect(theme.dividerTheme.color, Colors.transparent);
      expect(theme.bottomSheetTheme.backgroundColor, AppColors.surfaceCard);
      expect(
        theme.bottomSheetTheme.shape,
        const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
      );
    });
  });

  group('buttons', () {
    testWidgets('primary is a white pill with dark text and fires once', (
      tester,
    ) async {
      var taps = 0;
      await _pump(
        tester,
        SabiPrimaryButton(label: 'Continue', onPressed: () => taps++),
      );
      final box = tester.widget<Container>(
        find.descendant(
          of: find.byType(SabiPillButton),
          matching: find.byType(Container),
        ),
      );
      final decoration = box.decoration! as ShapeDecoration;
      expect(decoration.color, AppColors.ctaPrimaryBg);
      expect(decoration.shape, isA<StadiumBorder>());
      expect(_textColor(tester, 'Continue'), AppColors.ctaPrimaryFg);

      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      expect(taps, 1);
    });

    testWidgets('secondary is a surfaceElevated pill with white text', (
      tester,
    ) async {
      await _pump(tester, SabiSecondaryButton(label: 'Later', onPressed: () {}));
      final decoration =
          tester
                  .widget<Container>(
                    find.descendant(
                      of: find.byType(SabiPillButton),
                      matching: find.byType(Container),
                    ),
                  )
                  .decoration!
              as ShapeDecoration;
      expect(decoration.color, AppColors.surfaceElevated);
      expect(_textColor(tester, 'Later'), AppColors.textPrimary);
    });

    testWidgets('disabled button does not fire', (tester) async {
      await _pump(tester, const SabiPrimaryButton(label: 'Pay', onPressed: null));
      await tester.tap(find.text('Pay'));
      await tester.pump();
      expect(_textColor(tester, 'Pay'), AppColors.textMuted);
    });

    testWidgets('showSabiBottomSheet: card surface and drag handle', (
      tester,
    ) async {
      await _pump(
        tester,
        Builder(
          builder:
              (context) => GestureDetector(
                onTap:
                    () => showSabiBottomSheet<void>(
                      context: context,
                      builder: (_) => const Text('Sheet body'),
                    ),
                child: const Text('open'),
              ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.text('Sheet body'), findsOneWidget);
      expect(find.byType(SabiDragHandle), findsOneWidget);
    });
  });

  group('floating tab bar', () {
    testWidgets('4 tabs; selected is white, others grey; taps report index', (
      tester,
    ) async {
      final tapped = <int>[];
      await _pump(
        tester,
        Align(
          alignment: Alignment.bottomCenter,
          child: SabiTabBar(
            currentIndex: 1,
            onTap: tapped.add,
            items: const [
              SabiTabItem(icon: Iconsax.home_2, label: 'Home'),
              SabiTabItem(icon: Iconsax.wallet_2, label: 'Wallet'),
              SabiTabItem(icon: Iconsax.shop, label: 'Trade', badgeCount: 3),
              SabiTabItem(icon: Iconsax.profile_circle, label: 'Profile'),
            ],
          ),
        ),
      );
      expect(find.byKey(const ValueKey('sabi_tab_bar')), findsOneWidget);
      expect(_textColor(tester, 'Wallet'), AppColors.textPrimary);
      for (final label in ['Home', 'Trade', 'Profile']) {
        expect(_textColor(tester, label), AppColors.textSecondary);
      }
      expect(find.byKey(const ValueKey('tab_badge_Trade')), findsOneWidget);

      await tester.tap(find.text('Trade'));
      await tester.tap(find.text('Profile'));
      expect(tapped, [2, 3]);
    });
  });

  group('chat listing references', () {
    final naddr =
        Naddr.encode(identifier: 'tecno-1', pubkeyHex: 'cd' * 32, kind: 30402)!;

    testWidgets('naddr is shown as a preview card, never as raw text', (
      tester,
    ) async {
      await _pump(
        tester,
        ChatMessageText(
          'Is it still available?\n\nnostr:$naddr',
          style: const TextStyle(),
          listingTitle: 'Tecno Spark 10',
        ),
        overrides: [chatListingProvider.overrideWith((ref, _) async => null)],
      );
      await tester.pump();

      expect(find.text('Is it still available?'), findsOneWidget);
      expect(find.byType(ChatListingPreviewCard), findsOneWidget);
      expect(find.text('Tecno Spark 10'), findsOneWidget);
      expect(find.textContaining('naddr1'), findsNothing);

      // Listing gone from relays: tapping explains instead of failing.
      await tester.tap(find.byType(ChatListingPreviewCard));
      await tester.pump();
      expect(find.text('This listing is no longer available'), findsOneWidget);
    });

    testWidgets('plain messages are unchanged', (tester) async {
      await _pump(
        tester,
        const ChatMessageText('Hello there', style: TextStyle()),
      );
      expect(find.text('Hello there'), findsOneWidget);
      expect(find.byType(ChatListingPreviewCard), findsNothing);
    });
  });

  group('Trade identity gate', () {
    setUp(() => FlutterSecureStorage.setMockInitialValues({}));

    testWidgets(
      'identity created after Trade cached "none" is picked up, no prompt',
      (tester) async {
        // First read: Trade was opened before the identity existed. Any later
        // read sees the identity created in Profile.
        var reads = 0;
        final me = 'ef' * 32;
        MarketplaceIdentity? result;

        await _pump(
          tester,
          Consumer(
            builder:
                (context, ref, _) => GestureDetector(
                  onTap: () async {
                    result = await ensureSigningIdentity(context, ref);
                  },
                  child: const Text('Sell'),
                ),
          ),
          overrides: [
            marketplaceIdentityProvider.overrideWith((ref) async {
              reads++;
              return reads == 1
                  ? const MarketplaceIdentity()
                  : MarketplaceIdentity(pubkey: me, canSign: true);
            }),
          ],
        );

        await tester.tap(find.text('Sell'));
        await tester.pumpAndSettle();

        expect(find.text('Set up your Nostr identity'), findsNothing);
        expect(result?.pubkey, me);
        expect(result?.canSign, isTrue);
      },
    );

    testWidgets('still prompts when there really is no identity', (
      tester,
    ) async {
      await _pump(
        tester,
        Consumer(
          builder:
              (context, ref, _) => GestureDetector(
                onTap: () => ensureSigningIdentity(context, ref),
                child: const Text('Sell'),
              ),
        ),
        overrides: [
          marketplaceIdentityProvider.overrideWith(
            (ref) async => const MarketplaceIdentity(),
          ),
        ],
      );
      await tester.tap(find.text('Sell'));
      await tester.pumpAndSettle();
      expect(find.text('Set up your Nostr identity'), findsOneWidget);
    });
  });
}
