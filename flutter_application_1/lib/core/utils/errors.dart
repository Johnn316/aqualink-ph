import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_application_1/core/utils/js_error_unbox_stub.dart'
    if (dart.library.js_interop) 'package:flutter_application_1/core/utils/js_error_unbox_web.dart';

/// Thrown when a Firestore transaction finds the order's status has changed
/// before our write could land.
class StaleOrderException implements Exception {
  final String currentStatus;
  final String handledByName;
  const StaleOrderException(this.currentStatus, this.handledByName);
  @override
  String toString() => 'Already updated to "$currentStatus" by $handledByName';
}

const _kPermissionDenied =
    "You don't have permission to do that. Please refresh and try again.";
const _kUnavailable = 'No connection. Please try again.';
const _kGeneric     = 'Something went wrong. Please try again.';

/// Walks the boxing layers Flutter web adds around errors thrown inside
/// converted Futures (Firestore transactions, callables) until it reaches a
/// [FirebaseException] (incl. FirebaseFunctionsException) or a String.
/// Each layer is read via `.error` (Dart wrappers such as AsyncError) or the
/// JS `error` property; every read is guarded.
Object unwrapError(Object e) {
  var cur = e;
  for (var i = 0; i < 8; i++) {
    if (cur is FirebaseException || cur is String) return cur;
    Object? inner;
    try {
      inner = (cur as dynamic).error as Object?;
    } catch (_) {
      inner = null;
    }
    inner ??= unboxJsError(cur);
    if (inner == null || identical(inner, cur)) break;
    cur = inner;
  }
  return cur;
}

/// Unwraps boxed web errors and maps Firebase codes to a short,
/// human-readable message. Callable (HttpsError) messages pass through as-is.
String friendlyError(Object e) {
  final err = unwrapError(e);

  String? code;
  String  message;
  if (err is FirebaseException) {
    code    = err.code;
    message = err.message ?? '';
    // Callable errors carry the server's own wording — show it unchanged.
    if (err.plugin == 'firebase_functions' &&
        message.isNotEmpty &&
        code != 'internal' &&
        code != 'unavailable' &&
        code != 'permission-denied') {
      debugPrint('[friendlyError] callable code=$code message=$message');
      return message;
    }
  } else if (err is Map && err['code'] is String) {
    // Raw JS FirebaseError unboxed on web.
    code    = (err['code'] as String).split('/').last;
    message = err['message'] as String? ?? '';
  } else {
    final raw = err.toString();
    code    = _codeFromText(raw);
    message = _stripWrappers(raw);
  }
  debugPrint('[friendlyError] code=${code ?? '-'} message=$message');

  // Firestore SDK internal assertion errors — never show raw SDK text.
  final rawMsg = err.toString();
  if (rawMsg.contains('INTERNAL ASSERTION FAILED') ||
      (rawMsg.contains('Firestore') && rawMsg.contains('terminated'))) {
    return 'Something went wrong. Please refresh and try again.';
  }

  switch (code) {
    case 'permission-denied':
      return _kPermissionDenied;
    case 'unavailable':
    case 'deadline-exceeded':
      return _kUnavailable;
    case 'failed-precondition':
      return message.isNotEmpty
          ? _stripWrappers(message)
          : 'This action is not allowed right now.';
    case 'not-found':
      return message.isNotEmpty
          ? _stripWrappers(message)
          : 'That record no longer exists.';
    case 'already-exists':
      return message.isNotEmpty
          ? _stripWrappers(message)
          : 'That already exists.';
  }
  final text = _stripWrappers(message);
  if (text.isEmpty || text.startsWith('Dart exception thrown from converted Future')) {
    return _kGeneric;
  }
  return text;
}

String? _codeFromText(String msg) {
  if (msg.contains('permission-denied') ||
      msg.contains('Missing or insufficient permissions') ||
      msg.contains('PERMISSION_DENIED')) {
    return 'permission-denied';
  }
  if (msg.contains('unavailable') || msg.contains('network-request-failed')) {
    return 'unavailable';
  }
  return null;
}

/// Strips Dart/JS interop prefixes ("Exception: ", "FirebaseError: ",
/// "[cloud_firestore/code] ") from a message.
String _stripWrappers(String msg) {
  var stripped = true;
  while (stripped) {
    final before = msg;
    msg = msg.replaceFirst(RegExp(r'^(?:Exception|Error|Bad state):\s*'), '');
    msg = msg.replaceFirst(
      RegExp(r'^Dart exception thrown from converted Future:\s*(?:Exception:\s*)?'),
      '',
    );
    msg = msg.replaceFirst(RegExp(r'^FirebaseError:\s*'), '');
    msg = msg.replaceFirst(RegExp(r'^\[[^\]]+\]\s*'), '');
    stripped = msg != before;
  }
  return msg.trim();
}
