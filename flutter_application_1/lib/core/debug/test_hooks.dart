import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';

/// Emulator-only test hooks for the responsive audit (Playwright screenshots).
///
/// Compiled in only with `--dart-define=USE_EMULATORS=true`: the app then
/// talks to the local Firebase emulators (never production), can sign in
/// from `?login=<email>` and exposes `window.__alGo('<screen id>')` to switch
/// screens. A normal build has kUseEmulators == false and none of this runs.
const kUseEmulators = bool.fromEnvironment('USE_EMULATORS');

class TestHooks {
  /// Requested screen id (MainLayout ids, or customer tab names).
  static final screenRequest = ValueNotifier<String?>(null);

  static void connectEmulators() {
    if (!kUseEmulators) return;
    FirebaseAuth.instance.useAuthEmulator('127.0.0.1', 9099);
    FirebaseFirestore.instance.useFirestoreEmulator('127.0.0.1', 8080);
    FirebaseFunctions.instanceFor(region: 'asia-southeast1')
        .useFunctionsEmulator('127.0.0.1', 5001);
    globalContext['__alGo'] = ((JSString id) {
      screenRequest.value = id.toDart;
    }).toJS;
    // Layout errors (RenderFlex overflow etc.) for the audit script to read.
    final errors = <String>[];
    final prev = FlutterError.onError;
    FlutterError.onError = (details) {
      final where = RegExp(r'file:///\S+?/lib/(\S+)')
          .firstMatch(details.toString())?.group(1);
      errors.add('${details.exceptionAsString().split('\n').first}'
          '${where != null ? ' @ $where' : ''}');
      prev?.call(details);
    };
    globalContext['__alUid'] =
        (() => (FirebaseAuth.instance.currentUser?.uid ?? '').toJS).toJS;
    globalContext['__alErrors'] = (() {
      final out = errors.join('\n');
      errors.clear();
      return out.toJS;
    }).toJS;
  }

  /// `?login=admin@e2e.test` → email/password sign-in (emulator users only).
  static String? get loginEmail =>
      kUseEmulators ? Uri.base.queryParameters['login'] : null;
}
