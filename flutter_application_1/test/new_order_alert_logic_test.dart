import 'package:flutter_application_1/core/services/new_order_alert_logic.dart';
import 'package:flutter_test/flutter_test.dart';

NewOrderAlertCandidate order(
  String id, {
  String category = 'New Gallon',
  String status = 'Pending',
  bool historical = false,
}) => NewOrderAlertCandidate(
  id: id,
  status: status,
  orderCategory: category,
  isHistorical: historical,
);

void main() {
  group('NewOrderSnapshotTracker', () {
    test('initial snapshot seeds existing orders without alerts', () {
      final tracker = NewOrderSnapshotTracker();
      expect(tracker.process([order('existing')]), isEmpty);
    });

    test('new Refill and New Gallon orders alert exactly once', () {
      final tracker = NewOrderSnapshotTracker();
      tracker.process([order('existing')]);
      expect(
        tracker.process([
          order('existing'),
          order('new-gallon'),
          order('refill', category: 'Refill'),
        ]),
        ['new-gallon', 'refill'],
      );
      expect(
        tracker.process([
          order('new-gallon'),
          order('refill', category: 'Refill'),
        ]),
        isEmpty,
      );
    });

    test('updates and non-pending or historical orders do not alert', () {
      final tracker = NewOrderSnapshotTracker();
      tracker.process(const []);
      expect(
        tracker.process([
          order('confirmed', status: 'Confirmed'),
          order('history', historical: true),
        ]),
        isEmpty,
      );
    });

    test('reset makes the next snapshot an initial snapshot again', () {
      final tracker = NewOrderSnapshotTracker();
      tracker.process(const []);
      expect(tracker.process([order('one')]), ['one']);
      tracker.reset();
      expect(tracker.process([order('two')]), isEmpty);
    });
  });

  group('alert fallback', () {
    test('visible alert remains enabled when sound is disabled', () {
      final decision = newOrderAlertDecision(soundEnabled: false);
      expect(decision.showVisibleAlert, isTrue);
      expect(decision.playSound, isFalse);
    });

    test('enabled sound supplements the visible alert', () {
      final decision = newOrderAlertDecision(soundEnabled: true);
      expect(decision.showVisibleAlert, isTrue);
      expect(decision.playSound, isTrue);
    });
  });
}
