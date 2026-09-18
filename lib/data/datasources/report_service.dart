import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';

class ReportService {
  final FirebaseFirestore _firestore;

  ReportService({FirebaseFirestore? firestore})
      : _firestore = firestore ?? FirebaseFirestore.instance;

  Future<void> reportMessage({
    required String chatId,
    required String messageId,
    required String reporterId,
    required String reportedUserId,
    required String reason,
    required String messageText,
  }) async {
    try {
      await _firestore.collection('reports').add({
        'chatId': chatId,
        'messageId': messageId,
        'reporterId': reporterId,
        'reportedUserId': reportedUserId,
        'reason': reason,
        'messageText': messageText,
        'status': 'pending', // e.g., pending, reviewed, resolved
        'timestamp': FieldValue.serverTimestamp(),
      });
    } catch (e) {
      debugPrint("Error reporting message: $e");
      rethrow;
    }
  }
}
