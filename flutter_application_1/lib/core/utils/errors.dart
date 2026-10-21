/// Unwraps boxed web errors into a human-readable string.
///
/// Flutter web wraps JS-Promise rejections as:
///   "Dart exception thrown from converted Future: Exception: MSG"
/// This strips all known wrappers so the user sees only MSG.
String friendlyError(Object e) {
  final raw = e.toString();

  // Firestore permission-denied — caller hit an access rule or session expired.
  if (raw.contains('permission-denied') ||
      raw.contains('Missing or insufficient permissions')) {
    return "You don't have permission to do that, or your session expired. "
        "Please refresh and try again.";
  }

  var msg = raw;
  // Unwrap Flutter-web JS interop boxing
  msg = msg.replaceFirst(
    RegExp(r'^Dart exception thrown from converted Future:\s*'),
    '',
  );
  // Strip standard Exception / Error prefix
  msg = msg.replaceFirst(RegExp(r'^(?:Exception|Error):\s*'), '');
  // Strip Firebase error code prefix like [firebase_firestore/unavailable]
  msg = msg.replaceFirst(RegExp(r'^\[[^\]]+\]\s*'), '');
  return msg.trim();
}
