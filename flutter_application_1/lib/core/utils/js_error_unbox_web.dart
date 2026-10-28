import 'dart:js_interop';
import 'dart:js_interop_unsafe';

/// On Flutter web, an exception thrown inside a Dart callback that Firebase
/// runs as a JS promise (e.g. a Firestore transaction handler) reaches us as
/// a JS `Error` whose `error` property boxes the original Dart object:
///   "Dart exception thrown from converted Future. Use the properties 'error'
///    to fetch the boxed error and 'stack' to recover the stack trace."
/// Returns that boxed object, a `{code, message}` map for a raw JS
/// FirebaseError, or null when [e] is neither.
Object? unboxJsError(Object e) {
  try {
    final o = e as JSObject;
    final boxed = o.has('error') ? o['error'] : null;
    if (boxed != null) {
      try {
        return (boxed as JSBoxedDartObject).toDart;
      } catch (_) {
        return boxed.dartify();
      }
    }
    final code = o.has('code') ? o['code'] : null;
    if (code != null && code.typeofEquals('string')) {
      final msg = o.has('message') ? o['message'] : null;
      return <String, String>{
        'code':    (code as JSString).toDart,
        'message': msg != null && msg.typeofEquals('string')
            ? (msg as JSString).toDart
            : '',
      };
    }
  } catch (_) {}
  return null;
}
