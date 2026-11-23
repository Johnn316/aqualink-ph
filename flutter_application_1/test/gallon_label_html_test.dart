import 'package:flutter_application_1/core/widgets/gallon_label_html.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('gallon label branding HTML', () {
    test('escapes branding as text in the generated label fragment', () {
      final html = buildGallonLabelBrandHtml(
        stationName: 'A&B <Fresh> "Water" \'Station\'',
        stationTagline: '<script>alert("unsafe")</script>',
      );

      expect(html, contains('A&amp;B'));
      expect(html, contains('&lt;Fresh&gt;'));
      expect(html, contains('&quot;Water&quot;'));
      expect(html, contains('&#39;Station&#39;'));
      expect(
        html,
        contains('&lt;script&gt;alert(&quot;unsafe&quot;)&lt;&#47;script&gt;'),
      );
      expect(html, isNot(contains('<script>')));
      expect(html, endsWith('&middot; AquaLink PH'));
    });

    test('preserves a long valid station identity without truncating data', () {
      final stationName = List.filled(8, 'Symposium').join(' ');
      const tagline = 'Clean Safe Reliable Water for Every Household';

      final html = buildGallonLabelBrandHtml(
        stationName: stationName,
        stationTagline: tagline,
      );

      expect(html, contains(stationName));
      expect(html, contains(tagline));
      expect(html, endsWith('&middot; AquaLink PH'));
    });
  });
}
