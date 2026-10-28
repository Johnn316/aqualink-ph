// Unit tests for Item 6: WMA forecast and MAPE accuracy (pure Dart).
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_application_1/core/analytics/forecast.dart';

void main() {
  group('wma (weighted moving average)', () {
    test('returns 0 for empty list', () => expect(wma([]), 0.0));
    test('returns 0 for single value (not enough history)', () =>
        expect(wma([1000.0]), 0.0));

    test('two values — uses weights 0.5 + 0.3 (normalised)', () {
      // weights [0.5, 0.3] → sum = 0.8
      // wma([100, 50]) = (100*0.5 + 50*0.3) / 0.8 = 65/0.8 = 81.25
      expect(wma([100.0, 50.0]), closeTo(81.25, 0.01));
    });

    test('three values — uses all three weights', () {
      // weights [0.5, 0.3, 0.2] → sum = 1.0
      // wma([300, 200, 100]) = 300*0.5 + 200*0.3 + 100*0.2 = 230
      expect(wma([300.0, 200.0, 100.0]), closeTo(230.0, 0.01));
    });

    test('more than three values — uses only the first three', () {
      // same as above; extra values are ignored
      expect(wma([300.0, 200.0, 100.0, 50.0, 25.0]), closeTo(230.0, 0.01));
    });
  });

  group('forecastYm', () {
    test('pads month', () => expect(forecastYm(2025, 1), '2025-01'));
    test('does not pad month >= 10', () =>
        expect(forecastYm(2025, 11), '2025-11'));
  });

  group('collectPriorMonths', () {
    test('collects 3 most recent months before ref', () {
      final map = {
        '2025-01': 100.0, '2025-02': 200.0, '2025-03': 300.0, '2025-04': 0.0,
      };
      // ref = April 2025; collect prior = Jan, Feb, Mar (0 excluded)
      final result =
          collectPriorMonths(map, 2025, 4, maxN: 3, scanLimit: 12);
      // Most recent first: Mar=300, Feb=200, Jan=100
      expect(result, [300.0, 200.0, 100.0]);
    });

    test('skips zero months', () {
      final map = {'2025-01': 100.0, '2025-02': 0.0, '2025-03': 300.0};
      final result = collectPriorMonths(map, 2025, 4);
      // Feb skipped; Mar then Jan
      expect(result, [300.0, 100.0]);
    });
  });

  group('ForecastEngine.forecast', () {
    test('returns 0 when no history', () {
      final result = ForecastEngine.forecast(
        {}, now: DateTime(2025, 4),
      );
      expect(result.value, 0.0);
      expect(result.hasData, isFalse);
    });

    test('produces a non-zero forecast with 3 months of data', () {
      final map = {
        '2025-01': 1000.0, '2025-02': 1200.0, '2025-03': 1400.0,
      };
      final result = ForecastEngine.forecast(
        map, now: DateTime(2025, 4),
      );
      expect(result.value, greaterThan(0.0));
      expect(result.hasData, isTrue);
      // Most recent month (1400) is weighted 0.5 → expect forecast near 1400
      expect(result.value, closeTo(1280.0, 50.0));
    });

    test('accuracyPct is in [0, 100]', () {
      final map = {
        '2024-09': 900.0, '2024-10': 1000.0, '2024-11': 1100.0,
        '2024-12': 1200.0, '2025-01': 1100.0, '2025-02': 1050.0,
      };
      final result = ForecastEngine.forecast(map, now: DateTime(2025, 4));
      expect(result.accuracyPct, greaterThanOrEqualTo(0.0));
      expect(result.accuracyPct, lessThanOrEqualTo(100.0));
    });
  });

  group('filterSparseMonths', () {
    test('zeros out months below 50% of peak count', () {
      final revenue = {'2025-01': 100.0, '2025-02': 200.0, '2025-03': 50.0};
      final counts  = {'2025-01': 10, '2025-02': 20, '2025-03': 3};
      // peak = 20; threshold = 10; only 2025-03 (3) is sparse
      final result = filterSparseMonths(revenue, counts);
      expect(result['2025-01'], 100.0);
      expect(result['2025-02'], 200.0);
      expect(result['2025-03'], 0.0);
    });
  });
}
