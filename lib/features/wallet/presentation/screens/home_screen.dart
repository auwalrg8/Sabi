import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:iconsax/iconsax.dart';
import 'package:sabi_wallet/core/constants/colors.dart';
import 'package:sabi_wallet/core/widgets/sabi/sabi.dart';
import 'package:sabi_wallet/features/trade/data/chat_notifications.dart';
import 'package:sabi_wallet/features/trade/data/chat_store.dart';
import 'package:sabi_wallet/features/trade/presentation/providers/chat_providers.dart';
import 'package:sabi_wallet/features/trade/presentation/screens/marketplace_screen.dart';
import 'package:sabi_wallet/services/firebase/firebase_notification_providers.dart';
import 'package:sabi_wallet/services/firebase_notification_service.dart';
import 'package:sabi_wallet/features/profile/presentation/screens/profile_screen.dart';
import 'package:sabi_wallet/core/widgets/cards/balance_card.dart';

import 'package:sabi_wallet/core/services/secure_storage_service.dart';
import 'package:sabi_wallet/services/nostr/nostr_profile_service.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:sabi_wallet/services/event_stream_service.dart';
import 'package:sabi_wallet/services/breez_spark_service.dart';
import 'package:sabi_wallet/services/notification_service.dart';
import 'package:sabi_wallet/services/firebase/webhook_bridge_services.dart';
import 'package:sabi_wallet/services/firebase/fcm_token_registration_service.dart';
import 'package:sabi_wallet/core/utils/date_utils.dart' as date_utils;
import 'package:sabi_wallet/l10n/app_localizations.dart';

import 'package:sabi_wallet/features/home/providers/suggestions_provider.dart';
import 'package:sabi_wallet/features/home/widgets/suggestions_slider.dart';
import 'package:sabi_wallet/features/home/widgets/setup_tooltip_overlay.dart';
import 'package:sabi_wallet/features/onboarding/presentation/screens/backup_choice_screen.dart';
import 'package:sabi_wallet/features/profile/presentation/screens/change_pin_screen.dart';
import 'package:sabi_wallet/features/nostr/presentation/widgets/nostr_edit_modal.dart';
import 'package:skeletonizer/skeletonizer.dart';

import '../providers/wallet_info_provider.dart';
import '../providers/balance_provider.dart';
import '../providers/recent_transactions_provider.dart';
import 'receive_screen.dart';
import 'send_screen.dart';
import 'qr_scanner_screen.dart';
import 'transactions_screen.dart';
import 'package:sabi_wallet/features/vtu/vtu.dart';
import 'notifications_screen.dart';
import 'payment_detail_screen.dart';
import 'payment_received_screen.dart';
import '../widgets/wallet_health_banner.dart';
import 'package:sabi_wallet/features/onboarding/data/models/wallet_model.dart';
import 'package:sabi_wallet/core/services/logger_service.dart';

class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen>
    with WidgetsBindingObserver {
  // Tabs: 0 Home, 1 Wallet, 2 Trade, 3 Profile. Wallet hosts the
  // transaction history (formerly the Activity tab).
  static const _homeTab = 0;
  static const _walletTab = 1;
  static const _tradeTab = 2;
  static const _profileTab = 3;

  int _currentIndex = _homeTab;

  /// Tabs are built the first time they are opened, then kept alive.
  final Set<int> _visitedTabs = {_homeTab};
  bool _isBalanceVisible = true;
  Timer? _refreshTimer;
  Timer? _refreshDebounce;
  StreamSubscription<void>? _walletChangedSub;
  StreamSubscription<StableBalanceFailure>? _stableBalanceSub;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      // Chat settings: keeps the background message check scheduled.
      ref.read(chatSettingsControllerProvider);
      // App launched by tapping a notification (e.g. a chat message).
      FirebaseNotificationService().takeLaunchPayload().then(
        _handleNotificationTap,
      );
    });
    // Initialize Breez SDK first, then poll payments
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      try {
        // Refresh suggestions to reflect any completed tasks
        ref.read(suggestionsProvider.notifier).refresh();

        await _initializeBreezSDK();

        // Check if SDK initialized successfully
        if (!BreezSparkService.isInitialized) {
          LoggerService.warn(
            'SDK not initialized after _initializeBreezSDK() - will retry later',
          );
          // Don't throw - just continue with empty data, auto-refresh will pick it up
        } else {
          LoggerService.info(
            'SDK confirmed initialized - proceeding with data refresh',
          );

          // Sync and get balance immediately after init
          try {
            await BreezSparkService.syncAndGetBalance();
          } catch (e) {
            LoggerService.warn('syncAndGetBalance failed: $e');
          }
        }

        // Refresh providers (they will return safe defaults if SDK not ready)
        await ref.read(balanceNotifierProvider.notifier).refresh();
        await ref.read(walletInfoProvider.notifier).refresh();
        await ref.read(recentTransactionsProvider.notifier).refresh();
        await ref.read(allTransactionsNotifierProvider.notifier).refresh();
        _pollPaymentsForConfetti();
        _initEventStream();
        _listenForStableBalanceFailures();
        _startAutoRefresh();
      } catch (e) {
        LoggerService.error('Failed to initialize wallet services: $e');
        // Continue without crashing - start auto-refresh anyway
        _startAutoRefresh();
      }
    });
  }

  void _startAutoRefresh() {
    // Refresh when the SDK reports a change (sync finished, payment settled,
    // deposit changed) instead of polling every 3 seconds. Bursts of events
    // are coalesced into one refresh.
    _walletChangedSub?.cancel();
    _walletChangedSub = BreezSparkService.walletChanged.listen((_) {
      _refreshDebounce?.cancel();
      _refreshDebounce = Timer(
        const Duration(milliseconds: 500),
        _refreshWalletProviders,
      );
    });
    // Slow safety net in case an event is missed.
    _refreshTimer?.cancel();
    _refreshTimer = Timer.periodic(
      const Duration(seconds: 30),
      (_) => _refreshWalletProviders(),
    );
  }

  void _refreshWalletProviders() {
    if (!mounted || !BreezSparkService.isInitialized) return;
    try {
      ref.read(balanceNotifierProvider.notifier).refresh();
      ref.read(walletInfoProvider.notifier).refresh();
      ref.read(recentTransactionsProvider.notifier).refresh();
      ref.read(allTransactionsNotifierProvider.notifier).refresh();
    } catch (e) {
      LoggerService.warn('Auto-refresh error: $e');
    }
  }

  /// Tell the user when a Stable Balance (USD) conversion fails. The SDK
  /// retries by itself and refunds sats that were already sent.
  void _listenForStableBalanceFailures() {
    _stableBalanceSub?.cancel();
    _stableBalanceSub = BreezSparkService.stableBalanceFailures.listen((
      failure,
    ) {
      if (!mounted) return;
      final l10n = AppLocalizations.of(context)!;
      final retryIn = failure.retryIn;
      final message =
          retryIn == null
              ? l10n.stableBalanceFailedNoRetry
              : l10n.stableBalanceFailedRetry(
                retryIn.inMinutes < 1 ? 1 : retryIn.inMinutes,
              );
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(message),
            backgroundColor: AppColors.surface,
            behavior: SnackBarBehavior.floating,
            duration: const Duration(seconds: 6),
          ),
        );
    });
  }

  Future<void> _initializeBreezSDK() async {
    try {
      // Check if already initialized
      if (BreezSparkService.isInitialized) {
        LoggerService.info('SDK already initialized');
        return;
      }

      final storage = ref.read(secureStorageServiceProvider);
      String? mnemonic = await storage.getWalletSeed();
      LoggerService.debug('Looking for wallet seed in secure storage...');

      // If not in secure storage, try to get from Hive (migration case)
      if (mnemonic == null || mnemonic.isEmpty) {
        LoggerService.warn('No seed in secure storage, checking Hive...');
        mnemonic = await BreezSparkService.getMnemonic();
        // If found in Hive, save to secure storage for future use
        if (mnemonic != null && mnemonic.isNotEmpty) {
          await storage.saveWalletSeed(mnemonic);
          LoggerService.info('Migrated mnemonic from Hive to secure storage');
        }
      }

      if (mnemonic != null && mnemonic.isNotEmpty) {
        LoggerService.debug('Found mnemonic, initializing SDK with seed...');
        await BreezSparkService.initializeSparkSDK(mnemonic: mnemonic);

        if (BreezSparkService.isInitialized) {
          LoggerService.info('Spark SDK initialized successfully');

          // Start webhook bridge for push notifications
          BreezWebhookBridgeService().startListening();
          LoggerService.info('BreezWebhookBridgeService started from home screen');

          // Register FCM token for push notifications
          FCMTokenRegistrationService().registerToken();
        } else {
          throw Exception('SDK initialization returned but _sdk is still null');
        }
      } else {
        throw Exception('No wallet seed found - cannot initialize SDK');
      }
    } catch (e) {
      LoggerService.error('Failed to initialize Spark SDK: $e');
      rethrow; // Re-throw so caller knows initialization failed
    }
  }

  void _initEventStream() {
    final eventService = ref.read(eventStreamServiceProvider);
    eventService.start();

    // Listen to balance updates
    eventService.balanceUpdates.listen((balance) {
      // Refresh both balance and wallet info when balance updates
      ref.read(balanceNotifierProvider.notifier).refresh();
      ref.read(walletInfoProvider.notifier).refresh();
    });

    // Listen to Breez SDK payment stream directly for more reliable detection
    BreezSparkService.paymentStream.listen((payment) async {
      LoggerService.debug(
        'Payment stream event: ${payment.isIncoming ? "incoming" : "outgoing"} ${payment.amountSats} sats',
      );

      // Refresh transaction providers
      ref.read(recentTransactionsProvider.notifier).refresh();
      ref.read(allTransactionsNotifierProvider.notifier).refresh();

      if (payment.isIncoming) {
        // Trigger confetti for incoming payments
        final storage = ref.read(secureStorageServiceProvider);
        await storage.write(
          key: 'first_payment_confetti_pending',
          value: 'true',
        );

        // Refresh balance to show confetti
        ref.read(balanceNotifierProvider.notifier).refresh();

        // Add to notification service
        NotificationService.addPaymentNotification(
          isInbound: true,
          amountSats: payment.amountSats,
          description: payment.description,
        );

        // Show payment received screen with animation
        if (mounted) {
          LoggerService.debug(
            'Showing payment received screen: ${payment.amountSats} sats',
          );
          Navigator.of(context).push(
            PageRouteBuilder(
              opaque: false,
              pageBuilder:
                  (context, animation, secondaryAnimation) =>
                      PaymentReceivedScreen(
                        amountSats: payment.amountSats,
                        description: payment.description,
                      ),
              transitionsBuilder: (
                context,
                animation,
                secondaryAnimation,
                child,
              ) {
                return FadeTransition(opacity: animation, child: child);
              },
            ),
          );
        }
      }

      // Refresh wallet info and balance
      ref.read(balanceNotifierProvider.notifier).refresh();
      ref.read(walletInfoProvider.notifier).refresh();
    });

    // Also listen to payment notifications from event service as backup
    eventService.paymentNotifications.listen((payment) async {
      LoggerService.debug(
        'Event service notification: ${payment.inbound ? "incoming" : "outgoing"} ${payment.amountSats} sats',
      );

      // Refresh recent transactions when new payment arrives
      ref.read(recentTransactionsProvider.notifier).refresh();
      // Also refresh all transactions
      ref.read(allTransactionsNotifierProvider.notifier).refresh();

      // Show notification or update UI
      if (payment.inbound) {
        // Trigger confetti for incoming payments
        final storage = ref.read(secureStorageServiceProvider);
        await storage.write(
          key: 'first_payment_confetti_pending',
          value: 'true',
        );

        // Refresh balance to show confetti
        ref.read(balanceNotifierProvider.notifier).refresh();

        // Add to notification service
        NotificationService.addPaymentNotification(
          isInbound: payment.inbound,
          amountSats: payment.amountSats,
          description: payment.description,
        );

        // Show payment received screen with animation
        if (mounted) {
          LoggerService.debug(
            'Showing payment received screen (from event service): ${payment.amountSats} sats',
          );
          Navigator.of(context).push(
            PageRouteBuilder(
              opaque: false,
              pageBuilder:
                  (context, animation, secondaryAnimation) =>
                      PaymentReceivedScreen(
                        amountSats: payment.amountSats,
                        description: payment.description ?? '',
                      ),
              transitionsBuilder: (
                context,
                animation,
                secondaryAnimation,
                child,
              ) {
                return FadeTransition(opacity: animation, child: child);
              },
            ),
          );
        }
      }

      // Refresh wallet info and balance
      ref.read(balanceNotifierProvider.notifier).refresh();
      ref.read(walletInfoProvider.notifier).refresh();
    });
  }

  void _pollPaymentsForConfetti() {
    // Implementation for polling payments for confetti
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _refreshTimer?.cancel();
    _refreshDebounce?.cancel();
    _walletChangedSub?.cancel();
    _stableBalanceSub?.cancel();
    super.dispose();
  }

  /// Routes notification taps: chat notifications open Trade > Messages.
  void _handleNotificationTap(Map<String, dynamic>? data) {
    if (!mounted || !isOpenMessagesPayload(data)) return;
    // Close screens pushed above Home (e.g. an open chat thread).
    final homeRoute = ModalRoute.of(context);
    if (homeRoute != null) {
      Navigator.of(context).popUntil((r) => r == homeRoute);
    }
    _selectTab(_tradeTab);
    ref.read(tradeSectionRequestProvider.notifier).state =
        MarketplaceSection.messages;
  }

  /// Chat store and messages around app lifecycle changes: the encrypted
  /// chat store is closed in the background (so the background message
  /// check may use it) and messages are re-read / fetched on resume.
  void _chatLifecycle(AppLifecycleState state) {
    try {
      if (state == AppLifecycleState.paused ||
          state == AppLifecycleState.detached) {
        HiveChatKeyValue.suspend();
        // Picks up "notifications on by default after the first DM".
        ref.read(chatSettingsControllerProvider.notifier).load();
      } else if (state == AppLifecycleState.resumed) {
        HiveChatKeyValue.resume();
        final chat = ref.read(chatControllerProvider.notifier);
        if (_currentIndex == _tradeTab) {
          chat.refresh(); // fetch from relays while in Trade
        } else {
          chat.load(); // messages stored by the background check
        }
      }
    } catch (e) {
      LoggerService.warn('Chat lifecycle handling failed: ${e.runtimeType}');
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _chatLifecycle(state);
    if (state == AppLifecycleState.resumed) {
      LoggerService.debug('App resumed - refreshing services...');
      // Refresh suggestions to reflect completed tasks
      ref.read(suggestionsProvider.notifier).refresh();

      // Refresh wallet/balance data on resume
      _refreshOnResume();
    }
  }

  /// Refresh critical services when app resumes from background
  Future<void> _refreshOnResume() async {
    try {
      // Re-check SDK state and refresh balance
      if (BreezSparkService.isInitialized) {
        await BreezSparkService.getBalance();
        ref.read(balanceNotifierProvider.notifier).refresh();
        ref.read(walletInfoProvider.notifier).refresh();
        ref.read(recentTransactionsProvider.notifier).refresh();
        LoggerService.info('App resume refresh complete');
      } else {
        LoggerService.warn('SDK not initialized on resume, attempting re-init...');
        await _initializeBreezSDK();
      }
    } catch (e) {
      LoggerService.warn('Error refreshing on resume: $e');
    }
  }

  void _selectTab(int index) {
    setState(() {
      _currentIndex = index;
      _visitedTabs.add(index);
    });
  }

  Widget _buildTab(int index) {
    if (!_visitedTabs.contains(index)) return const SizedBox.shrink();
    switch (index) {
      case _tradeTab:
        return const MarketplaceScreen();
      case _walletTab:
        return const TransactionsScreen(showBackButton: false);
      case _profileTab:
        return const ProfileScreen(showBackButton: false);
      default:
        return const SizedBox.shrink();
    }
  }

  @override
  Widget build(BuildContext context) {
    final balanceState = ref.watch(balanceNotifierProvider);
    // Show skeleton while SDK is initializing OR balance is loading
    final bool showSkeleton =
        !BreezSparkService.isInitialized || balanceState.isLoading;
    final l10n = AppLocalizations.of(context)!;
    final unreadMessages = ref.watch(chatUnreadCountProvider);
    ref.listen<AsyncValue<Map<String, dynamic>>>(
      fcmNotificationTapProvider,
      (_, next) => _handleNotificationTap(next.valueOrNull),
    );

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) async {
        if (didPop) return;
        // Back on another tab returns to Home first.
        if (_currentIndex != _homeTab) {
          _selectTab(_homeTab);
          return;
        }
        // On Home, minimize the app instead of killing it
        // (Android moveTaskToBack via method channel).
        const platform = MethodChannel('com.sabi.app/background');
        try {
          await platform.invokeMethod('moveToBackground');
        } catch (e) {
          // Fallback to system navigator if method channel fails
          SystemNavigator.pop();
        }
      },
      child: Scaffold(
        backgroundColor: AppColors.background,
        body: IndexedStack(
          index: _currentIndex,
          children: [
            // Only the Home tab waits for the wallet SDK.
            Skeletonizer(
              enabled: showSkeleton,
              enableSwitchAnimation: true,
              containersColor: AppColors.surface,
              justifyMultiLineText: true,
              effect: PulseEffect(
                duration: const Duration(seconds: 1),
                from: AppColors.background,
                to: AppColors.borderColor.withValues(alpha: 0.3),
                lowerBound: 0,
                upperBound: 1.0,
              ),
              switchAnimationConfig: const SwitchAnimationConfig(
                switchOutCurve: Curves.bounceInOut,
              ),
              child: _HomeContent(
                isBalanceVisible: _isBalanceVisible,
                onToggleBalance:
                    () =>
                        setState(() => _isBalanceVisible = !_isBalanceVisible),
                onOpenActivity: () => _selectTab(_walletTab),
                onOpenProfile: () => _selectTab(_profileTab),
              ),
            ),
            _buildTab(_walletTab),
            _buildTab(_tradeTab),
            _buildTab(_profileTab),
          ],
        ),
        bottomNavigationBar: SabiTabBar(
          currentIndex: _currentIndex,
          onTap: _selectTab,
          items: [
            SabiTabItem(
              icon: Iconsax.home_2,
              activeIcon: Iconsax.home_25,
              label: l10n.navHome,
            ),
            SabiTabItem(
              icon: Iconsax.wallet_2,
              activeIcon: Iconsax.wallet_25,
              label: l10n.navWallet,
            ),
            SabiTabItem(
              icon: Iconsax.shop,
              activeIcon: Iconsax.shop5,
              label: l10n.navTrade,
              badgeCount: unreadMessages,
            ),
            SabiTabItem(
              icon: Iconsax.profile_circle,
              activeIcon: Iconsax.profile_circle5,
              label: l10n.profile,
            ),
          ],
        ),
      ),
    );
  }
}

class _HomeContent extends ConsumerStatefulWidget {
  final bool isBalanceVisible;
  final VoidCallback onToggleBalance;
  final VoidCallback onOpenActivity;
  final VoidCallback onOpenProfile;

  const _HomeContent({
    required this.isBalanceVisible,
    required this.onToggleBalance,
    required this.onOpenActivity,
    required this.onOpenProfile,
  });

  @override
  ConsumerState<_HomeContent> createState() => _HomeContentState();
}

class _HomeContentState extends ConsumerState<_HomeContent> {
  bool _showSetupTooltip = false;
  bool _tooltipChecked = false;

  @override
  void initState() {
    super.initState();
    _checkSetupTooltip();
  }

  Future<void> _checkSetupTooltip() async {
    if (_tooltipChecked) return;
    _tooltipChecked = true;

    final storage = ref.read(secureStorageServiceProvider);
    final shown = await storage.read(key: SecureStorageService.keySetupTooltipShown);
    
    if (shown == 'true') {
      return; // Already shown and dismissed
    }

    // Check if there are pending suggestions to show
    final suggestions = ref.read(suggestionsProvider);
    if (suggestions.isNotEmpty && mounted) {
      // Small delay to let the home screen render first
      await Future.delayed(const Duration(milliseconds: 800));
      if (mounted) {
        setState(() => _showSetupTooltip = true);
      }
    }
  }

  Future<void> _dismissSetupTooltip() async {
    setState(() => _showSetupTooltip = false);
    final storage = ref.read(secureStorageServiceProvider);
    await storage.write(key: SecureStorageService.keySetupTooltipShown, value: 'true');
  }

  String _greeting(AppLocalizations l10n) {
    final hour = DateTime.now().hour;
    if (hour < 12) return l10n.goodMorning;
    if (hour < 17) return l10n.goodAfternoon;
    return l10n.goodEvening;
  }

  void _push(Widget screen) {
    Navigator.push(context, MaterialPageRoute(builder: (_) => screen));
  }

  /// Scans a QR code and opens Send with it filled in.
  Future<void> _scanToPay() async {
    final code = await Navigator.push<String>(
      context,
      MaterialPageRoute(builder: (_) => const QRScannerScreen()),
    );
    if (!mounted || code == null || code.trim().isEmpty) return;
    _push(SendScreen(initialAddress: code.trim()));
  }

  @override
  Widget build(BuildContext context) {
    final walletAsync = ref.watch(walletInfoProvider);
    final suggestions = ref.watch(suggestionsProvider);
    final l10n = AppLocalizations.of(context)!;

    return Stack(
      children: [
        SafeArea(
          bottom: false,
          child: SingleChildScrollView(
            physics: const BouncingScrollPhysics(),
            padding: EdgeInsets.fromLTRB(20.w, 12.h, 20.w, 28.h),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Header: avatar + greeting, scan and notifications
                Row(
                  children: [
                    Expanded(
                      child: Builder(
                        builder: (context) {
                          final nostrProfile =
                              NostrProfileService().currentProfile;
                          // Use quick cache for instant display, fall back to profile
                          final username =
                              nostrProfile?.displayNameOrFallback ??
                              NostrProfileService.cachedDisplayName ??
                              'there';
                          final picture =
                              nostrProfile?.picture ??
                              NostrProfileService.cachedPicture;
                          final initial =
                              username.isNotEmpty
                                  ? username[0].toUpperCase()
                                  : 'S';
                          final hasPicture =
                              picture != null && picture.isNotEmpty;

                          return GestureDetector(
                            onTap: widget.onOpenProfile,
                            behavior: HitTestBehavior.opaque,
                            child: Row(
                              children: [
                                Container(
                                  width: 42.w,
                                  height: 42.w,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    gradient: const LinearGradient(
                                      colors: [
                                        Color(0xFFFFB35C),
                                        AppColors.primary,
                                      ],
                                      begin: Alignment.topLeft,
                                      end: Alignment.bottomRight,
                                    ),
                                    image:
                                        hasPicture
                                            ? DecorationImage(
                                              image:
                                                  CachedNetworkImageProvider(
                                                    picture,
                                                  ),
                                              fit: BoxFit.cover,
                                            )
                                            : null,
                                  ),
                                  alignment: Alignment.center,
                                  child:
                                      hasPicture
                                          ? null
                                          : Text(
                                            initial,
                                            style: TextStyle(
                                              color: AppColors.onPrimary,
                                              fontSize: 16.sp,
                                              fontWeight: FontWeight.w700,
                                            ),
                                          ),
                                ),
                                SizedBox(width: 10.w),
                                Flexible(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        _greeting(l10n),
                                        style: TextStyle(
                                          color: AppColors.textTertiary,
                                          fontSize: 12.sp,
                                        ),
                                      ),
                                      Text(
                                        username,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          color: AppColors.textPrimary,
                                          fontSize: 16.sp,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          );
                        },
                      ),
                    ),
                    SabiHeaderButton(
                      icon: Iconsax.scan,
                      tooltip: l10n.scan,
                      onTap: _scanToPay,
                    ),
                    SizedBox(width: 10.w),
                    _NotificationButton(
                      onTap: () => _push(const NotificationsScreen()),
                    ),
                  ],
                ),
                SizedBox(height: 18.h),
                // Spark inbound status / first-channel loading banner
                _InboundStatusBanner(walletAsync: walletAsync),
                // Sync health + recoverable funds (Breez SDK 0.27/0.28)
                const WalletHealthBanner(),
                // Balance card with direct Breez SDK balance
                Consumer(
                  builder: (context, ref, _) {
                    final balanceAsync = ref.watch(balanceNotifierProvider);
                    final isOnline =
                        ref.watch(eventStreamServiceProvider).isConnected;

                    return balanceAsync.when(
                      loading:
                          () => BalanceCard(
                            balanceSats: 0,
                            isOnline: isOnline,
                            isBalanceHidden: !widget.isBalanceVisible,
                            onToggleHide: widget.onToggleBalance,
                          ),
                      error:
                          (_, __) => BalanceCard(
                            balanceSats: 0,
                            showConfetti: false,
                            isOnline: isOnline,
                            isBalanceHidden: !widget.isBalanceVisible,
                            onToggleHide: widget.onToggleBalance,
                          ),
                      data: (balance) {
                        return FutureBuilder<String?>(
                          future: ref
                              .read(secureStorageServiceProvider)
                              .read(key: 'first_payment_confetti_pending'),
                          builder: (context, confettiSnapshot) {
                            final showConfetti =
                                confettiSnapshot.data == 'true';

                            // Mark confetti as shown if displaying
                            if (showConfetti) {
                              WidgetsBinding.instance.addPostFrameCallback((
                                _,
                              ) async {
                                final storage = ref.read(
                                  secureStorageServiceProvider,
                                );
                                await storage.write(
                                  key: 'first_payment_confetti_shown',
                                  value: 'true',
                                );
                                await storage.write(
                                  key: 'first_payment_confetti_pending',
                                  value: 'false',
                                );
                              });
                            }

                            return BalanceCard(
                              balanceSats: balance,
                              showConfetti: showConfetti,
                              isOnline: isOnline,
                              isBalanceHidden: !widget.isBalanceVisible,
                              onToggleHide: widget.onToggleBalance,
                            );
                          },
                        );
                      },
                    );
                  },
                ),
                SizedBox(height: 22.h),
                // Actions: Send, Receive, Scan, Utilities
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    SabiActionTile(
                      icon: Iconsax.arrow_up_3,
                      label: l10n.send,
                      primary: true,
                      onTap: () => _push(const SendScreen()),
                    ),
                    SabiActionTile(
                      icon: Iconsax.arrow_down,
                      label: l10n.receive,
                      onTap: () => _push(const ReceiveScreen()),
                    ),
                    SabiActionTile(
                      icon: Iconsax.scan_barcode,
                      label: l10n.scan,
                      onTap: _scanToPay,
                    ),
                    SabiActionTile(
                      icon: Iconsax.receipt_item,
                      label: l10n.utilities,
                      onTap: () => _push(const UtilitiesHubScreen()),
                    ),
                  ],
                ),
                SizedBox(height: 18.h),
                Consumer(
                  builder: (context, ref, _) {
                    final suggestionsState = ref.watch(suggestionsProvider);
                    if (suggestionsState.isEmpty) {
                      return const SizedBox.shrink();
                    }
                    return SuggestionsSlider(
                      suggestions: suggestionsState,
                      shouldPulse: _showSetupTooltip,
                      onDismiss:
                          (type) => ref
                              .read(suggestionsProvider.notifier)
                              .dismiss(type),
                      onTap: (type) {
                        // Dismiss tooltip when user taps a suggestion
                        if (_showSetupTooltip) {
                          _dismissSetupTooltip();
                        }
                        switch (type) {
                          case SuggestionType.backup:
                            _push(
                              const BackupChoiceScreen(isExistingWallet: true),
                            );
                            break;
                          case SuggestionType.nostr:
                            showModalBottomSheet(
                              context: context,
                              isScrollControlled: true,
                              backgroundColor: Colors.transparent,
                              builder:
                                  (_) => NostrEditModal(
                                    onSaved: () {
                                      // Mark nostr suggestion as completed
                                      ref
                                          .read(suggestionsProvider.notifier)
                                          .markCompleted(SuggestionType.nostr);
                                    },
                                  ),
                            );
                            break;
                          case SuggestionType.pin:
                            _push(const ChangePinScreen(isCreate: true));
                            break;
                        }
                      },
                    );
                  },
                ),
                SizedBox(height: 10.h),
                SabiSectionHeader(
                  title: l10n.recentTransactions,
                  actionLabel: l10n.seeAll,
                  onAction: widget.onOpenActivity,
                ),
                SizedBox(height: 12.h),
                // Real transactions from Breez SDK
                Consumer(
                  builder: (context, ref, _) {
                    final paymentsAsync = ref.watch(recentTransactionsProvider);

                    Widget emptyState(String text) => SabiCard(
                      padding: EdgeInsets.symmetric(
                        horizontal: 20.w,
                        vertical: 28.h,
                      ),
                      child: Center(
                        child: Text(
                          text,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: AppColors.textSecondary,
                            fontSize: 14.sp,
                          ),
                        ),
                      ),
                    );

                    return paymentsAsync.when(
                      loading:
                          () => const Padding(
                            padding: EdgeInsets.all(24),
                            child: Center(
                              child: CircularProgressIndicator.adaptive(),
                            ),
                          ),
                      error:
                          (_, __) => emptyState(l10n.failedToLoadTransactions),
                      data: (payments) {
                        if (payments.isEmpty) {
                          return emptyState(l10n.noTransactions);
                        }

                        return Column(
                          children:
                              payments.take(5).map((payment) {
                                final isInbound = payment.isIncoming;
                                final amountPrefix = isInbound ? '+' : '−';
                                final timeStr = date_utils
                                    .formatTransactionTime(payment.paymentTime);
                                final title =
                                    payment.description.isNotEmpty
                                        ? payment.description
                                        : (isInbound
                                            ? l10n.receivedPayment
                                            : l10n.sentPayment);

                                return Padding(
                                  padding: EdgeInsets.only(bottom: 10.h),
                                  child: SabiActivityRow(
                                    icon:
                                        isInbound
                                            ? Iconsax.arrow_down
                                            : Iconsax.arrow_up_3,
                                    tone:
                                        isInbound
                                            ? SabiTone.green
                                            : SabiTone.orange,
                                    title: title,
                                    meta: timeStr,
                                    amount:
                                        '$amountPrefix${_formatSats(payment.amountSats)} sats',
                                    amountColor:
                                        isInbound
                                            ? AppColors.accentGreen
                                            : null,
                                    onTap:
                                        () => _push(
                                          PaymentDetailScreen(payment: payment),
                                        ),
                                  ),
                                );
                              }).toList(),
                        );
                      },
                    );
                  },
                ),
              ],
            ),
          ),
        ),
        // Setup tooltip overlay
        if (_showSetupTooltip && suggestions.isNotEmpty)
          SetupTooltipOverlay(
            onDismiss: _dismissSetupTooltip,
            pendingSetupItems: suggestions.map((s) => s.name).toList(),
          ),
      ],
    );
  }

  String _formatSats(int amount) {
    return amount.toString().replaceAllMapped(
      RegExp(r'(\d)(?=(\d{3})+(?!\d))'),
      (match) => '${match[1]},',
    );
  }
}

class _InboundStatusBanner extends StatelessWidget {
  final AsyncValue<WalletModel?> walletAsync;

  const _InboundStatusBanner({required this.walletAsync});

  @override
  Widget build(BuildContext context) {
    return walletAsync.when(
      data: (model) {
        final conn = model?.connectionDetails;
        // Show banner only if we have a wallet and it's not yet fully synced
        if (model == null || conn == null || conn.synced == true) {
          return const SizedBox.shrink();
        }
        return Padding(
          padding: EdgeInsets.only(bottom: 12.h),
          child: const SabiNotice(
            icon: Iconsax.flash_1,
            tone: SabiTone.green,
            message:
                'Instant receiving is being set up. You can receive right away while the wallet syncs in the background.',
          ),
        );
      },
      loading: () => const SizedBox.shrink(),
      error: (_, __) => const SizedBox.shrink(),
    );
  }
}

/// Notifications header button with unread badge.
class _NotificationButton extends StatefulWidget {
  final VoidCallback onTap;

  const _NotificationButton({required this.onTap});

  @override
  State<_NotificationButton> createState() => _NotificationButtonState();
}

class _NotificationButtonState extends State<_NotificationButton> {
  int _unreadCount = 0;

  @override
  void initState() {
    super.initState();
    _loadUnreadCount();
  }

  Future<void> _loadUnreadCount() async {
    final count = await NotificationService.getUnreadCount();
    if (mounted) setState(() => _unreadCount = count);
  }

  @override
  Widget build(BuildContext context) {
    return SabiHeaderButton(
      icon: Iconsax.notification,
      tooltip: 'Notifications',
      badgeCount: _unreadCount,
      onTap: () {
        widget.onTap();
        // Refresh count after returning from notifications screen
        Future.delayed(const Duration(milliseconds: 500), _loadUnreadCount);
      },
    );
  }
}
