import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_application_1/core/analytics/forecast.dart';

void main() {
  group('filterSparseMonths', () {
    test('zeros months below 50% of PEAK count', () {
      // peak = 1000, threshold = 500; Aug has 300 < 500 → zeroed
      final rev   = {'2025-08': 5000.0, '2025-10': 40000.0, '2025-11': 42000.0};
      final count = {'2025-08': 300, '2025-10': 1000, '2025-11': 900};
      final result = filterSparseMonths(rev, count);
      expect(result['2025-08'], 0.0);
      expect(result['2025-10'], 40000.0);
      expect(result['2025-11'], 42000.0);
    });

    test('keeps all months when none are sparse', () {
      final rev   = {'2025-10': 40000.0, '2025-11': 42000.0};
      final count = {'2025-10': 1000, '2025-11': 950};
      // peak=1000, threshold=500; 950 ≥ 500 → kept
      final result = filterSparseMonths(rev, count);
      expect(result['2025-10'], 40000.0);
      expect(result['2025-11'], 42000.0);
    });

    test('peak-based threshold is immune to dilution by sparse months', () {
      // Adding 4 pilot months with 50 orders each does NOT lower the threshold.
      // peak stays at 1000 → threshold stays at 500 → pilot months (50) still filtered.
      final rev   = {
        '2025-10': 40000.0, '2025-11': 42000.0,
        '2026-06': 500.0,   '2026-07': 600.0,
        '2026-08': 400.0,   '2026-09': 300.0,
      };
      final count = {
        '2025-10': 1000, '2025-11': 900,
        '2026-06': 50,   '2026-07': 60,
        '2026-08': 45,   '2026-09': 40,
      };
      final result = filterSparseMonths(rev, count);
      expect(result['2025-10'], 40000.0);
      expect(result['2025-11'], 42000.0);
      expect(result['2026-06'], 0.0); // sparse → zeroed
      expect(result['2026-07'], 0.0);
      expect(result['2026-08'], 0.0);
      expect(result['2026-09'], 0.0);
    });

    test('empty countMap returns copy of revenueMap unchanged', () {
      final rev    = {'2025-10': 40000.0};
      final result = filterSparseMonths(rev, {});
      expect(result, {'2025-10': 40000.0});
    });

    test('custom fraction parameter works', () {
      // peak=1000, threshold at 80% = 800 → month with 850 survives
      final rev   = {'2025-10': 40000.0, '2025-11': 1000.0};
      final count = {'2025-10': 1000, '2025-11': 850};
      final result = filterSparseMonths(rev, count, fraction: 0.8);
      expect(result['2025-10'], 40000.0);
      expect(result['2025-11'], 1000.0); // 850 ≥ 800 → kept
    });

    test('does not mutate original revenueMap', () {
      final rev   = {'2025-08': 5000.0, '2025-10': 40000.0};
      final count = {'2025-08': 100, '2025-10': 1000};
      filterSparseMonths(rev, count);
      expect(rev['2025-08'], 5000.0); // original unchanged
    });
  });

  group('forecastYm', () {
    test('pads single-digit month', () {
      expect(forecastYm(2025, 3), '2025-03');
    });
    test('double-digit month unchanged', () {
      expect(forecastYm(2025, 11), '2025-11');
    });
  });

  group('collectPriorMonths', () {
    test('returns up to 3 non-zero months in recency order', () {
      final map = {
        '2025-10': 1000.0,
        '2025-09': 800.0,
        '2025-08': 600.0,
        '2025-07': 400.0,
      };
      final result = collectPriorMonths(map, 2025, 11);
      expect(result, [1000.0, 800.0, 600.0]);
    });

    test('skips zero/missing months', () {
      final map = {
        '2025-10': 1000.0,
        '2025-08': 600.0, // Sep absent
        '2025-07': 400.0,
      };
      final result = collectPriorMonths(map, 2025, 11);
      // Sep is missing; next qualifying is Aug, then Jul
      expect(result, [1000.0, 600.0, 400.0]);
    });

    test('handles year boundary (January reference)', () {
      final map = {
        '2024-12': 500.0,
        '2024-11': 400.0,
      };
      final result = collectPriorMonths(map, 2025, 1);
      expect(result, [500.0, 400.0]);
    });

    test('returns fewer than maxN when not enough history', () {
      final map = {'2025-10': 1000.0};
      final result = collectPriorMonths(map, 2025, 11);
      expect(result, [1000.0]);
    });

    test('returns empty list when no history', () {
      final result = collectPriorMonths({}, 2025, 11);
      expect(result, isEmpty);
    });
  });

  group('wma', () {
    test('3 months: weights 0.5 / 0.3 / 0.2 sum to 1', () {
      // (10000×0.5 + 8000×0.3 + 6000×0.2) / 1.0 = 8600
      final result = wma([10000, 8000, 6000]);
      expect(result, closeTo(8600, 0.01));
    });

    test('2 months: renormalised weights 0.5 / 0.3 (÷ 0.8)', () {
      // (10000×0.5 + 8000×0.3) / 0.8 = 7400 / 0.8 = 9250
      final result = wma([10000, 8000]);
      expect(result, closeTo(9250, 0.01));
    });

    test('fewer than 2 months → 0 (not enough history)', () {
      expect(wma([10000]), 0.0);
      expect(wma([]), 0.0);
    });

    test('identical values return that value', () {
      expect(wma([5000, 5000, 5000]), closeTo(5000, 0.01));
    });
  });

  group('ForecastEngine.forecast', () {
    test('normal 3-month history returns WMA value', () {
      final map = {
        '2025-10': 10000.0,
        '2025-09': 8000.0,
        '2025-08': 6000.0,
      };
      final now    = DateTime(2025, 11, 1);
      final result = ForecastEngine.forecast(map, now: now);
      expect(result.hasData, isTrue);
      expect(result.value, closeTo(8600, 0.01));
    });

    test('only 1 qualifying month → hasData false', () {
      final map = {'2025-10': 10000.0};
      final result = ForecastEngine.forecast(map, now: DateTime(2025, 11, 1));
      expect(result.hasData, isFalse);
      expect(result.value, 0.0);
    });

    test('empty map → hasData false', () {
      final result = ForecastEngine.forecast({}, now: DateTime(2025, 11, 1));
      expect(result.hasData, isFalse);
    });

    test('exactly 2 qualifying months → hasData true (renorm weights)', () {
      final map = {
        '2025-10': 10000.0,
        '2025-09': 8000.0,
      };
      final result = ForecastEngine.forecast(map, now: DateTime(2025, 11, 1));
      expect(result.hasData, isTrue);
      expect(result.value, closeTo(9250, 0.01));
    });

    test('skips gap months, uses qualifying ones', () {
      final map = {
        '2025-10': 10000.0,
        // 2025-09 absent (gap)
        '2025-08': 8000.0,
        '2025-07': 6000.0,
      };
      final now    = DateTime(2025, 11, 1);
      final result = ForecastEngine.forecast(map, now: now);
      // prior = [10000, 8000, 6000] → same WMA as normal case
      expect(result.value, closeTo(8600, 0.01));
    });

    test('no arbitrary growth multiplier applied', () {
      final map = {
        '2025-10': 10000.0,
        '2025-09': 10000.0,
        '2025-08': 10000.0,
      };
      final result = ForecastEngine.forecast(map, now: DateTime(2025, 11, 1));
      // WMA of equal values = 10000 — no 1.1× bump
      expect(result.value, closeTo(10000, 0.01));
    });

    test('rangeLow is clamped to 0', () {
      // If avgAbsError > value, rangeLow must not go negative
      final map = {
        '2025-10': 100.0,
        '2025-09': 100.0,
        '2025-08': 100.0,
        '2025-07': 100.0,
        '2025-06': 100.0,
        '2025-05': 100.0,
        '2025-04': 100.0,
        '2025-03': 100.0,
        '2025-02': 100.0,
        '2025-01': 100.0, // enough for backtest with very small values
      };
      final result = ForecastEngine.forecast(map, now: DateTime(2025, 11, 1));
      expect(result.rangeLow, greaterThanOrEqualTo(0.0));
    });

    test('accuracy caption reflects backtest months', () {
      final map = {
        '2025-10': 9000.0,
        '2025-09': 10000.0,
        '2025-08': 8000.0,
        '2025-07': 6000.0,
      };
      final result = ForecastEngine.forecast(map, now: DateTime(2025, 11, 1));
      expect(result.backtestMonths, greaterThan(0));
      expect(result.caption, contains('backtest accuracy'));
    });

    test('caption is N/A when no data', () {
      final result = ForecastEngine.forecast({}, now: DateTime(2025, 11, 1));
      expect(result.caption, 'N/A — needs more history');
    });
  });

  group('ForecastEngine.backtestPoints', () {
    test('returns chronological list skipping empty/unforecastable months', () {
      final map = {
        '2025-07': 6000.0,
        '2025-08': 8000.0,
        '2025-09': 10000.0,
        '2025-10': 9000.0,
      };
      final now    = DateTime(2025, 11, 1);
      final points = ForecastEngine.backtestPoints(map, now: now);

      // 2025-07: only prior month would be scan before Jul — none in map → skip
      // 2025-08: prior=[6000] → 1 month → wma=0 → skip
      // 2025-09: prior=[8000,6000] → wma=(8000×0.5+6000×0.3)/0.8=7250
      // 2025-10: prior=[10000,8000,6000] → wma=8600
      expect(points.length, 2);
      expect(points[0].label, 'Sep');
      expect(points[0].forecast, closeTo(7250, 0.01));
      expect(points[0].actual,   10000.0);
      expect(points[1].label, 'Oct');
      expect(points[1].forecast, closeTo(8600, 0.01));
      expect(points[1].actual,   9000.0);
    });

    test('empty map returns empty list', () {
      final points = ForecastEngine.backtestPoints({}, now: DateTime(2025, 11));
      expect(points, isEmpty);
    });

    test('respects maxMonths cap', () {
      final map = <String, double>{};
      // 20 months of data
      for (int i = 1; i <= 20; i++) {
        final y = 2025 - (i ~/ 12);
        final m = 13 - (i % 12 == 0 ? 12 : i % 12);
        map[forecastYm(y, m)] = 5000.0;
      }
      final points = ForecastEngine.backtestPoints(
          map, now: DateTime(2025, 11), maxMonths: 4);
      expect(points.length, lessThanOrEqualTo(4));
    });

    test('current incomplete month is excluded', () {
      final map = {
        '2025-11': 99999.0, // current month — must NOT appear in backtest
        '2025-10': 9000.0,
        '2025-09': 10000.0,
        '2025-08': 8000.0,
      };
      final now    = DateTime(2025, 11, 15);
      final points = ForecastEngine.backtestPoints(map, now: now);
      for (final pt in points) {
        expect(pt.label, isNot('Nov'));
      }
    });
  });

  group('MAPE accuracy computation', () {
    test('perfect forecast → 100% accuracy', () {
      // Seed 4 months, then for each backtest month the forecast exactly matches actual
      // Use identical consecutive values so WMA = value
      final map = {
        '2025-07': 5000.0,
        '2025-08': 5000.0,
        '2025-09': 5000.0,
        '2025-10': 5000.0,
      };
      final result = ForecastEngine.forecast(map, now: DateTime(2025, 11, 1));
      // WMA of equal values = 5000 = actual for every backtest month
      expect(result.accuracyPct, closeTo(100.0, 0.1));
    });

    test('accuracyPct never below 0', () {
      final map = {
        '2025-07': 1.0,
        '2025-08': 1.0,
        '2025-09': 1.0,
        '2025-10': 100000.0, // wild outlier — MAPE could exceed 100
      };
      final result = ForecastEngine.forecast(map, now: DateTime(2025, 11, 1));
      expect(result.accuracyPct, greaterThanOrEqualTo(0.0));
    });

    test('avgAbsError is mean absolute ₱ error, not relative', () {
      final map = {
        '2025-07': 6000.0,
        '2025-08': 8000.0,
        '2025-09': 10000.0,
        '2025-10': 9000.0,
      };
      final result = ForecastEngine.forecast(map, now: DateTime(2025, 11, 1));
      // Sep: actual=10000, forecast=7250 → absErr=2750
      // Oct: actual=9000,  forecast=8600 → absErr=400
      // avgAbsError = (2750+400)/2 = 1575
      expect(result.avgAbsError, closeTo(1575, 1.0));
    });
  });
}
