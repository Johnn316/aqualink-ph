// Unit tests for Item 7: closure logic (pure Dart — no Firebase).
import 'package:flutter_test/flutter_test.dart';

// Pure model of closure state (mirrors what setClosureStatus writes to Firestore).
class ClosureState {
  final bool active;
  final String message;
  final DateTime? autoReopenAt;

  const ClosureState({
    required this.active,
    required this.message,
    this.autoReopenAt,
  });

  factory ClosureState.fromMap(Map<String, dynamic> d) => ClosureState(
        active: d['active'] == true,
        message: (d['message'] as String?) ?? '',
        autoReopenAt: d['autoReopenAt'] != null
            ? DateTime.fromMillisecondsSinceEpoch(
                (d['autoReopenAt'] as num).toInt())
            : null,
      );

  bool shouldAutoReopen(DateTime now) =>
      active && autoReopenAt != null && now.isAfter(autoReopenAt!);
}

void main() {
  group('ClosureState.fromMap', () {
    test('active=true parsed correctly', () {
      final s = ClosureState.fromMap({'active': true, 'message': 'Holiday'});
      expect(s.active, isTrue);
      expect(s.message, 'Holiday');
    });

    test('active=false (missing key) defaults to false', () {
      final s = ClosureState.fromMap({});
      expect(s.active, isFalse);
      expect(s.message, isEmpty);
    });

    test('message defaults to empty string when absent', () {
      final s = ClosureState.fromMap({'active': true});
      expect(s.message, isEmpty);
    });

    test('autoReopenAt parsed from epoch millis', () {
      final epochMs = DateTime(2025, 12, 25, 8).millisecondsSinceEpoch;
      final s = ClosureState.fromMap({
        'active': true,
        'message': 'Christmas',
        'autoReopenAt': epochMs,
      });
      expect(s.autoReopenAt, DateTime(2025, 12, 25, 8));
    });
  });

  group('ClosureState.shouldAutoReopen', () {
    test('returns false when not active', () {
      final s = ClosureState(
          active: false,
          message: '',
          autoReopenAt: DateTime(2025, 1, 1));
      expect(s.shouldAutoReopen(DateTime(2025, 1, 2)), isFalse);
    });

    test('returns false when no autoReopenAt set', () {
      final s = ClosureState(active: true, message: 'Closed');
      expect(s.shouldAutoReopen(DateTime(2025, 1, 2)), isFalse);
    });

    test('returns false when now is before autoReopenAt', () {
      final s = ClosureState(
          active: true,
          message: 'Closed',
          autoReopenAt: DateTime(2025, 12, 26));
      expect(s.shouldAutoReopen(DateTime(2025, 12, 25)), isFalse);
    });

    test('returns false when now equals autoReopenAt (not strictly after)', () {
      final t = DateTime(2025, 12, 26, 8);
      final s = ClosureState(active: true, message: 'Closed', autoReopenAt: t);
      expect(s.shouldAutoReopen(t), isFalse);
    });

    test('returns true when active and now is after autoReopenAt', () {
      final s = ClosureState(
          active: true,
          message: 'Closed',
          autoReopenAt: DateTime(2025, 12, 26, 8));
      expect(s.shouldAutoReopen(DateTime(2025, 12, 26, 9)), isTrue);
    });
  });
}
