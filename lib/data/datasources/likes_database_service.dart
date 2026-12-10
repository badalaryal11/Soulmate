import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';
import '../models/like_model.dart';

class LikesDatabaseService {
  final FirebaseFirestore _firestore;
  
  LikesDatabaseService({FirebaseFirestore? firestore})
    : _firestore = firestore ?? FirebaseFirestore.instance;

  Stream<List<LikeModel>> getLikesStream(String userId) {
    try {
      return _firestore
          .collection('users')
          .doc(userId)
          .collection('likes')
          .orderBy('timestamp', descending: true)
          .snapshots()
          .map((snapshot) {
            return snapshot.docs
                .map((doc) => LikeModel.fromMap(doc.data(), doc.id))
                .toList();
          });
    } catch (e) {
      if (kDebugMode) debugPrint("Error getting likes stream: $e");
      return Stream.value([]);
    }
  }
}
