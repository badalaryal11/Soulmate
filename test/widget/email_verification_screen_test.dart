import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:soulmate/core/di/service_locator.dart';
import 'package:soulmate/domain/repositories/auth_repository.dart';
import 'package:soulmate/presentation/screens/email_verification_screen.dart';

class _FakeFirebaseUser extends Fake implements User {
  @override
  String? get email => 'maya@example.com';

  @override
  bool get emailVerified => false;

  @override
  Future<void> reload() async {}
}

class _StubAuthRepository extends Fake implements AuthRepository {
  final User _user = _FakeFirebaseUser();
  int sendCount = 0;

  @override
  User? get currentUser => _user;

  @override
  Future<void> sendEmailVerification({String? displayName}) async {
    sendCount++;
  }
}

void main() {
  late _StubAuthRepository stubAuthRepo;

  setUp(() {
    stubAuthRepo = _StubAuthRepository();
    ServiceLocator.setMockRepositories(authRepository: stubAuthRepo);
  });

  testWidgets('starts cooldown when emailJustSent is true and counts down', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: EmailVerificationScreen(
          emailJustSent: true,
          resendCooldownSeconds: 3,
        ),
      ),
    );
    await tester.pump();

    expect(find.text('Resend Email (3s)'), findsOneWidget);

    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Resend Email (2s)'), findsOneWidget);

    await tester.pump(const Duration(seconds: 2));
    expect(find.text('Resend Email'), findsOneWidget);
  });

  testWidgets('resend button triggers sendEmailVerification and starts cooldown', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: EmailVerificationScreen(
          emailJustSent: false,
          resendCooldownSeconds: 5,
        ),
      ),
    );
    await tester.pump();

    expect(find.text('Resend Email'), findsOneWidget);

    await tester.tap(find.text('Resend Email'));
    await tester.pump();

    expect(stubAuthRepo.sendCount, 1);
    expect(find.text('Resend Email (5s)'), findsOneWidget);
  });
}
