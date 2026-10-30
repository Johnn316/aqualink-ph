import 'package:flutter/material.dart';

class StaffHeaderThemeButton extends StatelessWidget {
  const StaffHeaderThemeButton({
    super.key,
    required this.mode,
    required this.onPressed,
    required this.color,
  });

  final ThemeMode mode;
  final VoidCallback onPressed;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final isDark = mode == ThemeMode.dark;
    final label = isDark ? 'Switch to Light Mode' : 'Switch to Dark Mode';
    return Semantics(
      button: true,
      label: label,
      child: IconButton(
        key: const Key('staff-header-theme-toggle'),
        tooltip: label,
        onPressed: onPressed,
        icon: Icon(
          isDark ? Icons.light_mode_outlined : Icons.dark_mode_outlined,
          color: color,
          size: 18,
        ),
      ),
    );
  }
}
