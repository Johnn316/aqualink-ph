import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';

class AuthService {
  static final _auth = FirebaseAuth.instance;
  static final _db   = FirebaseFirestore.instance;

  static User? get currentUser => _auth.currentUser;
  static Stream<User?> get authStateChanges => _auth.authStateChanges();

  /// Signs in and returns the user's role ('admin', 'staff', 'customer').
  /// Throws [FirebaseAuthException] on bad credentials.
  /// Throws [Exception] if user has no role document in Firestore.
  static Future<String> signIn(String email, String password) async {
    final cred = await _auth.signInWithEmailAndPassword(
      email: email.trim(),
      password: password,
    );
    final doc = await _db.collection('users').doc(cred.user!.uid).get();
    if (!doc.exists) throw Exception('User record not found. Contact admin.');
    return (doc.data()?['role'] as String? ?? 'customer').toLowerCase();
  }

  static Future<void> signOut() => _auth.signOut();

  static Future<String?> getRole() async {
    final user = _auth.currentUser;
    if (user == null) return null;
    final doc = await _db.collection('users').doc(user.uid).get();
    return (doc.data()?['role'] as String?)?.toLowerCase();
  }

  static Future<String?> getDisplayName() async {
    final user = _auth.currentUser;
    if (user == null) return null;
    final doc = await _db.collection('users').doc(user.uid).get();
    return doc.data()?['name'] as String?;
  }

  static Future<String?> getContact() async {
    final user = _auth.currentUser;
    if (user == null) return null;
    final doc = await _db.collection('users').doc(user.uid).get();
    return doc.data()?['contact'] as String?;
  }

  /// Creates a new account with [role] ('admin', 'staff', or 'customer').
  /// Writes to `users` collection (all roles) and `customers` collection
  /// (customers only). Signs out immediately after — user must log in via
  /// the correct portal.
  static Future<void> registerUser({
    required String name,
    required String email,
    required String password,
    required String role,
    String contact = '',
    String address = '',
  }) async {
    final cred = await _auth.createUserWithEmailAndPassword(
      email: email.trim(),
      password: password,
    );
    final uid = cred.user!.uid;

    await _db.collection('users').doc(uid).set({
      'name': name.trim(),
      'email': email.trim(),
      'role': role.toLowerCase(),
      'contact': contact.trim(),
      'createdAt': FieldValue.serverTimestamp(),
    });

    if (role.toLowerCase() == 'customer') {
      await _db.collection('customers').doc(uid).set({
        'uid': uid,
        'fullName': name.trim(),
        'email': email.trim(),
        'contact': contact.trim(),
        'address': address.trim(),
        'type': 'New',
        'createdAt': FieldValue.serverTimestamp(),
      });
    }

    // Sign out so the new user logs in via the correct portal.
    await _auth.signOut();
  }
}
