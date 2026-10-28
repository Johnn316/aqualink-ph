import 'package:flutter_application_1/core/utils/csv.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('formula injection is neutralised', () {
    expect(csvCell('=HYPERLINK("http://x","click")'), '"\'=HYPERLINK(""http://x"",""click"")"');
    expect(csvCell('+639171234567'), "'+639171234567");
    expect(csvCell('-5'), "'-5");
    expect(csvCell('@SUM(A1)'), "'@SUM(A1)");
  });
  test('quoting', () {
    expect(csvCell('Dela Cruz, Juan'), '"Dela Cruz, Juan"');
    expect(csvCell('plain'), 'plain');
  });
  test('dates include the year', () {
    expect(csvDate(DateTime(2026, 10, 5, 9, 7)), '2026-10-05 09:07');
    expect(csvDate(null), '');
  });
  test('section titles are safe in A1', () {
    final a1 = csvSection('Orders (Oct 2026)');
    expect(a1.startsWith('='), isFalse);
    expect(a1, '# Orders (Oct 2026)');
  });
}
