import 'package:firebase_auth/firebase_auth.dart' as fb_auth;
import 'package:flutter_card_swiper/flutter_card_swiper.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:soulmate/data/models/like_model.dart';
import 'package:soulmate/domain/entities/user.dart';
import 'package:soulmate/domain/repositories/auth_repository.dart';
import 'package:soulmate/domain/repositories/user_repository.dart';
import 'package:soulmate/domain/usecases/get_current_user_usecase.dart';
import 'package:soulmate/domain/usecases/get_users_usecase.dart';
import 'package:soulmate/presentation/providers/current_user_provider.dart';
import 'package:soulmate/presentation/providers/discovery_provider.dart';

class FakeAuthRepository implements AuthRepository {
  @override
  fb_auth.User? get currentUser => null;

  @override
  Stream<fb_auth.User?> get authStateChanges => const Stream.empty();

  @override
  Future<void> confirmPasswordReset({
    required String code,
    required String newPassword,
  }) async {}

  @override
  Future<void> deleteAccount() async {}

  @override
  Future<void> reauthenticateWithApple() async {}

  @override
  Future<void> reauthenticateWithGoogle() async {}

  @override
  Future<void> reauthenticateWithPassword(String password) async {}

  @override
  Future<fb_auth.UserCredential?> registerWithEmailAndPassword(
    String email,
    String password, {
    String? displayName,
  }) async => null;

  @override
  Future<void> sendEmailVerification({String? displayName}) async {}

  @override
  Future<void> sendPasswordResetEmail(String email) async {}

  @override
  Future<fb_auth.UserCredential?> signInWithApple() async => null;

  @override
  Future<fb_auth.UserCredential?> signInWithCredentialManager() async => null;

  @override
  Future<fb_auth.UserCredential?> signInWithEmailAndPassword(
    String email,
    String password,
  ) async => null;

  @override
  Future<fb_auth.UserCredential?> signInWithGoogle() async => null;

  @override
  Future<void> signOut() async {}

  @override
  Future<void> updateEmail(String newEmail) async {}

  @override
  Future<void> updatePassword(String newPassword) async {}
}

class FakeUserRepository implements UserRepository {
  final List<User> usersToReturn;
  final List<Map<String, dynamic>> updatedFields = [];

  FakeUserRepository({this.usersToReturn = const []});

  @override
  Future<void> deleteUser(String uid) async {}

  @override
  Stream<List<LikeModel>> getLikesStream(String userId) =>
      const Stream.empty();

  @override
  Future<User?> getUser(String uid) async => null;

  @override
  Future<List<User>> getUsers({
    String? gender,
    String? currentUserId,
    int limit = 10,
    String? lastUserId,
  }) async => usersToReturn;

  @override
  Future<void> saveFeedback(String userId, String message) async {}

  @override
  Future<void> saveUser(User user) async {}

  @override
  Future<void> updateUserField(String uid, Map<String, dynamic> data) async {
    updatedFields.add({'uid': uid, 'data': data});
  }

  @override
  Future<String> uploadProfileImage(
    String userId,
    dynamic imageFile, {
    String? userName,
    String? email,
  }) async => '';
}

User makeUser(
  String id, {
  List<String> favoriteUserIds = const [],
  String gender = 'female',
}) {
  return User(
    id: id,
    email: '$id@example.com',
    firstName: 'User$id',
    lastName: 'Test',
    age: 25,
    city: 'Austin',
    country: 'USA',
    imageUrl: 'https://example.com/$id.jpg',
    gender: gender,
    interests: const ['Music'],
    favoriteUserIds: favoriteUserIds,
  );
}

void main() {
  late FakeAuthRepository fakeAuthRepository;
  late FakeUserRepository fakeUserRepository;
  late CurrentUserProvider currentUserProvider;
  late DiscoveryProvider discoveryProvider;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    fakeAuthRepository = FakeAuthRepository();
    fakeUserRepository = FakeUserRepository();
    currentUserProvider = CurrentUserProvider(
      authRepository: fakeAuthRepository,
      getCurrentUserUseCase: GetCurrentUserUseCase(fakeUserRepository),
      userRepository: fakeUserRepository,
    );
    currentUserProvider.updateLocalUser(makeUser('me', gender: 'male'));
    discoveryProvider = DiscoveryProvider(
      getUsersUseCase: GetUsersUseCase(fakeUserRepository),
      currentUserProvider: currentUserProvider,
      userRepository: fakeUserRepository,
    );
  });

  testWidgets('triggers onMatchFound when swiped user already liked me', (
    tester,
  ) async {
    final matchedUsers = <User>[];
    discoveryProvider.onMatchFound = matchedUsers.add;

    final candidate = makeUser('u1', favoriteUserIds: const ['me']);
    discoveryProvider.userSwiped(candidate, CardSwiperDirection.right);
    await tester.pump();

    expect(matchedUsers.map((u) => u.id), ['u1']);
  });

  testWidgets(
    'triggers onMatchFound when incoming liker IDs include swiped user (even with stale favoriteUserIds)',
    (tester) async {
      final matchedUsers = <User>[];
      discoveryProvider.onMatchFound = matchedUsers.add;
      discoveryProvider.updateIncomingLikerIds({'u2'});

      final staleCandidate = makeUser('u2', favoriteUserIds: const []);
      discoveryProvider.userSwiped(staleCandidate, CardSwiperDirection.right);
      await tester.pump();

      expect(matchedUsers.map((u) => u.id), ['u2']);
    },
  );

  testWidgets(
    'triggers simulated match reliably within 2 to 4 right swipes',
    (tester) async {
      final matchedUsers = <User>[];
      discoveryProvider.onMatchFound = matchedUsers.add;

      for (int i = 1; i <= 4; i++) {
        discoveryProvider.userSwiped(
          makeUser('api_$i'),
          CardSwiperDirection.right,
        );
        await tester.pump();
      }

      expect(matchedUsers, isNotEmpty);
    },
  );

  testWidgets('markUserMatched prevents duplicate match callback', (
    tester,
  ) async {
    final matchedUsers = <User>[];
    discoveryProvider.onMatchFound = matchedUsers.add;
    discoveryProvider.updateIncomingLikerIds({'u3'});
    discoveryProvider.markUserMatched('u3');

    discoveryProvider.userSwiped(makeUser('u3'), CardSwiperDirection.right);
    await tester.pump();

    expect(matchedUsers, isEmpty);
  });
}
