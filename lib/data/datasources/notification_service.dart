import 'dart:async';
import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/data/latest.dart' as tz;
import 'package:timezone/timezone.dart' as tz;

import '../../domain/entities/app_notification.dart';

class NotificationService {
  NotificationService({
    FlutterLocalNotificationsPlugin? notificationsPlugin,
    FirebaseMessaging? messaging,
    FirebaseFunctions? functions,
  }) : _notificationsPluginOverride = notificationsPlugin,
       _messagingOverride = messaging,
       _functionsOverride = functions;

  final FlutterLocalNotificationsPlugin? _notificationsPluginOverride;
  final FirebaseMessaging? _messagingOverride;
  final FirebaseFunctions? _functionsOverride;

  FlutterLocalNotificationsPlugin? _lazyNotificationsPlugin;
  FirebaseMessaging? _lazyMessaging;
  FirebaseFunctions? _lazyFunctions;

  FlutterLocalNotificationsPlugin get _notificationsPlugin =>
      _notificationsPluginOverride ??
      (_lazyNotificationsPlugin ??= FlutterLocalNotificationsPlugin());

  FirebaseMessaging get _messaging =>
      _messagingOverride ?? (_lazyMessaging ??= FirebaseMessaging.instance);

  FirebaseFunctions get _functions =>
      _functionsOverride ?? (_lazyFunctions ??= FirebaseFunctions.instance);

  final StreamController<AppNotification> _foregroundController =
      StreamController<AppNotification>.broadcast();
  final StreamController<Map<String, dynamic>> _tapController =
      StreamController<Map<String, dynamic>>.broadcast();

  bool _initialized = false;

  /// Broadcast stream of foreground FCM notifications that passed user filters.
  Stream<AppNotification> get foregroundNotifications =>
      _foregroundController.stream;

  /// Broadcast stream of parsed JSON payloads when a local notification is tapped.
  Stream<Map<String, dynamic>> get notificationTaps => _tapController.stream;

  Future<void> initialize() async {
    if (_initialized) return;
    tz.initializeTimeZones();

    const AndroidInitializationSettings initializationSettingsAndroid =
        AndroidInitializationSettings('@mipmap/launcher_icon');

    const DarwinInitializationSettings initializationSettingsDarwin =
        DarwinInitializationSettings(
          requestSoundPermission: true,
          requestBadgePermission: true,
          requestAlertPermission: true,
        );

    const InitializationSettings initializationSettings =
        InitializationSettings(
          android: initializationSettingsAndroid,
          iOS: initializationSettingsDarwin,
        );

    await _notificationsPlugin.initialize(
      settings: initializationSettings,
      onDidReceiveNotificationResponse: (NotificationResponse response) async {
        handleNotificationResponsePayload(response.payload);
      },
    );

    // Request permissions for Android 13+ for local notifications.
    await _notificationsPlugin
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >()
        ?.requestNotificationsPermission();

    const AndroidNotificationChannel channel = AndroidNotificationChannel(
      'proactive_channel',
      'Proactive Notifications',
      description: 'Notifications to keep you engaged',
      importance: Importance.high,
    );
    await _notificationsPlugin
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >()
        ?.createNotificationChannel(channel);

    await _messaging.requestPermission(
      alert: true,
      badge: true,
      sound: true,
      provisional: false,
    );

    // Suppress OS foreground alert banners on iOS so the custom in-app pop-up
    // banner presents foreground notifications without duplicate alerts.
    await _messaging.setForegroundNotificationPresentationOptions(
      alert: false,
      badge: true,
      sound: true,
    );

    FirebaseMessaging.onMessage.listen(_handleForegroundMessage);
    _syncDeviceToken();
    _messaging.onTokenRefresh.listen((token) {
      _upsertTokenForCurrentUser(token);
    });
    FirebaseAuth.instance.authStateChanges().listen((user) {
      if (user != null) _syncDeviceToken();
    });

    _initialized = true;
  }

  /// Processes a foreground [RemoteMessage] and emits an [AppNotification] when allowed.
  @visibleForTesting
  Future<void> handleForegroundMessage(RemoteMessage message) =>
      _handleForegroundMessage(message);

  Future<void> _handleForegroundMessage(RemoteMessage message) async {
    if (!await _isPushTypeEnabled(message.data)) {
      return;
    }

    final notification = buildAppNotification(
      id: resolveNotificationId(message).toString(),
      title: message.notification?.title ?? message.data['title']?.toString(),
      body: message.notification?.body ?? message.data['body']?.toString(),
      data: message.data,
    );

    if (!_foregroundController.isClosed) {
      _foregroundController.add(notification);
    }
  }

  /// Builds an [AppNotification] with sensible fallbacks for missing fields.
  static AppNotification buildAppNotification({
    required String id,
    String? title,
    String? body,
    Map<String, dynamic> data = const {},
    DateTime? receivedAt,
  }) {
    final resolvedTitle = (title != null && title.trim().isNotEmpty)
        ? title.trim()
        : 'Soulmate';
    final resolvedBody = (body != null && body.trim().isNotEmpty)
        ? body.trim()
        : 'You have a new notification.';

    return AppNotification(
      id: id,
      title: resolvedTitle,
      body: resolvedBody,
      type: AppNotification.parseType(data['type']),
      data: Map<String, dynamic>.from(data),
      receivedAt: receivedAt ?? DateTime.now(),
    );
  }

  /// Resolves a stable positive 31-bit notification ID, avoiding `null.hashCode`
  /// collisions on data-only messages.
  static int resolveNotificationId(RemoteMessage message) {
    final messageId = message.messageId;
    if (messageId != null && messageId.isNotEmpty) {
      return messageId.hashCode & 0x7fffffff;
    }
    if (message.data.isNotEmpty) {
      final key =
          '${message.data['type'] ?? ''}|${message.data['chatId'] ?? ''}|${message.data['senderId'] ?? ''}|${message.data['matcherUserId'] ?? ''}|${message.data['likerUserId'] ?? ''}';
      return (key.hashCode ^ DateTime.now().microsecondsSinceEpoch) &
          0x7fffffff;
    }
    return DateTime.now().microsecondsSinceEpoch & 0x7fffffff;
  }

  /// Encodes a notification data map into JSON for local notification payloads.
  static String? encodePayload(Map<String, dynamic> data) {
    if (data.isEmpty) return null;
    return jsonEncode(data);
  }

  /// Safely decodes a local notification JSON payload into a map.
  static Map<String, dynamic>? decodePayload(String? rawPayload) {
    if (rawPayload == null) return null;
    final trimmed = rawPayload.trim();
    if (trimmed.isEmpty) return null;
    try {
      final decoded = jsonDecode(trimmed);
      if (decoded is Map) {
        return Map<String, dynamic>.from(decoded);
      }
    } catch (e) {
      debugPrint('Failed to decode notification payload: $e');
    }
    return null;
  }

  /// Decodes a tapped local notification payload and emits it on [notificationTaps].
  @visibleForTesting
  void handleNotificationResponsePayload(String? rawPayload) {
    debugPrint('Notification clicked: $rawPayload');
    final decoded = decodePayload(rawPayload);
    if (decoded != null && decoded.isNotEmpty && !_tapController.isClosed) {
      _tapController.add(decoded);
    }
  }

  /// Evaluates whether a given notification `type` is enabled by preferences.
  static bool isTypeEnabled(
    String rawType, {
    required bool matchesEnabled,
    required bool messagesEnabled,
    required bool engagementEnabled,
  }) {
    final type = rawType.trim().toLowerCase();
    if (type == 'match' || type == 'like') {
      return matchesEnabled;
    }
    if (type == 'message') {
      return messagesEnabled;
    }
    if (type == 'engagement') {
      return engagementEnabled;
    }
    return true;
  }

  Future<bool> _isPushTypeEnabled(Map<String, dynamic> data) async {
    final prefs = await SharedPreferences.getInstance();
    return isTypeEnabled(
      (data['type'] ?? '').toString(),
      matchesEnabled: prefs.getBool('notifications_matches') ?? true,
      messagesEnabled: prefs.getBool('notifications_messages') ?? true,
      engagementEnabled: prefs.getBool('notifications_engagement') ?? true,
    );
  }

  Future<void> _syncDeviceToken() async {
    final token = await _messaging.getToken();
    if (token == null || token.isEmpty) return;
    await _upsertTokenForCurrentUser(token);
  }

  Future<void> _upsertTokenForCurrentUser(String token) async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return;

    try {
      await FirebaseFirestore.instance.collection('users').doc(user.uid).set({
        'pushTokens': FieldValue.arrayUnion([token]),
        'pushTokenUpdatedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
    } catch (e) {
      debugPrint('Failed to save push token: $e');
    }
  }

  Future<void> syncPushPreferences({
    required bool matchesEnabled,
    required bool messagesEnabled,
    required bool engagementEnabled,
  }) async {
    await _syncTopic('matches', matchesEnabled);
    await _syncTopic('messages', messagesEnabled);
    await _syncTopic('engagement', engagementEnabled);
  }

  Future<void> _syncTopic(String topic, bool enabled) async {
    try {
      if (enabled) {
        await _messaging.subscribeToTopic(topic);
      } else {
        await _messaging.unsubscribeFromTopic(topic);
      }
    } catch (e) {
      debugPrint('Failed to sync topic $topic: $e');
    }
  }

  Future<void> scheduleNotification({
    required int id,
    required String title,
    required String body,
    required Duration delay,
    String? payload,
  }) async {
    try {
      await _notificationsPlugin.zonedSchedule(
        id: id,
        title: title,
        body: body,
        scheduledDate: tz.TZDateTime.now(tz.local).add(delay),
        notificationDetails: const NotificationDetails(
          android: AndroidNotificationDetails(
            'proactive_channel',
            'Proactive Notifications',
            channelDescription: 'Notifications to keep you engaged',
            importance: Importance.high,
            priority: Priority.high,
          ),
          iOS: DarwinNotificationDetails(),
        ),
        androidScheduleMode: AndroidScheduleMode.inexact,
        payload: payload,
      );
    } catch (e) {
      debugPrint('Failed to schedule notification: $e');
    }
  }

  Future<void> cancelNotification(int id) async {
    await _notificationsPlugin.cancel(id: id);
  }

  Future<void> cancelAll() async {
    await _notificationsPlugin.cancelAll();
  }

  Future<void> sendMessagePush({
    required String recipientUserId,
    required String senderName,
    required String messagePreview,
    required String chatId,
    String? idempotencyKey,
  }) async {
    try {
      final callable = _functions.httpsCallable('sendMessagePush');
      await callable.call({
        'recipientUserId': recipientUserId,
        'senderName': senderName,
        'messagePreview': messagePreview,
        'chatId': chatId,
        if (idempotencyKey != null && idempotencyKey.isNotEmpty)
          'idempotencyKey': idempotencyKey,
      });
    } catch (e) {
      debugPrint('Failed to call sendMessagePush: $e');
    }
  }

  Future<void> sendMatchPush({
    required String recipientUserId,
    required String matcherName,
    String? idempotencyKey,
  }) async {
    try {
      final callable = _functions.httpsCallable('sendMatchPush');
      await callable.call({
        'recipientUserId': recipientUserId,
        'matcherName': matcherName,
        if (idempotencyKey != null && idempotencyKey.isNotEmpty)
          'idempotencyKey': idempotencyKey,
      });
    } catch (e) {
      debugPrint('Failed to call sendMatchPush: $e');
    }
  }

  Future<void> dispose() async {
    await _foregroundController.close();
    await _tapController.close();
  }
}
