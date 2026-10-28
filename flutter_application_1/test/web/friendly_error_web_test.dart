@TestOn('browser')
library;

import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:firebase_core/firebase_core.dart';
import 'package:flutter_application_1/core/utils/errors.dart';
import 'package:flutter_test/flutter_test.dart';

/// Builds the same JS Error firebase_core_web's handleFutureWithMapper
/// rejects with when a Dart callback (e.g. a transaction handler) throws.
JSObject _box(Object dartError) {
  final ctor = globalContext.getProperty('Error'.toJS)! as JSFunction;
  final wrapper = ctor.callAsConstructor<JSObject>(
      "Dart exception thrown from converted Future. Use the properties 'error' "
              "to fetch the boxed error and 'stack' to recover the stack trace."
          .toJS);
  wrapper['error'] = dartError.toJSBox;
  wrapper['stack'] = 'stack'.toJS;
  return wrapper;
}

void main() {
  test('real JS box → inner Dart exception message', () {
    final boxed = _box(Exception('This order was just confirmed by the station.'));
    expect(friendlyError(boxed), 'This order was just confirmed by the station.');
  });

  test('real JS box → FirebaseException code mapping', () {
    final boxed = _box(FirebaseException(
        plugin: 'cloud_firestore', code: 'permission-denied'));
    expect(friendlyError(boxed),
        "You don't have permission to do that. Please refresh and try again.");
  });

  test('raw JS FirebaseError-like object → mapped by code', () {
    final err = JSObject();
    err['code'] = 'firestore/unavailable'.toJS;
    err['message'] = 'offline'.toJS;
    expect(friendlyError(err), 'No connection. Please try again.');
  });
}
