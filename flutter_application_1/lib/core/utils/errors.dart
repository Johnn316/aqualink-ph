/// Unwraps boxed web errors into a human-readable string.
///
/// Flutter web wraps JS-Promise rejections as:
///   "Dart exception thrown from converted Future: Exception: MSG"
/// This strips all known wrappers so the user sees only MSG.
String friendlyError(Object e) {
  final raw = e.toString();

  // Firestore permission-denied — customer likely hit an access rule.
  // Show a friendly message instead of the raw Firebase error text.
  if (raw.contains('permission-denied') ||
      raw.contains('Missing or insufficient permissions')) {
    return "Couldn't place your order. Please try again or contact the station.";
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
