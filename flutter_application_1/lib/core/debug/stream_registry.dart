import 'package:flutter/foundation.dart';

/// Debug-only registry that warns when the same Firestore query path gets
/// a second active listener — a sign of listener churn that can cause the
/// Firestore JS SDK "INTERNAL ASSERTION FAILED" crash.
///
/// Usage:
///   In initState(): StreamRegistry.track('customers/$uid');
///   In dispose():   StreamRegistry.untrack('customers/$uid');
///
/// No-op in release builds.
class StreamRegistry {
  StreamRegistry._();

  static final _active = <String, int>{};

  static void track(String path) {
    if (!kDebugMode) return;
    final count = (_active[path] ?? 0) + 1;
    _active[path] = count;
    if (count > 1) {
      debugPrint('[StreamRegistry] WARNING: duplicate listener on "$path" '
          '(count=$count). Move stream creation to initState and cancel in dispose.');
    }
  }

  static void untrack(String path) {
    if (!kDebugMode) return;
    final count = (_active[path] ?? 1) - 1;
    if (count <= 0) {
      _active.remove(path);
    } else {
      _active[path] = count;
    }
  }
}
