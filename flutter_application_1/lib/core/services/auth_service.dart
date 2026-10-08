import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';

class AuthService {
  static final _auth = FirebaseAuth.instance;
  static final _db   = FirebaseFirestore.instance;

  static User? get currentUser => _auth.currentUser;
  static Stream<User?> get authStateChanges => _auth.authStateChanges();

  // Holds an error from a failed registration so the next LoginScreen instance
  // (created when user.delete() fires authStateChanges) can show it.
  // Consumed (cleared) on first read.
  static String? _pendingRegistrationError;
  static String? get pendingRegistrationError {
    final e = _pendingRegistrationError;
    _pendingRegistrationError = null;
    return e;
  }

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
    final data = doc.data()!;
    if ((data['active'] as bool? ?? true) == false) {
      await _auth.signOut();
      throw Exception('Account deactivated — contact the owner.');
    }
    return (data['role'] as String? ?? 'customer').toLowerCase();
  }

  static Future<void> signOut() => _auth.signOut();

  static Future<String?> getRole() async {
    final user = _auth.currentUser;
    if (user == null) return null;
    final doc  = await _db.collection('users').doc(user.uid).get();
    final data = doc.data();
    if (data == null) return null;
    if ((data['active'] as bool? ?? true) == false) {
      await _auth.signOut(); // auth stream fires null → LoginScreen shown
      return null;
    }
    return (data['role'] as String?)?.toLowerCase();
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

  /// Creates a new Firebase Auth account and initialises its Firestore records.
  ///
  /// The `users` doc is always written with `role: 'customer'` regardless of
  /// [role] — this satisfies the Firestore create rule, which restricts
  /// self-created docs to role 'customer'. For accounts that need a different
  /// role, call [setUserRole] while signed in as an admin immediately after.
  ///
  /// A `customers` doc is created only when [role] is 'customer'.
  /// Enforces one-account-per-phone via a transactional phoneIndex write.
  /// If any Firestore write fails the Firebase Auth account is deleted so the
  /// email is not permanently locked.
  /// Signs out the newly created user before returning.
  /// Returns the uid of the new account.
  static Future<String> registerUser({
    required String firstName,
    required String lastName,
    required String email,
    required String password,
    required String role,
    String contact = '',
    String address = '',
    bool   termsAccepted = false,
  }) async {
    final fullName        = '$firstName $lastName'.trim();
    final normalizedPhone = _normalizePhone(contact.trim());

    final cred = await _auth.createUserWithEmailAndPassword(
      email: email.trim(),
      password: password,
    );
    final uid = cred.user!.uid;

    try {
      // Phone uniqueness — transactional read+write closes the race window.
      if (normalizedPhone.isNotEmpty) {
        await _db.runTransaction((tx) async {
          final phoneRef = _db.collection('phoneIndex').doc(normalizedPhone);
          final existing = await tx.get(phoneRef);
          if (existing.exists) {
            throw Exception(
                'This phone number is already registered to another account.');
          }
          tx.set(phoneRef, {
            'uid':       uid,
            'createdAt': FieldValue.serverTimestamp(),
          });
        });
      }

      await _db.collection('users').doc(uid).set({
        'name':      fullName,
        'email':     email.trim(),
        'role':      'customer', // always 'customer' at creation — Firestore rule constraint
        'contact':   contact.trim(),
        'createdAt': FieldValue.serverTimestamp(),
      });

      if (role.toLowerCase() == 'customer') {
        await _db.collection('customers').doc(uid).set({
          'uid':              uid,
          'fullName':         fullName,
          'firstName':        firstName.trim(),
          'lastName':         lastName.trim(),
          'email':            email.trim(),
          'contact':          contact.trim(),
          'address':          address.trim(),
          'type':             'New',
          'points':           0,
          'createdAt':        FieldValue.serverTimestamp(),
          if (termsAccepted) ...{
            'termsAcceptedAt': FieldValue.serverTimestamp(),
            'termsVersion':    '1.0',
          },
        });
      }
    } catch (e) {
      // Store error BEFORE delete() — delete fires authStateChanges(null), which
      // replaces the current widget tree before _register()'s catch can render it.
      // The new LoginScreen reads this via AuthService.pendingRegistrationError.
      _pendingRegistrationError = e.toString().replaceFirst('Exception: ', '');
      try { await cred.user!.delete(); } catch (_) {}
      rethrow;
    }

    await _auth.signOut();
    return uid;
  }

  /// Normalises a Philippine phone number to E.164 (+639xxxxxxxxx).
  /// Returns empty string if the input is empty or unrecognisable.
  static String _normalizePhone(String raw) {
    if (raw.isEmpty) return '';
    final digits = raw.replaceAll(RegExp(r'[^\d]'), '');
    if (digits.isEmpty) return '';
    if (digits.length == 11 && digits.startsWith('0')) {
      return '+63${digits.substring(1)}';      // 09xxxxxxxxx
    }
    if (digits.length == 12 && digits.startsWith('63')) {
      return '+$digits';                        // 639xxxxxxxxx
    }
    if (digits.length == 10) return '+63$digits'; // 9xxxxxxxxx
    return raw.trim();
  }

  /// Updates a user's role. The caller MUST be signed in as an admin —
  /// the Firestore update rule allows admins to change any field, including role.
  /// Staff and self-update branches both block role changes.
  static Future<void> setUserRole(String uid, String role) =>
      _db.collection('users').doc(uid).update({'role': role.toLowerCase()});
}
