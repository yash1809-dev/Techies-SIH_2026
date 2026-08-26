import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';
import '../models/farm_model.dart';

/// Repository for isolated farm boundary storage in Firestore `users/{uid}/farms/{farmId}`.
class FarmRepository {
  static final FarmRepository _instance = FarmRepository._internal();
  factory FarmRepository() => _instance;
  FarmRepository._internal();

  static FarmRepository get instance => _instance;

  FirebaseFirestore get _firestore => FirebaseFirestore.instance;

  CollectionReference<Map<String, dynamic>> _farmsCollection(String uid) =>
      _firestore.collection('users').doc(uid).collection('farms');

  /// Saves or updates a farm boundary document.
  Future<String> saveFarm(FarmModel farm) async {
    final docRef = farm.id.isNotEmpty
        ? _farmsCollection(farm.userId).doc(farm.id)
        : _farmsCollection(farm.userId).doc();

    final data = farm.toMap();
    data['id'] = docRef.id;

    debugPrint('[FarmRepository] Saving farm ${docRef.id} for user ${farm.userId}');
    await docRef.set(data, SetOptions(merge: true));
    return docRef.id;
  }

  /// Real-time stream of all farms belonging to the authenticated user.
  Stream<List<FarmModel>> streamUserFarms(String uid) {
    try {
      return _farmsCollection(uid)
          .orderBy('createdAt', descending: true)
          .snapshots()
          .map((snapshot) {
        return snapshot.docs
            .map((doc) => FarmModel.fromMap(doc.data(), doc.id))
            .toList();
      });
    } catch (e) {
      debugPrint('[FarmRepository] Stream error: $e');
      return const Stream.empty();
    }
  }

  /// Fetches all farms belonging to the user.
  Future<List<FarmModel>> getUserFarms(String uid) async {
    try {
      final snap = await _farmsCollection(uid).get();
      return snap.docs
          .map((doc) => FarmModel.fromMap(doc.data(), doc.id))
          .toList();
    } catch (e) {
      debugPrint('[FarmRepository] getUserFarms error: $e');
      return [];
    }
  }

  /// Fetches a single farm by ID.
  Future<FarmModel?> getFarm(String uid, String farmId) async {
    try {
      final doc = await _farmsCollection(uid).doc(farmId).get();
      if (!doc.exists || doc.data() == null) return null;
      return FarmModel.fromMap(doc.data()!, doc.id);
    } catch (e) {
      debugPrint('[FarmRepository] getFarm error: $e');
      return null;
    }
  }

  /// Deletes a farm by ID.
  Future<void> deleteFarm(String uid, String farmId) async {
    try {
      await _farmsCollection(uid).doc(farmId).delete();
      debugPrint('[FarmRepository] Deleted farm $farmId');
    } catch (e) {
      debugPrint('[FarmRepository] deleteFarm error: $e');
      rethrow;
    }
  }
}
