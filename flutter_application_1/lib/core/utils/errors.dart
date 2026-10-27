/// Thrown when a Firestore transaction finds the order's status has changed
/// before our write could land.
class StaleOrderException implements Exception {
  final String currentStatus;
  final String handledByName;
  const StaleOrderException(this.currentStatus, this.handledByName);
  @override
  String toString() => 'Already updated to "$currentStatus" by $handledByName';
}

/// Unwraps boxed web errors into a human-readable string.
///
/// Flutter web wraps JS-Promise rejections as:
///   "Dart exception thrown from converted Future: Exception: MSG"
/// Loops until all wrappers are stripped (handles double/triple boxing).
String friendlyError(Object e) {
  var msg = e.toString();

  // Iteratively strip all Dart/JS interop wrapper layers.
  var stripped = true;
  while (stripped) {
    final before = msg;
    msg = msg.replaceFirst(RegExp(r'^(?:Exception|Error):\s*'), '');
    msg = msg.replaceFirst(
      RegExp(r'^Dart exception thrown from converted Future:\s*(?:Exception:\s*)?'),
      '',
    );
    stripped = msg != before;
  }
  // Strip "FirebaseError: " prefix from the web SDK, then any [code=…] bracket.
  msg = msg.replaceFirst(RegExp(r'^FirebaseError:\s*'), '');
  msg = msg.replaceFirst(RegExp(r'^\[[^\]]+\]\s*'), '');

  // Firestore permission-denied — many phrasings across web/gRPC SDKs.
  if (msg.contains('permission-denied') ||
      msg.contains('Missing or insufficient permissions') ||
      msg.contains('PERMISSION_DENIED')) {
    return "You don't have permission to do that, or your session expired. "
        "Please refresh and try again.";
  }

  return msg.trim();
}
