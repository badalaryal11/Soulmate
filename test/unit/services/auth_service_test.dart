import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:mockito/annotations.dart';
import 'package:mockito/mockito.dart';
import 'package:soulmate/data/datasources/auth_service.dart';

// Generate mocks for FirebaseAuth, GoogleSignIn, User, and UserCredential
@GenerateMocks([
  FirebaseAuth,
  GoogleSignIn,
  User,
  UserCredential,
  GoogleSignInAccount,
  GoogleSignInAuthentication,
])
import 'auth_service_test.mocks.dart';

class FakeHttpsCallableResult<T> extends Fake
    implements HttpsCallableResult<T> {
  FakeHttpsCallableResult(this._data);
  final T _data;

  @override
  T get data => _data;
}

class FakeHttpsCallable extends Fake implements HttpsCallable {
  FakeHttpsCallable(this.onCall);
  final Future<dynamic> Function(dynamic parameters) onCall;

  @override
  Future<HttpsCallableResult<T>> call<T>([dynamic parameters]) async {
    final result = await onCall(parameters);
    return FakeHttpsCallableResult<T>(result as T);
  }
}

class FakeFirebaseFunctions extends Fake implements FirebaseFunctions {
  FakeFirebaseFunctions(this.handlers);
  final Map<String, Future<dynamic> Function(dynamic parameters)> handlers;
  final List<String> calledFunctions = [];

  @override
  HttpsCallable httpsCallable(String name, {HttpsCallableOptions? options}) {
    calledFunctions.add(name);
    final handler = handlers[name];
    return FakeHttpsCallable((params) async {
      if (handler == null) return <String, dynamic>{};
      return handler(params);
    });
  }
}

void main() {
  // Required for FlutterSecureStorage used in signOut()
  TestWidgetsFlutterBinding.ensureInitialized();

  // Mock the FlutterSecureStorage platform channel
  const channel = MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(channel, (MethodCall methodCall) async {
        return null; // Return success for all secure storage operations
      });

  late MockFirebaseAuth mockAuth;
  late MockGoogleSignIn mockGoogleSignIn;
  late AuthService authService;

  setUp(() {
    mockAuth = MockFirebaseAuth();
    mockGoogleSignIn = MockGoogleSignIn();
    authService = AuthService(auth: mockAuth, googleSignIn: mockGoogleSignIn);
  });

  group('AuthService', () {
    test(
      'signInWithEmailAndPassword returns UserCredential on success',
      () async {
        final mockUserCredential = MockUserCredential();
        final mockUser = MockUser();

        when(mockUserCredential.user).thenReturn(mockUser);
        when(mockUser.emailVerified).thenReturn(true);

        when(
          mockAuth.signInWithEmailAndPassword(
            email: 'test@example.com',
            password: 'password',
          ),
        ).thenAnswer((_) async => mockUserCredential);

        final result = await authService.signInWithEmailAndPassword(
          'test@example.com',
          'password',
        );

        expect(result, mockUserCredential);
        verify(
          mockAuth.signInWithEmailAndPassword(
            email: 'test@example.com',
            password: 'password',
          ),
        ).called(1);
      },
    );

    test(
      'registerWithEmailAndPassword returns UserCredential on success',
      () async {
        final mockUserCredential = MockUserCredential();
        final mockUser = MockUser();

        when(mockUserCredential.user).thenReturn(mockUser);
        when(mockUser.emailVerified).thenReturn(true);

        when(
          mockAuth.createUserWithEmailAndPassword(
            email: 'test@example.com',
            password: 'password',
          ),
        ).thenAnswer((_) async => mockUserCredential);

        final result = await authService.registerWithEmailAndPassword(
          'test@example.com',
          'password',
        );

        expect(result, mockUserCredential);
        verify(
          mockAuth.createUserWithEmailAndPassword(
            email: 'test@example.com',
            password: 'password',
          ),
        ).called(1);
      },
    );

    test(
      'registerWithEmailAndPassword updates displayName before calling custom mailer',
      () async {
        final mockUserCredential = MockUserCredential();
        final mockUser = MockUser();
        final events = <String>[];

        final fakeFunctions = FakeFirebaseFunctions({
          'sendVerificationEmail': (params) async {
            events.add('sendVerificationEmail:${params?['displayName']}');
            return {'sent': true, 'configured': true};
          },
        });
        final service = AuthService(
          auth: mockAuth,
          googleSignIn: mockGoogleSignIn,
          functions: fakeFunctions,
        );

        when(mockUserCredential.user).thenReturn(mockUser);
        when(mockUser.emailVerified).thenReturn(false);
        when(mockUser.displayName).thenReturn('Aarav');
        when(mockUser.updateDisplayName('Aarav')).thenAnswer((_) async {
          events.add('updateDisplayName');
        });
        when(mockUser.reload()).thenAnswer((_) async {
          events.add('reload');
        });
        when(
          mockAuth.createUserWithEmailAndPassword(
            email: 'aarav@example.com',
            password: 'password123',
          ),
        ).thenAnswer((_) async => mockUserCredential);

        await service.registerWithEmailAndPassword(
          'aarav@example.com',
          'password123',
          displayName: 'Aarav',
        );

        expect(events, [
          'updateDisplayName',
          'reload',
          'sendVerificationEmail:Aarav',
        ]);
        verifyNever(mockUser.sendEmailVerification(any));
      },
    );

    test(
      'sendEmailVerification falls back to Firebase default when custom mailer is unconfigured',
      () async {
        final mockUser = MockUser();
        when(mockAuth.currentUser).thenReturn(mockUser);
        when(mockUser.emailVerified).thenReturn(false);
        when(mockUser.displayName).thenReturn('Maya');
        when(mockUser.sendEmailVerification(any)).thenAnswer((_) async {});

        final fakeFunctions = FakeFirebaseFunctions({
          'sendVerificationEmail': (_) async => {
            'sent': false,
            'configured': false,
          },
        });
        final service = AuthService(
          auth: mockAuth,
          googleSignIn: mockGoogleSignIn,
          functions: fakeFunctions,
        );

        await service.sendEmailVerification();

        expect(fakeFunctions.calledFunctions, ['sendVerificationEmail']);
        verify(mockUser.sendEmailVerification(any)).called(1);
      },
    );

    test(
      'sendEmailVerification maps resource-exhausted to too-many-requests',
      () async {
        final mockUser = MockUser();
        when(mockAuth.currentUser).thenReturn(mockUser);
        when(mockUser.emailVerified).thenReturn(false);
        when(mockUser.displayName).thenReturn('Maya');

        final fakeFunctions = FakeFirebaseFunctions({
          'sendVerificationEmail': (_) async {
            throw FirebaseFunctionsException(
              message: 'Please wait 45s before requesting another email.',
              code: 'resource-exhausted',
            );
          },
        });
        final service = AuthService(
          auth: mockAuth,
          googleSignIn: mockGoogleSignIn,
          functions: fakeFunctions,
        );

        await expectLater(
          service.sendEmailVerification(),
          throwsA(
            isA<FirebaseAuthException>().having(
              (e) => e.code,
              'code',
              'too-many-requests',
            ),
          ),
        );
        verifyNever(mockUser.sendEmailVerification(any));
      },
    );

    test(
      'sendEmailVerification retries without ActionCodeSettings when continueUrl is rejected',
      () async {
        final mockUser = MockUser();
        when(mockAuth.currentUser).thenReturn(mockUser);
        when(mockUser.emailVerified).thenReturn(false);
        when(mockUser.displayName).thenReturn('Maya');
        when(mockUser.sendEmailVerification(argThat(isNotNull))).thenThrow(
          FirebaseAuthException(code: 'unauthorized-continue-uri'),
        );
        when(mockUser.sendEmailVerification()).thenAnswer((_) async {});

        final fakeFunctions = FakeFirebaseFunctions({
          'sendVerificationEmail': (_) async => {
            'sent': false,
            'configured': false,
          },
        });
        final service = AuthService(
          auth: mockAuth,
          googleSignIn: mockGoogleSignIn,
          functions: fakeFunctions,
        );

        await service.sendEmailVerification();

        verify(mockUser.sendEmailVerification(argThat(isNotNull))).called(1);
        verify(mockUser.sendEmailVerification()).called(1);
      },
    );

    test(
      'buildActionCodeSettings defaults continueUrl to https://soulmateapp.link',
      () {
        final settings = authService.buildActionCodeSettings();
        expect(settings.url, 'https://soulmateapp.link');
        expect(settings.handleCodeInApp, isFalse);
      },
    );

    test('signOut calls signOut on both auth and googleSignIn', () async {
      when(mockGoogleSignIn.signOut()).thenAnswer((_) async => null);
      when(mockAuth.signOut()).thenAnswer((_) async {});

      await authService.signOut();

      verify(mockGoogleSignIn.signOut()).called(1);
      verify(mockAuth.signOut()).called(1);
    });
  });
}
