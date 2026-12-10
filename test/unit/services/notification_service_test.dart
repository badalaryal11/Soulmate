import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:soulmate/data/datasources/notification_service.dart';
import 'package:soulmate/domain/entities/app_notification.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('AppNotification.parseType', () {
    test('parses known types case-insensitively and defaults to general', () {
      expect(AppNotification.parseType('message'), AppNotificationType.message);
      expect(AppNotification.parseType(' MATCH '), AppNotificationType.match);
      expect(AppNotification.parseType('Like'), AppNotificationType.like);
      expect(
        AppNotification.parseType('engagement'),
        AppNotificationType.engagement,
      );
      expect(AppNotification.parseType('other'), AppNotificationType.general);
      expect(AppNotification.parseType(null), AppNotificationType.general);
    });
  });

  group('NotificationService helpers', () {
    test('isTypeEnabled maps like and match to matchesEnabled', () {
      expect(
        NotificationService.isTypeEnabled(
          'like',
          matchesEnabled: false,
          messagesEnabled: true,
          engagementEnabled: true,
        ),
        isFalse,
      );
      expect(
        NotificationService.isTypeEnabled(
          'match',
          matchesEnabled: false,
          messagesEnabled: true,
          engagementEnabled: true,
        ),
        isFalse,
      );
      expect(
        NotificationService.isTypeEnabled(
          'like',
          matchesEnabled: true,
          messagesEnabled: false,
          engagementEnabled: false,
        ),
        isTrue,
      );
      expect(
        NotificationService.isTypeEnabled(
          'message',
          matchesEnabled: true,
          messagesEnabled: false,
          engagementEnabled: true,
        ),
        isFalse,
      );
      expect(
        NotificationService.isTypeEnabled(
          'engagement',
          matchesEnabled: true,
          messagesEnabled: true,
          engagementEnabled: false,
        ),
        isFalse,
      );
    });

    test('encodePayload and decodePayload round-trip structured maps', () {
      final encoded = NotificationService.encodePayload({
        'type': 'message',
        'chatId': 'u1_u2',
        'senderId': 'u2',
      });
      expect(encoded, isNotNull);

      final decoded = NotificationService.decodePayload(encoded);
      expect(decoded, {
        'type': 'message',
        'chatId': 'u1_u2',
        'senderId': 'u2',
      });
      expect(NotificationService.encodePayload({}), isNull);
      expect(NotificationService.decodePayload('not-json'), isNull);
      expect(NotificationService.decodePayload('  '), isNull);
    });

    test('resolveNotificationId handles data-only messages without null hash', () {
      const msgWithId = RemoteMessage(messageId: 'abc-123');
      expect(
        NotificationService.resolveNotificationId(msgWithId),
        'abc-123'.hashCode & 0x7fffffff,
      );

      const dataOnly1 = RemoteMessage(
        data: {'type': 'message', 'chatId': 'c1'},
      );
      final id1 = NotificationService.resolveNotificationId(dataOnly1);
      expect(id1, isNonNegative);
      expect(id1, isNot(equals(null.hashCode)));
    });

    test('handleNotificationResponsePayload emits valid JSON on notificationTaps', () async {
      final service = NotificationService();
      addTearDown(service.dispose);

      final events = <Map<String, dynamic>>[];
      final sub = service.notificationTaps.listen(events.add);
      addTearDown(sub.cancel);

      service.handleNotificationResponsePayload(
        '{"type":"match","matcherUserId":"user_42"}',
      );
      service.handleNotificationResponsePayload('invalid');

      await Future<void>.delayed(Duration.zero);
      expect(events, [
        {'type': 'match', 'matcherUserId': 'user_42'},
      ]);
    });

    test('handleForegroundMessage respects like preference and emits stream event', () async {
      SharedPreferences.setMockInitialValues({'notifications_matches': false});
      final service = NotificationService();
      addTearDown(service.dispose);

      final emitted = <AppNotification>[];
      final sub = service.foregroundNotifications.listen(emitted.add);
      addTearDown(sub.cancel);

      await service.handleForegroundMessage(
        const RemoteMessage(
          messageId: 'm1',
          data: {
            'type': 'like',
            'likerUserId': 'u2',
            'title': 'Someone liked you!',
            'body': 'Open Soulmate',
          },
        ),
      );
      await Future<void>.delayed(Duration.zero);
      expect(emitted, isEmpty);

      SharedPreferences.setMockInitialValues({'notifications_matches': true});
      await service.handleForegroundMessage(
        const RemoteMessage(
          messageId: 'm2',
          data: {
            'type': 'like',
            'likerUserId': 'u2',
            'title': 'Someone liked you!',
            'body': 'Open Soulmate',
          },
        ),
      );
      await Future<void>.delayed(Duration.zero);
      expect(emitted, hasLength(1));
      expect(emitted.first.type, AppNotificationType.like);
      expect(emitted.first.title, 'Someone liked you!');
    });
  });
}
