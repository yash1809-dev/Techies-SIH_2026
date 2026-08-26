import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';
import '../models/field_assessment.dart';

/// Repository for structured field assessment history stored at:
/// users/{uid}/detections/{detectionId}/assessments/{assessmentId}
///
/// Each assessment represents one inspection visit to a detection point.
/// Assessments are the basis for progressive disease management reasoning.
class FieldAssessmentRepository {
  static final FieldAssessmentRepository _instance =
      FieldAssessmentRepository._internal();
  factory FieldAssessmentRepository() => _instance;
  FieldAssessmentRepository._internal();

  static FieldAssessmentRepository get instance => _instance;

  FirebaseFirestore get _db => FirebaseFirestore.instance;

  /// Reference to the assessments subcollection for a specific detection point.
  CollectionReference<Map<String, dynamic>> _assessmentsRef(
      String uid, String detectionId) {
    return _db
        .collection('users')
        .doc(uid)
        .collection('detections')
        .doc(detectionId)
        .collection('assessments');
  }

  /// Saves a new assessment event, returns the generated document ID.
  Future<String> saveAssessment(FieldAssessment assessment) async {
    final col = _assessmentsRef(assessment.userId, assessment.detectionId);
    final docRef = assessment.id.isEmpty ? col.doc() : col.doc(assessment.id);
    final data = assessment.toMap();
    data['id'] = docRef.id;
    await docRef.set(data);
    debugPrint(
        '[FieldAssessmentRepo] Saved assessment ${docRef.id} for detection ${assessment.detectionId}');
    return docRef.id;
  }

  /// Streams all assessments for a detection point, ordered newest first.
  Stream<List<FieldAssessment>> streamAssessments(
      String uid, String detectionId) {
    try {
      return _assessmentsRef(uid, detectionId)
          .orderBy('createdAt', descending: true)
          .snapshots()
          .map((snap) => snap.docs
              .map((doc) => FieldAssessment.fromMap(doc.data(), doc.id))
              .toList());
    } catch (e) {
      debugPrint('[FieldAssessmentRepo] Stream error: $e');
      return const Stream.empty();
    }
  }

  /// One-shot fetch of assessments for a detection point (newest first, capped at [limit]).
  Future<List<FieldAssessment>> fetchAssessments(
      String uid, String detectionId, {int limit = 5}) async {
    try {
      final snap = await _assessmentsRef(uid, detectionId)
          .orderBy('createdAt', descending: true)
          .limit(limit)
          .get();
      return snap.docs
          .map((doc) => FieldAssessment.fromMap(doc.data(), doc.id))
          .toList();
    } catch (e) {
      debugPrint('[FieldAssessmentRepo] Fetch error: $e');
      return [];
    }
  }
}
