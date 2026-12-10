import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../domain/entities/app_notification.dart';
import '../../domain/repositories/notification_repository.dart';

class NotificationProvider extends ChangeNotifier {
  bool _matchesEnabled = true;
  bool _messagesEnabled = true;
  bool _engagementEnabled = true;

  SharedPreferences? _prefs;
  final NotificationRepository _notificationRepository;
  StreamSubscription<AppNotification>? _foregroundSubscription;

  final List<AppNotification> _popupQueue = [];
  String? _activeChatId;
  bool _suppressMatchPopups = false;

  bool get matchesEnabled => _matchesEnabled;
  bool get messagesEnabled => _messagesEnabled;
  bool get engagementEnabled => _engagementEnabled;

  /// Currently visible in-app notification banner, if any.
  AppNotification? get activePopup =>
      _popupQueue.isEmpty ? null : _popupQueue.first;

  /// ID of the chat currently open on screen, used to suppress redundant banners.
  String? get activeChatId => _activeChatId;

  /// Whether match banners are temporarily suppressed (e.g., while MatchScreen is shown).
  bool get suppressMatchPopups => _suppressMatchPopups;

  NotificationProvider({required NotificationRepository notificationRepository})
    : _notificationRepository = notificationRepository {
    _loadPreferences();
    _foregroundSubscription = _notificationRepository.foregroundNotifications
        .listen(enqueuePopup);
  }

  Future<SharedPreferences> get _cachedPrefs async {
    return _prefs ??= await SharedPreferences.getInstance();
  }

  Future<void> _loadPreferences() async {
    final prefs = await _cachedPrefs;
    _matchesEnabled = prefs.getBool('notifications_matches') ?? true;
    _messagesEnabled = prefs.getBool('notifications_messages') ?? true;
    _engagementEnabled = prefs.getBool('notifications_engagement') ?? true;
    await _notificationRepository.syncPushPreferences(
      matchesEnabled: _matchesEnabled,
      messagesEnabled: _messagesEnabled,
      engagementEnabled: _engagementEnabled,
    );
    notifyListeners();
  }

  /// Sets the currently open chat ID so incoming message banners for that chat
  /// are suppressed while the user is already viewing it.
  void setActiveChatId(String? chatId) {
    _activeChatId = chatId;
  }

  /// Clears [activeChatId] only if it still matches [chatId].
  void clearActiveChatId(String? chatId) {
    if (chatId != null && _activeChatId == chatId) {
      _activeChatId = null;
    }
  }

  /// Controls whether incoming match pop-up banners should be suppressed.
  void setSuppressMatchPopups(bool suppress) {
    _suppressMatchPopups = suppress;
  }

  /// Enqueues an in-app notification pop-up if it passes preference and
  /// active-screen suppression rules.
  void enqueuePopup(AppNotification notification) {
    if (!_isPopupAllowed(notification)) return;
    if (_popupQueue.any((item) => item.id == notification.id)) return;

    _popupQueue.add(notification);
    notifyListeners();
  }

  /// Dismisses the currently displayed pop-up banner and reveals the next queued item.
  void dismissActivePopup() {
    if (_popupQueue.isEmpty) return;
    _popupQueue.removeAt(0);
    notifyListeners();
  }

  /// Clears all queued in-app pop-up banners.
  void clearPopups() {
    if (_popupQueue.isEmpty) return;
    _popupQueue.clear();
    notifyListeners();
  }

  bool _isPopupAllowed(AppNotification notification) {
    switch (notification.type) {
      case AppNotificationType.match:
        if (!_matchesEnabled || _suppressMatchPopups) return false;
        return true;
      case AppNotificationType.like:
        return _matchesEnabled;
      case AppNotificationType.message:
        if (!_messagesEnabled) return false;
        final chatId = notification.data['chatId']?.toString().trim();
        if (_activeChatId != null &&
            _activeChatId!.isNotEmpty &&
            chatId == _activeChatId) {
          return false;
        }
        return true;
      case AppNotificationType.engagement:
        return _engagementEnabled;
      case AppNotificationType.general:
        return true;
    }
  }

  Future<void> toggleMatches(bool isEnabled) async {
    _matchesEnabled = isEnabled;
    notifyListeners();
    final prefs = await _cachedPrefs;
    await prefs.setBool('notifications_matches', isEnabled);
    await _notificationRepository.syncPushPreferences(
      matchesEnabled: _matchesEnabled,
      messagesEnabled: _messagesEnabled,
      engagementEnabled: _engagementEnabled,
    );
  }

  Future<void> toggleMessages(bool isEnabled) async {
    _messagesEnabled = isEnabled;
    notifyListeners();
    final prefs = await _cachedPrefs;
    await prefs.setBool('notifications_messages', isEnabled);
    await _notificationRepository.syncPushPreferences(
      matchesEnabled: _matchesEnabled,
      messagesEnabled: _messagesEnabled,
      engagementEnabled: _engagementEnabled,
    );
  }

  Future<void> toggleEngagement(bool isEnabled) async {
    _engagementEnabled = isEnabled;
    notifyListeners();
    final prefs = await _cachedPrefs;
    await prefs.setBool('notifications_engagement', isEnabled);
    await _notificationRepository.syncPushPreferences(
      matchesEnabled: _matchesEnabled,
      messagesEnabled: _messagesEnabled,
      engagementEnabled: _engagementEnabled,
    );
    if (!isEnabled) {
      await _notificationRepository.cancelNotification(
        99,
      ); // Engagement Notification ID
    }
  }

  @override
  void dispose() {
    _foregroundSubscription?.cancel();
    super.dispose();
  }
}
