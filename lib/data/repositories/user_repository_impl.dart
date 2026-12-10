import '../../domain/entities/user.dart' as domain;
import '../../domain/repositories/user_repository.dart';
import '../datasources/database_service.dart';
import '../datasources/api_service.dart';
import '../models/like_model.dart';
import '../../core/error/failures.dart';
import '../../core/error/exceptions.dart';

class UserRepositoryImpl implements UserRepository {
  final DatabaseService _databaseService;
  final ApiService _apiService;

  UserRepositoryImpl(this._databaseService, this._apiService);

  @override
  Future<void> saveUser(domain.User user) async {
    try {
      await _databaseService.saveUser(user);
    } on Exception catch (e) {
      if (e is ServerException ||
          e is CacheException ||
          e is NetworkException) {
        throw ServerFailure(e.toString());
      }
      throw ServerFailure(e.toString());
    } catch (e) {
      throw ServerFailure(e.toString());
    }
  }

  @override
  Future<domain.User?> getUser(String uid) async {
    try {
      return await _databaseService.getUser(uid);
    } catch (e) {
      throw ServerFailure(e.toString());
    }
  }

  @override
  Future<List<domain.User>> getUsers({
    String? gender,
    String? currentUserId,
    int limit = 10,
    String? lastUserId,
  }) async {
    try {
      // Fetch from Firestore
      final firestoreUsers = await _databaseService.getUsers(
        gender: gender,
        currentUserId: currentUserId,
        limit: limit,
        lastUserId: lastUserId,
      );

      final allUsers = List<domain.User>.from(firestoreUsers);

      // Always fetch from API to ensure a healthy mix of Firebase and synthetic profiles
      final apiUsers = await _apiService.fetchUsers(results: limit, gender: gender);
      allUsers.addAll(apiUsers);

      // We do not shuffle here so the caller can identify which users came from Firestore
      // (they will be at the beginning of the list).
      return allUsers;
    } catch (e) {
      throw ServerFailure(e.toString());
    }
  }

  @override
  Future<void> updateUserField(String uid, Map<String, dynamic> data) async {
    try {
      await _databaseService.updateUserField(uid, data);
    } catch (e) {
      throw ServerFailure(e.toString());
    }
  }

  @override
  Stream<List<LikeModel>> getLikesStream(String userId) {
    return _databaseService.getLikesStream(userId);
  }

  @override
  Future<void> saveFeedback(String userId, String message) async {
    try {
      await _databaseService.saveFeedback(userId, message);
    } catch (e) {
      throw ServerFailure(e.toString());
    }
  }

  @override
  Future<String> uploadProfileImage(String userId, dynamic imageFile, {String? userName, String? email}) async {
    try {
      return await _databaseService.uploadProfileImage(userId, imageFile, userName: userName, email: email);
    } catch (e) {
      throw ServerFailure(e.toString());
    }
  }

  @override
  Future<void> deleteUser(String uid) async {
    try {
      await _databaseService.deleteUser(uid);
    } catch (e) {
      throw ServerFailure(e.toString());
    }
  }
}
