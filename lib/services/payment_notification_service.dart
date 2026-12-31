import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:sabi_wallet/services/breez_spark_service.dart';
import 'package:sabi_wallet/services/firebase_notification_service.dart';
import 'package:sabi_wallet/services/notification_service.dart';
import 'package:sabi_wallet/core/services/logger_service.dart';

/// Service for managing local push notifications (OS-level)
class LocalNotificationService {
  static final FlutterLocalNotificationsPlugin _notificationsPlugin =
      FlutterLocalNotificationsPlugin();
  static bool _isInitialized = false;

  /// Initialize local notifications
  static Future<void> initialize() async {
    try {
      if (_isInitialized) return;

      // Android initialization
      const AndroidInitializationSettings androidSettings =
          AndroidInitializationSettings('ic_notification');

      // iOS initialization
      const DarwinInitializationSettings iosSettings =
          DarwinInitializationSettings(
            requestAlertPermission: true,
            requestBadgePermission: true,
            requestSoundPermission: true,
          );

      const InitializationSettings initSettings = InitializationSettings(
        android: androidSettings,
        iOS: iosSettings,
      );

      // Same tap handler as FirebaseNotificationService: initialising the
      // plugin again without one would drop notification tap routing.
      await _notificationsPlugin.initialize(
        initSettings,
        onDidReceiveNotificationResponse:
            FirebaseNotificationService().handleLocalNotificationTap,
      );
      _isInitialized = true;

      LoggerService.info('Local notifications initialized');
    } catch (e) {
      LoggerService.error('Local notifications init error: $e');
    }
  }

  /// Show payment received notification
  static Future<void> showPaymentNotification({
    required String title,
    required String body,
    required String notificationId,
    String? payload,
  }) async {
    try {
      const AndroidNotificationDetails androidDetails =
          AndroidNotificationDetails(
            'payment_channel',
            'Payment Notifications',
            channelDescription: 'Notifications for incoming payments and zaps',
            importance: Importance.max,
            priority: Priority.high,
            enableVibration: true,
            // System default sound: the app ships no custom sound file, and
            // naming one that is missing makes Android refuse to show the
            // notification (PlatformException invalid_sound).
            playSound: true,
          );

      const DarwinNotificationDetails iosDetails = DarwinNotificationDetails(
        presentAlert: true,
        presentBadge: true,
        presentSound: true,
      );

      const NotificationDetails details = NotificationDetails(
        android: androidDetails,
        iOS: iosDetails,
      );

      await _notificationsPlugin.show(
        notificationId.hashCode,
        title,
        body,
        details,
        payload: payload,
      );

      LoggerService.info('Push notification shown: $title');
    } catch (e) {
      LoggerService.error('Show notification error: $e');
    }
  }

  /// Request notification permissions
  static Future<bool> requestPermissions() async {
    try {
      if (!defaultTargetPlatform.toString().contains('android')) {
        return true; // iOS permissions handled during init
      }

      final result =
          await _notificationsPlugin
              .resolvePlatformSpecificImplementation<
                AndroidFlutterLocalNotificationsPlugin
              >()
              ?.requestNotificationsPermission();

      return result ?? false;
    } catch (e) {
      LoggerService.error('Request permissions error: $e');
      return false;
    }
  }
}

/// Service for syncing Breez SDK payment events to local notifications
class PaymentNotificationSync {
  static StreamSubscription? _paymentStreamSubscription;
  static StreamSubscription? _balanceStreamSubscription;

  /// Start listening to Breez SDK payment stream
  static Future<void> startListeningToPayments() async {
    try {
      // Unsubscribe from any previous subscription
      await stopListeningToPayments();

      LoggerService.debug('Starting to listen to Breez SDK payment stream...');

      // Subscribe to payment stream
      _paymentStreamSubscription = BreezSparkService.paymentStream.listen(
        (payment) async {
          await _handlePayment(payment);
        },
        onError: (error) {
          LoggerService.error('Payment stream error: $error');
        },
      );

      // Subscribe to balance stream for real-time updates
      _balanceStreamSubscription = BreezSparkService.balanceStream.listen(
        (balance) async {
          LoggerService.debug('Balance updated: $balance sats');
        },
        onError: (error) {
          LoggerService.error('Balance stream error: $error');
        },
      );

      LoggerService.info('Listening to Breez SDK streams');
    } catch (e) {
      LoggerService.error('Error starting payment listener: $e');
    }
  }

  /// The OS push for [payment], or null when there should be none:
  /// only money coming in raises a push. A payment the user just sent is
  /// already confirmed on screen, so it only goes to the notification list.
  @visibleForTesting
  static ({String title, String body})? pushFor(PaymentRecord payment) {
    if (!payment.isIncoming) return null;
    final sats = payment.amountSats;
    return (
      title: 'Payment received',
      body:
          sats > 0
              ? 'You received $sats ${sats == 1 ? 'sat' : 'sats'}'
              : 'You received a payment',
    );
  }

  /// Records [payment] in the notification list (sent or received, with
  /// its amount) and raises an OS push for incoming payments. This is the
  /// only place payment notifications are added, so each appears once.
  static Future<void> _handlePayment(PaymentRecord payment) async {
    try {
      await NotificationService.addPaymentNotification(
        isInbound: payment.isIncoming,
        amountSats: payment.amountSats,
        description: payment.description.isEmpty ? null : payment.description,
      );

      final push = pushFor(payment);
      if (push != null) {
        await LocalNotificationService.showPaymentNotification(
          title: push.title,
          body: push.body,
          notificationId: 'payment_${payment.id}',
        );
      }
    } catch (e) {
      LoggerService.error('Error handling payment notification: $e');
    }
  }

  /// Stop listening to payment stream
  static Future<void> stopListeningToPayments() async {
    try {
      await _paymentStreamSubscription?.cancel();
      await _balanceStreamSubscription?.cancel();
      _paymentStreamSubscription = null;
      _balanceStreamSubscription = null;
      LoggerService.info('Stopped listening to payment streams');
    } catch (e) {
      LoggerService.error('Error stopping payment listener: $e');
    }
  }
}
