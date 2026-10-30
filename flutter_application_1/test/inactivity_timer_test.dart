import 'package:flutter_application_1/core/session/inactivity_timer.dart';
import 'package:flutter_application_1/core/session/session_validity.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('session renewal validity', () {
    test(
      'requires the same authenticated user and an active device session',
      () {
        expect(
          sessionCanBeRenewed(
            expectedUid: 'user-1',
            authenticatedUid: 'user-1',
            activeSessionId: 'session-1',
            serverActiveSessionId: 'session-1',
          ),
          isTrue,
        );
        expect(
          sessionCanBeRenewed(
            expectedUid: 'user-1',
            authenticatedUid: null,
            activeSessionId: 'session-1',
            serverActiveSessionId: 'session-1',
          ),
          isFalse,
        );
        expect(
          sessionCanBeRenewed(
            expectedUid: 'user-1',
            authenticatedUid: 'user-2',
            activeSessionId: 'session-1',
            serverActiveSessionId: 'session-1',
          ),
          isFalse,
        );
        expect(
          sessionCanBeRenewed(
            expectedUid: 'user-1',
            authenticatedUid: 'user-1',
            activeSessionId: null,
            serverActiveSessionId: 'session-1',
          ),
          isFalse,
        );
        expect(
          sessionCanBeRenewed(
            expectedUid: 'user-1',
            authenticatedUid: 'user-1',
            activeSessionId: 'session-1',
            serverActiveSessionId: 'revoked-session',
          ),
          isFalse,
        );
      },
    );
  });

  late DateTime now;
  late List<String> events;
  InactivityTimer make({Duration timeout = const Duration(minutes: 15)}) =>
      InactivityTimer(
        timeout: timeout,
        now: () => now,
        onWarn: (left) => events.add('warn ${left.inSeconds}'),
        onWarnCancelled: () => events.add('cancel'),
        onTimeout: () => events.add('logout'),
        tick: const Duration(days: 1), // checks are driven by the test
      );

  setUp(() {
    now = DateTime(2026, 10, 28, 9);
    events = [];
  });

  test('warns 60 s before and signs out at the timeout (staff: 15 min)', () {
    final t = make()..start();
    now = now.add(const Duration(minutes: 13, seconds: 59));
    t.check();
    expect(events, isEmpty);
    now = now.add(const Duration(seconds: 1)); // 14:00 → 60 s left
    t.check();
    expect(events, ['warn 60']);
    t.check();
    expect(events, ['warn 60'], reason: 'warns once');
    now = now.add(const Duration(seconds: 60));
    t.check();
    expect(events, ['warn 60', 'logout']);
    t.stop();
  });

  test(
    '"Stay signed in" (activity) cancels the warning and restarts the clock',
    () {
      final t = make()..start();
      now = now.add(const Duration(minutes: 14, seconds: 30));
      t.check();
      t.activity();
      expect(events, ['warn 30', 'cancel']);
      now = now.add(const Duration(minutes: 13));
      t.check();
      expect(events.length, 2, reason: 'clock restarted at the activity');
      now = now.add(const Duration(minutes: 2));
      t.check();
      expect(events.last, 'logout');
      t.stop();
    },
  );

  test(
    'activity keeps a customer signed in (30 min); timeout change applies live',
    () {
      final t = make(timeout: const Duration(minutes: 30))..start();
      for (var i = 0; i < 10; i++) {
        now = now.add(const Duration(minutes: 20));
        t.activity();
        t.check();
      }
      expect(events, isEmpty);
      t.timeout = const Duration(minutes: 5);
      now = now.add(const Duration(minutes: 5));
      t.check();
      expect(events, ['logout']);
      t.stop();
    },
  );

  test('after sign-out nothing fires again', () {
    final t = make(timeout: const Duration(minutes: 2))..start();
    now = now.add(const Duration(minutes: 3));
    t.check();
    t.activity();
    t.check();
    expect(events, ['logout']);
  });
}
