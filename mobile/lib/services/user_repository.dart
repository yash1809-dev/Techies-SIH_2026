import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';
import '../models/user_profile.dart';

/// Repository for isolated user profile storage in Firestore `users/{uid}`.
class UserRepository {
  static final UserRepository _instance = UserRepository._internal();
  factory UserRepository() => _instance;
  UserRepository._internal();

  static UserRepository get instance => _instance;

  FirebaseFirestore get _firestore => FirebaseFirestore.instance;

  CollectionReference<Map<String, dynamic>> get _usersCollection =>
      _firestore.collection('users');

  /// Creates or replaces a user profile document at `users/{uid}`.
  Future<void> createUserProfile(UserProfile profile) async {
    debugPrint('[FIRESTORE] profile write started for uid: ${profile.uid}');
    try {
      await _usersCollection
          .doc(profile.uid)
          .set(profile.toMap(), SetOptions(merge: true))
          .timeout(
            const Duration(seconds: 8),
            onTimeout: () {
              debugPrint('[FIRESTORE] Warning: profile write timed out after 8s. Continuing.');
            },
          );
      debugPrint('[FIRESTORE] profile write completed for uid: ${profile.uid}');
    } catch (e) {
      debugPrint('[FIRESTORE] profile write error: $e');
      rethrow;
    }
  }

  /// Fetches the user profile document for a given UID.
  Future<UserProfile?> getUserProfile(String uid) async {
    final doc = await _usersCollection.doc(uid).get();
    if (!doc.exists || doc.data() == null) {
      return null;
    }
    return UserProfile.fromMap(doc.data()!, uid);
  }

  /// Real-time stream of the user profile document.
  Stream<UserProfile?> streamUserProfile(String uid) {
    try {
      return _usersCollection.doc(uid).snapshots().map((snapshot) {
        if (!snapshot.exists || snapshot.data() == null) {
          return null;
        }
        return UserProfile.fromMap(snapshot.data()!, uid);
      });
    } catch (_) {
      return const Stream.empty();
    }
  }

  /// Updates fields in `users/{uid}`.
  Future<void> updateUserProfile(String uid, Map<String, dynamic> data) async {
    final updateData = Map<String, dynamic>.from(data);
    updateData['updatedAt'] = FieldValue.serverTimestamp();
    await _usersCollection.doc(uid).set(updateData, SetOptions(merge: true));
  }
}
