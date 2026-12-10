import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' show Color;

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../firebase_options.dart';
import 'firebase/fcm_token_registration_service.dart';
import 'firebase/firebase_notification_providers.dart';
import 'package:sabi_wallet/core/services/logger_service.dart';
import 'package:sabi_wallet/features/trade/data/chat_notifications.dart';

/// Global instance for background isolate use
/// This ensures the same instance is used after initialization
final FlutterLocalNotificationsPlugin _backgroundLocalNotifications =
    FlutterLocalNotificationsPlugin();
bool _backgroundNotificationsInitialized = false;

/// Top-level function to handle background messages (MUST be top-level)
/// This runs in a separate isolate when app is terminated/background
@pragma('vm:entry-point')
Future<void> _firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  // Need to initialize Firebase again for background isolate
  await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);

  // Initialize local notifications for the background isolate
  await _initBackgroundNotifications();

  LoggerService.debug(
    '[Background] FCM message received: ${message.messageId}',
  );
  LoggerService.debug('[Background] Data keys: ${message.data.keys.toList()}');

  // Handle the background message directly here to ensure proper initialization
  await _handleBackgroundMessageInternal(message);
}

/// Initialize local notifications for background isolate
/// This must be called before showing any notifications in the background handler
@pragma('vm:entry-point')
Future<void> _initBackgroundNotifications() async {
  if (_backgroundNotificationsInitialized) return;

  const AndroidInitializationSettings androidSettings =
      AndroidInitializationSettings('ic_notification');
  const DarwinInitializationSettings iosSettings =
      DarwinInitializationSettings();

  const InitializationSettings initSettings = InitializationSettings(
    android: androidSettings,
    iOS: iosSettings,
  );

  await _backgroundLocalNotifications.initialize(initSettings);
  _backgroundNotificationsInitialized = true;
}

/// Handle background message - top level function for isolate
@pragma('vm:entry-point')
Future<void> _handleBackgroundMessageInternal(RemoteMessage message) async {
  LoggerService.debug(
    '[Background Handler] Processing message: ${message.messageId}',
  );

  // Check if this is a "sync" message to trigger wallet sync
  final messageType = message.data['type'] as String?;
  if (messageType == 'sync' || messageType == 'wake_device') {
    LoggerService.debug('[Background] Received sync trigger message');
    return;
  }

  // Respect the categories the user turned off in notification settings.
  final notificationPrefs = await NotificationPreferences.load();
  if (!notificationPrefs.allows(
    FirebaseNotificationService._getNotificationType(messageType),
  )) {
    return;
  }

  // Handle key background notification types when app is killed
  if (messageType == 'payment_received' ||
      messageType == 'p2p_new_message' ||
      messageType == 'vtu_order_failed') {
    final content = _buildBackgroundNotificationContent(
      messageType,
      message.data,
    );
    await _showBackgroundNotification(
      title: content['title']!,
      body: content['body']!,
      data: message.data,
    );
    return;
  }

  // Handle other data-only messages
  if (message.notification == null && message.data.isNotEmpty) {
    final type = FirebaseNotificationService._getNotificationType(
      message.data['type'] as String?,
    );
    final channelId = FirebaseNotificationService._getChannelForType(type);
    final channelName = FirebaseNotificationService._getChannelNameForType(
      type,
    );
    final title = message.data['title'] ?? 'Sabi Wallet';
    final body = message.data['body'] ?? 'You have a new notification';

    await _backgroundLocalNotifications.show(
      message.hashCode,
      title,
      body,
      NotificationDetails(
        android: AndroidNotificationDetails(
          channelId,
          channelName,
          importance: Importance.high,
          priority: Priority.high,
        ),
        iOS: const DarwinNotificationDetails(
          presentSound: true,
          presentBadge: true,
          presentAlert: true,
        ),
      ),
      payload: jsonEncode(message.data),
    );
  }
}

Map<String, String> _buildBackgroundNotificationContent(
  String? type,
  Map<String, dynamic> data,
) {
  switch (type) {
    case 'payment_received':
      final amountSats = data['amountSats'] ?? '0';
      final amountNaira = data['amountNaira'];
      final body =
          amountNaira != null
              ? 'You received $amountSats sats (₦$amountNaira)'
              : 'You received $amountSats sats';
      return {
        'title': data['title'] ?? '⚡ Payment Received!',
        'body': data['body'] ?? body,
      };
    case 'p2p_new_message':
      return {
        'title': data['title'] ?? 'P2P Order Message',
        'body': data['body'] ?? 'You have a new message on your P2P order.',
      };
    case 'vtu_order_failed':
      return {
        'title': data['title'] ?? 'VTU Purchase Failed',
        'body':
            data['body'] ?? 'Your VTU purchase failed. Tap to view details.',
      };
    default:
      return {
        'title': data['title'] ?? 'Sabi Wallet',
        'body': data['body'] ?? 'You have a new notification',
      };
  }
}

Future<void> _showBackgroundNotification({
  required String title,
  required String body,
  required Map<String, dynamic> data,
}) async {
  final type = FirebaseNotificationService._getNotificationType(
    data['type'] as String?,
  );
  final channelId = FirebaseNotificationService._getChannelForType(type);
  final channelName = FirebaseNotificationService._getChannelNameForType(type);
  final importance =
      type == PushNotificationType.paymentReceived
          ? Importance.max
          : Importance.high;
  final priority =
      type == PushNotificationType.paymentReceived
          ? Priority.max
          : Priority.high;

  await _backgroundLocalNotifications.show(
    DateTime.now().millisecondsSinceEpoch ~/ 1000,
    title,
    body,
    NotificationDetails(
      android: AndroidNotificationDetails(
        channelId,
        channelName,
        importance: importance,
        priority: priority,
        playSound: true,
        enableVibration: true,
      ),
      iOS: const DarwinNotificationDetails(
        presentSound: true,
        presentBadge: true,
        presentAlert: true,
      ),
    ),
    payload: jsonEncode(data),
  );
}

/// Notification channel definitions for Android
class NotificationChannels {
  // Payment notifications - highest priority
  static const String paymentChannelId = 'sabi_wallet_payments';
  static const String paymentChannelName = 'Payments';
  static const String paymentChannelDesc = 'Lightning payment notifications';

  // P2P trade notifications - high priority
  static const String p2pChannelId = 'sabi_wallet_p2p';
  static const String p2pChannelName = 'P2P Trading';
  static const String p2pChannelDesc = 'P2P trade updates and messages';

  // Social notifications (zaps, DMs)
  static const String socialChannelId = 'sabi_wallet_social';
  static const String socialChannelName = 'Social';
  static const String socialChannelDesc = 'Zaps, DMs, and social activity';

  // VTU order notifications
  static const String vtuChannelId = 'sabi_wallet_vtu';
  static const String vtuChannelName = 'VTU Orders';
  static const String vtuChannelDesc = 'Airtime and data purchase updates';

  // Default channel
  static const String defaultChannelId = 'sabi_wallet_default';
  static const String defaultChannelName = 'General';
  static const String defaultChannelDesc = 'General notifications';
}

/// Notification types for categorization
enum PushNotificationType {
  paymentReceived,
  paymentSent,
  zapReceived,
  dmReceived,
  p2pTradeStarted,
  p2pPaymentMarked,
  p2pPaymentConfirmed,
  p2pFundsReleased,
  p2pTradeCancelled,
  p2pTradeDisputed,
  p2pNewMessage,
  p2pNewInquiry,
  vtuOrderComplete,
  vtuOrderFailed,
  rateAlert,
  general,
}

/// Main Firebase Cloud Messaging service for Sabi Wallet
/// Handles:
/// - FCM token management
/// - Foreground/background/terminated message handling
/// - Local notification display
/// - Integration with existing notification system
class FirebaseNotificationService {
  static final FirebaseNotificationService _instance =
      FirebaseNotificationService._internal();
  factory FirebaseNotificationService() => _instance;
  FirebaseNotificationService._internal();

  // Firebase Messaging instance
  FirebaseMessaging? _messaging;

  // Local notifications plugin for displaying notifications
  final FlutterLocalNotificationsPlugin _localNotifications =
      FlutterLocalNotificationsPlugin();

  // Stream controller for notification events (for UI updates)
  final StreamController<RemoteMessage> _messageStreamController =
      StreamController<RemoteMessage>.broadcast();

  // Stream controller for notification taps (for navigation)
  final StreamController<Map<String, dynamic>> _notificationTapController =
      StreamController<Map<String, dynamic>>.broadcast();

  // Current FCM token
  String? _fcmToken;

  // Initialization state
  bool _isInitialized = false;

  // Getters
  String? get fcmToken => _fcmToken;
  bool get isInitialized => _isInitialized;
  Stream<RemoteMessage> get messageStream => _messageStreamController.stream;
  Stream<Map<String, dynamic>> get notificationTapStream =>
      _notificationTapController.stream;

  /// Initialize Firebase and FCM
  Future<void> init() async {
    if (_isInitialized) {
      LoggerService.warn('FirebaseNotificationService already initialized');
      return;
    }

    try {
      // Initialize Firebase (if not already done)
      if (Firebase.apps.isEmpty) {
        await Firebase.initializeApp(
          options: DefaultFirebaseOptions.currentPlatform,
        );
        LoggerService.info('Firebase initialized');
      }

      _messaging = FirebaseMessaging.instance;

      // Set up background message handler
      FirebaseMessaging.onBackgroundMessage(
        _firebaseMessagingBackgroundHandler,
      );

      // Request permissions
      await _requestPermissions();

      // Initialize local notifications
      await _initLocalNotifications();

      // Create notification channels (Android)
      await _createNotificationChannels();

      // Get initial FCM token
      await _getToken();

      // Listen for token refresh
      _messaging!.onTokenRefresh.listen(_onTokenRefresh);

      // Handle foreground messages
      FirebaseMessaging.onMessage.listen(_handleForegroundMessage);

      // Handle notification taps when app is in background
      FirebaseMessaging.onMessageOpenedApp.listen(_handleNotificationTap);

      // Check if app was opened from a notification (terminated state)
      final initialMessage = await _messaging!.getInitialMessage();
      if (initialMessage != null) {
        LoggerService.debug(
          'App opened from terminated state via notification',
        );
        _handleNotificationTap(initialMessage);
      }

      _isInitialized = true;
      LoggerService.info('FirebaseNotificationService initialized');
      LoggerService.debug('FCM Token: ${LoggerService.mask(_fcmToken)}');
    } catch (e, stack) {
      LoggerService.error(
        'Error initializing FirebaseNotificationService',
        error: e,
        stackTrace: stack,
      );
    }
  }

  /// Request notification permissions
  Future<void> _requestPermissions() async {
    try {
      final settings = await _messaging!.requestPermission(
        alert: true,
        announcement: false,
        badge: true,
        carPlay: false,
        criticalAlert: false,
        provisional: false,
        sound: true,
      );

      LoggerService.debug(
        'Notification permission status: ${settings.authorizationStatus}',
      );

      if (settings.authorizationStatus == AuthorizationStatus.authorized) {
        LoggerService.info('User granted notification permission');
      } else if (settings.authorizationStatus ==
          AuthorizationStatus.provisional) {
        LoggerService.warn('User granted provisional notification permission');
      } else {
        LoggerService.error('User denied notification permission');
      }

      // For iOS, also request critical alerts if needed for payments
      if (Platform.isIOS) {
        await _messaging!.setForegroundNotificationPresentationOptions(
          alert: true,
          badge: true,
          sound: true,
        );
      }
    } catch (e) {
      LoggerService.error('Error requesting permissions: $e');
    }
  }

  /// Initialize local notifications plugin
  Future<void> _initLocalNotifications() async {
    const androidSettings = AndroidInitializationSettings('ic_notification');

    const iosSettings = DarwinInitializationSettings(
      requestSoundPermission: true,
      requestBadgePermission: true,
      requestAlertPermission: true,
    );

    const initSettings = InitializationSettings(
      android: androidSettings,
      iOS: iosSettings,
    );

    await _localNotifications.initialize(
      initSettings,
      onDidReceiveNotificationResponse: handleLocalNotificationTap,
    );

    LoggerService.info('Local notifications initialized');
  }

  /// Create Android notification channels
  Future<void> _createNotificationChannels() async {
    if (!Platform.isAndroid) return;

    final androidPlugin =
        _localNotifications
            .resolvePlatformSpecificImplementation<
              AndroidFlutterLocalNotificationsPlugin
            >();

    if (androidPlugin == null) return;

    // Payment channel - highest priority
    await androidPlugin.createNotificationChannel(
      const AndroidNotificationChannel(
        NotificationChannels.paymentChannelId,
        NotificationChannels.paymentChannelName,
        description: NotificationChannels.paymentChannelDesc,
        importance: Importance.max,
        playSound: true,
        enableVibration: true,
        enableLights: true,
        ledColor: Color(0xFFF7931A), // Bitcoin orange
      ),
    );

    // P2P channel - high priority
    await androidPlugin.createNotificationChannel(
      const AndroidNotificationChannel(
        NotificationChannels.p2pChannelId,
        NotificationChannels.p2pChannelName,
        description: NotificationChannels.p2pChannelDesc,
        importance: Importance.high,
        playSound: true,
        enableVibration: true,
      ),
    );

    // Social channel
    await androidPlugin.createNotificationChannel(
      const AndroidNotificationChannel(
        NotificationChannels.socialChannelId,
        NotificationChannels.socialChannelName,
        description: NotificationChannels.socialChannelDesc,
        importance: Importance.defaultImportance,
        playSound: true,
      ),
    );

    // VTU channel
    await androidPlugin.createNotificationChannel(
      const AndroidNotificationChannel(
        NotificationChannels.vtuChannelId,
        NotificationChannels.vtuChannelName,
        description: NotificationChannels.vtuChannelDesc,
        importance: Importance.defaultImportance,
        playSound: true,
      ),
    );

    // Messages channel (Trade chat, shown by the background message check)
    await androidPlugin.createNotificationChannel(
      const AndroidNotificationChannel(
        kChatChannelId,
        kChatChannelName,
        description: kChatChannelDescription,
        importance: Importance.high,
      ),
    );

    // Default channel
    await androidPlugin.createNotificationChannel(
      const AndroidNotificationChannel(
        NotificationChannels.defaultChannelId,
        NotificationChannels.defaultChannelName,
        description: NotificationChannels.defaultChannelDesc,
        importance: Importance.defaultImportance,
      ),
    );

    LoggerService.info('Android notification channels created');
  }

  /// Get FCM token
  Future<String?> _getToken() async {
    try {
      _fcmToken = await _messaging!.getToken();

      if (_fcmToken != null) {
        // Save token locally
        await _saveTokenLocally(_fcmToken!);

        // Backend registration (POST /register-device) is done by
        // FCMTokenRegistrationService once the Nostr pubkey is available
        // (see main.dart and the onboarding flows), not here.
        LoggerService.debug(
          'FCM Token obtained: ${LoggerService.mask(_fcmToken)}',
        );
      }

      return _fcmToken;
    } catch (e) {
      LoggerService.error('Error getting FCM token: $e');
      return null;
    }
  }

  /// Handle token refresh
  void _onTokenRefresh(String newToken) async {
    LoggerService.debug('FCM Token refreshed');
    _fcmToken = newToken;

    await _saveTokenLocally(newToken);

    // Re-register the new token with the push backend. registerToken() skips
    // tokens it already registered and no-ops if no Nostr pubkey exists yet.
    unawaited(FCMTokenRegistrationService().registerToken());
  }

  /// Save FCM token locally
  Future<void> _saveTokenLocally(String token) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('fcm_token', token);
    } catch (e) {
      LoggerService.error('Error saving FCM token: $e');
    }
  }

  /// Get saved FCM token
  Future<String?> getSavedToken() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getString('fcm_token');
    } catch (e) {
      LoggerService.error('Error getting saved FCM token: $e');
      return null;
    }
  }

  /// Handle foreground message (app is open)
  void _handleForegroundMessage(RemoteMessage message) async {
    LoggerService.debug(
      '[Foreground] FCM message received: ${message.messageId}',
    );
    LoggerService.debug('[Foreground] Title: ${message.notification?.title}');
    LoggerService.debug('[Foreground] Body: ${message.notification?.body}');
    LoggerService.debug(
      '[Foreground] Data keys: ${message.data.keys.toList()}',
    );

    // Emit to stream for UI updates
    _messageStreamController.add(message);

    // Show local notification (since FCM doesn't auto-show in foreground)
    await _showLocalNotification(message);
  }

  /// Handle notification tap (app in background)
  void _handleNotificationTap(RemoteMessage message) {
    LoggerService.debug('[Tap] Notification tapped: ${message.messageId}');
    LoggerService.debug('[Tap] Data keys: ${message.data.keys.toList()}');

    // Emit to stream for listeners (see fcmNotificationTapProvider).
    _notificationTapController.add(message.data);
  }

  bool _launchPayloadTaken = false;

  /// Payload of the local notification that launched the app (e.g. a chat
  /// notification shown by the background message check), once; null
  /// otherwise. Taps while the app runs arrive on [notificationTapStream].
  Future<Map<String, dynamic>?> takeLaunchPayload() async {
    if (_launchPayloadTaken) return null;
    _launchPayloadTaken = true;
    try {
      final details = await _localNotifications.getNotificationAppLaunchDetails();
      final payload = details?.notificationResponse?.payload;
      if (details?.didNotificationLaunchApp != true || payload == null) {
        return null;
      }
      final data = jsonDecode(payload);
      return data is Map<String, dynamic> ? data : null;
    } catch (e) {
      LoggerService.warn('Launch notification unreadable: ${e.runtimeType}');
      return null;
    }
  }

  /// Handle local notification tap. Public so every initialisation of the
  /// local notifications plugin in the app isolate uses the same handler
  /// (a later `initialize` without it would drop tap routing).
  void handleLocalNotificationTap(NotificationResponse response) {
    LoggerService.debug(
      '[Local Tap] Notification tapped (payload: ${response.payload?.length ?? 0} chars)',
    );

    if (response.payload != null) {
      try {
        final data = jsonDecode(response.payload!) as Map<String, dynamic>;
        _notificationTapController.add(data);
      } catch (e) {
        LoggerService.error('Error parsing notification payload: $e');
      }
    }
  }

  // Tapping a notification only opens the app; there is no in-app routing
  // because the app has no global navigatorKey to route from outside the
  // widget tree. Tap payloads are published on [notificationTapStream].

  /// Show local notification for FCM message
  Future<void> _showLocalNotification(RemoteMessage message) async {
    final notification = message.notification;
    final data = message.data;

    // Determine notification type and channel
    final type = _getNotificationType(data['type'] as String?);
    final prefs = await NotificationPreferences.load();
    if (!prefs.allows(type)) return;
    final channelId = _getChannelForType(type);
    final channelName = _getChannelNameForType(type);

    // Get title and body
    final title = notification?.title ?? data['title'] ?? 'Sabi Wallet';
    final body =
        notification?.body ?? data['body'] ?? 'You have a new notification';

    // Show notification
    await _localNotifications.show(
      message.hashCode,
      title,
      body,
      NotificationDetails(
        android: AndroidNotificationDetails(
          channelId,
          channelName,
          importance: _getImportanceForType(type),
          priority: _getPriorityForType(type),
          icon: 'ic_notification',
          color: const Color(0xFFF7931A),
          enableVibration: prefs.vibrationEnabled,
          playSound: prefs.soundEnabled,
        ),
        iOS: DarwinNotificationDetails(
          presentSound: prefs.soundEnabled,
          presentBadge: prefs.badgeEnabled,
          presentAlert: true,
        ),
      ),
      payload: jsonEncode(data),
    );
  }

  /// Get notification type from string
  static PushNotificationType _getNotificationType(String? typeString) {
    switch (typeString) {
      case 'payment_received':
        return PushNotificationType.paymentReceived;
      case 'payment_sent':
        return PushNotificationType.paymentSent;
      case 'zap_received':
        return PushNotificationType.zapReceived;
      case 'dm_received':
        return PushNotificationType.dmReceived;
      case 'p2p_trade_started':
        return PushNotificationType.p2pTradeStarted;
      case 'p2p_payment_marked':
        return PushNotificationType.p2pPaymentMarked;
      case 'p2p_payment_confirmed':
        return PushNotificationType.p2pPaymentConfirmed;
      case 'p2p_funds_released':
        return PushNotificationType.p2pFundsReleased;
      case 'p2p_trade_cancelled':
        return PushNotificationType.p2pTradeCancelled;
      case 'p2p_trade_disputed':
        return PushNotificationType.p2pTradeDisputed;
      case 'p2p_new_message':
        return PushNotificationType.p2pNewMessage;
      case 'p2p_new_inquiry':
        return PushNotificationType.p2pNewInquiry;
      case 'vtu_order_complete':
        return PushNotificationType.vtuOrderComplete;
      case 'vtu_order_failed':
        return PushNotificationType.vtuOrderFailed;
      case 'rate_alert':
        return PushNotificationType.rateAlert;
      default:
        return PushNotificationType.general;
    }
  }

  /// Get channel ID for notification type
  static String _getChannelForType(PushNotificationType type) {
    switch (type) {
      case PushNotificationType.paymentReceived:
      case PushNotificationType.paymentSent:
        return NotificationChannels.paymentChannelId;

      case PushNotificationType.p2pTradeStarted:
      case PushNotificationType.p2pPaymentMarked:
      case PushNotificationType.p2pPaymentConfirmed:
      case PushNotificationType.p2pFundsReleased:
      case PushNotificationType.p2pTradeCancelled:
      case PushNotificationType.p2pTradeDisputed:
      case PushNotificationType.p2pNewMessage:
      case PushNotificationType.p2pNewInquiry:
        return NotificationChannels.p2pChannelId;

      case PushNotificationType.zapReceived:
      case PushNotificationType.dmReceived:
        return NotificationChannels.socialChannelId;

      case PushNotificationType.vtuOrderComplete:
      case PushNotificationType.vtuOrderFailed:
        return NotificationChannels.vtuChannelId;

      default:
        return NotificationChannels.defaultChannelId;
    }
  }

  /// Get channel name for notification type
  static String _getChannelNameForType(PushNotificationType type) {
    switch (type) {
      case PushNotificationType.paymentReceived:
      case PushNotificationType.paymentSent:
        return NotificationChannels.paymentChannelName;

      case PushNotificationType.p2pTradeStarted:
      case PushNotificationType.p2pPaymentMarked:
      case PushNotificationType.p2pPaymentConfirmed:
      case PushNotificationType.p2pFundsReleased:
      case PushNotificationType.p2pTradeCancelled:
      case PushNotificationType.p2pTradeDisputed:
      case PushNotificationType.p2pNewMessage:
      case PushNotificationType.p2pNewInquiry:
        return NotificationChannels.p2pChannelName;

      case PushNotificationType.zapReceived:
      case PushNotificationType.dmReceived:
        return NotificationChannels.socialChannelName;

      case PushNotificationType.vtuOrderComplete:
      case PushNotificationType.vtuOrderFailed:
        return NotificationChannels.vtuChannelName;

      default:
        return NotificationChannels.defaultChannelName;
    }
  }

  /// Get importance for notification type
  Importance _getImportanceForType(PushNotificationType type) {
    switch (type) {
      case PushNotificationType.paymentReceived:
        return Importance.max;

      case PushNotificationType.p2pTradeStarted:
      case PushNotificationType.p2pPaymentMarked:
      case PushNotificationType.p2pPaymentConfirmed:
      case PushNotificationType.p2pFundsReleased:
      case PushNotificationType.p2pTradeDisputed:
        return Importance.high;

      default:
        return Importance.defaultImportance;
    }
  }

  /// Get priority for notification type
  Priority _getPriorityForType(PushNotificationType type) {
    switch (type) {
      case PushNotificationType.paymentReceived:
        return Priority.max;

      case PushNotificationType.p2pTradeStarted:
      case PushNotificationType.p2pPaymentMarked:
      case PushNotificationType.p2pPaymentConfirmed:
      case PushNotificationType.p2pFundsReleased:
      case PushNotificationType.p2pTradeDisputed:
        return Priority.high;

      default:
        return Priority.defaultPriority;
    }
  }

  /// Subscribe to a topic for group notifications
  Future<void> subscribeToTopic(String topic) async {
    try {
      await _messaging?.subscribeToTopic(topic);
      LoggerService.info('Subscribed to topic: $topic');
    } catch (e) {
      LoggerService.error('Error subscribing to topic: $e');
    }
  }

  /// Unsubscribe from a topic
  Future<void> unsubscribeFromTopic(String topic) async {
    try {
      await _messaging?.unsubscribeFromTopic(topic);
      LoggerService.info('Unsubscribed from topic: $topic');
    } catch (e) {
      LoggerService.error('Error unsubscribing from topic: $e');
    }
  }

  /// Delete FCM token (for logout)
  Future<void> deleteToken() async {
    try {
      await _messaging?.deleteToken();
      _fcmToken = null;

      final prefs = await SharedPreferences.getInstance();
      await prefs.remove('fcm_token');

      LoggerService.info('FCM token deleted');
    } catch (e) {
      LoggerService.error('Error deleting FCM token: $e');
    }
  }

  /// Dispose resources
  void dispose() {
    _messageStreamController.close();
    _notificationTapController.close();
  }
}
