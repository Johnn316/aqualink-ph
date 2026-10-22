import 'package:flutter/material.dart';
import '../constants/app_colors.dart';

enum _BtnVariant { primary, tonal, danger, success, text }

/// Themed pill buttons for AquaLink.
///
/// Usage:
///   AppButton.primary(child: const Text('Save'), onPressed: _save)
///   AppButton.danger(child: const Text('Delete'), onPressed: _delete)
class AppButton extends StatelessWidget {
  final _BtnVariant _variant;
  final Widget child;
  final VoidCallback? onPressed;
  final bool loading;
  final double? width;
  final double height;

  const AppButton._({
    required _BtnVariant variant,
    required this.child,
    required this.onPressed,
    this.loading = false,
    this.width,
    this.height = 48,
    super.key,
  }) : _variant = variant;

  /// Primary: accent fill, white text, w600.
  factory AppButton.primary({
    Key? key,
    required Widget child,
    VoidCallback? onPressed,
    bool loading = false,
    double? width,
    double height = 48,
  }) =>
      AppButton._(
        key: key,
        variant: _BtnVariant.primary,
        onPressed: onPressed,
        loading: loading,
        width: width,
        height: height,
        child: child,
      );

  /// Tonal: accent at ~10% fill, accent text.
  factory AppButton.tonal({
    Key? key,
    required Widget child,
    VoidCallback? onPressed,
    bool loading = false,
    double? width,
    double height = 48,
  }) =>
      AppButton._(
        key: key,
        variant: _BtnVariant.tonal,
        onPressed: onPressed,
        loading: loading,
        width: width,
        height: height,
        child: child,
      );

  /// Danger: soft red tonal, for Cancel / Delete / Deactivate.
  factory AppButton.danger({
    Key? key,
    required Widget child,
    VoidCallback? onPressed,
    bool loading = false,
    double? width,
    double height = 48,
  }) =>
      AppButton._(
        key: key,
        variant: _BtnVariant.danger,
        onPressed: onPressed,
        loading: loading,
        width: width,
        height: height,
        child: child,
      );

  /// Success: soft green tonal, for Mark as Paid / Confirm.
  factory AppButton.success({
    Key? key,
    required Widget child,
    VoidCallback? onPressed,
    bool loading = false,
    double? width,
    double height = 48,
  }) =>
      AppButton._(
        key: key,
        variant: _BtnVariant.success,
        onPressed: onPressed,
        loading: loading,
        width: width,
        height: height,
        child: child,
      );

  /// Text: muted color, pill hover.
  factory AppButton.text({
    Key? key,
    required Widget child,
    VoidCallback? onPressed,
    double? width,
    double height = 44,
  }) =>
      AppButton._(
        key: key,
        variant: _BtnVariant.text,
        onPressed: onPressed,
        width: width,
        height: height,
        child: child,
      );

  ButtonStyle _style() {
    switch (_variant) {
      case _BtnVariant.primary:
        return ElevatedButton.styleFrom(
          backgroundColor: AppColors.accent,
          foregroundColor: Colors.white,
          disabledBackgroundColor: AppColors.accent.withValues(alpha: 0.4),
          shape: const StadiumBorder(),
          elevation: 0,
          padding: const EdgeInsets.symmetric(horizontal: 24),
          textStyle:
              const TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
        );
      case _BtnVariant.tonal:
        return ElevatedButton.styleFrom(
          backgroundColor: AppColors.accent.withValues(alpha: 0.10),
          foregroundColor: AppColors.accent,
          shadowColor: Colors.transparent,
          elevation: 0,
          shape: const StadiumBorder(),
          padding: const EdgeInsets.symmetric(horizontal: 24),
          textStyle:
              const TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
        );
      case _BtnVariant.danger:
        return ElevatedButton.styleFrom(
          backgroundColor: AppColors.danger.withValues(alpha: 0.08),
          foregroundColor: AppColors.danger,
          shadowColor: Colors.transparent,
          elevation: 0,
          shape: StadiumBorder(
              side: BorderSide(color: AppColors.danger.withValues(alpha: 0.30))),
          padding: const EdgeInsets.symmetric(horizontal: 24),
          textStyle:
              const TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
        );
      case _BtnVariant.success:
        return ElevatedButton.styleFrom(
          backgroundColor: AppColors.accent2.withValues(alpha: 0.10),
          foregroundColor: AppColors.accent2,
          shadowColor: Colors.transparent,
          elevation: 0,
          shape: const StadiumBorder(),
          padding: const EdgeInsets.symmetric(horizontal: 24),
          textStyle:
              const TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
        );
      case _BtnVariant.text:
        return TextButton.styleFrom(
          foregroundColor: AppColors.muted,
          shape: const StadiumBorder(),
          padding: const EdgeInsets.symmetric(horizontal: 16),
          textStyle:
              const TextStyle(fontWeight: FontWeight.w500, fontSize: 14),
        );
    }
  }

  Color get _spinnerColor => switch (_variant) {
        _BtnVariant.primary => Colors.white,
        _BtnVariant.tonal   => AppColors.accent,
        _BtnVariant.danger  => AppColors.danger,
        _BtnVariant.success => AppColors.accent2,
        _BtnVariant.text    => AppColors.muted,
      };

  @override
  Widget build(BuildContext context) {
    final label = loading
        ? Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                width: 14,
                height: 14,
                child: CircularProgressIndicator(
                    strokeWidth: 2, color: _spinnerColor),
              ),
              const SizedBox(width: 8),
              child,
            ],
          )
        : child;

    final style = _style();
    final btn = _variant == _BtnVariant.text
        ? TextButton(
            style: style,
            onPressed: loading ? null : onPressed,
            child: label,
          )
        : ElevatedButton(
            style: style,
            onPressed: loading ? null : onPressed,
            child: label,
          );

    return SizedBox(width: width, height: height, child: btn);
  }
}
