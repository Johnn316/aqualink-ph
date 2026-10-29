import 'dart:async';
import 'dart:math';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';
import 'package:web/web.dart' as web;

/// Newest login wins (all roles).
///
/// Each sign-in creates a random sessionId, stores it in this browser
/// (localStorage — survives a refresh) and in users/{uid}.activeSessionId
/// with a device label and lastActiveAt. Every signed-in client listens to
/// its users doc; when activeSessionId changes to someone else's, it signs
/// out with "Your account was signed in on another device." Order writes
/// and callables carry the sessionId ([stamp]); firestore.rules and the
/// Cloud Functions refuse a stale one, so a device that was signed out can
/// no longer change anything even if its screen is still open.
class SessionService {
  static const staleMessage = 'Your account was signed in on another device.';

  /// The active sessionId of this browser for [_uid] (null when signed out).
  static String? currentId;
  static String? _uid;
  static StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>? _sub;
  static Completer<void>? _signingIn;
  static DateTime _lastTouch = DateTime.fromMillisecondsSinceEpoch(0);

  /// Called with the message when this device must sign out.
  static void Function(String message)? onStale;

  static Map<String, dynamic> stamp(Map<String, dynamic> data) =>
      currentId == null ? data : {...data, 'sessionId': currentId};

  static DocumentReference<Map<String, dynamic>> _user(String uid) =>
      FirebaseFirestore.instance.collection('users').doc(uid);

  static String _key(String uid) => 'al_session_$uid';
  static String? _read(String uid) {
    try { return web.window.localStorage.getItem(_key(uid)); } catch (_) { return null; }
  }
  static void _write(String uid, String? id) {
    try {
      if (id == null) {
        web.window.localStorage.removeItem(_key(uid));
      } else {
        web.window.localStorage.setItem(_key(uid), id);
      }
    } catch (_) {}
  }

  static String _newId() {
    final r = Random.secure();
    const chars = 'abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789';
    return List.generate(24, (_) => chars[r.nextInt(chars.length)]).join();
  }

  /// "Chrome on Windows", "Safari on iPhone"…
  static String deviceLabel([String? userAgent]) {
    var ua = userAgent ?? '';
    if (userAgent == null) {
      try { ua = web.window.navigator.userAgent; } catch (_) {}
    }
    final browser = ua.contains('Edg/') ? 'Edge'
        : ua.contains('OPR/') ? 'Opera'
        : ua.contains('SamsungBrowser') ? 'Samsung Internet'
        : ua.contains('Firefox/') ? 'Firefox'
        : ua.contains('Chrome/') ? 'Chrome'
        : ua.contains('Safari/') ? 'Safari' : 'Browser';
    final os = ua.contains('iPhone') ? 'iPhone'
        : ua.contains('iPad') ? 'iPad'
        : ua.contains('Android') ? (ua.contains('Mobile') ? 'Android phone' : 'Android tablet')
        : ua.contains('Windows') ? 'Windows'
        : ua.contains('Mac OS') ? 'Mac'
        : ua.contains('CrOS') ? 'Chromebook'
        : ua.contains('Linux') ? 'Linux' : 'device';
    return '$browser on $os';
  }

  // ── Sign-in ──────────────────────────────────────────────────────────────

  /// Call right before signInWithEmailAndPassword so [attach] (fired by the
  /// auth state change) waits for the new session instead of judging the old one.
  static void beginSignIn() => _signingIn ??= Completer<void>();

  /// After a successful sign-in: this device becomes the active session.
  static Future<void> finishSignIn(String uid) async {
    try {
      await _start(uid);
    } finally {
      _signingIn?.complete();
      _signingIn = null;
    }
  }

  static void abortSignIn() {
    _signingIn?.complete();
    _signingIn = null;
  }

  static Future<void> _start(String uid) async {
    final id = _newId();
    currentId = id;
    _uid = uid;
    _write(uid, id);
    await _user(uid).set({
      'activeSessionId': id,
      'sessionDevice':   deviceLabel(),
      'sessionStartedAt': FieldValue.serverTimestamp(),
      'lastActiveAt':    FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));
    _lastTouch = DateTime.now();
  }

  /// Called once the portal for [uid] is shown (fresh load or refresh).
  /// Reuses this browser's session when it is still the active one; signs
  /// out when another device has taken over; starts one when there is none.
  static Future<void> attach(String uid) async {
    if (_signingIn != null) await _signingIn!.future;
    if (_uid != uid || currentId == null) {
      final local = _read(uid);
      final active = (await _user(uid).get()).data()?['activeSessionId'] as String?;
      if (local != null && local == active) {
        currentId = local;
        _uid = uid;
      } else if (local != null && active != null) {
        // This browser's session was replaced while it was closed.
        _write(uid, null);
        currentId = null;
        onStale?.call(staleMessage);
        return;
      } else {
        await _start(uid);
      }
    }
    _listen(uid);
  }

  static void _listen(String uid) {
    _sub?.cancel();
    _sub = _user(uid).snapshots().listen((snap) {
      if (snap.metadata.hasPendingWrites) return;
      final active = snap.data()?['activeSessionId'] as String?;
      if (active != null && currentId != null && active != currentId) {
        debugPrint('[session] replaced by another device — signing out');
        _write(uid, null);
        currentId = null;
        // Cancel the listener FIRST to stop it from firing again while
        // sign-out unwinds other Firestore listeners (prevents the SDK
        // assertion "Unexpected state (ID: ca9 / b815)").
        _sub?.cancel();
        _sub = null;
        onStale?.call(staleMessage);
      }
    }, onError: (Object e) => debugPrint('[session] listener: $e'));
  }

  /// lastActiveAt, at most every 5 minutes of activity.
  static void touch() {
    final uid = _uid;
    if (uid == null || currentId == null) return;
    final now = DateTime.now();
    if (now.difference(_lastTouch) < const Duration(minutes: 5)) return;
    _lastTouch = now;
    _user(uid).update({'lastActiveAt': FieldValue.serverTimestamp()})
        .catchError((Object e) => debugPrint('[session] touch: $e'));
  }

  /// On sign-out: stop listening and forget this browser's session.
  static void clear({bool forgetLocal = true}) {
    _sub?.cancel();
    _sub = null;
    if (forgetLocal && _uid != null) _write(_uid!, null);
    currentId = null;
    _uid = null;
  }

  /// Admin "Sign out everywhere": every device of [uid] is signed out.
  static Map<String, dynamic> revokeFields() => {
    'activeSessionId': 'revoked-${_newId()}',
    'sessionRevokedAt': FieldValue.serverTimestamp(),
  };
}
