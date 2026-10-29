import 'package:flutter/material.dart';
import '../constants/app_colors.dart';
import '../utils/ph_phone.dart';

/// Phone input with a fixed "+63" prefix and phone icon, matching the style
/// of other input fields. The controller holds the formatted suffix
/// (e.g. "917 123 4567"). Use [normalizePHPhone] to get the E.164 stored value.
/// To pre-populate from storage, use [phPhoneSuffixFormatted].
class PhoneField extends StatefulWidget {
  final TextEditingController controller;
  final double borderRadius;
  final bool required;
  final ValueChanged<String>? onChanged;

  const PhoneField({
    super.key,
    required this.controller,
    this.borderRadius = 8,
    this.required = false,
    this.onChanged,
  });

  @override
  State<PhoneField> createState() => _PhoneFieldState();
}

class _PhoneFieldState extends State<PhoneField> {
  String? _error;

  void _onChange(String value) {
    final digits = value.replaceAll(RegExp(r'[^\d]'), '');
    if (digits.isEmpty) {
      if (_error != null) setState(() => _error = null);
      widget.onChanged?.call(value);
      return;
    }
    // Show error only when a complete invalid number is entered
    final invalid = digits.length == 10 && validatePHPhone(value) != null;
    if (invalid && _error == null) {
      setState(() => _error = validatePHPhone(value));
    } else if (!invalid && _error != null) {
      setState(() => _error = null);
    }
    widget.onChanged?.call(value);
  }

  void _onFocusChange(bool hasFocus) {
    if (!hasFocus) {
      setState(() => _error = validatePHPhone(
            widget.controller.text,
            required: widget.required,
          ));
    }
  }

  @override
  Widget build(BuildContext context) {
    final r = widget.borderRadius;
    return Focus(
      onFocusChange: _onFocusChange,
      child: TextField(
        controller: widget.controller,
        keyboardType: TextInputType.number,
        inputFormatters: [PHPhoneSuffixFormatter()],
        onChanged: _onChange,
        style: TextStyle(fontSize: 13, color: AppColors.text),
        decoration: InputDecoration(
          hintText: '9XX XXX XXXX',
          hintStyle: TextStyle(fontSize: 12, color: AppColors.muted),
          errorText: _error,
          errorStyle: TextStyle(fontSize: 11, color: AppColors.danger),
          errorMaxLines: 1,
          prefixIcon: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(width: 12),
              Icon(Icons.phone_outlined, size: 16, color: AppColors.muted),
              const SizedBox(width: 6),
              Text('+63',
                  style: TextStyle(
                      fontSize: 13,
                      color: AppColors.text,
                      fontWeight: FontWeight.w500)),
              const SizedBox(width: 8),
              Container(width: 1, height: 16, color: AppColors.border),
              const SizedBox(width: 8),
            ],
          ),
          prefixIconConstraints: const BoxConstraints(minWidth: 0, minHeight: 0),
          filled: true,
          fillColor: AppColors.surface2,
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(r),
            borderSide: BorderSide(color: AppColors.border),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(r),
            borderSide: BorderSide(color: AppColors.border),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(r),
            borderSide: BorderSide(color: AppColors.accent),
          ),
          errorBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(r),
            borderSide: BorderSide(color: AppColors.danger),
          ),
          focusedErrorBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(r),
            borderSide: BorderSide(color: AppColors.danger),
          ),
        ),
      ),
    );
  }
}
