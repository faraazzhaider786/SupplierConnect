import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';

class FirebaseBackend {
  FirebaseAuth get _auth => FirebaseAuth.instance;
  FirebaseFirestore get _firestore => FirebaseFirestore.instance;

  String? get currentUid => _auth.currentUser?.uid;

  Future<void> createAccount({
    required String name,
    required String email,
    required String password,
    required String phoneNumber,
    required String role,
  }) async {
    final normalizedEmail = email.trim();
    final currentUser = _auth.currentUser;
    final User? user;
    if (currentUser?.email?.toLowerCase() == normalizedEmail.toLowerCase()) {
      await currentUser!.reauthenticateWithCredential(
        EmailAuthProvider.credential(
          email: normalizedEmail,
          password: password,
        ),
      );
      user = currentUser;
    } else {
      final credential = await _auth.createUserWithEmailAndPassword(
        email: normalizedEmail,
        password: password,
      );
      user = credential.user;
    }
    if (user == null) {
      throw StateError(
        'Firebase created the account without returning a user.',
      );
    }
    await user.updateDisplayName(name.trim());
    await _firestore.collection('users').doc(user.uid).set({
      'uid': user.uid,
      'name': name.trim(),
      'email': normalizedEmail,
      'phoneNumber': phoneNumber.trim(),
      'role': role,
      'createdAt': FieldValue.serverTimestamp(),
      'updatedAt': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));
  }

  Future<void> signInWithEmail({
    required String email,
    required String password,
  }) async {
    await _auth.signInWithEmailAndPassword(
      email: email.trim(),
      password: password,
    );
  }

  Future<String?> loadCurrentUserRole() async {
    final user = _auth.currentUser;
    if (user == null) return null;
    final snapshot = await _firestore.collection('users').doc(user.uid).get();
    return snapshot.data()?['role'] as String?;
  }

  Future<void> sendPasswordResetEmail(String email) async {
    await _auth.sendPasswordResetEmail(email: email.trim());
  }

  Future<void> saveBusinessProfile({
    required String name,
    required String phoneNumber,
    required String role,
    required String businessName,
    required String businessType,
    required String province,
    required String city,
    required String area,
    required String streetAddress,
  }) async {
    final user = _auth.currentUser;
    if (user == null) {
      throw StateError('Sign in before saving a business profile.');
    }

    await _firestore.collection('users').doc(user.uid).set({
      'uid': user.uid,
      'name': name.trim(),
      'email': user.email,
      'phoneNumber': phoneNumber.trim(),
      'role': role,
      'businessName': businessName.trim(),
      'businessType': businessType,
      'address': {
        'province': province,
        'city': city,
        'area': area.trim(),
        'street': streetAddress.trim(),
      },
      'updatedAt': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));
  }

  Future<void> signOut() => _auth.signOut();
}
