import 'dart:io';

import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:sabi_wallet/core/services/logger_service.dart';
import 'package:sabi_wallet/services/background_payment_sync_service.dart';

/// Turns the periodic background message check on or off. Overridden with
/// a fake in tests.
abstract class ChatBackgroundScheduler {
  Future<void> apply(bool enabled);

  /// Asks for the OS notification permission (Android 13+). True if granted
  /// or not needed.
  Future<bool> requestPermission();
}

/// WorkManager-based scheduler (Android only; iOS background fetch is not
/// configured for chat, so this does nothing there).
class WorkmanagerChatScheduler implements ChatBackgroundScheduler {
  bool? _applied;

  @override
  Future<void> apply(bool enabled) async {
    if (!Platform.isAndroid || _applied == enabled) return;
    try {
      await BackgroundPaymentSyncService().setChatMessageSync(enabled);
      _applied = enabled;
    } catch (e) {
      LoggerService.warn('Chat message check not scheduled: ${e.runtimeType}');
    }
  }

  @override
  Future<bool> requestPermission() async {
    if (!Platform.isAndroid) return true;
    try {
      final android =
          FlutterLocalNotificationsPlugin()
              .resolvePlatformSpecificImplementation<
                AndroidFlutterLocalNotificationsPlugin
              >();
      return await android?.requestNotificationsPermission() ?? true;
    } catch (e) {
      LoggerService.warn('Notification permission request failed: $e');
      return false;
    }
  }
}
