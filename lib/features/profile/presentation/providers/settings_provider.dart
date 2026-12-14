import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sabi_wallet/core/services/secure_storage_service.dart';

class SettingsState {
  final bool biometricEnabled;
  final String currency;
  final String transactionLimit;
  final String language;
  final bool notificationsEnabled;
  final bool stableBalanceEnabled;
  final String networkFee;

  /// Show the Ecash (Cashu) wallet. On by default; users can hide it.
  final bool showEcash;

  /// Check payees with Branta on Send. Off by default: a check shares the
  /// user's IP address and a lookup key with a third party.
  final bool payeeVerificationEnabled;

  /// The one-time "Verify who you're paying" suggestion was shown.
  final bool payeeVerificationSuggested;

  /// True once the saved settings have been read from storage.
  final bool loaded;

  SettingsState({
    this.biometricEnabled = false,
    this.currency = 'NGN',
    this.transactionLimit = '₦100,000',
    this.language = 'English',
    this.notificationsEnabled = true,
    this.stableBalanceEnabled = false,
    this.networkFee = 'Economy',
    this.showEcash = true,
    this.payeeVerificationEnabled = false,
    this.payeeVerificationSuggested = false,
    this.loaded = false,
  });

  SettingsState copyWith({
    bool? biometricEnabled,
    String? currency,
    String? transactionLimit,
    String? language,
    bool? notificationsEnabled,
    bool? stableBalanceEnabled,
    String? networkFee,
    bool? showEcash,
    bool? payeeVerificationEnabled,
    bool? payeeVerificationSuggested,
    bool? loaded,
  }) {
    return SettingsState(
      biometricEnabled: biometricEnabled ?? this.biometricEnabled,
      currency: currency ?? this.currency,
      transactionLimit: transactionLimit ?? this.transactionLimit,
      language: language ?? this.language,
      notificationsEnabled: notificationsEnabled ?? this.notificationsEnabled,
      stableBalanceEnabled: stableBalanceEnabled ?? this.stableBalanceEnabled,
      networkFee: networkFee ?? this.networkFee,
      showEcash: showEcash ?? this.showEcash,
      payeeVerificationEnabled:
          payeeVerificationEnabled ?? this.payeeVerificationEnabled,
      payeeVerificationSuggested:
          payeeVerificationSuggested ?? this.payeeVerificationSuggested,
      loaded: loaded ?? this.loaded,
    );
  }
}

class SettingsNotifier extends StateNotifier<SettingsState> {
  final SecureStorageService _storage;

  SettingsNotifier(this._storage) : super(SettingsState()) {
    _loadSettings();
  }

  final Completer<void> _ready = Completer<void>();

  /// Completes once saved settings were read (or reading failed).
  Future<void> get ready => _ready.future;

  Future<void> _loadSettings() async {
    try {
      final biometric = await _storage.read(key: 'biometric_enabled') == 'true';
      final currency = await _storage.read(key: 'currency') ?? 'NGN';
      final transactionLimit =
          await _storage.read(key: 'transaction_limit') ?? '₦100,000';
      final language = await _storage.read(key: 'language') ?? 'English';
      final notifications =
          await _storage.read(key: 'notifications_enabled') != 'false';
      final networkFee = await _storage.read(key: 'network_fee') ?? 'Economy';
      final stableEnabled =
          await _storage.read(key: 'stable_balance_active') == 'true';
      final showEcash = await _storage.read(key: 'show_ecash') != 'false';
      final payeeVerification =
          await _storage.read(key: _payeeVerificationKey) == 'true';
      final payeeSuggested =
          await _storage.read(key: _payeeSuggestedKey) == 'true';
      if (!mounted) return;
      state = SettingsState(
        biometricEnabled: biometric,
        currency: currency,
        transactionLimit: transactionLimit,
        language: language,
        notificationsEnabled: notifications,
        stableBalanceEnabled: stableEnabled,
        networkFee: networkFee,
        showEcash: showEcash,
        payeeVerificationEnabled: payeeVerification,
        payeeVerificationSuggested: payeeSuggested,
        loaded: true,
      );
    } catch (_) {
      // Keep the defaults when secure storage can't be read.
    } finally {
      if (!_ready.isCompleted) _ready.complete();
    }
  }

  static const _payeeVerificationKey = 'payee_verification_enabled';
  static const _payeeSuggestedKey = 'payee_verification_suggested';

  Future<void> setPayeeVerification(bool enabled) async {
    state = state.copyWith(
      payeeVerificationEnabled: enabled,
      payeeVerificationSuggested: true,
    );
    await _storage.write(key: _payeeVerificationKey, value: enabled.toString());
    await _storage.write(key: _payeeSuggestedKey, value: 'true');
  }

  Future<void> markPayeeVerificationSuggested() async {
    if (state.payeeVerificationSuggested) return;
    state = state.copyWith(payeeVerificationSuggested: true);
    await _storage.write(key: _payeeSuggestedKey, value: 'true');
  }

  Future<void> setShowEcash(bool show) async {
    state = state.copyWith(showEcash: show);
    await _storage.write(key: 'show_ecash', value: show.toString());
  }

  Future<void> toggleBiometric(bool enabled) async {
    await _storage.write(key: 'biometric_enabled', value: enabled.toString());
    state = state.copyWith(biometricEnabled: enabled);
  }

  Future<void> setCurrency(String currency) async {
    await _storage.write(key: 'currency', value: currency);
    state = state.copyWith(currency: currency);
  }

  Future<void> setTransactionLimit(String limit) async {
    await _storage.write(key: 'transaction_limit', value: limit);
    state = state.copyWith(transactionLimit: limit);
  }

  Future<void> setLanguage(String language) async {
    await _storage.write(key: 'language', value: language);
    state = state.copyWith(language: language);
  }

  Future<void> toggleNotifications(bool enabled) async {
    await _storage.write(
      key: 'notifications_enabled',
      value: enabled.toString(),
    );
    state = state.copyWith(notificationsEnabled: enabled);
  }

  Future<void> toggleStableBalance(bool enabled) async {
    await _storage.write(key: 'stable_balance_active', value: enabled.toString());
    state = state.copyWith(stableBalanceEnabled: enabled);
  }

  Future<void> setNetworkFee(String fee) async {
    await _storage.write(key: 'network_fee', value: fee);
    state = state.copyWith(networkFee: fee);
  }
}

final settingsNotifierProvider =
    StateNotifierProvider<SettingsNotifier, SettingsState>((ref) {
      final storage = ref.watch(secureStorageServiceProvider);
      return SettingsNotifier(storage);
    });
