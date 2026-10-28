import 'package:flutter/material.dart';
import '../constants/app_colors.dart';
import '../services/branding_service.dart';

// Station wordmark with WATER REFILLING STATION subtitle
// and "Powered by AquaLink PH" footnote. Rebuilds on theme/branding change.
class EdelycalieWordmark extends StatefulWidget {
  final double titleSize;
  final bool showPoweredBy;

  const EdelycalieWordmark({
    super.key,
    this.titleSize = 22,
    this.showPoweredBy = true,
  });

  @override
  State<EdelycalieWordmark> createState() => _EdelycalieWordmarkState();
}

class _EdelycalieWordmarkState extends State<EdelycalieWordmark> {
  @override
  void initState() {
    super.initState();
    themeNotifier.addListener(_rebuild);
    BrandingService.notifier.addListener(_rebuild);
  }

  @override
  void dispose() {
    themeNotifier.removeListener(_rebuild);
    BrandingService.notifier.removeListener(_rebuild);
    super.dispose();
  }

  void _rebuild() => setState(() {});

  @override
  Widget build(BuildContext context) {
    final isDark = themeNotifier.value == ThemeMode.dark;
    final subtitleColor = isDark
        ? const Color(0xFFC9D3FF)
        : const Color(0xFF3B3A9E);
    return Column(
      mainAxisSize: MainAxisSize.min,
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
            BrandingService.stationName.toUpperCase(),
            style: TextStyle(
              fontSize: widget.titleSize,
              fontWeight: FontWeight.w800,
              letterSpacing: widget.titleSize * 0.12,
              color: Colors.white,
            ),
          ),
        ),
        const SizedBox(height: 2),
        Text(
          BrandingService.stationTagline.toUpperCase(),
          style: TextStyle(
            fontSize: widget.titleSize * 0.45,
            fontWeight: FontWeight.w600,
            letterSpacing: 1.8,
            color: subtitleColor,
          ),
        ),
        if (widget.showPoweredBy) ...[
          const SizedBox(height: 6),
          RichText(
            text: TextSpan(
              style: TextStyle(
                fontSize: widget.titleSize * 0.40,
                color: AppColors.muted,
              ),
              children: [
                const TextSpan(text: 'Powered by '),
                TextSpan(
                  text: 'AquaLink PH',
                  style: TextStyle(
                    color: AppColors.accent,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}
