import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';
import '../models/field_assessment.dart';
import '../screens/assistant/models/chat_message.dart';

/// Repository for structured field assessment history and persistent field point conversation stored at:
/// users/{uid}/detections/{detectionId}/assessments/{assessmentId}
/// users/{uid}/detections/{detectionId}/messages/{messageId}
///
/// Ensures strict point-level data isolation and seamless conversation recovery across app restarts.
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

  /// Reference to the messages subcollection for a specific detection point.
  CollectionReference<Map<String, dynamic>> _messagesRef(
      String uid, String detectionId) {
    return _db
        .collection('users')
        .doc(uid)
        .collection('detections')
        .doc(detectionId)
        .collection('messages');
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

  /// Saves a chat message to the persistent field point conversation subcollection.
  Future<void> saveChatMessage(
      String uid, String detectionId, ChatMessage message) async {
    try {
      final col = _messagesRef(uid, detectionId);
      final docRef = col.doc(message.id);
      await docRef.set(message.toMap());
      debugPrint('[FieldAssessmentRepo] Persisted message ${message.id} for point $detectionId');
    } catch (e) {
      debugPrint('[FieldAssessmentRepo] Message save warning: $e');
    }
  }

  /// Fetches persistent chat messages for a detection point, ordered oldest to newest.
  Future<List<ChatMessage>> fetchChatMessages(
      String uid, String detectionId, {int limit = 60}) async {
    try {
      final snap = await _messagesRef(uid, detectionId)
          .orderBy('timestamp', descending: false)
          .limit(limit)
          .get();
      return snap.docs
          .map((doc) => ChatMessage.fromMap(doc.data(), doc.id))
          .toList();
    } catch (e) {
      debugPrint('[FieldAssessmentRepo] Fetch chat messages error: $e');
      return [];
    }
  }
}
