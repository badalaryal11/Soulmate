/// Semantic categories for notifications handled across the app.
enum AppNotificationType {
  message,
  match,
  like,
  engagement,
  general,
}

/// Immutable representation of a notification event for in-app pop-ups
/// and tap-to-navigate routing.
class AppNotification {
  final String id;
  final String title;
  final String body;
  final AppNotificationType type;
  final Map<String, dynamic> data;
  final DateTime receivedAt;

  const AppNotification({
    required this.id,
    required this.title,
    required this.body,
    required this.type,
    this.data = const {},
    required this.receivedAt,
  });

  /// Maps raw payload `type` strings (e.g. from FCM data) to [AppNotificationType].
  static AppNotificationType parseType(dynamic rawType) {
    switch ((rawType ?? '').toString().trim().toLowerCase()) {
      case 'message':
        return AppNotificationType.message;
      case 'match':
        return AppNotificationType.match;
      case 'like':
        return AppNotificationType.like;
      case 'engagement':
        return AppNotificationType.engagement;
      default:
        return AppNotificationType.general;
    }
  }
}
