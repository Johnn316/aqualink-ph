import 'package:flutter/material.dart';
import '../constants/app_colors.dart';

/// Branded gradient rounded-square used across all portals and the splash.
/// Size defaults: 64 × 64 container, 32 × 32 icon.
class AppLogo extends StatelessWidget {
  final double size;
  final double iconSize;

  const AppLogo({super.key, this.size = 64, this.iconSize = 32});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [AppColors.accent, AppColors.accent.withValues(alpha: 0.7)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(size * 18 / 64),
      ),
      child: Center(
        child: Icon(Icons.water_drop, color: Colors.white, size: iconSize),
      ),
    );
  }
}
