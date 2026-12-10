import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:soulmate/core/theme/app_theme.dart';
import 'package:soulmate/domain/entities/app_notification.dart';
import 'package:soulmate/domain/repositories/notification_repository.dart';
import 'package:soulmate/presentation/providers/notification_provider.dart';
import 'package:soulmate/presentation/widgets/in_app_notification_overlay.dart';

class _TestNotificationRepository implements NotificationRepository {
  final StreamController<AppNotification> _fg =
      StreamController<AppNotification>.broadcast();
  final StreamController<Map<String, dynamic>> _taps =
      StreamController<Map<String, dynamic>>.broadcast();

  @override
  Stream<AppNotification> get foregroundNotifications => _fg.stream;

  @override
  Stream<Map<String, dynamic>> get notificationTaps => _taps.stream;

  @override
  Future<void> cancelAll() async {}

  @override
  Future<void> cancelNotification(int id) async {}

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
  }) async {}

  Future<void> dispose() async {
    await _fg.close();
    await _taps.close();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _TestNotificationRepository repo;
  late NotificationProvider provider;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    repo = _TestNotificationRepository();
    provider = NotificationProvider(notificationRepository: repo);
  });

  tearDown(() async {
    provider.dispose();
    await repo.dispose();
  });

  Widget buildOverlayApp({
    required void Function(AppNotification) onTap,
    Duration autoDismissDuration = const Duration(seconds: 4),
    ThemeData? theme,
  }) {
    return ChangeNotifierProvider<NotificationProvider>.value(
      value: provider,
      child: MaterialApp(
        theme: theme ?? AppTheme.light(),
        builder: (context, child) {
          return InAppNotificationOverlay(
            autoDismissDuration: autoDismissDuration,
            onNotificationTap: onTap,
            child: child ?? const SizedBox.shrink(),
          );
        },
        home: const Scaffold(body: Center(child: Text('Home Body'))),
      ),
    );
  }

  testWidgets('displays banner on enqueue, handles tap and dismisses', (
    tester,
  ) async {
    AppNotification? tapped;
    await tester.pumpWidget(buildOverlayApp(onTap: (n) => tapped = n));
    await tester.pumpAndSettle();

    provider.enqueuePopup(
      AppNotification(
        id: 'n1',
        title: 'Maya sent a message',
        body: 'Hey! Free for coffee?',
        type: AppNotificationType.message,
        data: const {'type': 'message', 'chatId': 'u1_u2', 'senderId': 'u2'},
        receivedAt: DateTime(2026, 1, 1),
      ),
    );

    await tester.pumpAndSettle();

    expect(find.text('Maya sent a message'), findsOneWidget);
    expect(find.text('Hey! Free for coffee?'), findsOneWidget);

    await tester.tap(find.text('Maya sent a message'));
    await tester.pumpAndSettle();

    expect(tapped?.id, 'n1');
    expect(provider.activePopup, isNull);
    expect(find.text('Maya sent a message'), findsNothing);
  });

  testWidgets('close button dismisses current banner and shows queued next', (
    tester,
  ) async {
    await tester.pumpWidget(
      buildOverlayApp(onTap: (_) {}, theme: AppTheme.dark()),
    );
    await tester.pumpAndSettle();

    provider.enqueuePopup(
      AppNotification(
        id: 'n1',
        title: 'First Alert',
        body: 'Body 1',
        type: AppNotificationType.like,
        receivedAt: DateTime(2026, 1, 1),
      ),
    );
    provider.enqueuePopup(
      AppNotification(
        id: 'n2',
        title: 'Second Alert',
        body: 'Body 2',
        type: AppNotificationType.match,
        receivedAt: DateTime(2026, 1, 1),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('First Alert'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.close_rounded));
    await tester.pumpAndSettle();

    expect(find.text('First Alert'), findsNothing);
    expect(find.text('Second Alert'), findsOneWidget);
  });

  testWidgets('auto-dismisses banner after configured duration', (
    tester,
  ) async {
    await tester.pumpWidget(
      buildOverlayApp(
        onTap: (_) {},
        autoDismissDuration: const Duration(milliseconds: 200),
      ),
    );
    await tester.pumpAndSettle();

    provider.enqueuePopup(
      AppNotification(
        id: 'n_auto',
        title: 'Auto Dismiss Test',
        body: 'Will disappear',
        type: AppNotificationType.general,
        receivedAt: DateTime(2026, 1, 1),
      ),
    );

    await tester.pump();
    expect(find.text('Auto Dismiss Test'), findsOneWidget);

    await tester.pump(const Duration(milliseconds: 250));
    await tester.pumpAndSettle();

    expect(provider.activePopup, isNull);
    expect(find.text('Auto Dismiss Test'), findsNothing);
  });
}
