import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:path_provider/path_provider.dart';
import 'package:sabi_wallet/core/services/logger_service.dart';
import 'package:sabi_wallet/core/services/secure_storage_service.dart';
import 'package:sabi_wallet/services/firebase/fcm_token_registration_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:workmanager/workmanager.dart';

/// Erases this wallet and every piece of app data from the phone.
///
/// The caller must make the user confirm first and then close the app: the
/// running process still holds the old wallet in memory.
class WalletResetService {
  WalletResetService({SecureStorageService? secureStorage})
    : _secureStorage = secureStorage ?? SecureStorageService();

  final SecureStorageService _secureStorage;

  /// Runs every step even if one fails, so a failure leaves as little data
  /// behind as possible. Throws only when the keys could not be deleted,
  /// because then the wallet is still on the phone.
  Future<void> wipe() async {
    // Stop pushes and background work for this wallet first.
    try {
      await FCMTokenRegistrationService().unregisterToken();
    } catch (e) {
      LoggerService.warn('Reset: push unregister failed: ${e.runtimeType}');
    }
    try {
      if (Platform.isAndroid) await Workmanager().cancelAll();
    } catch (e) {
      LoggerService.warn('Reset: background tasks not cancelled');
    }

    // The wallet seed and keys live in encrypted Hive boxes whose keys are in
    // secure storage, so both go.
    Object? keysError;
    try {
      await _secureStorage.completeWipe();
      await const FlutterSecureStorage().deleteAll();
    } catch (e) {
      keysError = e;
    }
    try {
      await Hive.deleteFromDisk();
    } catch (e) {
      LoggerService.warn('Reset: local database not deleted: ${e.runtimeType}');
    }
    try {
      // Ecash wallet databases and activity (the key went with secure
      // storage; without this a new key would reopen the old files).
      final support = await getApplicationSupportDirectory();
      final ecash = Directory('${support.path}/ecash');
      if (await ecash.exists()) await ecash.delete(recursive: true);
    } catch (e) {
      LoggerService.warn('Reset: ecash files not deleted: ${e.runtimeType}');
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.clear();
    } catch (e) {
      LoggerService.warn('Reset: preferences not cleared: ${e.runtimeType}');
    }
    try {
      final docs = await getApplicationDocumentsDirectory();
      final sdkDir = Directory('${docs.path}/breez_spark');
      if (await sdkDir.exists()) await sdkDir.delete(recursive: true);
      final cache = await getTemporaryDirectory();
      if (await cache.exists()) await cache.delete(recursive: true);
    } catch (e) {
      LoggerService.warn('Reset: wallet files not deleted: ${e.runtimeType}');
    }

    if (keysError != null) throw keysError;
  }
}
