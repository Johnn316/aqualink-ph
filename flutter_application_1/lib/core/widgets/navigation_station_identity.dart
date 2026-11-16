import 'package:flutter/material.dart';

/// Compact, width-safe station identity for Staff/Admin navigation surfaces.
class NavigationStationIdentity extends StatelessWidget {
  final String stationName;
  final String stationTagline;
  final Color textColor;
  final Color mutedColor;
  final Color accentColor;

  const NavigationStationIdentity({
    super.key,
    required this.stationName,
    required this.stationTagline,
    required this.textColor,
    required this.mutedColor,
    required this.accentColor,
  });

  @override
  Widget build(BuildContext context) {
    return Semantics(
      container: true,
      label: 'Station: $stationName',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Tooltip(
            message: stationName,
            child: ExcludeSemantics(
              child: Text(
                stationName,
                key: const Key('navigation-station-name'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                softWrap: false,
                style: TextStyle(
                  color: textColor,
                  fontSize: 13,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ),
          if (stationTagline.trim().isNotEmpty)
            Text(
              stationTagline,
              key: const Key('navigation-station-tagline'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              softWrap: false,
              style: TextStyle(fontSize: 9, color: mutedColor),
            ),
          Text.rich(
            TextSpan(
              style: TextStyle(fontSize: 9, color: mutedColor),
              children: [
                const TextSpan(text: 'by '),
                TextSpan(
                  text: 'AquaLink PH',
                  style: TextStyle(
                    color: accentColor,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
            key: const Key('navigation-platform-attribution'),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ),
    );
  }
}
