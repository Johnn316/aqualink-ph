// Unit tests for Item 5: daily capacity logic (pure Dart).
import 'package:flutter_test/flutter_test.dart';

bool isAtCapacity({required int count, required int limit}) => count >= limit;

void main() {
  group('isAtCapacity', () {
    test('below limit → not at capacity', () =>
        expect(isAtCapacity(count: 0, limit: 50), isFalse));
    test('one below limit → not at capacity', () =>
        expect(isAtCapacity(count: 49, limit: 50), isFalse));
    test('exactly at limit → at capacity', () =>
        expect(isAtCapacity(count: 50, limit: 50), isTrue));
    test('above limit → at capacity', () =>
        expect(isAtCapacity(count: 51, limit: 50), isTrue));
    test('limit 1, count 0 → not at capacity', () =>
        expect(isAtCapacity(count: 0, limit: 1), isFalse));
    test('limit 1, count 1 → at capacity', () =>
        expect(isAtCapacity(count: 1, limit: 1), isTrue));
  });
}
