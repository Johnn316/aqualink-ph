// Unit tests for Item 3: BusyTimeHelper — pure Dart, no Firebase.
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_application_1/core/analytics/busy_time_helper.dart';

void main() {
  group('BusyTimeHelper.offPeakHours', () {
    test('returns 3 quietest hours sorted ascending', () {
      final hourly = {for (var h = 0; h < 24; h++) 'h$h': h * 2};
      // Hours 0,1,2 have counts 0,2,4 — quietest
      final off = BusyTimeHelper.offPeakHours(hourly);
      expect(off, [0, 1, 2]);
    });

    test('treats missing hours as 0 (quietest)', () {
      // Only hours 6,7,8 have data; 0-5 and 9-23 are absent → count 0
      final hourly = {'h6': 10, 'h7': 15, 'h8': 12};
      final off = BusyTimeHelper.offPeakHours(hourly, n: 3);
      // Many hours tie at 0; result should contain 3 hours, all sorted
      expect(off.length, 3);
      for (final h in off) {
        expect(hourly.containsKey('h$h'), isFalse,
            reason: 'off-peak should pick absent (0-count) hours');
      }
    });

    test('n parameter controls count', () {
      final hourly = {for (var h = 0; h < 24; h++) 'h$h': h};
      expect(BusyTimeHelper.offPeakHours(hourly, n: 5).length, 5);
    });
  });

  group('BusyTimeHelper.peakHours', () {
    test('returns 3 busiest hours sorted ascending', () {
      final hourly = {for (var h = 0; h < 24; h++) 'h$h': h};
      final peak = BusyTimeHelper.peakHours(hourly);
      // Hours 21,22,23 have highest counts
      expect(peak, [21, 22, 23]);
    });
  });

  group('BusyTimeHelper.formatHour', () {
    test('formats midnight', () => expect(BusyTimeHelper.formatHour(0), '12 AM'));
    test('formats noon',     () => expect(BusyTimeHelper.formatHour(12), '12 PM'));
    test('formats 9 AM',    () => expect(BusyTimeHelper.formatHour(9), '9 AM'));
    test('formats 2 PM',    () => expect(BusyTimeHelper.formatHour(14), '2 PM'));
  });

  group('BusyTimeHelper.hoursToLabel', () {
    test('single hour', () =>
        expect(BusyTimeHelper.hoursToLabel([9]), '9 AM'));
    test('consecutive range', () =>
        expect(BusyTimeHelper.hoursToLabel([6, 7, 8]), '6–8 AM'));
    test('non-consecutive', () =>
        expect(BusyTimeHelper.hoursToLabel([6, 14]), '6 AM, 2 PM'));
    test('empty', () =>
        expect(BusyTimeHelper.hoursToLabel([]), ''));
  });
}
