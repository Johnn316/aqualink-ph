import 'package:flutter/material.dart';
import '../constants/app_colors.dart';
import '../services/branding_service.dart';
import 'station_identity.dart';

// Station wordmark with WATER REFILLING STATION subtitle
// and "Powered by AquaLink PH" footnote. Rebuilds on theme/branding change.
class EdelycalieWordmark extends StatefulWidget {
  final double titleSize;
  final bool showPoweredBy;
  final CrossAxisAlignment alignment;

  const EdelycalieWordmark({
    super.key,
    this.titleSize = 22,
    this.showPoweredBy = true,
    this.alignment = CrossAxisAlignment.center,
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
    return StationIdentity(
      stationName: BrandingService.stationName,
      stationTagline: BrandingService.stationTagline,
      titleSize: widget.titleSize,
      showPoweredBy: widget.showPoweredBy,
      alignment: widget.alignment,
      subtitleColor: themeNotifier.value == ThemeMode.dark
          ? const Color(0xFFC9D3FF)
          : const Color(0xFF3B3A9E),
      mutedColor: AppColors.muted,
      accentColor: AppColors.accent,
    );
  }
}
