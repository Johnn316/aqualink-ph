import 'dart:math' as math;

/// Formats a year + 1-based month as a "YYYY-MM" revenue-map key.
String forecastYm(int year, int month) =>
    '$year-${month.toString().padLeft(2, '0')}';

// WMA weights: index 0 = most recent month.
const List<double> _kWeights = [0.5, 0.3, 0.2];

const List<String> _kAbbr = [
  'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
  'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
];

/// One forecasted vs. actual data point from the backtest.
class BacktestPoint {
  const BacktestPoint({
    required this.label,
    required this.forecast,
    required this.actual,
  });

  final String label;   // e.g. 'Jan'
  final double forecast;
  final double actual;
}

/// Output of [ForecastEngine.forecast].
class ForecastResult {
  const ForecastResult({
    required this.value,
    required this.avgAbsError,
    required this.accuracyPct,
    required this.backtestMonths,
  });

  /// WMA forecast for next month (₱). 0 when there is not enough history.
  final double value;

  /// Mean absolute ₱ error from the backtest — used as the ± range.
  final double avgAbsError;

  /// 100 − MAPE clamped to [0, 100]. 0 when no backtest data.
  final double accuracyPct;

  /// Number of completed months used in the backtest.
  final int backtestMonths;

  bool get hasData => value > 0;

  double get rangeLow  => math.max(0.0, value - avgAbsError);
  double get rangeHigh => value + avgAbsError;

  /// One-line caption for the forecast card.
  String get caption {
    if (!hasData) return 'N/A — needs more history';
    if (backtestMonths == 0) return 'Weighted 3-month average';
    return 'Weighted 3-month average · '
        '${accuracyPct.toStringAsFixed(0)}% backtest accuracy';
  }
}

/// Collects up to [maxN] most-recent qualifying (> 0) months strictly before
/// [refYear]/[refMonth], scanning at most [scanLimit] months back.
List<double> collectPriorMonths(
  Map<String, double> map,
  int refYear,
  int refMonth, {
  int maxN = 3,
  int scanLimit = 36,
}) {
  final result = <double>[];
  int y = refYear, m = refMonth - 1;
  if (m <= 0) {
    m += 12;
    y--;
  }
  for (int s = 0; s < scanLimit && result.length < maxN; s++) {
    final v = map[forecastYm(y, m)] ?? 0;
    if (v > 0) result.add(v);
    m--;
    if (m <= 0) {
      m += 12;
      y--;
    }
  }
  return result;
}

/// Weighted moving average of [values] (index 0 = most recent).
/// Returns 0 if fewer than 2 values — not enough history.
double wma(List<double> values) {
  if (values.length < 2) return 0;
  final n  = math.min(values.length, _kWeights.length);
  final ws = _kWeights.sublist(0, n);
  final wSum = ws.reduce((a, b) => a + b);
  var weighted = 0.0;
  for (var i = 0; i < n; i++) {
    weighted += values[i] * ws[i];
  }
  return weighted / wSum;
}

/// Returns a copy of [revenueMap] with sparse months zeroed out.
///
/// A month is sparse when its order count is below [fraction] × the **peak**
/// (maximum) monthly count in [countMap]. Using the peak rather than the mean
/// makes the threshold immune to dilution: adding sparse pilot months to the
/// dataset cannot lower the max and accidentally let those same months survive.
///
/// Zeroed months are treated as "no data" by [ForecastEngine] and skipped when
/// collecting prior-month values.
///
/// [fraction] defaults to 0.5 (50% of peak month volume).
Map<String, double> filterSparseMonths(
  Map<String, double> revenueMap,
  Map<String, int> countMap, {
  double fraction = 0.5,
}) {
  if (countMap.isEmpty) return Map<String, double>.from(revenueMap);
  final peakCount = countMap.values.reduce((a, b) => a > b ? a : b);
  final threshold = peakCount * fraction;
  final result    = Map<String, double>.from(revenueMap);
  for (final k in countMap.keys) {
    if ((countMap[k] ?? 0) < threshold) {
      result[k] = 0;
    }
  }
  return result;
}

/// Demand forecast engine using Weighted Moving Average.
class ForecastEngine {
  ForecastEngine._();

  /// Computes the WMA forecast for the month after [now] (default:
  /// [DateTime.now]), together with backtest accuracy metrics.
  ///
  /// [revenueMap] keys are "YYYY-MM"; values are total paid revenue.
  static ForecastResult forecast(
    Map<String, double> revenueMap, {
    DateTime? now,
  }) {
    final ref    = now ?? DateTime.now();
    final prior  = collectPriorMonths(revenueMap, ref.year, ref.month);
    final fcValue = wma(prior);

    final points = backtestPoints(revenueMap, now: now);

    double mapeSum   = 0;
    double absErrSum = 0;
    int    cnt       = 0;
    for (final pt in points) {
      if (pt.actual > 0 && pt.forecast > 0) {
        mapeSum   += (pt.actual - pt.forecast).abs() / pt.actual * 100;
        absErrSum += (pt.actual - pt.forecast).abs();
        cnt++;
      }
    }

    return ForecastResult(
      value:          fcValue,
      avgAbsError:    cnt > 0 ? absErrSum / cnt : 0,
      accuracyPct:    cnt > 0
          ? (100 - mapeSum / cnt).clamp(0.0, 100.0)
          : 0.0,
      backtestMonths: cnt,
    );
  }

  /// Backtest: WMA forecasts for the last [maxMonths] completed months that
  /// have non-zero actual revenue, returned in chronological order.
  ///
  /// Months where a forecast cannot be made (< 2 qualifying prior months)
  /// are silently skipped.
  static List<BacktestPoint> backtestPoints(
    Map<String, double> revenueMap, {
    DateTime? now,
    int maxMonths = 6,
  }) {
    final ref    = now ?? DateTime.now();
    final points = <BacktestPoint>[];

    int y = ref.year, m = ref.month - 1;
    if (m <= 0) {
      m += 12;
      y--;
    }

    for (int scanned = 0;
        points.length < maxMonths && scanned < 36;
        scanned++) {
      final actual = revenueMap[forecastYm(y, m)] ?? 0;
      if (actual > 0) {
        final prior = collectPriorMonths(revenueMap, y, m);
        final fc    = wma(prior);
        if (fc > 0) {
          points.add(BacktestPoint(
            label:    _kAbbr[m - 1],
            forecast: fc,
            actual:   actual,
          ));
        }
      }
      m--;
      if (m <= 0) {
        m += 12;
        y--;
      }
    }

    return points.reversed.toList(); // chronological order
  }
}
