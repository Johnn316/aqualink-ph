import 'package:flutter/material.dart';
import '../constants/app_colors.dart';

/// Edelycalie drop mark on a white tile (dark mode) or light surface (light mode).
/// Size defaults: 64 × 64 container.
class AppLogo extends StatefulWidget {
  final double size;
  final double iconSize;

  const AppLogo({super.key, this.size = 64, this.iconSize = 32});

  @override
  State<AppLogo> createState() => _AppLogoState();
}

class _AppLogoState extends State<AppLogo> {
  @override
  void initState() {
    super.initState();
    themeNotifier.addListener(_rebuild);
  }

  @override
  void dispose() {
    themeNotifier.removeListener(_rebuild);
    super.dispose();
  }

  void _rebuild() => setState(() {});

  @override
  Widget build(BuildContext context) {
    final isDark = themeNotifier.value == ThemeMode.dark;
    return Container(
      width: widget.size,
      height: widget.size,
      decoration: BoxDecoration(
        color: isDark ? Colors.white : AppColors.surface2,
        borderRadius: BorderRadius.circular(widget.size * 18 / 64),
        border: isDark ? null : Border.all(color: AppColors.border),
      ),
      padding: EdgeInsets.all(widget.size * 0.10),
      child: Image.asset(
        'assets/edelycalie-mark.png',
        fit: BoxFit.contain,
      ),
    );
  }
}
