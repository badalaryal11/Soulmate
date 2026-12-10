import '../entities/user.dart';
import '../../data/models/like_model.dart';

abstract class UserRepository {
  Future<void> saveUser(User user);
  Future<User?> getUser(String uid);
  Future<List<User>> getUsers({
    String? gender,
    String? currentUserId,
    int limit = 10,
    String? lastUserId,
  });

  Stream<List<LikeModel>> getLikesStream(String userId);
  Future<void> updateUserField(String uid, Map<String, dynamic> data);
  Future<void> saveFeedback(String userId, String message);
  Future<String> uploadProfileImage(String userId, dynamic imageFile, {String? userName, String? email});
  Future<void> deleteUser(String uid);
}
