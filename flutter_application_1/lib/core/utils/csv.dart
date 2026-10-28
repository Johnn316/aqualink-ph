/// Helpers shared by every CSV export (Orders, Analytics).
///
///  • [csvCell] quotes when needed and neutralises spreadsheet formulas: a
///    value starting with = + - @ (or a tab / carriage return) gets a leading
///    apostrophe, so a customer named "=HYPERLINK(...)" stays plain text.
///  • [csvDate] always includes the year (2026-10-15 13:43) and sorts
///    correctly in Excel / Google Sheets.
///  • Section titles must not start with "=" — Excel would evaluate them and
///    show #NAME? / #ERROR in cell A1.
library;

String csvCell(String s) {
  var v = s;
  if (v.isNotEmpty && '=+-@\t\r'.contains(v[0])) v = "'$v";
  if (v.contains(',') || v.contains('"') || v.contains('\n') || v.contains('\r')) {
    return '"${v.replaceAll('"', '""')}"';
  }
  return v;
}

String csvDate(DateTime? dt) {
  if (dt == null) return '';
  String two(int n) => n.toString().padLeft(2, '0');
  return '${dt.year}-${two(dt.month)}-${two(dt.day)} ${two(dt.hour)}:${two(dt.minute)}';
}

/// A section title line that is safe in cell A1 (no leading "=").
String csvSection(String title) => csvCell('# $title');
