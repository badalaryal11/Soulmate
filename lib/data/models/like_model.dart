import 'package:cloud_firestore/cloud_firestore.dart';

class LikeModel {
  final String likerId;
  final String likerFirstName;
  final String likerImageUrl;
  final int likerAge;
  final String likerCity;
  final DateTime? timestamp;
  final bool isMutual;

  LikeModel({
    required this.likerId,
    required this.likerFirstName,
    required this.likerImageUrl,
    required this.likerAge,
    required this.likerCity,
    this.timestamp,
    required this.isMutual,
  });

  factory LikeModel.fromMap(Map<String, dynamic> map, String docId) {
    return LikeModel(
      likerId: map['likerId'] ?? docId,
      likerFirstName: map['likerFirstName'] ?? '',
      likerImageUrl: map['likerImageUrl'] ?? '',
      likerAge: (map['likerAge'] as num?)?.toInt() ?? 0,
      likerCity: map['likerCity'] ?? '',
      timestamp: (map['timestamp'] as Timestamp?)?.toDate(),
      isMutual: map['isMutual'] == true,
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'likerId': likerId,
      'likerFirstName': likerFirstName,
      'likerImageUrl': likerImageUrl,
      'likerAge': likerAge,
      'likerCity': likerCity,
      if (timestamp != null) 'timestamp': Timestamp.fromDate(timestamp!),
      'isMutual': isMutual,
    };
  }
}
