const _months = [
  'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
  'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
];

/// Returns "Oct 20, 1:43 AM" — 12-hour clock, no year.
String fmtDateTime(DateTime? dt) {
  if (dt == null) return '—';
  final h    = dt.hour % 12 == 0 ? 12 : dt.hour % 12;
  final min  = dt.minute.toString().padLeft(2, '0');
  final ampm = dt.hour >= 12 ? 'PM' : 'AM';
  return '${_months[dt.month - 1]} ${dt.day}, $h:$min $ampm';
}
