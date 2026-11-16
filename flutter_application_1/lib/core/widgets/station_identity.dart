import 'package:flutter/material.dart';

/// Responsive station identity text shared by branded portal surfaces.
class StationIdentity extends StatelessWidget {
  final String stationName;
  final String stationTagline;
  final double titleSize;
  final bool showPoweredBy;
  final CrossAxisAlignment alignment;
  final Color subtitleColor;
  final Color mutedColor;
  final Color accentColor;

  const StationIdentity({
    super.key,
    required this.stationName,
    required this.stationTagline,
    this.titleSize = 22,
    this.showPoweredBy = true,
    this.alignment = CrossAxisAlignment.center,
    required this.subtitleColor,
    required this.mutedColor,
    required this.accentColor,
  });

  TextAlign get _textAlign => alignment == CrossAxisAlignment.start
      ? TextAlign.start
      : alignment == CrossAxisAlignment.end
      ? TextAlign.end
      : TextAlign.center;

  @override
  Widget build(BuildContext context) {
    final taglineSize = titleSize * 0.45 < 8 ? 8.0 : titleSize * 0.45;
    final attributionSize = titleSize * 0.40 < 8 ? 8.0 : titleSize * 0.40;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: alignment,
      children: [
        ShaderMask(
          shaderCallback: (bounds) => const LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0xFF2E86D6), Color(0xFF4E9A3E)],
            stops: [0.45, 0.55],
          ).createShader(bounds),
          blendMode: BlendMode.srcIn,
          child: Text(
            stationName.toUpperCase(),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            softWrap: false,
            textAlign: _textAlign,
            style: TextStyle(
              fontSize: titleSize,
              fontWeight: FontWeight.w800,
              letterSpacing: titleSize * 0.12,
              color: Colors.white,
            ),
          ),
        ),
        const SizedBox(height: 2),
        Text(
          stationTagline.toUpperCase(),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          softWrap: false,
          textAlign: _textAlign,
          style: TextStyle(
            fontSize: taglineSize,
            fontWeight: FontWeight.w600,
            letterSpacing: 1.8,
            color: subtitleColor,
          ),
        ),
        if (showPoweredBy) ...[
          const SizedBox(height: 4),
          Text.rich(
            TextSpan(
              style: TextStyle(fontSize: attributionSize, color: mutedColor),
              children: [
                const TextSpan(text: 'Powered by '),
                TextSpan(
                  text: 'AquaLink PH',
                  style: TextStyle(
                    color: accentColor,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: _textAlign,
          ),
        ],
      ],
    );
  }
}
