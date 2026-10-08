import 'package:flutter/material.dart';
import '../constants/app_colors.dart';
import '../utils/ph_phone.dart';

/// Phone input with a fixed "+63" inline prefix.
///
/// [controller] holds only the 10-digit subscriber suffix (e.g. "9171234567").
/// To get the stored value call normalizePHPhone(controller.text).
/// To load an existing stored value call phPhoneSuffix(stored) to initialise
/// the controller.
class PhoneField extends StatelessWidget {
  final TextEditingController controller;
  final double borderRadius;

  const PhoneField({
    super.key,
    required this.controller,
    this.borderRadius = 8,
  });

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: controller,
      keyboardType: TextInputType.number,
      inputFormatters: [PHPhoneSuffixFormatter()],
      style: TextStyle(fontSize: 13, color: AppColors.text),
      decoration: InputDecoration(
        hintText: '917 123 4567',
        hintStyle: TextStyle(fontSize: 12, color: AppColors.muted),
        prefix: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(Icons.phone_outlined, size: 15, color: AppColors.muted),
          const SizedBox(width: 5),
          Text('+63',
              style: TextStyle(
                  fontSize: 13,
                  color: AppColors.text,
                  fontWeight: FontWeight.w500)),
          const SizedBox(width: 8),
          Container(width: 1, height: 16, color: AppColors.border),
          const SizedBox(width: 6),
        ]),
        filled: true,
        fillColor: AppColors.surface2,
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(borderRadius),
          borderSide: BorderSide(color: AppColors.border),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(borderRadius),
          borderSide: BorderSide(color: AppColors.border),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(borderRadius),
          borderSide: BorderSide(color: AppColors.accent),
        ),
      ),
    );
  }
}
