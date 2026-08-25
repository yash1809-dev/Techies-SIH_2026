import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'user_repository.dart';
import '../models/user_profile.dart';

/// Centralized authentication service providing Firebase Authentication state and operations.
class AuthService {
  static final AuthService _instance = AuthService._internal();
  factory AuthService() => _instance;
  AuthService._internal();

  static AuthService get instance => _instance;

  FirebaseAuth get _auth => FirebaseAuth.instance;
  UserRepository get _userRepository => UserRepository.instance;

  /// Stream of authentication state changes.
  Stream<User?> get authStateChanges {
    try {
      return _auth.authStateChanges();
    } catch (_) {
      return const Stream.empty();
    }
  }

  /// Current signed-in Firebase user (or null if unauthenticated).
  User? get currentUser {
    try {
      return _auth.currentUser;
    } catch (_) {
      return null;
    }
  }

  /// Current user's unique Firebase UID.
  String? get currentUid => currentUser?.uid;

  /// True if a user is currently authenticated.
  bool get isAuthenticated => currentUser != null;

  /// Creates a new user account with email and password, sets display name,
  /// and creates a corresponding Firestore profile at `users/{uid}`.
  Future<UserCredential> registerWithEmailAndPassword({
    required String name,
    required String email,
    required String password,
  }) async {
    debugPrint('[AUTH] registration started for email: ${email.trim()}');
    try {
      debugPrint('[AUTH] createUser started');
      final credential = await _auth.createUserWithEmailAndPassword(
        email: email.trim(),
        password: password,
      );

      final user = credential.user;
      debugPrint('[AUTH] createUser completed (uid: ${user?.uid})');

      if (user != null) {
        try {
          await user.updateDisplayName(name.trim());
          await user.reload();
        } catch (e) {
          debugPrint('[AUTH] updateDisplayName warning: $e');
        }

        // Create Firestore profile document at users/{uid}
        debugPrint('[FIRESTORE] profile write started');
        try {
          final newProfile = UserProfile.newProfile(
            uid: user.uid,
            name: name.trim(),
            email: email.trim(),
          );
          await _userRepository.createUserProfile(newProfile);
          debugPrint('[FIRESTORE] profile write completed');
        } catch (firestoreError) {
          debugPrint('[FIRESTORE] profile write failed or timed out: $firestoreError');
          if (firestoreError is FirebaseException) {
            debugPrint('[FIRESTORE] FirebaseException code: ${firestoreError.code}, message: ${firestoreError.message}');
          }
          // Do not fail user account creation if Firestore backend is initializing/offline
        }
      }

      return credential;
    } catch (e) {
      debugPrint('[AUTH] registration error: $e');
      if (e is FirebaseAuthException) {
        debugPrint('[AUTH] FirebaseAuthException code: ${e.code}, message: ${e.message}');
      }
      rethrow;
    }
  }

  /// Signs in an existing user with email and password.
  Future<UserCredential> signInWithEmailAndPassword({
    required String email,
    required String password,
  }) async {
    try {
      return await _auth.signInWithEmailAndPassword(
        email: email.trim(),
        password: password,
      );
    } catch (e) {
      rethrow;
    }
  }

  /// Sends a password reset email via Firebase Authentication.
  Future<void> sendPasswordResetEmail(String email) async {
    try {
      await _auth.sendPasswordResetEmail(email: email.trim());
    } catch (e) {
      rethrow;
    }
  }

  /// Updates the user's display name both in Firebase Auth and in Firestore.
  Future<void> updateDisplayName(String name) async {
    final user = _auth.currentUser;
    if (user != null) {
      await user.updateDisplayName(name.trim());
      await _userRepository.updateUserProfile(user.uid, {'name': name.trim()});
    }
  }

  /// Signs out the user and clears in-memory auth state.
  Future<void> signOut() async {
    await _auth.signOut();
  }

  /// Maps Firebase exceptions to clean, user-friendly UI messages.
  static String getFriendlyErrorMessage(dynamic error) {
    if (error is FirebaseAuthException) {
      switch (error.code) {
        case 'user-not-found':
          return 'No user found with this email address.';
        case 'wrong-password':
          return 'Incorrect password. Please try again.';
        case 'invalid-credential':
          return 'Invalid email or password. Please verify your credentials.';
        case 'email-already-in-use':
          return 'An account already exists for this email address.';
        case 'invalid-email':
          return 'Please enter a valid email address.';
        case 'weak-password':
          return 'The password is too weak. Please use at least 8 characters.';
        case 'user-disabled':
          return 'This account has been disabled. Please contact support.';
        case 'too-many-requests':
          return 'Too many attempts. Please wait a moment and try again.';
        case 'network-request-failed':
          return 'Network error. Please check your internet connection.';
        case 'operation-not-allowed':
          return 'Email/password login is not enabled in Firebase Console.';
        default:
          return error.message ?? 'An authentication error occurred. Please try again.';
      }
    }
    return error?.toString() ?? 'An unexpected error occurred. Please try again.';
  }
}
