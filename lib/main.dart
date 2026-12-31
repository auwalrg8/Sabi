import 'package:sabi_wallet/features/cashu/data/ecash_bootstrap.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:breez_sdk_spark_flutter/breez_sdk_spark.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:sabi_wallet/core/theme/app_theme.dart';
import 'package:sabi_wallet/core/widgets/connectivity_banner.dart';
import 'package:sabi_wallet/features/auth/presentation/screens/biometric_auth_screen.dart';
import 'package:sabi_wallet/features/nostr/services/nostr_service.dart';
import 'package:sabi_wallet/services/nostr/nostr_service.dart' as nostr_v2;
import 'package:sabi_wallet/services/nostr/nostr_profile_service.dart';
import 'package:sabi_wallet/services/nostr/feed_aggregator.dart';
import 'package:sabi_wallet/services/firebase_notification_service.dart';
import 'package:sabi_wallet/services/firebase/fcm_token_registration_service.dart';
import 'package:sabi_wallet/services/firebase/webhook_bridge_services.dart';
import 'package:sabi_wallet/services/background_payment_sync_service.dart';
import 'package:sabi_wallet/services/payment_notification_service.dart';
import 'package:sabi_wallet/firebase_options.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:sabi_wallet/l10n/localization.dart';
import 'package:sabi_wallet/l10n/language_provider.dart';
import 'package:sabi_wallet/services/secure_storage.dart';
import 'package:sabi_wallet/services/breez_spark_service.dart';
import 'package:sabi_wallet/services/payment_retry_service.dart';
import 'package:sabi_wallet/services/contact_service.dart';
import 'package:sabi_wallet/services/notification_service.dart';
import 'package:sabi_wallet/services/profile_service.dart';
import 'package:sabi_wallet/services/app_state_service.dart';
import 'package:sabi_wallet/features/wallet/presentation/screens/home_screen.dart';
import 'package:sabi_wallet/features/onboarding/presentation/screens/splash_screen.dart';
import 'package:sabi_wallet/features/onboarding/presentation/screens/entry_screen.dart';
import 'package:sabi_wallet/features/wallet/presentation/providers/auto_claim_manager.dart';
import 'package:sabi_wallet/core/services/logger_service.dart';
import 'package:sabi_wallet/features/sako/presentation/sako_providers.dart';

/// Register FCM token with retry logic
/// This handles cases where the token or pubkey isn't available immediately
Future<void> _registerFCMWithRetry({int maxRetries = 3}) async {
  for (int attempt = 1; attempt <= maxRetries; attempt++) {
    try {
      LoggerService.debug('FCM registration attempt $attempt/$maxRetries');
      await FCMTokenRegistrationService().registerToken();

      // Check if registration succeeded
      final status = await FCMTokenRegistrationService().debugStatus();
      if (status['isRegistered'] == true) {
        LoggerService.info('FCM token registered successfully on attempt $attempt');
        return;
      }

      // If not registered, wait and retry
      if (attempt < maxRetries) {
        LoggerService.warn('FCM registration incomplete, retrying in 3s...');
        await Future.delayed(const Duration(seconds: 3));
      }
    } catch (e) {
      LoggerService.warn('FCM registration attempt $attempt failed: $e');
      if (attempt < maxRetries) {
        await Future.delayed(const Duration(seconds: 3));
      }
    }
  }
  LoggerService.warn('FCM registration failed after $maxRetries attempts');
}

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // ═══════════════════════════════════════════════════════════════════════════
  // FAST STARTUP: Only essential, fast initializations before runApp()
  // Everything else is deferred to run AFTER the UI is displayed
  // ═══════════════════════════════════════════════════════════════════════════

  // 1. Hive - Required for AppStateService (fast: ~50-100ms)
  try {
    await Hive.initFlutter();
    LoggerService.info('Hive.initFlutter() initialized globally');
  } catch (e) {
    LoggerService.warn('Hive.initFlutter() error: $e');
  }

  // 2. SecureStorage - Required to check wallet existence (fast: ~50ms)
  try {
    await SecureStorage.init();
    LoggerService.info('SecureStorage initialized');
  } catch (e) {
    LoggerService.warn('SecureStorage error: $e');
  }

  // 3. AppStateService - Required to determine initial route (fast: ~20ms)
  try {
    await AppStateService.init();
    LoggerService.info('AppStateService initialized');
  } catch (e) {
    LoggerService.warn('AppStateService error: $e');
  }

  // 4. Quick cache for instant profile display (fast: ~20ms)
  try {
    await NostrProfileService.loadQuickCache();
    LoggerService.info('NostrProfileService quick cache loaded');
  } catch (e) {
    LoggerService.warn('NostrProfileService quick cache error: $e');
  }

    runApp(
    const ProviderScope(
      child: ScreenUtilInit(
        designSize: Size(412, 917),
        minTextAdapt: true,
        splitScreenMode: true,
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: ConnectivityBanner(child: SabiWalletApp()),
        ),
      ),
    ),
  );

  // ═══════════════════════════════════════════════════════════════════════════
  // DEFERRED INITIALIZATION - Runs in background while UI is already visible
  // ═══════════════════════════════════════════════════════════════════════════
  _initializeServicesInBackground();
}

/// Background initialization of all heavy services
/// This runs AFTER the UI is displayed, so user sees instant startup
Future<void> _initializeServicesInBackground() async {
  LoggerService.debug('Starting background initialization...');

  // Firebase - Initialize in parallel (non-blocking)
  _initializeFirebaseServices();

  // Rust bridge - Critical for wallet but can init while UI shows loading
  _initializeWalletServices();

  // Nostr services - Can be fully deferred
  _initializeNostrServices();

  // Other services - Low priority, fully deferred
  _initializeOtherServices();
}

/// Firebase initialization (non-blocking, runs in parallel)
Future<void> _initializeFirebaseServices() async {
  try {
    // Firebase core - don't await, let it run in background
    Firebase.initializeApp(
      options: DefaultFirebaseOptions.currentPlatform,
    ).then((_) {
      LoggerService.info('Firebase initialized');

      // Chain FCM init after Firebase is ready
      FirebaseNotificationService().init().then((_) {
        LoggerService.info('FirebaseNotificationService initialized');
      }).catchError((e) {
        LoggerService.warn('FirebaseNotificationService error: $e');
      });
    }).catchError((e) {
      LoggerService.warn('Firebase initialization error: $e');
    });
  } catch (e) {
    LoggerService.warn('Firebase setup error: $e');
  }
}

/// Wallet SDK initialization (heavy but runs after UI is shown)
Future<void> _initializeWalletServices() async {
  // Initialize Rust bridge
  bool rustBridgeInitialized = false;
  try {
    await BreezSdkSparkLib.init();
    rustBridgeInitialized = true;
    LoggerService.info('BreezSdkSparkLib.init() called - Bridge initialized');
  } catch (e, stackTrace) {
    LoggerService.critical(
      'BreezSdkSparkLib.init() FAILED',
      error: e,
      stackTrace: stackTrace,
    );
  }
  BreezSparkService.rustBridgeInitialized = rustBridgeInitialized;

  // Initialize persistence
  try {
    await BreezSparkService.initPersistence();
    LoggerService.info('BreezSparkService persistence initialized');
  } catch (e) {
    LoggerService.warn('BreezSparkService.initPersistence error: $e');
  }

  // Auto-recover wallet if exists
  try {
    final savedMnemonic = await BreezSparkService.getMnemonic();
    if (savedMnemonic != null && savedMnemonic.isNotEmpty) {
      try {
        await BreezSparkService.initializeSparkSDK(mnemonic: savedMnemonic);
        LoggerService.debug('Auto-recovered wallet from storage');

        // Register FCM token after wallet is recovered (with retry)
        _registerFCMWithRetry();

        // Start listening for payments (non-blocking)
        try {
          BreezWebhookBridgeService().startListening();
          LoggerService.info('BreezWebhookBridgeService started');
        } catch (e) {
          LoggerService.warn('BreezWebhookBridgeService error: $e');
        }

          // Start local payment notification sync (OS notifications)
          try {
            await LocalNotificationService.initialize();
            await LocalNotificationService.requestPermissions();
            await PaymentNotificationSync.startListeningToPayments();
            LoggerService.info('PaymentNotificationSync started');
          } catch (e) {
            LoggerService.warn('PaymentNotificationSync start failed: $e');
          }

        // Background payment sync (non-blocking)
        _initializeBackgroundPaymentSync();
      } catch (e) {
        LoggerService.warn('Failed to auto-recover wallet: $e');
      }
    }
  } catch (e) {
    LoggerService.warn('Wallet recovery error: $e');
  }

  // Start payment retry service
  try {
    await PaymentRetryService.start();
    LoggerService.info('PaymentRetryService started');
  } catch (e) {
    LoggerService.warn('PaymentRetryService start error: $e');
  }
}

/// Background payment sync initialization
Future<void> _initializeBackgroundPaymentSync() async {
  try {
    await BackgroundPaymentSyncService().initialize();
    await BackgroundPaymentSyncService().startPeriodicSync();

    final pubkey = NostrProfileService().currentPubkey;
    if (pubkey != null) {
      await BackgroundPaymentSyncService().saveNostrPubkey(pubkey);
    }
    LoggerService.info('BackgroundPaymentSyncService started');
  } catch (e) {
    LoggerService.warn('BackgroundPaymentSyncService error: $e');
  }
}

/// Nostr services initialization (fully deferred, non-critical for startup)
Future<void> _initializeNostrServices() async {
  // A wallet with no Nostr identity gets the one derived from its recovery
  // phrase (also its Lightning address key). An existing one is kept.
  await ensureDerivedNostrIdentity();

  // Legacy NostrService
  try {
    await NostrService.init();
    LoggerService.info('NostrService (legacy) initialized');
  } catch (e) {
    LoggerService.warn('NostrService error: $e');
  }

  // NostrProfileService
  try {
    await NostrProfileService().init();
    LoggerService.info('NostrProfileService initialized');
  } catch (e) {
    LoggerService.warn('NostrProfileService error: $e');
  }

  // Event cache service
  try {
    await nostr_v2.EventCacheService().initialize();
    LoggerService.info('Nostr EventCacheService initialized');
  } catch (e) {
    LoggerService.warn('Nostr EventCacheService error: $e');
  }

  // Relay pool manager (already non-blocking pattern)
  try {
    nostr_v2.RelayPoolManager()
        .init()
        .then((_) {
          LoggerService.info('Nostr RelayPoolManager connected');

          FeedAggregator()
              .init(NostrProfileService().currentPubkey)
              .then((_) {
                FeedAggregator()
                    .fetchFeed(type: FeedType.global, limit: 30)
                    .then((posts) {
                      LoggerService.info(
                        'Pre-fetched ${posts.length} global feed posts',
                      );
                    })
                    .catchError((e) {
                      LoggerService.warn('Pre-fetch global feed error: $e');
                    });
              })
              .catchError((e) {
                LoggerService.warn('FeedAggregator init error: $e');
              });
        })
        .catchError((e) {
          LoggerService.warn('Nostr RelayPoolManager error: $e');
        });
  } catch (e) {
    LoggerService.warn('Nostr RelayPoolManager init error: $e');
  }
}

/// Other services initialization (lowest priority)
Future<void> _initializeOtherServices() async {
  // ContactService
  try {
    await ContactService.init();
    LoggerService.info('ContactService initialized');
  } catch (e) {
    LoggerService.warn('ContactService error: $e');
  }

  // NotificationService
  try {
    await NotificationService.init();
    LoggerService.info('NotificationService initialized');
  } catch (e) {
    LoggerService.warn('NotificationService error: $e');
  }

  // ProfileService
  try {
    await ProfileService.init();
    LoggerService.info('ProfileService initialized');
  } catch (e) {
    LoggerService.warn('ProfileService error: $e');
  }

  // Mark app as opened
  try {
    await AppStateService.markAppOpened();
    LoggerService.info('App marked as opened');
  } catch (e) {
    LoggerService.warn('markAppOpened error: $e');
  }

  LoggerService.info('Background initialization complete!');
}

class SabiWalletApp extends ConsumerWidget {
  const SabiWalletApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Check if user has created/restored a wallet using app state service
    final hasWallet = AppStateService.hasWallet;

    // Ensure auto-claim manager is started for wallets
    if (hasWallet) {
      try {
        ref.read(autoClaimManagerProvider);
        LoggerService.info('AutoClaimManager instantiated');
      } catch (e) {
        LoggerService.warn('Failed to instantiate AutoClaimManager: $e');
      }
    }

    // Sako (SMS ecash): link/share hand-over. Does nothing beyond keeping
    // the Android entry point disabled unless SABI_SAKO_BETA is on.
    ref.read(sakoInboundBootstrapProvider);

    // Watch the current locale
    final locale = ref.watch(languageProvider);
    LoggerService.debug('App State Check - hasWallet: $hasWallet');
    LoggerService.debug('Current locale: ${locale.languageCode}');

    return MaterialApp(
      debugShowCheckedModeBanner: false,

      // Localization setup
      localizationsDelegates: Localization.delegates,
      supportedLocales: Localization.supportedLocales,
      locale: locale,

      home:
          hasWallet
              ? const BiometricAuthScreen() // Wallet exists → PIN/biometrics → Home
              : const SplashScreen(), // No wallet → show onboarding
      routes: {


        '/home': (context) => const HomeScreen(),
        '/splash': (context) => const EntryScreen(),
        '/entry': (context) => const EntryScreen(),
      },
      theme: AppTheme.dark,
    );
  }
}
