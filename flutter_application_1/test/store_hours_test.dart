// Unit tests for Item 4: store-hours parseHhmm logic (pure Dart).
import 'package:flutter_test/flutter_test.dart';

// Mirror of the helper in customer_order_screen.dart.
int parseHhmm(String s) {
  final parts = s.split(':');
  return (int.tryParse(parts[0]) ?? 0) * 60 +
      (parts.length > 1 ? int.tryParse(parts[1]) ?? 0 : 0);
}

bool isOpen({
  required String openTime,
  required String closeTime,
  required int currentHhmm,
  required int currentDay, // 0=Sun … 6=Sat
  List<int> closedDays = const [],
}) {
  if (closedDays.contains(currentDay)) return false;
  final open  = parseHhmm(openTime);
  final close = parseHhmm(closeTime);
  return currentHhmm >= open && currentHhmm < close;
}

void main() {
  group('parseHhmm', () {
    test('06:00 → 360', () => expect(parseHhmm('06:00'), 360));
    test('20:00 → 1200', () => expect(parseHhmm('20:00'), 1200));
    test('00:00 → 0', () => expect(parseHhmm('00:00'), 0));
    test('23:59 → 1439', () => expect(parseHhmm('23:59'), 1439));
  });

  group('isOpen', () {
    const open  = '06:00';
    const close = '20:00';

    test('inside window → open', () {
      expect(isOpen(openTime: open, closeTime: close,
          currentHhmm: 480, currentDay: 1), isTrue);
    });

    test('exactly at open time → open', () {
      expect(isOpen(openTime: open, closeTime: close,
          currentHhmm: 360, currentDay: 1), isTrue);
    });

    test('exactly at close time → closed', () {
      expect(isOpen(openTime: open, closeTime: close,
          currentHhmm: 1200, currentDay: 1), isFalse);
    });

    test('before open → closed', () {
      expect(isOpen(openTime: open, closeTime: close,
          currentHhmm: 359, currentDay: 1), isFalse);
    });

    test('after close → closed', () {
      expect(isOpen(openTime: open, closeTime: close,
          currentHhmm: 1201, currentDay: 1), isFalse);
    });

    test('closed day → closed regardless of time', () {
      expect(isOpen(openTime: open, closeTime: close,
          currentHhmm: 480, currentDay: 0, closedDays: [0]), isFalse);
    });

    test('other day on closed-day list → open', () {
      expect(isOpen(openTime: open, closeTime: close,
          currentHhmm: 480, currentDay: 1, closedDays: [0]), isTrue);
    });
  });
}
