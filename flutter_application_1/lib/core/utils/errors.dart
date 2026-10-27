/// Unwraps boxed web errors into a human-readable string.
///
/// Flutter web wraps JS-Promise rejections as:
///   "Dart exception thrown from converted Future: Exception: MSG"
/// This strips all known wrappers so the user sees only MSG.
String friendlyError(Object e) {
  var msg = e.toString();

  // Strip outermost Exception/Error wrapper (may wrap the boxed message)
  msg = msg.replaceFirst(RegExp(r'^(?:Exception|Error):\s*'), '');
  // Unwrap Flutter-web JS interop boxing (handles "Exception: Dart exception…" too)
  msg = msg.replaceFirst(
    RegExp(r'^Dart exception thrown from converted Future:\s*(?:Exception:\s*)?'),
    '',
  );
  // Strip another Exception/Error layer after unboxing
  msg = msg.replaceFirst(RegExp(r'^(?:Exception|Error):\s*'), '');
  // Strip Firebase error-code prefix like [firebase_firestore/unavailable]
  msg = msg.replaceFirst(RegExp(r'^\[[^\]]+\]\s*'), '');

  // Firestore permission-denied — check AFTER stripping all wrappers
  if (msg.contains('permission-denied') ||
      msg.contains('Missing or insufficient permissions')) {
    return "You don't have permission to do that, or your session expired. "
        "Please refresh and try again.";
  }

  return msg.trim();
}
