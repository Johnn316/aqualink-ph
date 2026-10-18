import 'package:flutter/material.dart';
import 'package:web/web.dart' as web;

/// Global theme notifier. Toggle with:
///   themeNotifier.value = ThemeMode.light / ThemeMode.dark
final themeNotifier = ValueNotifier<ThemeMode>(ThemeMode.dark);

// localStorage key used by the HTML splash script and Dart startup.
const _kThemeKey = 'aqualink_theme';

class _AppPalette {
  final Color bg, surface, surface2, border, accent, accent2, warn, danger, text, text2, muted;
  final Color onAccent, onAccent2, onWarn;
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
    required this.onAccent,
    required this.onAccent2,
    required this.onWarn,
  });
}

class AppColors {
  AppColors._();

  static const _dark = _AppPalette(
    bg:        Color(0xFF091523),
    surface:   Color(0xFF0D2035),
    surface2:  Color(0xFF142C42),
    border:    Color(0xFF1E3E58),
    accent:    Color(0xFF00D4FF),
    accent2:   Color(0xFF00C49A),
    warn:      Color(0xFFF5A623),
    danger:    Color(0xFFFF4D4D),
    text:      Color(0xFFE0F0FF),
    text2:     Color(0xFF6B9BB8),
    muted:     Color(0xFF3D6882),
    onAccent:  Color(0xFF091523),
    onAccent2: Color(0xFF091523),
    onWarn:    Color(0xFF091523),
  );

  static const _light = _AppPalette(
    bg:        Color(0xFFF0F4F8),
    surface:   Color(0xFFFFFFFF),
    surface2:  Color(0xFFE8EEF5),
    border:    Color(0xFFBDC9D6),
    accent:    Color(0xFF186880),
    accent2:   Color(0xFF0F6A4E),
    warn:      Color(0xFF9E6000),
    danger:    Color(0xFFB52020),
    text:      Color(0xFF1C2B35),
    text2:     Color(0xFF4A6A80),
    muted:     Color(0xFF6A8EA6),
    onAccent:  Color(0xFFFFFFFF),
    onAccent2: Color(0xFFFFFFFF),
    onWarn:    Color(0xFF1C2B35),
  );

  static _AppPalette _current = _dark;
  static bool get isDark => _current == _dark;

  static void setDark() {
    _current = _dark;
    try { web.window.localStorage.setItem(_kThemeKey, 'dark'); } catch (_) {}
  }

  static void setLight() {
    _current = _light;
    try { web.window.localStorage.setItem(_kThemeKey, 'light'); } catch (_) {}
  }

  /// Reads the persisted theme from localStorage, syncs [_current], and
  /// returns the matching [ThemeMode].  Call once in main() before runApp().
  static ThemeMode loadSavedTheme() {
    try {
      if (web.window.localStorage.getItem(_kThemeKey) == 'light') {
        _current = _light;
        return ThemeMode.light;
      }
    } catch (_) {}
    _current = _dark;
    return ThemeMode.dark;
  }

  static Color get bg        => _current.bg;
  static Color get surface   => _current.surface;
  static Color get surface2  => _current.surface2;
  static Color get border    => _current.border;
  static Color get accent    => _current.accent;
  static Color get accent2   => _current.accent2;
  static Color get warn      => _current.warn;
  static Color get danger    => _current.danger;
  static Color get text      => _current.text;
  static Color get text2     => _current.text2;
  static Color get muted     => _current.muted;
  static Color get onAccent  => _current.onAccent;
  static Color get onAccent2 => _current.onAccent2;
  static Color get onWarn    => _current.onWarn;

  // Derived tint tokens — always use current theme's base color so light/dark both work.
  static Color get accentFaded  => accent.withValues(alpha: 0.12);
  static Color get successTint  => accent2.withValues(alpha: 0.12);
  static Color get dangerTint   => danger.withValues(alpha: 0.12);
  static Color get warnTint     => warn.withValues(alpha: 0.12);
}
