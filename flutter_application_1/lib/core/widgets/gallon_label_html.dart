import 'dart:convert';

/// Builds the station identity inserted into gallon-label print HTML.
///
/// Branding is element text, but quotes are escaped as well so this remains
/// safe if the fragment is ever moved into a quoted HTML context.
String buildGallonLabelBrandHtml({
  required String stationName,
  required String stationTagline,
}) {
  final fullName = '$stationName $stationTagline';
  final escaped = const HtmlEscape()
      .convert(fullName)
      .replaceAll('"', '&quot;')
      .replaceAll("'", '&#39;');
  return '$escaped &middot; AquaLink PH';
}
