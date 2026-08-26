import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';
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

  /// Saves a detection record, returns the generated document ID.
  Future<String> saveDetection(DetectionRecord record) async {
    final docRef = _userDetectionsRef(record.userId)
        .doc(record.id.isEmpty ? null : record.id);
    final data = record.toMap();
    data['id'] = docRef.id;
    debugPrint('[SCAN] DETECTION:\n  detectionId=${docRef.id}');
    debugPrint('[SCAN] FIRESTORE:\n  write started');
    try {
      await docRef.set(data);
      debugPrint('[SCAN] FIRESTORE:\n  write successful\n  docId=${docRef.id}\n  farmId=${record.farmId}');
      return docRef.id;
    } catch (e, stack) {
      debugPrint('[SCAN] FIRESTORE:\n  write error: $e\n$stack');
      rethrow;
    }
  }

  /// Streams all detection history for a user, ordered newest first.
  Stream<List<DetectionRecord>> streamUserDetections(String uid) {
    debugPrint('[MAP] Subscribing to user detections stream for uid=$uid');
    return _userDetectionsRef(uid)
        .orderBy('createdAt', descending: true)
        .snapshots()
        .map((snapshot) {
      debugPrint('[MAP] DETECTIONS:\n  received=${snapshot.docs.length}');
      return snapshot.docs
          .map((doc) => DetectionRecord.fromMap(doc.data(), doc.id))
          .toList();
    }).handleError((error) {
      debugPrint('[MAP] DETECTIONS stream error: $error');
    });
  }

  /// Streams detections for a specific farm, filtered by farmId, newest first.
  Stream<List<DetectionRecord>> streamFarmDetections(
      String uid, String farmId) {
    try {
      return _userDetectionsRef(uid)
          .where('farmId', isEqualTo: farmId)
          .orderBy('createdAt', descending: true)
          .snapshots()
          .map((snapshot) => snapshot.docs
              .map((doc) => DetectionRecord.fromMap(doc.data(), doc.id))
              .toList());
    } catch (_) {
      return const Stream.empty();
    }
  }

  /// Updates only lifecycle/assessment metadata on an existing detection document.
  /// Does not overwrite the original detection location or ML fields.
  Future<void> updateDetectionMeta(
    String uid,
    String detectionId, {
    required String latestSeverity,
    required String latestRecommendation,
    required int reviewCount,
    required DateTime lastReviewedAt,
  }) async {
    await _userDetectionsRef(uid).doc(detectionId).update({
      'latestSeverity': latestSeverity,
      'latestRecommendation': latestRecommendation,
      'reviewCount': reviewCount,
      'lastReviewedAt': Timestamp.fromDate(lastReviewedAt),
    });
  }

  /// Deletes a specific detection record.
  Future<void> deleteDetection(String uid, String detectionId) async {
    await _userDetectionsRef(uid).doc(detectionId).delete();
  }
}
