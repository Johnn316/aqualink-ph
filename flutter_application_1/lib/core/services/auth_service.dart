import 'package:flutter/foundation.dart';
import 'package:flutter_application_1/core/utils/errors.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import '../utils/ph_phone.dart';
import 'current_user.dart';
import 'session_service.dart';

class AuthService {
  static final _auth = FirebaseAuth.instance;
  static final _db = FirebaseFirestore.instance;

  static User? get currentUser => _auth.currentUser;
  static Stream<User?> get authStateChanges => _auth.authStateChanges();

  // Set to true before createUserWithEmailAndPassword, cleared in the finally
  // block of registerUser(). While true, _AuthGate shows a loading screen and
  // skips getRole()/signOut() — preventing the race where _AuthGate reacts to
  // the auth state change before registerUser() has written the Firestore docs.
  static final registering = ValueNotifier<bool>(false);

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
    SessionService.beginSignIn();
    final UserCredential cred;
    try {
      cred = await _auth.signInWithEmailAndPassword(
        email: email.trim(),
        password: password,
      );
    } catch (e) {
      SessionService.abortSignIn();
      rethrow;
    }
    final doc = await _db.collection('users').doc(cred.user!.uid).get();
    if (!doc.exists) {
      // Auth succeeded but no users doc — registration was incomplete.
      // Sign out first so _AuthGate resets; store message so the new LoginScreen shows it.
      debugPrint(
        '[AuthService.signIn] users doc missing for ${cred.user!.uid}',
      );
      _pendingRegistrationError =
          'Account setup incomplete — please contact the station.';
      SessionService.abortSignIn();
      await _auth.signOut();
      throw Exception('Account setup incomplete — please contact the station.');
    }
    final data = doc.data()!;
    if ((data['active'] as bool? ?? true) == false) {
      SessionService.abortSignIn();
      await _auth.signOut();
      throw Exception('Account deactivated — contact the owner.');
    }
    // Newest login wins: this device becomes the account's active session.
    await SessionService.finishSignIn(cred.user!.uid);
    return (data['role'] as String? ?? 'customer').toLowerCase();
  }

  /// Shown on the next LoginScreen (e.g. "signed in on another device").
  static void setPendingMessage(String message) =>
      _pendingRegistrationError = message;

  static Future<void> signOut({bool forgetSession = true}) {
    CurrentUser.clear();
    SessionService.clear(forgetLocal: forgetSession);
    return _auth.signOut();
  }

  static Future<String?> getRole() async {
    final user = _auth.currentUser;
    if (user == null) return null;
    final doc = await _db.collection('users').doc(user.uid).get();
    final data = doc.data();
    if (data == null) {
      debugPrint('[AuthService.getRole] users doc missing for ${user.uid}');
      _pendingRegistrationError =
          'Account setup incomplete — please contact the station.';
      await _auth.signOut();
      return null;
    }
    if ((data['active'] as bool? ?? true) == false) {
      await _auth.signOut();
      return null;
    }
    final role = (data['role'] as String?)?.toLowerCase();
    CurrentUser.uid = user.uid;
    CurrentUser.role = role ?? '';
    CurrentUser.staffRole = data['staffRole'] as String? ?? '';
    CurrentUser.name = data['name'] as String? ?? user.email ?? '';
    CurrentUser.isSuperAdmin = data['isSuperAdmin'] as bool? ?? false;
    return role;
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
  /// On success the user remains signed in; _AuthGate routes them to CustomerLayout.
  /// Returns the uid of the new account.
  static Future<String> registerUser({
    required String firstName,
    required String lastName,
    required String email,
    required String password,
    required String role,
    String contact = '',
    String address = '',
    bool termsAccepted = false,
  }) async {
    final fullName = '$firstName $lastName'.trim();
    final normalizedPhone = normalizePHPhone(contact.trim());

    // Block _AuthGate from reacting to the auth state change fired by
    // createUserWithEmailAndPassword until all Firestore writes are done.
    registering.value = true;

    // ── Step 1: Auth account create ──────────────────────────────────────────
    late UserCredential cred;
    try {
      cred = await _auth.createUserWithEmailAndPassword(
        email: email.trim(),
        password: password,
      );
    } on FirebaseAuthException {
      registering.value = false; // no account created, unblock immediately
      rethrow;
    }
    final uid = cred.user!.uid;

    try {
      // ── Step 2: Token refresh ─────────────────────────────────────────────────
      // Flutter Web: Firestore SDK picks up auth tokens asynchronously.
      // Without a forced refresh the first write can fire with request.auth == null
      // → isSignedIn() = false → PERMISSION_DENIED on every subsequent rule.
      try {
        final tok = await cred.user!.getIdToken(true);
        debugPrint(
          '[registerUser:token] OK uid=$uid token=${(tok ?? '').substring(0, (tok?.length ?? 0) >= 8 ? 8 : tok?.length ?? 0)}…',
        );
      } catch (e) {
        throw Exception(
          await _cleanup(cred, email, password, 'token-refresh', e),
        );
      }

      // ── Step 3 (if phone provided): phoneIndex create ────────────────────────
      // Rule  : allow create if isSignedIn() && uid == request.auth.uid
      //         allow update ONLY for admin
      // A set() on a new doc → create (allowed).
      // A set() on an existing doc → update (denied for non-admin) → permission-denied
      // → translated to a user-friendly duplicate-number message below.
      if (normalizedPhone.isNotEmpty) {
        try {
          await _db.collection('phoneIndex').doc(normalizedPhone).set({
            'uid': uid,
            'createdAt': FieldValue.serverTimestamp(),
          });
          debugPrint('[registerUser:phoneIndex] OK key=$normalizedPhone');
        } catch (e) {
          final friendly =
              (e is FirebaseException && e.code == 'permission-denied')
              ? Exception(
                  'This phone number is already registered — please sign in.',
                )
              : e;
          throw Exception(
            await _cleanup(cred, email, password, 'phoneIndex', friendly),
          );
        }
      }

      // ── Step 4: users/{uid} ───────────────────────────────────────────────────
      // Rule  : allow create: if isAdmin()
      //           || (isSignedIn()
      //               && request.auth.uid == uid
      //               && request.resource.data.role == 'customer')
      // Write : users/{uid}
      //         { name, email, role: 'customer', contact, createdAt: serverTimestamp() }
      // Match : request.auth.uid == uid  → uid == uid  ✓
      //         request.resource.data.role == 'customer'  → 'customer'  ✓
      try {
        await _db.collection('users').doc(uid).set({
          'name': fullName,
          'email': email.trim(),
          'role': 'customer',
          'contact': contact.trim(),
          'createdAt': FieldValue.serverTimestamp(),
        });
        debugPrint('[registerUser:users] OK uid=$uid');
      } catch (e) {
        throw Exception(await _cleanup(cred, email, password, 'users doc', e));
      }

      // ── Step 5: customers/{uid} ───────────────────────────────────────────────
      // Rule  : allow create: if isSignedIn() && (
      //           isAdminOrStaff()
      //           || (request.auth.uid == customerId
      //               && request.resource.data.termsAcceptedAt == request.time
      //               && request.resource.data.termsVersion is string))
      // Write : customers/{uid}  (customerId == uid)
      //         { uid, fullName, firstName, lastName, email, contact, address,
      //           type: 'New', points: 0, createdAt: serverTimestamp(),
      //           termsAcceptedAt: serverTimestamp(), termsVersion: '1.0' }
      // Match : request.auth.uid == customerId  → uid == uid  ✓
      //         termsAcceptedAt == request.time → serverTimestamp() ← SDK must resolve
      //         termsVersion is string          → '1.0'  ✓
      if (role.toLowerCase() == 'customer') {
        try {
          await _db.collection('customers').doc(uid).set({
            'uid': uid,
            'fullName': fullName,
            'firstName': firstName.trim(),
            'lastName': lastName.trim(),
            'email': email.trim(),
            'contact': contact.trim(),
            'address': address.trim(),
            'type': 'New',
            'points': 0,
            'onboardingComplete': false,
            'createdAt': FieldValue.serverTimestamp(),
            if (termsAccepted) ...{
              'termsAcceptedAt': FieldValue.serverTimestamp(),
              'termsVersion': '1.0',
            },
          });
          debugPrint(
            '[registerUser:customers] OK uid=$uid termsAccepted=$termsAccepted',
          );
        } catch (e) {
          throw Exception(
            await _cleanup(cred, email, password, 'customers doc', e),
          );
        }
      }

      // ── Step 6: Email verification (customer only, errors silently ignored) ──
      if (role.toLowerCase() == 'customer') {
        try {
          await cred.user!.sendEmailVerification();
          debugPrint('[registerUser:verify] email sent uid=$uid');
        } catch (e) {
          debugPrint('[registerUser:verify] failed (ignored): $e');
        }
      }

      // Stay signed in — _AuthGate will call getRole() and route to CustomerLayout.
      return uid;
    } finally {
      registering.value = false;
    }
  }

  // Flutter Web boxes Dart exceptions thrown from JS Promise callbacks;
  // friendlyError unwraps them so banners show the real cause.
  static String _unwrapWebError(Object e) => friendlyError(e);

  // Tags the error with the failing step, sets _pendingRegistrationError,
  // deletes the orphaned Auth account, and returns the tagged string for rethrowing.
  static Future<String> _cleanup(
    UserCredential cred,
    String email,
    String password,
    String step,
    Object e,
  ) async {
    final code = e is FirebaseException ? e.code : 'client';
    final detail = _unwrapWebError(e);
    final tagged = 'Registration failed at [$step]: [$code] $detail';
    debugPrint('[registerUser] $tagged');
    _pendingRegistrationError = tagged;

    // cred.user is the direct reference from createUserWithEmailAndPassword —
    // immune to _auth.currentUser propagation delays on Flutter Web.
    final user = cred.user;
    if (user != null) {
      try {
        await user.reauthenticateWithCredential(
          EmailAuthProvider.credential(email: email, password: password),
        );
        await user.delete();
        debugPrint('[registerUser] Auth cleanup OK (${user.uid})');
      } catch (deleteErr) {
        debugPrint(
          '[registerUser] Auth cleanup FAILED (${user.uid}): $deleteErr',
        );
        _pendingRegistrationError =
            '$tagged\n\nEmail reserved — contact the station to remove it.';
        // delete() failed — sign out explicitly so _AuthGate doesn't route an
        // incompletely-registered user into CustomerLayout.
        await _auth.signOut();
      }
    } else {
      debugPrint('[registerUser] cred.user is null — cannot clean up');
    }

    return _pendingRegistrationError!;
  }

  static Future<void> setUserRole(String uid, String role) =>
      _db.collection('users').doc(uid).update({'role': role.toLowerCase()});
}
