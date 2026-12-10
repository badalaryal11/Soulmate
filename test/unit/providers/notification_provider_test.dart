import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:soulmate/domain/entities/app_notification.dart';
import 'package:soulmate/domain/repositories/notification_repository.dart';
import 'package:soulmate/presentation/providers/notification_provider.dart';

class FakeNotificationRepository implements NotificationRepository {
  final StreamController<AppNotification> foregroundController =
      StreamController<AppNotification>.broadcast();
  final StreamController<Map<String, dynamic>> tapController =
      StreamController<Map<String, dynamic>>.broadcast();

  final List<int> cancelledIds = [];
  int syncCalls = 0;

  @override
  Stream<AppNotification> get foregroundNotifications =>
      foregroundController.stream;

  @override
  Stream<Map<String, dynamic>> get notificationTaps => tapController.stream;

  @override
  Future<void> cancelAll() async {}

  @override
  Future<void> cancelNotification(int id) async {
    cancelledIds.add(id);
  }

  @override
  Future<void> initialize() async {}

  @override
  Future<void> scheduleNotification({
    required int id,
    required String title,
    required String body,
    required Duration delay,
    String? payload,
  }) async {}

  @override
  Future<void> sendMatchPush({
    required String recipientUserId,
    required String matcherName,
    String? idempotencyKey,
  }) async {}

  @override
  Future<void> sendMessagePush({
    required String recipientUserId,
    required String senderName,
    required String messagePreview,
    required String chatId,
    String? idempotencyKey,
  }) async {}

  @override
  Future<void> syncPushPreferences({
    required bool matchesEnabled,
    required bool messagesEnabled,
    required bool engagementEnabled,
  }) async {
    syncCalls++;
  }

  Future<void> dispose() async {
    await foregroundController.close();
    await tapController.close();
  }
}

AppNotification _makeNotification({
  required String id,
  required AppNotificationType type,
  Map<String, dynamic> data = const {},
}) {
  return AppNotification(
    id: id,
    title: 'Title $id',
    body: 'Body $id',
    type: type,
    data: data,
    receivedAt: DateTime(2026, 1, 1),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeNotificationRepository fakeRepo;
  late NotificationProvider provider;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    fakeRepo = FakeNotificationRepository();
    provider = NotificationProvider(notificationRepository: fakeRepo);
    await Future<void>.delayed(Duration.zero);
  });

  tearDown(() async {
    provider.dispose();
    await fakeRepo.dispose();
  });

  test('enqueues foreground stream events and dismisses sequentially', () async {
    final n1 = _makeNotification(id: '1', type: AppNotificationType.like);
    final n2 = _makeNotification(id: '2', type: AppNotificationType.message);

    fakeRepo.foregroundController.add(n1);
    fakeRepo.foregroundController.add(n2);
    await Future<void>.delayed(Duration.zero);

    expect(provider.activePopup?.id, '1');

    provider.dismissActivePopup();
    expect(provider.activePopup?.id, '2');

    provider.dismissActivePopup();
    expect(provider.activePopup, isNull);
  });

  test('suppresses message pop-ups for currently open chat only', () {
    provider.setActiveChatId('chat_1');

    provider.enqueuePopup(
      _makeNotification(
        id: 'm1',
        type: AppNotificationType.message,
        data: {'chatId': 'chat_1'},
      ),
    );
    expect(provider.activePopup, isNull);

    provider.enqueuePopup(
      _makeNotification(
        id: 'm2',
        type: AppNotificationType.message,
        data: {'chatId': 'chat_2'},
      ),
    );
    expect(provider.activePopup?.id, 'm2');

    // Clearing a different chatId must not clear chat_1.
    provider.clearActiveChatId('chat_2');
    expect(provider.activeChatId, 'chat_1');

    provider.clearActiveChatId('chat_1');
    expect(provider.activeChatId, isNull);
  });

  test('suppresses match pop-ups when MatchScreen suppression is active', () {
    provider.setSuppressMatchPopups(true);
    provider.enqueuePopup(
      _makeNotification(id: 'match1', type: AppNotificationType.match),
    );
    expect(provider.activePopup, isNull);

    provider.setSuppressMatchPopups(false);
    provider.enqueuePopup(
      _makeNotification(id: 'match2', type: AppNotificationType.match),
    );
    expect(provider.activePopup?.id, 'match2');
  });

  test('respects toggleMatches and toggleEngagement preferences', () async {
    await provider.toggleMatches(false);
    provider.enqueuePopup(
      _makeNotification(id: 'like1', type: AppNotificationType.like),
    );
    expect(provider.activePopup, isNull);

    await provider.toggleEngagement(false);
    expect(fakeRepo.cancelledIds, contains(99));
  });
}
