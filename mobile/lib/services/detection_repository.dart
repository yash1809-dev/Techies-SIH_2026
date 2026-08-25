import 'package:cloud_firestore/cloud_firestore.dart';
import '../models/detection_record.dart';

/// Repository for managing user-scoped detection history in `users/{uid}/detections/{detectionId}`.
class DetectionRepository {
  static final DetectionRepository _instance = DetectionRepository._internal();
  factory DetectionRepository() => _instance;
  DetectionRepository._internal();

  static DetectionRepository get instance => _instance;

  FirebaseFirestore get _firestore => FirebaseFirestore.instance;

  CollectionReference<Map<String, dynamic>> _userDetectionsRef(String uid) {
    return _firestore.collection('users').doc(uid).collection('detections');
  }

  /// Saves a detection record into `users/{uid}/detections/{detectionId}`.
  Future<void> saveDetection(DetectionRecord record) async {
    final docRef = _userDetectionsRef(record.userId).doc(record.id.isEmpty ? null : record.id);
    final data = record.toMap();
    data['id'] = docRef.id;
    await docRef.set(data);
  }

  /// Streams detection history for a user, ordered newest first.
  Stream<List<DetectionRecord>> streamUserDetections(String uid) {
    try {
      return _userDetectionsRef(uid)
          .orderBy('createdAt', descending: true)
          .snapshots()
          .map((snapshot) {
        return snapshot.docs
            .map((doc) => DetectionRecord.fromMap(doc.data(), doc.id))
            .toList();
      });
    } catch (_) {
      return const Stream.empty();
    }
  }

  /// Deletes a specific detection record.
  Future<void> deleteDetection(String uid, String detectionId) async {
    await _userDetectionsRef(uid).doc(detectionId).delete();
  }
}
