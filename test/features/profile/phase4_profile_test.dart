import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iconsax/iconsax.dart';
import 'package:sabi_wallet/config/app_info.dart';
import 'package:sabi_wallet/core/constants/colors.dart';
import 'package:sabi_wallet/core/widgets/sabi/sabi.dart';
import 'package:sabi_wallet/core/widgets/sabi/sabi_pin_pad.dart';
import 'package:sabi_wallet/features/profile/presentation/screens/profile_screen.dart';
import 'package:sabi_wallet/features/profile/presentation/widgets/security_status_card.dart';
import 'package:sabi_wallet/features/wallet/presentation/widgets/activity_widgets.dart';
import 'package:sabi_wallet/l10n/app_localizations.dart';

Widget _app(Widget child, {bool reduceMotion = false}) => ProviderScope(
  child: ScreenUtilInit(
    designSize: const Size(390, 844),
    builder:
        (_, __) => MaterialApp(
          theme: ThemeData(splashFactory: InkRipple.splashFactory),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          builder:
              (context, child) => MediaQuery(
                data: MediaQuery.of(
                  context,
                ).copyWith(disableAnimations: reduceMotion),
                child: child!,
              ),
          home: Scaffold(
            backgroundColor: AppColors.bgCanvas,
            body: SingleChildScrollView(child: child),
          ),
        ),
  ),
);

void _phoneSize(WidgetTester tester, {double height = 2532}) {
  tester.view.physicalSize = Size(1170, height);
  tester.view.devicePixelRatio = 3.0;
  addTearDown(tester.view.reset);
}

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  group('Wallet security card', () {
    testWidgets('shows progress, green checks and Continue on the next step', (
      tester,
    ) async {
      _phoneSize(tester);
      final opened = <SecurityStep>[];
      await tester.pumpWidget(
        _app(
          SecurityStatusCard(
            status: const WalletSecurityStatus({
              SecurityStep.backup,
              SecurityStep.pin,
            }),
            onOpen: opened.add,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Wallet security'), findsOneWidget);
      expect(find.text('2 of 4 done'), findsOneWidget);
      final bar = tester.widget<LinearProgressIndicator>(
        find.byKey(const ValueKey('security_progress')),
      );
      expect(bar.value, closeTo(0.5, 0.001));
      expect(bar.color, AppColors.statusSuccess);

      expect(
        find.byKey(const ValueKey('security_check_backup_true')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('security_check_pin_true')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('security_check_quantum_false')),
        findsOneWidget,
      );

      // Exactly one Continue pill, on biometrics (the first step not done).
      final cont = find.byKey(const ValueKey('security_continue'));
      expect(cont, findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('security_step_biometrics')),
          matching: cont,
        ),
        findsOneWidget,
      );

      await tester.tap(cont);
      await tester.pump();
      expect(opened, [SecurityStep.biometrics]);

      await tester.tap(find.byKey(const ValueKey('security_step_quantum')));
      await tester.pump();
      expect(opened.last, SecurityStep.quantum);
    });

    testWidgets('all steps done shows "All done" and no Continue', (
      tester,
    ) async {
      _phoneSize(tester);
      await tester.pumpWidget(
        _app(
          SecurityStatusCard(
            status: WalletSecurityStatus(SecurityStep.values.toSet()),
            onOpen: (_) {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('All done'), findsOneWidget);
      expect(find.byKey(const ValueKey('security_continue')), findsNothing);
    });

    test('status model counts steps and finds the next one', () {
      const none = WalletSecurityStatus({});
      expect(none.doneCount, 0);
      expect(none.next, SecurityStep.backup);
      expect(none.complete, isFalse);
      final all = WalletSecurityStatus(SecurityStep.values.toSet());
      expect(all.complete, isTrue);
      expect(all.next, isNull);
      expect(all.progress, 1);
    });
  });

  group('Profile grouped rows', () {
    testWidgets('five labelled groups, no dividers, chevrons on rows', (
      tester,
    ) async {
      _phoneSize(tester, height: 6000);
      await tester.pumpWidget(_app(const ProfileMenuSection()));
      await tester.pumpAndSettle();

      for (final label in [
        'ECASH AND STABLE BALANCE',
        'SECURITY',
        'PREFERENCES',
        'MESSAGES',
        'SUPPORT',
      ]) {
        expect(find.text(label), findsOneWidget, reason: label);
      }
      for (final title in [
        'Ecash',
        'Stable Balance',
        'Lightning address',
        'Backup & recovery',
        'PIN & biometrics',
        'Quantum exposure check',
        'Language',
        'Notifications',
        'Currency display',
        'Nostr identity',
        'Relays',
        'DM settings',
        'Help',
        'About Sabi',
        'Open source',
      ]) {
        expect(find.text(title), findsOneWidget, reason: title);
      }
      expect(find.byType(Divider), findsNothing);
      // Every row but Open source (external link icon) has a chevron.
      expect(find.byIcon(Iconsax.arrow_right_3), findsNWidgets(14));
      expect(find.text('v${AppInfo.version}'), findsOneWidget);
    });

    testWidgets('Stable Balance opens an explanation sheet', (tester) async {
      _phoneSize(tester, height: 6000);
      await tester.pumpWidget(_app(const ProfileMenuSection()));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('profile_row_stable')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('stable_balance_sheet')),
        findsOneWidget,
      );
      expect(find.text('Turn on'), findsOneWidget);
    });

    testWidgets('Currency display opens a choice sheet', (tester) async {
      _phoneSize(tester, height: 6000);
      await tester.pumpWidget(_app(const ProfileMenuSection()));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('profile_row_currency')));
      await tester.pumpAndSettle();
      expect(find.text('Nigerian Naira'), findsOneWidget);
      expect(find.text('US Dollar'), findsOneWidget);
    });

    testWidgets('identity card offers to claim a Lightning address', (
      tester,
    ) async {
      _phoneSize(tester);
      var claimed = 0;
      var opened = 0;
      await tester.pumpWidget(
        _app(
          ProfileIdentityCard(
            name: 'Ada',
            picture: null,
            lightningAddress: null,
            npub: 'npub1${'q' * 58}',
            onOpen: () => opened++,
            onClaimAddress: () => claimed++,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Ada'), findsOneWidget);
      expect(find.text('Claim your Lightning address'), findsOneWidget);
      expect(find.byKey(const ValueKey('identity_npub')), findsOneWidget);
      expect(find.byTooltip('Copy Nostr public key'), findsOneWidget);

      await tester.tap(find.text('Claim your Lightning address'));
      await tester.pumpAndSettle();
      expect(claimed, 1);
      await tester.tap(find.text('Ada'));
      await tester.pump();
      expect(opened, 1);
    });

    testWidgets('identity card shows the address with a copy button', (
      tester,
    ) async {
      _phoneSize(tester);
      await tester.pumpWidget(
        _app(
          ProfileIdentityCard(
            name: 'Ada',
            picture: null,
            lightningAddress: 'ada@sabi.app',
            npub: null,
            onOpen: () {},
            onClaimAddress: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('ada@sabi.app'), findsOneWidget);
      expect(find.byTooltip('Copy Lightning address'), findsOneWidget);
      expect(find.text('Claim your Lightning address'), findsNothing);
    });
  });

  group('PIN shake', () {
    Future<void> pumpShake(
      WidgetTester tester,
      Object? trigger, {
      bool reduceMotion = false,
    }) => tester.pumpWidget(
      _app(
        SabiShake(trigger: trigger, child: const SabiPinDots(entered: 2)),
        reduceMotion: reduceMotion,
      ),
    );

    double dx(WidgetTester tester) =>
        tester
            .widget<Transform>(find.byKey(const ValueKey('pin_shake')))
            .transform
            .getTranslation()
            .x;

    testWidgets('shakes on a wrong PIN, then settles', (tester) async {
      _phoneSize(tester);
      await pumpShake(tester, null);
      expect(dx(tester), 0);

      await pumpShake(tester, 'Wrong PIN');
      await tester.pump(const Duration(milliseconds: 30));
      expect(dx(tester).abs(), greaterThan(0.5));

      await tester.pump(SabiShake.duration);
      expect(dx(tester), closeTo(0, 0.001));
    });

    testWidgets('stays still with reduce motion', (tester) async {
      _phoneSize(tester);
      await pumpShake(tester, null, reduceMotion: true);
      await pumpShake(tester, 'Wrong PIN', reduceMotion: true);
      await tester.pump(const Duration(milliseconds: 30));
      expect(dx(tester), 0);
    });
  });

  group('Empty states', () {
    testWidgets('icon, one line and an action pill', (tester) async {
      _phoneSize(tester);
      var taps = 0;
      await tester.pumpWidget(
        _app(
          SabiEmptyState(
            icon: Iconsax.heart,
            message: 'Nothing here yet',
            actionLabel: 'Browse',
            onAction: () => taps++,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byIcon(Iconsax.heart), findsOneWidget);
      expect(find.text('Nothing here yet'), findsOneWidget);
      final action = find.byKey(const ValueKey('empty_state_action'));
      expect(action, findsOneWidget);
      expect(
        find.descendant(of: action, matching: find.text('Browse')),
        findsOneWidget,
      );
      await tester.tap(action);
      await tester.pumpAndSettle();
      expect(taps, 1);
    });

    testWidgets('no pill without an action', (tester) async {
      _phoneSize(tester);
      await tester.pumpWidget(
        _app(const SabiEmptyState(icon: Iconsax.heart, message: 'Empty')),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('empty_state_action')), findsNothing);
    });

    testWidgets('Activity shows the empty state with its action', (
      tester,
    ) async {
      _phoneSize(tester);
      var taps = 0;
      await tester.pumpWidget(
        _app(
          ActivityRows(
            payments: const [],
            emptyActionLabel: 'Receive bitcoin',
            onEmptyAction: () => taps++,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('activity_empty')), findsOneWidget);
      expect(find.text('No transactions yet'), findsOneWidget);
      await tester.tap(find.text('Receive bitcoin'));
      await tester.pumpAndSettle();
      expect(taps, 1);
    });

    testWidgets('skeleton list instead of a spinner', (tester) async {
      _phoneSize(tester);
      await tester.pumpWidget(_app(const SabiSkeletonList(count: 3)));
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byKey(const ValueKey('skeleton_list')), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
    });
  });

  group('Confirm sheet', () {
    testWidgets('resolves true on confirm and false on cancel', (
      tester,
    ) async {
      _phoneSize(tester);
      final results = <bool>[];
      await tester.pumpWidget(
        _app(
          Builder(
            builder:
                (context) => TextButton(
                  onPressed: () async {
                    results.add(
                      await showSabiConfirmSheet(
                        context: context,
                        icon: Iconsax.trash,
                        title: 'Delete?',
                        body: 'Gone for good.',
                        confirmLabel: 'Delete',
                      ),
                    );
                  },
                  child: const Text('open'),
                ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('confirm_sheet_confirm')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('confirm_sheet_cancel')));
      await tester.pumpAndSettle();
      expect(results, [true, false]);
    });
  });

  test('app version matches pubspec.yaml', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();
    final line = RegExp(
      r'^version:\s*(\S+)$',
      multiLine: true,
    ).firstMatch(pubspec)!.group(1)!;
    expect(line, '${AppInfo.version}+${AppInfo.build}');
  });
}
