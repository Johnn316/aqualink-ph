// Pure Dart helpers for the hourly busy-times data stored in
// stats/busyTimes (keys h0..h23, Manila time).
class BusyTimeHelper {
  BusyTimeHelper._();

  // Returns the N quietest hours sorted ascending (0-23).
  // Hours with no data are treated as 0 (potentially quietest).
  static List<int> offPeakHours(Map<String, int> hourly, {int n = 3}) {
    final entries = List.generate(
      24,
      (h) => MapEntry(h, hourly['h$h'] ?? 0),
    );
    entries.sort((a, b) => a.value.compareTo(b.value));
    return entries.take(n).map((e) => e.key).toList()..sort();
  }

  // Returns the N busiest hours sorted ascending.
  static List<int> peakHours(Map<String, int> hourly, {int n = 3}) {
    final entries = List.generate(
      24,
      (h) => MapEntry(h, hourly['h$h'] ?? 0),
    );
    entries.sort((a, b) => b.value.compareTo(a.value));
    return entries.take(n).map((e) => e.key).toList()..sort();
  }

  // Formats hour 0-23 as a short AM/PM label.
  static String formatHour(int h) {
    if (h == 0) return '12 AM';
    if (h < 12) return '$h AM';
    if (h == 12) return '12 PM';
    return '${h - 12} PM';
  }

  // Returns a comma-separated range string, e.g. "6–8 AM".
  // Merges consecutive hours into ranges.
  static String hoursToLabel(List<int> hours) {
    if (hours.isEmpty) return '';
    if (hours.length == 1) return formatHour(hours[0]);
    final ranges = <List<int>>[];
    var cur = [hours[0]];
    for (var i = 1; i < hours.length; i++) {
      if (hours[i] == cur.last + 1) {
        cur.add(hours[i]);
      } else {
        ranges.add(cur);
        cur = [hours[i]];
      }
    }
    ranges.add(cur);
    return ranges.map((r) {
      if (r.length == 1) return formatHour(r[0]);
      return '${_hourNum(r.first)}–${formatHour(r.last)}';
    }).join(', ');
  }

  static String _hourNum(int h) {
    if (h == 0 || h == 12) return '${h == 0 ? 12 : h}';
    return '${h > 12 ? h - 12 : h}';
  }
}
