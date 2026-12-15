// lib/services/breez_spark_service.dart
// Production-ready Breez SDK Spark (Nodeless) - Aligned with Official Docs
// https://sdk-doc-spark.breez.technology/

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:bip39/bip39.dart' as bip39;
import 'package:breez_sdk_spark_flutter/breez_sdk_spark.dart';
import 'package:encrypt/encrypt.dart' as encrypt_pkg;
import 'package:flutter/foundation.dart';
import 'package:sabi_wallet/services/rate_service.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';
import '../config/breez_config.dart';
import '../core/constants/lightning_address.dart';
import 'app_state_service.dart';
import 'payment_error_messages.dart';
import 'package:sabi_wallet/features/wallet/domain/wallet_rails.dart'
    show tokenRawAmount, tokenUnits;
import 'lightning_address_manager.dart';
import 'profile_service.dart';
import 'package:sabi_wallet/core/services/logger_service.dart';

/// Local wrapper class for payment history display
class PaymentRecord {
  final String id;
  final int amountSats;
  final int feeSats;
  final int paymentTime; // Unix timestamp in milliseconds from Breez SDK
  final String description;
  final String? bolt11;
  final String? txid;
  final bool isIncoming;

  /// SDK status of the payment. Null for records the app creates itself
  /// (e.g. recorded on-chain claims), which are always settled.
  final PaymentStatus? status;

  PaymentRecord({
    required this.id,
    required this.amountSats,
    this.feeSats = 0,
    required this.paymentTime,
    this.description = '',
    this.bolt11,
    this.txid,
    this.isIncoming = true,
    this.status,
  });
}

enum PendingPaymentStatus { pending, completed, failed }

class PendingPaymentRecord {
  final String id;
  final String recipientName;
  final String recipientIdentifier;
  final int amountSats;
  final DateTime startedAt;
  final PendingPaymentStatus status;
  final String? memo;

  const PendingPaymentRecord({
    required this.id,
    required this.recipientName,
    required this.recipientIdentifier,
    required this.amountSats,
    required this.startedAt,
    this.status = PendingPaymentStatus.pending,
    this.memo,
  });
}

/// Wallet health as reported by the SDK: sync result (SDK 0.28+) and
/// funds that left the balance and wait to be recovered on-chain (0.27+).
class WalletSyncStatus {
  final DateTime? lastSyncedAt;
  final SyncError? lastSyncError;
  final int recoverableFundsSats;

  const WalletSyncStatus({
    this.lastSyncedAt,
    this.lastSyncError,
    this.recoverableFundsSats = 0,
  });

  /// The latest sync could not reach the network.
  bool get isOffline => lastSyncError is SyncError_Network;

  /// The latest sync failed, so the shown balance may be out of date.
  bool get hasSyncError => lastSyncError != null;

  bool get hasRecoverableFunds => recoverableFundsSats > 0;
}

/// A failed Stable Balance (USD) conversion, from
/// [SdkEvent_StableBalanceConversionFailed]. The SDK retries on its own and
/// refunds sats that were already sent.
class StableBalanceFailure {
  final StableBalanceConversionKind kind;
  final String error;

  /// When the SDK retries; null when it will not retry on its own.
  final Duration? retryIn;

  const StableBalanceFailure({
    required this.kind,
    required this.error,
    this.retryIn,
  });
}

/// A send whose outcome is not known yet: it may still complete or fail.
/// Never retry it blindly (a new idempotency key could pay twice); check it
/// with [BreezSparkService.checkSendOutcome] instead.
class PaymentPendingException implements Exception {
  final String? paymentId;
  final String? invoice;

  const PaymentPendingException({this.paymentId, this.invoice});

  @override
  String toString() => BreezSparkService.paymentMayStillBeProcessingMessage;
}

/// A deposit claim that returned without claiming anything (SDK 0.23+).
class ClaimDeferredException implements Exception {
  final ClaimDeferredReason reason;

  const ClaimDeferredException(this.reason);

  @override
  String toString() => switch (reason) {
    ClaimDeferredReason_NoEarlyClaimAvailable() =>
      'A faster claim is not available yet. It usually opens up after the '
          'next confirmation (about 10 minutes).',
    ClaimDeferredReason_MaxFeeExceeded() =>
      'The fee went up since the quote. Please review the new fee.',
    ClaimDeferredReason_ProviderDeclined() =>
      'The faster claim was declined. You can still use the standard claim.',
  };
}

class BreezSparkService {
  static const _boxName = 'breez_spark_data';
  static late Box _box;
  static BreezSdk? _sdk;

  /// Test-only: replace the SDK with a fake (pass null to reset).
  @visibleForTesting
  static void debugSetSdk(BreezSdk? sdk) => _sdk = sdk;

  static final StreamController<PaymentRecord> _paymentStream =
      StreamController.broadcast();
  static final Map<String, PendingPaymentRecord> _pendingPayments = {};
  static StoredLightningAddress? _lightningAddressDetails;
  static StoredLightningAddress? get lightningAddressDetails =>
      _lightningAddressDetails;
  static final StreamController<List<PendingPaymentRecord>>
  _pendingPaymentsController =
      StreamController<List<PendingPaymentRecord>>.broadcast();
  static final Stream<List<PendingPaymentRecord>> _pendingPaymentsStream =
      Stream.multi((controller) {
        controller.add(_pendingPayments.values.toList());
        final sub = _pendingPaymentsController.stream.listen(controller.add);
        controller.onCancel = sub.cancel;
      }, isBroadcast: true);

  static Stream<List<PendingPaymentRecord>> get pendingPaymentsStream =>
      _pendingPaymentsStream;

  // DEBUG: Flag to allow app to work without SDK for development
  static bool _useMockSDK = false;

  // CRITICAL: Track if the Rust bridge was successfully initialized
  // This is set from main.dart during app startup
  static bool rustBridgeInitialized = false;

  static void _emitPendingPayments() {
    if (_pendingPaymentsController.isClosed) return;
    _pendingPaymentsController.add(_pendingPayments.values.toList());
  }

  static void _registerPendingPayment(PendingPaymentRecord record) {
    _pendingPayments[record.id] = record;
    _emitPendingPayments();
  }

  static void _removePendingPayment(String id) {
    if (_pendingPayments.remove(id) != null) {
      _emitPendingPayments();
    }
  }

  static final BigInt _msatThreshold = BigInt.from(999999);
  static final BigInt _msatPerSat = BigInt.from(1000);

  // Prevent double initialization
  static bool _isInitializing = false;
  static bool _persistenceInitialized = false;
  static bool get isInitialized => _sdk != null || _useMockSDK;

  static Stream<PaymentRecord> get paymentStream => _paymentStream.stream;

  // Balance polling
  static final StreamController<int> _balanceStream =
      StreamController.broadcast();
  static Stream<int> get balanceStream => _balanceStream.stream;
  static Timer? _balancePollingTimer;

  // Payment polling to detect new payments
  static Timer? _paymentPollingTimer;
  static String? _lastPaymentId;

  // SDK events are the primary source of balance/payment updates. Polling
  // below only runs as a slow safety net in case an event is missed.
  static const Duration _fallbackPollInterval = Duration(seconds: 30);
  static StreamSubscription<SdkEvent>? _eventSubscription;

  // Payment ids already sent to [paymentStream], so an event and the
  // fallback poll never report the same payment twice.
  static final Set<String> _emittedPaymentIds = <String>{};

  // Raw SDK payment updates (pending/succeeded/failed), used to follow a
  // send whose outcome is not known yet.
  static final StreamController<Payment> _sdkPaymentUpdates =
      StreamController.broadcast();

  /// Fires whenever wallet data changed (sync finished, payment settled,
  /// deposit changed). Screens refresh their providers on it.
  static final StreamController<void> _walletChanged =
      StreamController.broadcast();
  static Stream<void> get walletChanged => _walletChanged.stream;

  /// Fires when on-chain deposits were detected, claimed or left unclaimed.
  static final StreamController<void> _depositsChanged =
      StreamController.broadcast();
  static Stream<void> get depositsChanged => _depositsChanged.stream;

  static final StreamController<StableBalanceFailure> _stableBalanceFailures =
      StreamController.broadcast();
  static Stream<StableBalanceFailure> get stableBalanceFailures =>
      _stableBalanceFailures.stream;

  static WalletSyncStatus _syncStatus = const WalletSyncStatus();
  static WalletSyncStatus get currentSyncStatus => _syncStatus;
  static final StreamController<WalletSyncStatus> _syncStatusController =
      StreamController.broadcast();

  /// Current [WalletSyncStatus] first, then every change.
  static Stream<WalletSyncStatus> get syncStatusStream =>
      Stream.multi((controller) {
        controller.add(_syncStatus);
        final sub = _syncStatusController.stream.listen(controller.add);
        controller.onCancel = sub.cancel;
      }, isBroadcast: true);

  static void _setSyncStatus(WalletSyncStatus status) {
    // getBalance() runs often (many screens call it); only publish changes.
    if (status.lastSyncedAt == _syncStatus.lastSyncedAt &&
        status.lastSyncError == _syncStatus.lastSyncError &&
        status.recoverableFundsSats == _syncStatus.recoverableFundsSats) {
      return;
    }
    _syncStatus = status;
    if (!_syncStatusController.isClosed) _syncStatusController.add(status);
  }

  static void _updateSyncStatusFromInfo(GetInfoResponse info) {
    final syncedAt = info.lastSyncedAt;
    _setSyncStatus(
      WalletSyncStatus(
        lastSyncedAt:
            syncedAt == null
                ? _syncStatus.lastSyncedAt
                : DateTime.fromMillisecondsSinceEpoch(syncedAt.toInt() * 1000),
        lastSyncError: info.lastSyncError,
        recoverableFundsSats: info.recoverableFundsSats.toInt(),
      ),
    );
  }

  static void _notifyWalletChanged() {
    if (!_walletChanged.isClosed) _walletChanged.add(null);
  }

  /// Subscribe to SDK events (balance, payments, deposits, health).
  static void _startEventListener() {
    final sdk = _sdk;
    if (sdk == null) return;
    _eventSubscription?.cancel();
    _eventSubscription = sdk.addEventListener().listen(
      (event) {
        // An exception escaping the listener can break the SDK, so every
        // handler error is caught here.
        _handleSdkEvent(event).catchError((Object e) {
          LoggerService.warn('SDK event handler error ($event): $e');
        });
      },
      onError: (Object e) => LoggerService.warn('SDK event stream error: $e'),
    );
    LoggerService.debug('SDK event listener started');
  }

  static Future<void> _handleSdkEvent(SdkEvent event) async {
    switch (event) {
      case SdkEvent_Synced():
        await _refreshBalanceAndStatus();
        await _checkLatestPayment();
        _notifyWalletChanged();
      case SdkEvent_PaymentSucceeded(:final payment):
        _sdkPaymentUpdates.add(payment);
        _emitPayment(_toPaymentRecord(payment));
        await _refreshBalanceAndStatus();
        _notifyWalletChanged();
      case SdkEvent_PaymentPending(:final payment):
        _sdkPaymentUpdates.add(payment);
        _notifyWalletChanged();
      case SdkEvent_PaymentFailed(:final payment):
        _sdkPaymentUpdates.add(payment);
        await _refreshBalanceAndStatus();
        _notifyWalletChanged();
      case SdkEvent_PaymentMetadataUpdated():
        _notifyWalletChanged();
      case SdkEvent_NewDeposits() ||
          SdkEvent_UnclaimedDeposits() ||
          SdkEvent_ClaimedDeposits():
        if (!_depositsChanged.isClosed) _depositsChanged.add(null);
        _notifyWalletChanged();
      case SdkEvent_RecoverableFunds(:final recoverableFundsSats):
        _setSyncStatus(
          WalletSyncStatus(
            lastSyncedAt: _syncStatus.lastSyncedAt,
            lastSyncError: _syncStatus.lastSyncError,
            recoverableFundsSats: recoverableFundsSats.toInt(),
          ),
        );
      case SdkEvent_StableBalanceConversionFailed(
        :final conversion,
        :final error,
        :final retryInSecs,
      ):
        LoggerService.warn('Stable balance conversion failed ($conversion): $error');
        if (!_stableBalanceFailures.isClosed) {
          _stableBalanceFailures.add(
            StableBalanceFailure(
              kind: conversion,
              error: error,
              retryIn:
                  retryInSecs == null
                      ? null
                      : Duration(seconds: retryInSecs.toInt()),
            ),
          );
        }
      case SdkEvent_LightningAddressChanged(:final lightningAddress):
        await _cacheLightningAddress(
          lightningAddress == null
              ? null
              : _buildLightningAddressDetails(lightningAddress),
        );
      case SdkEvent_AutoOptimization() || SdkEvent_UnilateralExitStateChanged():
        break;
    }
  }

  /// Read the cached balance + health and publish both.
  static Future<void> _refreshBalanceAndStatus() async {
    final balance = await getBalance();
    if (!_balanceStream.isClosed) _balanceStream.add(balance);
  }

  /// Send a payment to [paymentStream] once.
  static void _emitPayment(PaymentRecord record) {
    if (!_emittedPaymentIds.add(record.id)) return;
    if (_emittedPaymentIds.length > 500) {
      _emittedPaymentIds.remove(_emittedPaymentIds.first);
    }
    _lastPaymentId = record.id;
    LoggerService.debug(
      'Payment ${record.isIncoming ? "received" : "sent"}: '
      '${record.amountSats} sats (${record.id})',
    );
    _paymentStream.add(record);
  }

  /// Report the newest payment if it was not reported yet. Used by the
  /// fallback poll and after a sync.
  static Future<void> _checkLatestPayment() async {
    final payments = await listPayments(limit: 1);
    if (payments.isEmpty) return;
    final latest = payments.first;
    if (_lastPaymentId == null) {
      // First look: remember it without notifying about old payments.
      _lastPaymentId = latest.id;
      _emittedPaymentIds.add(latest.id);
      return;
    }
    if (latest.id != _lastPaymentId) _emitPayment(latest);
  }

  // Fallback balance poll (events are the primary source).
  static void _startBalancePolling() {
    _balancePollingTimer?.cancel();
    _balancePollingTimer = Timer.periodic(_fallbackPollInterval, (_) async {
      try {
        await _refreshBalanceAndStatus();
      } catch (e) {
        LoggerService.warn('Balance polling error: $e');
      }
    });
  }

  // Fallback payment poll (events are the primary source).
  static void _startPaymentPolling() {
    _paymentPollingTimer?.cancel();
    // Remember the current newest payment so existing ones never notify.
    _checkLatestPayment().catchError((Object e) {
      LoggerService.warn('Initial payment check error: $e');
    });
    _paymentPollingTimer = Timer.periodic(_fallbackPollInterval, (_) async {
      try {
        await _checkLatestPayment();
      } catch (e) {
        LoggerService.warn('Payment polling error: $e');
      }
    });
  }

  // Stop balance polling
  static void stopBalancePolling() {
    _balancePollingTimer?.cancel();
  }

  // Stop payment polling
  static void stopPaymentPolling() {
    _paymentPollingTimer?.cancel();
  }

  // Key for storing Hive encryption key in secure storage
  static const _hiveEncryptionKeyName = 'breez_spark_hive_encryption_key';
  static const FlutterSecureStorage _secureStorage = FlutterSecureStorage();
  static const String _stableBalanceStorageKey = 'stable_balance_active';
  // Known token identifiers used by the app (kept in sync with SDK config)
  static const String usdbTokenIdentifier =
      'btkn1xgrvjwey5ngcagvap2dzzvsy4uk8ua9x69k82dwvt5e7ef9drm9qztux87';

  /// USDT token on Spark mainnet. TODO(usdt): UNVERIFIED. This id is the
  /// "USDT" token listed on sparkscan.io (8 decimals, 1B supply minted 2 Dec
  /// 2025 by an unidentified issuer). No Tether, Breez, Flashnet or Spark
  /// source confirms it is Tether-issued, and Flashnet's Orchestra route list
  /// only knows spark:BTC and spark:USDB. Do not set [usdtVerified] until the
  /// issuer is confirmed; swap the id here when an official one exists.
  static const String usdtTokenIdentifier =
      'btkn1pt7c3zzyu8rf9wrqc45sh0zv757jlx42w4ry6jurkkuxuq8uc52s8xh0dl';

  /// Ticker the token metadata must report, a guard against a wrong id.
  static const String usdtTicker = 'USDT';

  /// Flip to true only after [usdtTokenIdentifier] is confirmed official.
  /// While false the USDT wallet is not shown anywhere in the app.
  static const bool usdtVerified = false;

  /// Whether the USDT wallet is shown.
  static bool get usdtRailEnabled => usdtVerified;

  // ============================================================================
  // STEP 1: Initialize Hive persistence
  // ============================================================================
  static Future<void> initPersistence() async {
    if (_persistenceInitialized) {
      return;
    }
    // Hive.initFlutter() is now called globally in main() to avoid race conditions
    final key = await _getEncryptionKey();
    _box = await Hive.openBox(_boxName, encryptionCipher: HiveAesCipher(key));
    _persistenceInitialized = true;
    LoggerService.info('Breez Spark persistence initialized');
  }

  /// Get the Hive encryption key, generating and persisting it if needed.
  /// CRITICAL: The key must be stored in secure storage to persist across app restarts.
  /// Without this, the mnemonic stored in Hive would be unreadable after app restart.
  static Future<List<int>> _getEncryptionKey() async {
    try {
      // Try to read existing key from secure storage
      final existingKey = await _secureStorage.read(
        key: _hiveEncryptionKeyName,
      );
      if (existingKey != null && existingKey.isNotEmpty) {
        // Decode the stored key (stored as base64)
        final bytes = base64Decode(existingKey);
        if (bytes.length == 32) {
          LoggerService.debug(
            'Using existing Hive encryption key from secure storage',
          );
          return bytes;
        }
      }

      // No existing key found - generate a new one
      LoggerService.debug('Generating new Hive encryption key...');
      final newKey = encrypt_pkg.Key.fromLength(32).bytes;

      // Store the key in secure storage for future use
      final keyBase64 = base64Encode(newKey);
      await _secureStorage.write(key: _hiveEncryptionKeyName, value: keyBase64);
      LoggerService.info('Hive encryption key saved to secure storage');

      return newKey;
    } catch (e) {
      LoggerService.error('Error getting encryption key: $e');
      // Fallback to generating a new key (will cause data loss if previous data exists)
      return encrypt_pkg.Key.fromLength(32).bytes;
    }
  }

  /// Persist and (if possible) apply Stable Balance user preference.
  /// Writes to secure storage and attempts to update the SDK user settings.
  static Future<void> setStableBalanceActive(bool active) async {
    await _secureStorage.write(key: _stableBalanceStorageKey, value: active.toString());

    if (_sdk == null || _useMockSDK) {
      LoggerService.debug('SDK not initialized; stable balance pref saved for later: $active');
      return;
    }
    // Apply now, both ways. Previously this was deferred to the next start,
    // and turning it off never reached the SDK (which persists the setting
    // itself), so conversions kept running.
    await _applyStableBalancePreference(active);
  }

  static Future<void> _applyStableBalancePreference(bool active) async {
    await _sdk!.updateUserSettings(
      request: UpdateUserSettingsRequest(
        stableBalanceActiveLabel:
            active
                ? const StableBalanceActiveLabel.set_(label: 'USDB')
                : const StableBalanceActiveLabel.unset(),
      ),
    );
    LoggerService.info('Stable balance ${active ? "enabled (USDB)" : "disabled"} in SDK');
  }

  // ============================================================================
  // STEP 2: Initialize Spark SDK
  // ============================================================================
  static Future<void> initializeSparkSDK({
    String? mnemonic,
    bool isRestore = false,
  }) async {
    try {
      // CRITICAL: Check if Rust bridge was initialized successfully
      if (!rustBridgeInitialized) {
        throw StateError(
          'Error creating wallet: Rust bridge not initialized. '
          'The native library failed to load. This is usually caused by:\n'
          '1. Missing native library in the build\n'
          '2. Architecture mismatch (e.g., x86 vs ARM)\n'
          '3. Build configuration issues\n\n'
          'Please try reinstalling the app or contact support.',
        );
      }

      if (isInitialized && !isRestore) {
        LoggerService.info('Spark SDK already initialized');
        return;
      }

      if (_isInitializing && !isRestore) {
        LoggerService.warn('SDK initialization already in progress');
        return;
      }

      _isInitializing = true;

      // Use the given seed (create/restore flows). Without one, reuse the
      // stored seed: generating a new one here would overwrite an existing
      // wallet's seed (e.g. "create wallet" tapped again on EntryScreen).
      // Only when none is stored, create a new 12-word (128-bit) seed,
      // matching WalletCreationHelper.
      final storedMnemonic = _box.get('mnemonic') as String?;
      final seedMnemonic =
          mnemonic ??
          ((storedMnemonic != null && storedMnemonic.trim().isNotEmpty)
              ? storedMnemonic
              : bip39.generateMnemonic(strength: 128));
      if (mnemonic == null && seedMnemonic == storedMnemonic) {
        LoggerService.debug('No seed passed; reusing the stored wallet seed');
      }
      await _box.put('mnemonic', seedMnemonic);
      LoggerService.debug('Mnemonic stored to Hive');

      // Get storage directory (use getApplicationDocumentsDirectory)
      final appDir = await getApplicationDocumentsDirectory();
      final storageDir = '${appDir.path}/breez_spark';
      await Directory(storageDir).create(recursive: true);
      LoggerService.debug('Storage directory: $storageDir');

      // Fetch API key (local override preferred)
      final apiKey = await BreezConfig.apiKey;
      LoggerService.debug('Breez API key loaded');

      // Connect to SDK (Bitcoin mainnet) - WRAPPED IN TRY/CATCH
      try {
        LoggerService.debug('Attempting to connect to Breez Spark SDK...');
        // Start from the SDK's own defaults so fields added in future SDK
        // releases get sane values. Fields below are pinned to keep the
        // behaviour this app had on SDK 0.13.4.
        final defaults = defaultConfig(network: Network.mainnet);
        _sdk = await connect(
          request: ConnectRequest(
            config: Config(
              apiKey: apiKey,
              network: Network.mainnet, // Bitcoin mainnet (no testnet)
              syncIntervalSecs: 15,
              preferSparkOverLightning: true,
              useDefaultExternalInputParsers: true,
              privateEnabledDefault: true,
              // Kept null (as on 0.13.4): AutoClaimManager decides deposit
              // claims itself. The SDK default would auto-claim at
              // 1 sat/vB + 0.1%, racing the app's own claim logic.
              maxDepositClaimFee: null,
              // Kept null (as on 0.13.4): no Breez real-time sync server.
              realTimeSyncServerUrl: null,
              // 0.15.0 split OptimizationConfig into leaf + token configs.
              leafOptimizationConfig: const LeafOptimizationConfig(
                autoEnabled: true,
                multiplicity: 1,
              ),
              tokenOptimizationConfig: defaults.tokenOptimizationConfig,
              exitChainAutoFetchEnabled: defaults.exitChainAutoFetchEnabled,
              watchtowerFeeLadderEnabled: defaults.watchtowerFeeLadderEnabled,
              sparkConfig: defaults.sparkConfig,
              // true = normal mobile mode (false is the server-mode profile).
              backgroundTasksEnabled: true,
              lnurlDomain: lightningAddressDomain,
              // Stable Balance configuration (USDB for USD stability against BTC volatility)
              stableBalanceConfig: StableBalanceConfig(
                tokens: [
                  StableBalanceToken(
                    label: 'USDB',
                    tokenIdentifier: usdbTokenIdentifier,
                  ),
                ],
                defaultActiveLabel: null, // Opt-in via UI toggle for clean UX
                thresholdSats: null, // Use protocol minimum
                maxSlippageBps: null, // Use default 10 bps (0.1%)
              ),
              // Required by SDK: limit concurrent claim operations (default 4)
              maxConcurrentClaims: 4,
            ),
            seed: Seed.mnemonic(mnemonic: seedMnemonic),
            storageDir: storageDir,
          ),
        );
        LoggerService.info('Connected to Breez Spark SDK successfully');
      } catch (e) {
        if (e.toString().contains('libbreez_sdk_spark_flutter.so') ||
            e.toString().contains('dynamic library') ||
            e.toString().contains('Failed to load')) {
          // Native library missing - use mock SDK for development/testing
          LoggerService.warn('Native library not found, using mock SDK: $e');
          _useMockSDK = true;
          _sdk = null; // Don't set SDK, but mark as using mock
          // Continue with mock SDK initialization
        } else {
          _sdk = null;
          LoggerService.error('SDK connect() failed: $e');
          rethrow;
        }
      }

      // VALIDATE API KEY: Call getInfo() immediately to ensure SDK is working (if not using mock)
      if (!_useMockSDK) {
        try {
          LoggerService.debug('Validating SDK connection with getInfo()...');
          final info = await _sdk!.getInfo(request: GetInfoRequest());
          LoggerService.info(
            'API validation SUCCESS - Balance: ${info.balanceSats} sats',
          );
        } catch (e) {
          _sdk = null;
          LoggerService.error('API validation FAILED: $e');
          rethrow;
        }
      } else {
        LoggerService.info('Using mock SDK - skipping API validation');
      }

      // Bootstrap liquidity
      try {
        await bootstrap();
      } catch (e) {
        LoggerService.warn('Bootstrap failed (non-critical): $e');
      }

      // Mark onboarding as complete and save wallet initialization timestamp
      await _box.put('has_completed_onboarding', true);
      await _box.put(
        'wallet_initialized_at',
        DateTime.now().millisecondsSinceEpoch,
      );

      // Mark wallet as created in app state
      await AppStateService.markWalletCreated();

      LoggerService.debug('ONBOARDING FLAG SAVED, WILL NEVER SHOW AGAIN');
      LoggerService.info('Wallet state saved to AppStateService');

      // SDK events drive balance/payment updates; the polls are a slow
      // safety net only.
      if (!_useMockSDK) _startEventListener();
      _startPaymentPolling();
      _isInitializing = false;
      _startBalancePolling();
      // Publish the first balance + sync health right away.
      unawaited(
        _refreshBalanceAndStatus().catchError((Object e) {
          LoggerService.warn('Initial balance refresh error: $e');
        }),
      );

      await _syncLightningAddress();

      LoggerService.info('SPARK SDK INITIALIZED ✅✅✅');
    } catch (e) {
      _isInitializing = false;
      _sdk = null;
      LoggerService.error('SDK init failed: $e');
      rethrow;
    }
      // Re-apply the saved Stable Balance preference, both ways. Re-applying
      // "off" also heals wallets where an earlier build never sent it.
      try {
        final saved = await _secureStorage.read(key: _stableBalanceStorageKey);
        if (saved != null && !_useMockSDK && _sdk != null) {
          await _applyStableBalancePreference(saved == 'true');
        }
      } catch (e) {
        LoggerService.warn('Failed to apply stable-balance pref to SDK: $e');
      }
  }

  // ============================================================================
  // Bootstrap Liquidity (0-sat invoice for channel opening)
  // ============================================================================
  static Future<void> bootstrap() async {
    if (_sdk == null) throw Exception('SDK not initialized');
    try {
      LoggerService.debug('Bootstrapping liquidity...');
      final response = await _sdk!.receivePayment(
        request: ReceivePaymentRequest(
          paymentMethod: ReceivePaymentMethod.bolt11Invoice(
            description: 'Bootstrap',
            amountSats: BigInt.zero,
          ),
        ),
      );
      LoggerService.info('Bootstrap: ${LoggerService.mask(response.paymentRequest)}');
    } catch (e) {
      LoggerService.warn('Bootstrap error: $e');
    }
  }

  // ============================================================================
  // Get Balance (lightning balance in sats)
  // ============================================================================
  static Future<int> getBalance() async {
    // Guard: ensure SDK is initialized or using mock
    if (_sdk == null && !_useMockSDK) {
      LoggerService.debug('SDK not initialized yet - returning 0 balance');
      return 0; // Return safe default instead of throwing
    }

    // Return mock balance if using mock SDK
    if (_useMockSDK) {
      LoggerService.debug('Balance: 100000 sats (mock)');
      return 100000;
    }

    try {
      // Read the SDK's cached balance. The SDK keeps it fresh with its own
      // background sync and tells us via SdkEvent.synced. (ensureSynced:true
      // only waits for the *initial* sync; it never forced a fresh sync.)
      final info = await _sdk!
          .getInfo(request: GetInfoRequest(ensureSynced: false))
          .timeout(const Duration(seconds: 5));
      _updateSyncStatusFromInfo(info);

      // balanceSats is already in sats (not msat)
      final balanceSats = info.balanceSats.toInt();
      _lastKnownBalance = balanceSats;
      return balanceSats;
    } catch (e) {
      LoggerService.error('Get balance error: $e');
      // Keep the last known balance instead of flashing 0 sats.
      return _lastKnownBalance;
    }
  }

  static int _lastKnownBalance = 0;

  /// USDB stable balance in dollars, read from the SDK's token balances.
  /// 0 when the wallet holds no USDB; null when the SDK is not ready or the
  /// balance cannot be read (callers show "unavailable", not 0).
  static Future<double?> getUsdbBalance() =>
      _tokenBalanceUnits(usdbTokenIdentifier, 'USDB');

  /// USDT balance in dollars: a plain held Spark token, separate from Stable
  /// Balance. Same contract as [getUsdbBalance]. Decimals come from the
  /// token metadata the SDK returns, never hardcoded.
  static Future<double?> getUsdtBalance() =>
      _tokenBalanceUnits(usdtTokenIdentifier, 'USDT');

  static Future<double?> _tokenBalanceUnits(
    String tokenIdentifier,
    String label,
  ) async {
    final sdk = _sdk;
    if (sdk == null) return null;
    try {
      final info = await sdk
          .getInfo(request: GetInfoRequest(ensureSynced: false))
          .timeout(const Duration(seconds: 5));
      final token = info.tokenBalances[tokenIdentifier];
      if (token == null) return 0;
      return tokenUnits(token.balance, token.tokenMetadata.decimals);
    } catch (e) {
      LoggerService.warn('Get $label balance error: ${e.runtimeType}');
      return null;
    }
  }

  // ============================================================================
  // Lightning address helpers
  // ============================================================================

  /// Sync lightning address - fetches existing or auto-registers new one.
  /// This is called during SDK initialization to ensure user always has an address.
  static Future<void> _syncLightningAddress() async {
    try {
      // First, try to fetch existing lightning address from SDK
      final existingAddress = await fetchLightningAddress();

      if (existingAddress != null) {
        LoggerService.info(
          'Lightning address already registered: ${LoggerService.mask(existingAddress.address)}',
        );
        return;
      }

      // No address registered - auto-register a new one
      LoggerService.debug('No lightning address found, auto-registering...');
      await _autoRegisterLightningAddress();
    } catch (e) {
      LoggerService.warn('Lightning address sync failed: $e');
      // Try auto-registration as fallback
      try {
        await _autoRegisterLightningAddress();
      } catch (regError) {
        LoggerService.warn('Auto-registration also failed: $regError');
      }
    }
  }

  /// Automatically register a lightning address with a random username.
  /// Retries with alternative usernames if the first one is taken.
  static Future<StoredLightningAddress?> _autoRegisterLightningAddress() async {
    if (_sdk == null) {
      LoggerService.warn('Cannot auto-register: SDK not initialized');
      return null;
    }

    // Generate initial random username
    String username = LightningAddressManager.generateRandomUsername();
    LoggerService.debug('Generated username: ${LoggerService.mask(username)}');

    // Try to register with retries for taken usernames
    const maxAttempts = 5;
    for (int attempt = 1; attempt <= maxAttempts; attempt++) {
      try {
        // Check availability first
        final isAvailable = await checkLightningAddressAvailability(username);

        if (!isAvailable) {
          LoggerService.warn(
            'Username ${LoggerService.mask(username)} is taken, generating alternative...',
          );
          username = LightningAddressManager.generateRandomUsername();
          continue;
        }

        // Register the address
        final address = await registerLightningAddress(
          username: username,
          description: 'Receive sats via Sabi Wallet',
        );

        // Save to secure storage
        await LightningAddressManager.saveRegisteredAddress(
          username: username,
          fullAddress: address.address,
        );

        LoggerService.info('Auto-registered lightning address: ${LoggerService.mask(address.address)}');
        return address;
      } catch (e) {
        LoggerService.warn('Registration attempt $attempt failed: $e');
        if (attempt < maxAttempts) {
          username = LightningAddressManager.generateRandomUsername();
        }
      }
    }

    LoggerService.error(
      'Failed to auto-register lightning address after $maxAttempts attempts',
    );
    return null;
  }

  static Future<StoredLightningAddress?> fetchLightningAddress() async {
    if (_sdk == null) {
      LoggerService.error('SDK not initialized - cannot fetch Lightning address');
      throw Exception('SDK not initialized');
    }
    try {
      final info = await _sdk!.getLightningAddress();
      final details = info == null ? null : _buildLightningAddressDetails(info);
      await _cacheLightningAddress(details);
      return details;
    } catch (e) {
      LoggerService.error('Fetch Lightning address failed: $e');
      rethrow;
    }
  }

  static Future<bool> checkLightningAddressAvailability(String username) async {
    if (_sdk == null) {
      LoggerService.error('SDK not initialized - cannot check Lightning address');
      throw Exception('SDK not initialized');
    }
    final request = CheckLightningAddressRequest(username: username);
    final available = await _sdk!.checkLightningAddressAvailable(
      request: request,
    );
    LoggerService.debug('Lightning username ${LoggerService.mask(username)} available: $available');
    return available;
  }

  static Future<StoredLightningAddress> registerLightningAddress({
    required String username,
    String? description,
  }) async {
    if (_sdk == null) {
      LoggerService.error('SDK not initialized - cannot register Lightning address');
      throw Exception('SDK not initialized');
    }
    final desc =
        description ?? 'Receive payments via Sabi wallet for $username';
    final request = RegisterLightningAddressRequest(
      username: username,
      description: desc,
    );
    final info = await _sdk!.registerLightningAddress(request: request);
    final details = _buildLightningAddressDetails(info);
    await _cacheLightningAddress(details);
    LoggerService.info('Lightning address registered: ${LoggerService.mask(details.address)}');
    return details;
  }

  static Future<void> deleteLightningAddress() async {
    if (_sdk == null) {
      LoggerService.error('SDK not initialized - cannot delete Lightning address');
      throw Exception('SDK not initialized');
    }
    await _sdk!.deleteLightningAddress();
    await _cacheLightningAddress(null);
    LoggerService.debug('Lightning address deleted');
  }

  static Future<LnurlReceiveMetadata?> fetchLnurlReceiveMetadata(
    String paymentId,
  ) async {
    if (_sdk == null) {
      LoggerService.error('SDK not initialized - cannot fetch LNURL metadata');
      throw Exception('SDK not initialized');
    }
    final response = await _sdk!.getPayment(
      request: GetPaymentRequest(paymentId: paymentId),
    );
    final details = response.payment.details;
    if (details case PaymentDetails_Lightning lightningDetails) {
      return lightningDetails.lnurlReceiveMetadata;
    }
    return null;
  }

  static StoredLightningAddress _buildLightningAddressDetails(
    LightningAddressInfo info,
  ) {
    return StoredLightningAddress(
      address: info.lightningAddress,
      username: info.username,
      description: info.description,
      // SDK lnurl is a structured object; store its string representation
      lnurl: info.lnurl.toString(),
    );
  }

  static Future<void> _cacheLightningAddress(
    StoredLightningAddress? details,
  ) async {
    _lightningAddressDetails = details;
    await ProfileService.updateLightningAddress(details);
  }

  // ============================================================================
  // Create Invoice (Receive Payment) - EXACT DOCS FORMAT
  // ============================================================================
  static Future<String> createInvoice({
    required int sats,
    String memo = '',
  }) async {
    // Guard: ensure SDK is initialized
    if (_sdk == null) {
      LoggerService.error('SDK not initialized - cannot create invoice');
      throw Exception('SDK not initialized');
    }
    try {
      LoggerService.debug('Creating invoice: $sats sats');

      // EXACT format from docs
      final method = ReceivePaymentMethod.bolt11Invoice(
        description: memo,
        amountSats: BigInt.from(sats),
      );
      final req = ReceivePaymentRequest(paymentMethod: method);
      final response = await _sdk!.receivePayment(request: req);

      LoggerService.info('Invoice: ${LoggerService.mask(response.paymentRequest)}');
      // No balance polling needed: SdkEvent.paymentSucceeded updates the
      // balance and paymentStream when this invoice is paid.
      return response.paymentRequest; // Returns bolt11 string
    } catch (e) {
      LoggerService.error('Invoice creation failed: $e');
      rethrow;
    }
  }

  /// Create a token (e.g., USDB) receive invoice using Spark invoices.
  /// Converts sats -> token fractional amount using live BTC->USD rate and token decimals.
  static Future<String> createTokenInvoice({
    required int sats,
    required String tokenIdentifier,
    String memo = '',
  }) async {
    if (_sdk == null) {
      LoggerService.error('SDK not initialized - cannot create token invoice');
      throw Exception('SDK not initialized');
    }

    try {
      // Convert sats -> BTC -> USD
      final usd = await RateService.satsToUsd(sats);

      // Fetch token metadata to get decimals
      final metaResp = await _sdk!.getTokensMetadata(
        request: GetTokensMetadataRequest(tokenIdentifiers: [tokenIdentifier]),
      );
      final meta = metaResp.tokensMetadata.isNotEmpty ? metaResp.tokensMetadata.first : null;
      final decimals = meta?.decimals ?? 2;

      // Convert USD amount to token fractional units
      final fractionalAmount = BigInt.from((usd * pow(10, decimals)).round());

      final method = ReceivePaymentMethod.sparkInvoice(
        amount: fractionalAmount,
        tokenIdentifier: tokenIdentifier,
        description: memo,
      );

      final req = ReceivePaymentRequest(paymentMethod: method);
      final response = await _sdk!.receivePayment(request: req);

      LoggerService.info('Token invoice created: ${LoggerService.mask(response.paymentRequest)}');
      return response.paymentRequest;
    } catch (e) {
      LoggerService.error('Token invoice creation failed: $e');
      rethrow;
    }
  }

  /// Spark invoice for exactly [units] of a token (e.g. 12.5 USDT). The raw
  /// amount uses the decimals from the token metadata, so no exchange rate is
  /// involved. With [expectedTicker] the call fails if the metadata reports a
  /// different ticker (guards against a wrong token id).
  static Future<String> createTokenInvoiceForUnits({
    required double units,
    required String tokenIdentifier,
    String? expectedTicker,
    String memo = '',
  }) async {
    final sdk = _sdk;
    if (sdk == null) {
      LoggerService.error('SDK not initialized - cannot create token invoice');
      throw Exception('SDK not initialized');
    }
    if (units <= 0) throw ArgumentError('Amount must be above zero');
    try {
      final metaResp = await sdk.getTokensMetadata(
        request: GetTokensMetadataRequest(tokenIdentifiers: [tokenIdentifier]),
      );
      if (metaResp.tokensMetadata.isEmpty) {
        throw Exception('Token not found on Spark');
      }
      final meta = metaResp.tokensMetadata.first;
      if (expectedTicker != null &&
          meta.ticker.toUpperCase() != expectedTicker.toUpperCase()) {
        throw Exception('Unexpected token ${meta.ticker}');
      }
      final response = await sdk.receivePayment(
        request: ReceivePaymentRequest(
          paymentMethod: ReceivePaymentMethod.sparkInvoice(
            amount: tokenRawAmount(units, meta.decimals),
            tokenIdentifier: tokenIdentifier,
            description: memo,
          ),
        ),
      );
      LoggerService.info(
        'Token invoice created: ${LoggerService.mask(response.paymentRequest)}',
      );
      return response.paymentRequest;
    } catch (e) {
      LoggerService.error('Token invoice creation failed: ${e.runtimeType}');
      rethrow;
    }
  }

  // ============================================================================
  // Prepare Send Payment (for showing confirmation before sending)
  // ============================================================================
  static Future<PrepareSendPaymentResponse> prepareSendPayment(
    String identifier,
  ) async {
    // Guard: ensure SDK is initialized
    if (_sdk == null) {
      LoggerService.error('SDK not initialized - cannot prepare payment');
      throw Exception('SDK not initialized');
    }
    try {
      LoggerService.debug('Preparing payment for: ${LoggerService.mask(identifier)}');

      final prepReq = PrepareSendPaymentRequest(
        paymentRequest: PaymentRequest.input(input: identifier),
        amount: null,
      );
      final prepResponse = await _sdk!.prepareSendPayment(request: prepReq);

      LoggerService.info('Payment prepared successfully');
      return prepResponse;
    } catch (e) {
      LoggerService.error('Prepare payment failed: $e');
      rethrow;
    }
  }

  // ============================================================================
  // Send Payment - EXACT DOCS FORMAT
  // ============================================================================
  static Future<Map<String, dynamic>> sendPayment(
    String identifier, {
    int? sats,
    String comment = '',
    String? recipientName,
  }) async {
    // Guard: ensure SDK is initialized
    if (_sdk == null) {
      LoggerService.error('SDK not initialized - cannot send payment');
      throw Exception('SDK not initialized');
    }
    final pendingId = const Uuid().v4();
    final pendingAmountSats = sats ?? 0;
    _registerPendingPayment(
      PendingPaymentRecord(
        id: pendingId,
        recipientName: recipientName ?? identifier,
        recipientIdentifier: identifier,
        amountSats: pendingAmountSats,
        startedAt: DateTime.now(),
        memo: comment.isEmpty ? null : comment,
      ),
    );
    // Known once prepared: lets a send whose outcome is unknown be looked up.
    String? invoice;
    try {
      LoggerService.debug('Sending to: ${LoggerService.mask(identifier)}');

      // Step 1: Prepare (with timeout guard)
      final prepReq = PrepareSendPaymentRequest(
        paymentRequest: PaymentRequest.input(input: identifier),
        amount: sats != null ? BigInt.from(sats) : null,
      );
      final prepResponse = await _sdk!
          .prepareSendPayment(request: prepReq)
          .timeout(const Duration(seconds: 10));
      if (prepResponse.paymentMethod
          case SendPaymentMethod_Bolt11Invoice(:final invoiceDetails)) {
        invoice = invoiceDetails.invoice.bolt11;
      }

      // Step 2: Send with options (with timeout guard)
      final options = SendPaymentOptions.bolt11Invoice(
        preferSpark: false,
        completionTimeoutSecs: 30,
      );
      final sendReq = SendPaymentRequest(
        prepareResponse: prepResponse,
        options: options,
        idempotencyKey: const Uuid().v4(),
      );
      final sendResponse = await _sdk!.sendPayment(request: sendReq).timeout(
            const Duration(seconds: 45),
          );

      // After completionTimeoutSecs the SDK returns the payment still
      // pending instead of failing. Treating that as "sent" would let
      // callers (VTU, P2P, ...) deliver for a payment that may yet fail.
      var payment = sendResponse.payment;
      if (payment.status == PaymentStatus.pending) {
        LoggerService.debug('Payment ${payment.id} still pending, following it...');
        final status = await checkSendOutcome(
          paymentId: payment.id,
          invoice: invoice,
          waitFor: const Duration(seconds: 30),
        );
        if (status == PaymentStatus.failed) {
          throw Exception('Payment failed');
        }
        if (status != PaymentStatus.completed) {
          throw PaymentPendingException(paymentId: payment.id, invoice: invoice);
        }
        payment = (await _sdk!.getPayment(
          request: GetPaymentRequest(paymentId: payment.id),
        )).payment;
      } else if (payment.status == PaymentStatus.failed) {
        throw Exception('Payment failed');
      }

      LoggerService.info('Payment sent: ${payment.id}');

      // Update balance immediately after send
      await _refreshBalanceAndStatus();

      return {
        'payment': payment,
        'amount': payment.amount,
        'fees': payment.fees,
      };
    } on TimeoutException catch (e) {
      LoggerService.error('Send timed out: $e');
      // The SDK call is not cancelled by .timeout(); the payment may still
      // complete. Never invite a blind retry (new idempotency key = double pay).
      // For an invoice, ask the SDK once before giving up (SDK 0.28.4+).
      if (invoice != null) {
        final status = await checkSendOutcome(invoice: invoice);
        if (status == PaymentStatus.completed) {
          await _refreshBalanceAndStatus();
          return {'payment': null, 'amount': BigInt.from(sats ?? 0), 'fees': BigInt.zero};
        }
        if (status == PaymentStatus.failed) throw Exception('Payment failed');
      }
      throw PaymentPendingException(invoice: invoice);
    } catch (e) {
      LoggerService.error('Send failed: $e');
      rethrow;
    } finally {
      _removePendingPayment(pendingId);
    }
  }

  /// Find out how a send ended: [PaymentStatus.completed], [PaymentStatus.failed],
  /// or [PaymentStatus.pending] / null while still unknown.
  ///
  /// Uses the local payment record (by [paymentId]), the SDK's Lightning
  /// send status lookup (by [invoice], SDK 0.28.4+) and payment events.
  /// With [waitFor] it keeps watching until the outcome is known or the time
  /// is up; without it, it checks once.
  static Future<PaymentStatus?> checkSendOutcome({
    String? paymentId,
    String? invoice,
    Duration? waitFor,
  }) async {
    final sdk = _sdk;
    if (sdk == null || (paymentId == null && invoice == null)) return null;

    Future<PaymentStatus?> checkOnce() async {
      if (paymentId != null) {
        try {
          final status = (await sdk.getPayment(
            request: GetPaymentRequest(paymentId: paymentId),
          )).payment.status;
          if (status != PaymentStatus.pending) return status;
        } catch (e) {
          LoggerService.warn('getPayment($paymentId) failed: $e');
        }
      }
      if (invoice != null) {
        try {
          final response = await sdk.fetchLightningSendStatus(
            request: FetchLightningSendStatusRequest(invoice: invoice),
          );
          if (response.status != null) return response.status;
        } catch (e) {
          LoggerService.warn('fetchLightningSendStatus failed: $e');
        }
      }
      return paymentId != null ? PaymentStatus.pending : null;
    }

    final first = await checkOnce();
    if (waitFor == null || first == PaymentStatus.completed || first == PaymentStatus.failed) {
      return first;
    }

    // Watch events for this payment, and re-check every few seconds.
    final done = Completer<PaymentStatus?>();
    StreamSubscription<Payment>? sub;
    if (paymentId != null) {
      sub = _sdkPaymentUpdates.stream.listen((p) {
        if (p.id == paymentId && p.status != PaymentStatus.pending && !done.isCompleted) {
          done.complete(p.status);
        }
      });
    }
    final ticker = Timer.periodic(const Duration(seconds: 5), (_) async {
      final status = await checkOnce();
      if ((status == PaymentStatus.completed || status == PaymentStatus.failed) &&
          !done.isCompleted) {
        done.complete(status);
      }
    });
    try {
      return await done.future.timeout(waitFor, onTimeout: () => first);
    } finally {
      ticker.cancel();
      await sub?.cancel();
    }
  }

  // ============================================================================
  // List Payments
  // ============================================================================
  static Future<List<PaymentRecord>> listPayments({int limit = 50}) async {
    // Guard: ensure SDK is initialized or using mock
    if (_sdk == null && !_useMockSDK) {
      LoggerService.debug('SDK not initialized yet - returning empty payments list');
      return []; // Return safe default instead of throwing
    }

    // Return empty list if using mock SDK
    if (_useMockSDK) {
      LoggerService.debug('Total payments: 0 (mock)');
      return [];
    }

    try {
      final response = await _sdk!.listPayments(
        request: ListPaymentsRequest(limit: limit),
      );

      // Per-payment debug logging removed: this now also runs from SDK
      // events and the fallback poll.
      return response.payments.map(_toPaymentRecord).toList();
    } catch (e) {
      LoggerService.error('List payments error: $e');
      return [];
    }
  }

  static PaymentRecord _toPaymentRecord(Payment p) {
    final amountSats =
        p.amount > BigInt.zero
            ? _toSats(p.amount)
            : _extractAmountFromDetails(p.details, p.amount);
    return PaymentRecord(
      id: p.id,
      amountSats: amountSats,
      feeSats: _toSats(p.fees),
      paymentTime: _timestampToMillis(p.timestamp),
      description: _extractDescription(p.details),
      bolt11: _extractInvoice(p.details),
      txid: _extractOnchainTxId(p.details),
      isIncoming: p.paymentType == PaymentType.receive,
      status: p.status,
    );
  }

  // Helper to safely extract description from PaymentDetails sealed class
  static String _extractDescription(PaymentDetails? details) {
    if (details == null) return '';
    // Just return empty for now - description is in Payment.details
    return '';
  }

  // Helper to safely extract invoice from PaymentDetails sealed class
  static String? _extractInvoice(PaymentDetails? details) {
    if (details == null) return null;
    // Invoice info is in the sealed class variants
    // For now return null - actual invoice is from payment request
    return null;
  }

  // Helper to extract the on-chain transaction id from PaymentDetails.
  // Only withdrawals and deposits have one; Lightning/Spark payments return
  // null (their 64-hex payment hash is NOT a Bitcoin txid).
  static String? _extractOnchainTxId(PaymentDetails? details) {
    return switch (details) {
      PaymentDetails_Withdraw(:final txId) => txId,
      PaymentDetails_Deposit(:final txId) => txId,
      _ => null,
    };
  }

  // Helper to extract amount from payment details if p.amount is 0
  static int _extractAmountFromDetails(PaymentDetails? details, BigInt amount) {
    // If we have amount directly, use it
    if (amount > BigInt.zero) {
      return _toSats(amount);
    }

    // If amount is 0, try to extract from details if available
    // For now, return 0 - we'd need to parse the invoice from details
    return 0;
  }

  static int _timestampToMillis(BigInt timestamp) {
    return timestamp.toInt() * 1000;
  }

  // ============================================================================
  // Get Mnemonic
  // ============================================================================
  static Future<String?> getMnemonic() async {
    return _box.get('mnemonic') as String?;
  }

  // ============================================================================
  // Extract amounts from send response
  // ============================================================================
  static int extractSendAmountSats(Map<String, dynamic> result) {
    final payment = result['payment'];
    if (payment is Payment) {
      return _toSats(payment.amount);
    }
    final amount = result['amount'];
    if (amount is BigInt) return _toSats(amount);
    if (amount is int) return amount;
    return 0;
  }

  static int extractSendFeeSats(Map<String, dynamic> result) {
    final payment = result['payment'];
    if (payment is Payment) {
      return _toSats(payment.fees);
    }
    final fees = result['fees'];
    if (fees is BigInt) return _toSats(fees);
    if (fees is int) return fees;
    return 0;
  }

  static int _toSats(BigInt value) {
    if (value <= BigInt.zero) return 0;
    if (value > _msatThreshold) {
      return (value ~/ _msatPerSat).toInt();
    }
    return value.toInt();
  }

  // ============================================================================
  // Sync and Get Balance (legacy compat)
  // ============================================================================
  static Future<int> syncAndGetBalance() async {
    return await getBalance();
  }

  // ============================================================================
  // Onboarding Status
  // ============================================================================
  static bool get hasCompletedOnboarding {
    return _box.get('has_completed_onboarding', defaultValue: false) as bool;
  }

  static Future<void> setOnboardingComplete() async {
    await _box.put('has_completed_onboarding', true);
    await _box.put(
      'wallet_initialized_at',
      DateTime.now().millisecondsSinceEpoch,
    );
    LoggerService.debug('Onboarding marked complete');
  }

  @Deprecated('Use getMnemonic() instead')
  static String? get mnemonic {
    return _box.get('mnemonic') as String?;
  }

  // ============================================================================
  // Compat methods (deprecated)
  // ============================================================================
  @Deprecated('Use listPayments() instead')
  static Future<List<PaymentRecord>> listPaymentDetails({
    int limit = 50,
  }) async {
    return await listPayments(limit: limit);
  }

  // ============================================================================
  // On-chain Bitcoin Address (Static)
  // ============================================================================
  
  /// Cached static Bitcoin address
  static String? _cachedBitcoinAddress;
  
  /// Get the static on-chain Bitcoin address for receiving deposits.
  /// This is a static address that can be reused for multiple deposits.
  /// The SDK monitors it and automatically claims deposits when detected.
  static Future<String> getBitcoinAddress() async {
    // Return cached address if available
    if (_cachedBitcoinAddress != null) {
      return _cachedBitcoinAddress!;
    }
    
    if (_sdk == null) {
      LoggerService.error('SDK not initialized - cannot get Bitcoin address');
      throw Exception('SDK not initialized');
    }
    
    try {
      LoggerService.debug('Requesting static Bitcoin address...');
      final response = await _sdk!.receivePayment(
        request: ReceivePaymentRequest(
          paymentMethod: ReceivePaymentMethod.bitcoinAddress(),
        ),
      );
      
      _cachedBitcoinAddress = response.paymentRequest;
      LoggerService.info('Bitcoin address: ${LoggerService.mask(response.paymentRequest)}');
      LoggerService.debug('   Claim fee: ${response.fee} sats');
      
      return response.paymentRequest;
    } catch (e) {
      LoggerService.error('Failed to get Bitcoin address: $e');
      rethrow;
    }
  }
  
  /// Get recommended on-chain fees for claims/refunds
  static Future<RecommendedFees> getRecommendedFees() async {
    if (_sdk == null) {
      throw Exception('SDK not initialized');
    }
    
    try {
      final fees = await _sdk!.recommendedFees();
      LoggerService.debug('Recommended fees:');
      LoggerService.debug('   Fastest: ${fees.fastestFee} sat/vB');
      LoggerService.debug('   Half-hour: ${fees.halfHourFee} sat/vB');
      LoggerService.debug('   Hour: ${fees.hourFee} sat/vB');
      LoggerService.debug('   Economy: ${fees.economyFee} sat/vB');
      LoggerService.debug('   Minimum: ${fees.minimumFee} sat/vB');
      return fees;
    } catch (e) {
      LoggerService.error('Failed to get recommended fees: $e');
      rethrow;
    }
  }

  /// Record an on-chain claim as a local PaymentRecord and persist it.
  /// This allows the UI to surface claimed funds in history and trigger
  /// notifications via the existing `paymentStream`.
  static Future<void> recordOnchainClaim({
    required String txid,
    required int vout,
    required int amountSats,
    int feeSats = 0,
  }) async {
    try {
      final id = 'claim:$txid:$vout';
      final rec = PaymentRecord(
        id: id,
        amountSats: amountSats,
        feeSats: feeSats,
        paymentTime: DateTime.now().millisecondsSinceEpoch,
        description: 'Auto-claimed on-chain deposit $txid:$vout',
        bolt11: null,
        txid: txid,
        isIncoming: true,
      );

      // Not emitted to paymentStream: the SDK reports the claimed deposit as
      // its own payment (SdkEvent.paymentSucceeded), so emitting here would
      // show the "payment received" screen and notifications twice.

      // Persist to Hive payments list if box available
      try {
        if (!_persistenceInitialized) await initPersistence();
        final list = (_box.get('payments', defaultValue: []) as List).toList();
        list.insert(0, {
          'id': rec.id,
          'amountSats': rec.amountSats,
          'feeSats': rec.feeSats,
          'paymentTime': rec.paymentTime,
          'description': rec.description,
          'bolt11': rec.bolt11,
          'txid': rec.txid,
          'isIncoming': rec.isIncoming,
        });
        await _box.put('payments', list);
      } catch (e) {
        LoggerService.warn('Failed to persist claim payment record: $e');
      }
    } catch (e) {
      LoggerService.warn('recordOnchainClaim error: $e');
    }
  }

  // ============================================================================
  // Unclaimed Deposits Management
  // ============================================================================
  
  /// List all unclaimed on-chain deposits
  static Future<List<DepositInfo>> listUnclaimedDeposits() async {
    if (_sdk == null) {
      throw Exception('SDK not initialized');
    }
    
    try {
      final response = await _sdk!.listUnclaimedDeposits(
        request: ListUnclaimedDepositsRequest(),
      );
      LoggerService.debug('Unclaimed deposits: ${response.deposits.length}');
      return response.deposits;
    } catch (e) {
      LoggerService.error('Failed to list unclaimed deposits: $e');
      rethrow;
    }
  }

  /// Price claiming a deposit (SDK 0.26+): the standard claim ([mature],
  /// always present) and, when the provider offers one, an instant or
  /// expedited claim ([instant]). Asks the provider each call, so call it
  /// while the user is deciding, not on a timer.
  static Future<FetchClaimDepositQuoteResponse> fetchClaimDepositQuote({
    required String txid,
    required int vout,
  }) async {
    if (_sdk == null) throw Exception('SDK not initialized');
    return _sdk!.fetchClaimDepositQuote(
      request: FetchClaimDepositQuoteRequest(txid: txid, vout: vout),
    );
  }

  /// Manually claim an on-chain deposit with specified max fee.
  /// Returns [ClaimDepositOutcome_Settled] or [ClaimDepositOutcome_Submitted];
  /// throws [ClaimDeferredException] when nothing was claimed.
  static Future<ClaimDepositOutcome> claimDeposit({
    required String txid,
    required int vout,
    required int maxFeeSats,
  }) async {
    if (_sdk == null) {
      throw Exception('SDK not initialized');
    }
    
    try {
      LoggerService.debug('Claiming deposit $txid:$vout with max fee $maxFeeSats sats');
      final response = await _sdk!.claimDeposit(
        request: ClaimDepositRequest(
          txid: txid,
          vout: vout,
          // 0.28 MaxFee is {onchain cap, optional proportional share}.
          maxFee: MaxFee(
            onchain: MaxOnchainFee.fixed(amount: BigInt.from(maxFeeSats)),
          ),
        ),
      );
      // Since 0.23 a claim can return without claiming anything (Deferred),
      // e.g. the provider would not front an early claim. Callers treat a
      // normal return as "claimed" (history record + notification), so a
      // deferral must surface as an error.
      switch (response.outcome) {
        case ClaimDepositOutcome_Settled():
          LoggerService.info('Deposit claimed (settled)');
        case ClaimDepositOutcome_Submitted():
          LoggerService.info('Deposit claim submitted (instant/expedited)');
        case ClaimDepositOutcome_Deferred(:final reason):
          LoggerService.debug('Deposit claim deferred: $reason');
          throw ClaimDeferredException(reason);
      }
      return response.outcome;
    } catch (e) {
      LoggerService.error('Failed to claim deposit: $e');
      rethrow;
    }
  }
  
  /// Refund an unclaimed deposit to an external Bitcoin address
  static Future<RefundDepositResponse> refundDeposit({
    required String txid,
    required int vout,
    required String destinationAddress,
    required int feeSatPerVbyte,
  }) async {
    if (_sdk == null) {
      throw Exception('SDK not initialized');
    }
    
    try {
      LoggerService.debug('Refunding deposit $txid:$vout to ${LoggerService.mask(destinationAddress)}');
      final response = await _sdk!.refundDeposit(
        request: RefundDepositRequest(
          txid: txid,
          vout: vout,
          destinationAddress: destinationAddress,
          fee: Fee.rate(satPerVbyte: BigInt.from(feeSatPerVbyte)),
        ),
      );
      LoggerService.info('Refund tx: ${response.txId}');
      return response;
    } catch (e) {
      LoggerService.error('Failed to refund deposit: $e');
      rethrow;
    }
  }

  // ============================================================================
  // Recover funds that left the balance (SDK 0.27+)
  // ============================================================================
  //
  // Only the cooperative path is supported: the Spark operators co-sign one
  // transaction per leaf that pays the leaf's funds (less its fee) to the
  // user's address, so no extra Bitcoin is needed. A unilateral exit needs a
  // funding UTXO the user controls and days of follow-up, which this app
  // does not offer.

  /// Quote recovering the recoverable funds to [destination] at
  /// [feeRateSatPerVbyte], restricted to cooperative leaves.
  /// Returns null when there is nothing the app can recover cooperatively.
  static Future<PrepareRecoverFundsResponse?> prepareCooperativeRecovery({
    required String destination,
    required int feeRateSatPerVbyte,
  }) async {
    if (_sdk == null) throw Exception('SDK not initialized');
    final feeRate = BigInt.from(feeRateSatPerVbyte);
    var quote = await _sdk!.prepareRecoverFunds(
      request: PrepareRecoverFundsRequest(
        feeRateSatPerVbyte: feeRate,
        destination: destination,
        selection: const ExitLeafSelection.recoverableOnly(),
      ),
    );
    final hasUnilateral = quote.leaves.any(
      (l) => l.method == RecoveryMethod.unilateral,
    );
    if (hasUnilateral || quote.funding != null) {
      final cooperativeIds =
          quote.leaves
              .where((l) => l.method == RecoveryMethod.cooperative)
              .map((l) => l.leafId)
              .toList();
      if (cooperativeIds.isEmpty) return null;
      quote = await _sdk!.prepareRecoverFunds(
        request: PrepareRecoverFundsRequest(
          feeRateSatPerVbyte: feeRate,
          destination: destination,
          selection: ExitLeafSelection.specific(leafIds: cooperativeIds),
        ),
      );
    }
    return quote.leaves.isEmpty ? null : quote;
  }

  /// Amount that reaches the destination for a cooperative [quote].
  static int recoveryArrivingSats(PrepareRecoverFundsResponse quote) {
    final arriving =
        quote.recoverableValueSats -
        quote.cooperativeFeeSats -
        quote.refundFeeSats -
        quote.sweepFeeSats;
    return arriving < BigInt.zero ? 0 : arriving.toInt();
  }

  /// Have the operators co-sign the recovery and broadcast its
  /// transactions. Returns the broadcast txids. The SDK never broadcasts,
  /// so the signed transactions are pushed through mempool.space, the
  /// SDK's default mainnet chain service.
  static Future<List<String>> executeCooperativeRecovery(
    PrepareRecoverFundsResponse quote,
  ) async {
    if (_sdk == null) throw Exception('SDK not initialized');
    final response = await _sdk!.recoverFunds(
      request: RecoverFundsRequest(prepared: quote, fundingInputs: const []),
    );
    for (final failure in response.failed) {
      LoggerService.warn('Leaf ${failure.leafId} not recovered: ${failure.error}');
    }
    final txids = <String>[];
    for (final tx in response.transactions) {
      if (tx.kind != RecoveryTxKind.cooperative) continue;
      if (tx.status is! ExitTransactionStatus_Ready) continue;
      txids.add(await _broadcastTransaction(tx.txHex));
    }
    if (txids.isEmpty) {
      throw Exception(
        response.failed.isNotEmpty
            ? 'The network could not co-sign the recovery. Please try again later.'
            : 'Nothing was ready to recover yet. Please try again later.',
      );
    }
    // Let the SDK see the recovery so the recoverable total drops.
    unawaited(
      _sdk!
          .checkRecoverFunds(request: CheckRecoverFundsRequest(recovery: response))
          .then((_) => _refreshBalanceAndStatus())
          .catchError((Object e) => LoggerService.warn('checkRecoverFunds: $e')),
    );
    return txids;
  }

  static Future<String> _broadcastTransaction(String txHex) async {
    final res = await http
        .post(Uri.parse('https://mempool.space/api/tx'), body: txHex)
        .timeout(const Duration(seconds: 20));
    if (res.statusCode != 200) {
      throw Exception('Broadcast failed (${res.statusCode}): ${res.body}');
    }
    return res.body.trim();
  }

  // ============================================================================
  // Send to On-chain Bitcoin Address
  // ============================================================================
  
  /// Prepare payment to a Bitcoin address - returns fee quotes for different speeds
  static Future<PrepareSendPaymentResponse> prepareBitcoinPayment({
    required String bitcoinAddress,
    required int amountSats,
  }) async {
    if (_sdk == null) {
      throw Exception('SDK not initialized');
    }
    
    try {
      LoggerService.debug('Preparing Bitcoin payment: $amountSats sats to ${LoggerService.mask(bitcoinAddress)}');
      final response = await _sdk!.prepareSendPayment(
        request: PrepareSendPaymentRequest(
          paymentRequest: PaymentRequest.input(input: bitcoinAddress),
          amount: BigInt.from(amountSats),
        ),
      );
      
      // Extract fee quotes if it's a Bitcoin address payment
      if (response.paymentMethod case SendPaymentMethod_BitcoinAddress btcMethod) {
        final quote = btcMethod.feeQuote;
        LoggerService.debug('Fee quotes:');
        LoggerService.debug('   Slow: ${quote.speedSlow.userFeeSat} sats');
        LoggerService.debug('   Medium: ${quote.speedMedium.userFeeSat} sats');
        LoggerService.debug('   Fast: ${quote.speedFast.userFeeSat} sats');
      }
      
      return response;
    } catch (e) {
      LoggerService.error('Failed to prepare Bitcoin payment: $e');
      rethrow;
    }
  }
  
  /// Send payment to a Bitcoin address
  static Future<Map<String, dynamic>> sendBitcoinPayment({
    required PrepareSendPaymentResponse prepareResponse,
    OnchainConfirmationSpeed speed = OnchainConfirmationSpeed.medium,
    String? recipientName,
  }) async {
    if (_sdk == null) {
      // Simulated sends are debug-only: in release a missing native library
      // must surface as an error, never as a fake successful payment.
      if (_useMockSDK && kDebugMode) {
        LoggerService.debug('Mock SDK active - simulating sendBitcoinPayment');
        await Future.delayed(const Duration(seconds: 1));
        final mockAmount = prepareResponse.amount;
        return {
          'payment': null,
          'amount': mockAmount,
          'fees': BigInt.zero,
        };
      }
      throw Exception('SDK not initialized');
    }
    
    final pendingId = const Uuid().v4();
    String addressDesc = 'Bitcoin address';
    if (prepareResponse.paymentMethod case SendPaymentMethod_BitcoinAddress btcMethod) {
      addressDesc = btcMethod.address.address;
    }
    
    _registerPendingPayment(
      PendingPaymentRecord(
        id: pendingId,
        recipientName: recipientName ?? 'Bitcoin Address',
        recipientIdentifier: addressDesc,
        amountSats: prepareResponse.amount.toInt(),
        startedAt: DateTime.now(),
      ),
    );
    
    try {
      LoggerService.debug('Sending Bitcoin payment with speed: $speed');

      final response = await _sdk!
          .sendPayment(
            request: SendPaymentRequest(
              prepareResponse: prepareResponse,
              options: SendPaymentOptions.bitcoinAddress(
                confirmationSpeed: speed,
              ),
              idempotencyKey: pendingId,
            ),
          )
          .timeout(const Duration(seconds: 60));

      LoggerService.info('Bitcoin payment sent: ${response.payment.id}');

      // Update balance
      final balance = await getBalance();
      _balanceStream.add(balance);

      return {
        'payment': response.payment,
        'amount': response.payment.amount,
        'fees': response.payment.fees,
        'txid': _extractOnchainTxId(response.payment.details),
      };
    } on TimeoutException catch (e) {
      LoggerService.error('Bitcoin payment timed out: $e');
      throw Exception(paymentMayStillBeProcessingMessage);
    } catch (e) {
      LoggerService.error('Bitcoin payment failed: $e');
      rethrow;
    } finally {
      _removePendingPayment(pendingId);
    }
  }
  
  /// Parse an input string to determine its type (Bitcoin address, Lightning invoice, etc.)
  static Future<InputType> parseInput(String input) async {
    if (_sdk == null) {
      throw Exception('SDK not initialized');
    }
    
    try {
      final result = await _sdk!.parse(input: input);
      LoggerService.debug('Parsed input type: ${result.runtimeType}');
      return result;
    } catch (e) {
      LoggerService.error('Failed to parse input: $e');
      rethrow;
    }
  }
  
  /// Check if a string looks like a Bitcoin address (quick check without SDK)
  static bool looksLikeBitcoinAddress(String input) {
    final trimmed = input.trim().toLowerCase();
    // Mainnet: starts with 1, 3, or bc1
    // Testnet: starts with m, n, 2, or tb1
    return trimmed.startsWith('bc1') || 
           trimmed.startsWith('1') || 
           trimmed.startsWith('3') ||
           trimmed.startsWith('tb1') ||
           trimmed.startsWith('m') ||
           trimmed.startsWith('n') ||
           trimmed.startsWith('2');
  }

  @Deprecated('Use getBitcoinAddress() instead')
  static Future<String> generateBitcoinAddress() async {
    return getBitcoinAddress();
  }

  static Future<int> getBalanceSatsSafe() async {
    try {
      return await getBalance();
    } catch (e) {
      return 0;
    }
  }

  // ============================================================================
  // User-Friendly Error Messages
  // ============================================================================
  
  /// Shown when a send call times out. The payment may still settle, so the
  /// user must check history rather than retry blindly.
  static const String paymentMayStillBeProcessingMessage =
      'Payment may still be processing. Check your transaction history '
      'before trying again.';

  /// Converts SDK and service errors into a message safe to show the user
  /// (never the raw `SdkError...` / `Exception: ...` text).
  static String getUserFriendlyErrorMessage(dynamic error) =>
      friendlyPaymentError(
        error,
        mayStillBeProcessing: paymentMayStillBeProcessingMessage,
      );
  
  /// Check if the error is retryable
  static bool isRetryableError(dynamic error) {
    final errorString = error.toString().toLowerCase();
    
    // These errors are likely temporary and worth retrying
    return errorString.contains('signing jobs') ||
           errorString.contains('leaf id') ||
           errorString.contains('connection') ||
           errorString.contains('timeout') ||
           errorString.contains('service error') ||
           errorString.contains('grpc') ||
           errorString.contains('internal');
  }
}


