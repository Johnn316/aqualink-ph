import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter_application_1/core/utils/errors.dart';
import 'package:flutter_test/flutter_test.dart';

/// Mimics the web wrapper: toString is the useless boxed message and the
/// real error sits behind `.error`.
class _FakeBoxed {
  final Object error;
  _FakeBoxed(this.error);
  @override
  String toString() =>
      "Dart exception thrown from converted Future. Use the properties 'error' "
      "to fetch the boxed error and 'stack' to recover the stack trace.";
}

void main() {
  group('unwrapError', () {
    test('unwraps nested boxes down to the FirebaseException', () {
      final inner = FirebaseException(
          plugin: 'cloud_firestore', code: 'permission-denied',
          message: 'Missing or insufficient permissions.');
      expect(unwrapError(_FakeBoxed(_FakeBoxed(inner))), same(inner));
    });

    test('stops at a String', () {
      expect(unwrapError(_FakeBoxed('plain text')), 'plain text');
    });

    test('returns the object itself when nothing is boxed', () {
      final e = Exception('x');
      expect(unwrapError(e), same(e));
    });
  });

  group('friendlyError', () {
    test('boxed permission-denied → permission message', () {
      final boxed = _FakeBoxed(FirebaseException(
          plugin: 'cloud_firestore', code: 'permission-denied'));
      expect(friendlyError(boxed),
          "You don't have permission to do that. Please refresh and try again.");
    });

    test('boxed unavailable → connection message', () {
      final boxed = _FakeBoxed(FirebaseException(
          plugin: 'cloud_firestore', code: 'unavailable', message: 'offline'));
      expect(friendlyError(boxed), 'No connection. Please try again.');
    });

    test('boxed Dart Exception → its message without the prefix', () {
      final boxed = _FakeBoxed(Exception(
          'This order was just confirmed by the station — message them to change it.'));
      expect(friendlyError(boxed),
          'This order was just confirmed by the station — message them to change it.');
    });

    test('callable message passes through as-is', () {
      final e = FirebaseFunctionsException(
          code: 'failed-precondition',
          message: 'Leave your current household first.');
      expect(friendlyError(_FakeBoxed(e)), 'Leave your current household first.');
    });

    test('never returns the raw boxed text', () {
      expect(friendlyError(_FakeBoxed(Object())),
          isNot(contains('converted Future')));
    });

    test('legacy string permission error still maps', () {
      expect(friendlyError(Exception('[cloud_firestore/permission-denied] nope')),
          "You don't have permission to do that. Please refresh and try again.");
    });
  });
}
