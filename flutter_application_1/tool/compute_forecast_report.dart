// dart run tool/compute_forecast_report.dart
// ignore_for_file: avoid_print, curly_braces_in_flow_control_structures
//
// Reads assets/historical_orders.json, builds the same revenue + order-count
// maps that analytics_screen.dart builds from Firestore, then runs:
//   • WMA forecast (new method)
//   • avg × 1.1 forecast (old method)
// over the last 6 qualifying completed months.
// Reports accuracy both WITH and WITHOUT sparse months (<50% of avg count).
//
// Reference date: 2026-10-21 (today). Live pilot months (Jun–Sep 2026) are
// not in the historical JSON; the script notes which months it can/cannot see.
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

// ── Mirror of lib/core/analytics/forecast.dart ──────────────────────────────
// (Duplicated here so the script runs standalone with `dart run`.)

String ym(int year, int month) =>
    '$year-${month.toString().padLeft(2, '0')}';

const List<double> kWeights = [0.5, 0.3, 0.2];
const List<String> kAbbr = [
  'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
  'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
];

List<double> collectPrior(Map<String, double> map, int ry, int rm,
    {int maxN = 3, int scanLimit = 36}) {
  final result = <double>[];
  int y = ry, m = rm - 1;
  if (m <= 0) { m += 12; y--; }
  for (int s = 0; s < scanLimit && result.length < maxN; s++) {
    final v = map[ym(y, m)] ?? 0;
    if (v > 0) result.add(v);
    m--;
    if (m <= 0) { m += 12; y--; }
  }
  return result;
}

double wma(List<double> values) {
  if (values.length < 2) return 0;
  final n  = math.min(values.length, kWeights.length);
  final ws = kWeights.sublist(0, n);
  final wSum = ws.reduce((a, b) => a + b);
  var w = 0.0;
  for (var i = 0; i < n; i++) w += values[i] * ws[i];
  return w / wSum;
}

double oldForecast(Map<String, double> map, int ry, int rm) {
  final lookback = <double>[];
  int y = ry, m = rm - 1;
  if (m <= 0) { m += 12; y--; }
  for (int k = 0; k < 3; k++) {
    lookback.add(map[ym(y, m)] ?? 0);
    m--;
    if (m <= 0) { m += 12; y--; }
  }
  if (lookback.every((v) => v == 0)) return 0;
  return lookback.fold(0.0, (s, v) => s + v) / lookback.length * 1.1;
}

// ── Main ─────────────────────────────────────────────────────────────────────

void main() {
  final raw = File('assets/historical_orders.json').readAsStringSync();
  final List<dynamic> records = jsonDecode(raw) as List<dynamic>;

  // Build revenue map and order-count map from historical JSON.
  // Historical orders imported with paymentStatus:'Paid', status:'Delivered'.
  final revenueMap   = <String, double>{};
  final countMap     = <String, int>{};

  for (final r in records) {
    final dateStr = r['date'] as String?;
    if (dateStr == null || dateStr.length < 7) continue;
    final key    = dateStr.substring(0, 7); // "YYYY-MM"
    final amount = (r['amount'] as num?)?.toDouble() ?? 0.0;
    revenueMap[key] = (revenueMap[key] ?? 0) + amount;
    countMap[key]   = (countMap[key]   ?? 0) + 1;
  }

  // Reference: today = 2026-10-21.
  // Completed months available: up to September 2026.
  // Historical JSON ends at 2026-05; Jun–Sep 2026 are live-pilot (not in JSON).
  final now       = DateTime(2026, 10, 21);
  final allMonths = revenueMap.keys.toList()..sort();
  final avgCount  = countMap.values.fold(0, (s, v) => s + v) / countMap.length;
  final threshold = avgCount * 0.5;

  print('═══════════════════════════════════════════════════════');
  print(' AquaLink Forecast Accuracy Report  (2026-10-21)');
  print('═══════════════════════════════════════════════════════');
  print('');
  print('── Data summary ────────────────────────────────────────');
  print('Historical JSON months:');
  for (final k in allMonths) {
    final cnt  = countMap[k] ?? 0;
    final rev  = revenueMap[k] ?? 0.0;
    final flag = cnt < threshold ? '  ← SPARSE (${cnt.round()} < ${threshold.round()})' : '';
    print('  $k   ${cnt.toString().padLeft(5)} orders   ₱${rev.toStringAsFixed(0).padLeft(9)}$flag');
  }
  print('  (2026-06 … 2026-09: live-pilot data — not in historical JSON,');
  print('   treated as absent / 0 revenue for this script)');
  print('');
  print('Avg monthly order count (historical): ${avgCount.toStringAsFixed(0)}');
  print('Sparse threshold (50% of avg):        ${threshold.toStringAsFixed(0)}');
  print('');

  // ── Helper: run backtest for a given revenue map ──────────────────────────
  void runBacktest(String label, Map<String, double> rmap) {
    print('── Backtest: $label ────────────────────────────────────');

    final wmaFc  = <double>[];
    final oldFc  = <double>[];
    final acts   = <double>[];
    final labs   = <String>[];

    // Scan back from the month before "now" for up to 6 qualifying months.
    int y = now.year, m = now.month - 1;
    if (m <= 0) { m += 12; y--; }
    int found = 0, scanned = 0;
    while (found < 6 && scanned < 36) {
      final actual = rmap[ym(y, m)] ?? 0;
      if (actual > 0) {
        final prior = collectPrior(rmap, y, m);
        final fc    = wma(prior);
        if (fc > 0) {
          wmaFc.add(fc);
          oldFc.add(oldForecast(rmap, y, m));
          acts.add(actual);
          labs.add('${kAbbr[m - 1]} ${y.toString().substring(2)}');
          found++;
        }
      }
      m--;
      if (m <= 0) { m += 12; y--; }
      scanned++;
    }

    if (found == 0) {
      print('  (no qualifying months found)');
      print('');
      return;
    }

    // Print table header
    print('  Month    Actual ₱    WMA fc ₱  WMA err%   Old fc ₱  Old err%');
    print('  ─────────────────────────────────────────────────────────────');

    double wmaMapeSum = 0, oldMapeSum = 0;
    double wmaAbsSum  = 0;
    int cnt = 0;

    // Print in chronological order (reverse of collection order)
    for (int i = found - 1; i >= 0; i--) {
      final a       = acts[i];
      final wFc     = wmaFc[i];
      final oFc     = oldFc[i];
      final wErr    = a > 0 ? (a - wFc).abs() / a * 100 : 0.0;
      final oErr    = a > 0 ? (a - oFc).abs() / a * 100 : 0.0;
      print('  ${labs[i].padRight(8)}'
          ' ${_fmt(a).padLeft(10)}'
          ' ${_fmt(wFc).padLeft(10)}'
          ' ${wErr.toStringAsFixed(1).padLeft(8)}%'
          ' ${_fmt(oFc).padLeft(10)}'
          ' ${oErr.toStringAsFixed(1).padLeft(8)}%');
      if (a > 0) {
        wmaMapeSum += wErr;
        oldMapeSum += oErr;
        wmaAbsSum  += (a - wFc).abs();
        cnt++;
      }
    }

    if (cnt > 0) {
      final wmaAcc = (100 - wmaMapeSum / cnt).clamp(0.0, 100.0);
      final oldAcc = (100 - oldMapeSum / cnt).clamp(0.0, 100.0);
      final avgAbs = wmaAbsSum / cnt;
      print('  ─────────────────────────────────────────────────────────────');
      print('  WMA accuracy:  ${wmaAcc.toStringAsFixed(1)}%   '
            '(MAPE ${(wmaMapeSum/cnt).toStringAsFixed(1)}%)   '
            'avg ± error ₱${_fmt(avgAbs)}');
      print('  Old accuracy:  ${oldAcc.toStringAsFixed(1)}%   '
            '(MAPE ${(oldMapeSum/cnt).toStringAsFixed(1)}%)');
    }
    print('');
  }

  // ── Run 1: all months (no sparse filter) ─────────────────────────────────
  runBacktest('ALL months (no sparse filter)', revenueMap);

  // ── Run 2: sparse months zeroed out ──────────────────────────────────────
  final filteredMap = Map<String, double>.from(revenueMap);
  final sparseList  = <String>[];
  for (final k in allMonths) {
    if ((countMap[k] ?? 0) < threshold) {
      filteredMap[k] = 0; // treat as "no data"
      sparseList.add(k);
    }
  }
  print('Sparse months excluded from second run: $sparseList');
  print('');
  runBacktest('EXCLUDING sparse months (< ${threshold.toStringAsFixed(0)} orders)', filteredMap);

  // ── Next-month forecast ───────────────────────────────────────────────────
  print('── Next-month forecast (November 2026) ─────────────────');
  final prior = collectPrior(revenueMap, now.year, now.month);
  final fc    = wma(prior);
  print('  Prior qualifying months used: ${ prior.map((v) => '₱${_fmt(v)}').toList() }');
  if (fc > 0) {
    print('  WMA forecast: ₱${_fmt(fc)}');
  } else {
    print('  WMA forecast: N/A — not enough history visible from script');
    print('  (live pilot months Jun–Sep 2026 are in Firestore but absent here)');
  }
  print('');
}

String _fmt(double v) {
  final s   = v.round().toString();
  final buf = StringBuffer();
  int count = 0;
  for (int i = s.length - 1; i >= 0; i--) {
    if (count > 0 && count % 3 == 0) buf.write(',');
    buf.write(s[i]);
    count++;
  }
  return buf.toString().split('').reversed.join();
}
