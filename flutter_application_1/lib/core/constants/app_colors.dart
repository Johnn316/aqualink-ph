import 'package:flutter/material.dart';

/// Global theme notifier. Toggle with:
///   themeNotifier.value = ThemeMode.light / ThemeMode.dark
final themeNotifier = ValueNotifier<ThemeMode>(ThemeMode.dark);

class _AppPalette {
  final Color bg, surface, surface2, border, accent, accent2, warn, danger, text, text2, muted;
  const _AppPalette({
    required this.bg,
    required this.surface,
    required this.surface2,
    required this.border,
    required this.accent,
    required this.accent2,
    required this.warn,
    required this.danger,
    required this.text,
    required this.text2,
    required this.muted,
  });
}

class AppColors {
  AppColors._();

  static const _dark = _AppPalette(
    bg:       Color(0xFF0D1117),
    surface:  Color(0xFF161B22),
    surface2: Color(0xFF1C2333),
    border:   Color(0xFF30363D),
    accent:   Color(0xFF1EA7FF),
    accent2:  Color(0xFF0EF0A0),
    warn:     Color(0xFFF0A80E),
    danger:   Color(0xFFF05050),
    text:     Color(0xFFE6EDF3),
    text2:    Color(0xFF8B949E),
    muted:    Color(0xFF6E7681),
  );

  static const _light = _AppPalette(
    bg:       Color(0xFFF6F8FA),
    surface:  Color(0xFFFFFFFF),
    surface2: Color(0xFFF0F2F5),
    border:   Color(0xFFD0D7DE),
    accent:   Color(0xFF0969DA),
    accent2:  Color(0xFF1A7F37),
    warn:     Color(0xFF9A6700),
    danger:   Color(0xFFCF222E),
    text:     Color(0xFF1F2328),
    text2:    Color(0xFF656D76),
    muted:    Color(0xFF848D97),
  );

  static _AppPalette _current = _dark;
  static bool get isDark => _current == _dark;

  static void setDark()  { _current = _dark; }
  static void setLight() { _current = _light; }

  static Color get bg       => _current.bg;
  static Color get surface  => _current.surface;
  static Color get surface2 => _current.surface2;
  static Color get border   => _current.border;
  static Color get accent   => _current.accent;
  static Color get accent2  => _current.accent2;
  static Color get warn     => _current.warn;
  static Color get danger   => _current.danger;
  static Color get text     => _current.text;
  static Color get text2    => _current.text2;
  static Color get muted    => _current.muted;
}
