import 'package:flutter/material.dart';
import 'app_colors.dart';

class AppTextStyles {
  AppTextStyles._();

  // Color-dependent styles — evaluated fresh on each access (theme-aware)
  static TextStyle get pageTitle => TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: AppColors.text);
  static TextStyle get pageSub   => TextStyle(fontSize: 11, color: AppColors.muted);
  static TextStyle get cardTitle => TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: AppColors.text);
  static TextStyle get label     => TextStyle(fontSize: 10, color: AppColors.muted, letterSpacing: 0.5);
  static TextStyle get kpiValue  => TextStyle(fontSize: 24, fontWeight: FontWeight.w700, color: AppColors.text, fontFamily: 'monospace');
  static TextStyle get tableHead => TextStyle(fontSize: 10, color: AppColors.muted, fontWeight: FontWeight.w600, letterSpacing: 0.4);
  static TextStyle get tableCell => TextStyle(fontSize: 12, color: AppColors.text2);
  static TextStyle get navItem   => TextStyle(fontSize: 13, color: AppColors.text2);
  static TextStyle get navActive => TextStyle(fontSize: 13, color: AppColors.accent, fontWeight: FontWeight.w600);

  // Color-agnostic styles — safe to keep const
  static const kpiSub = TextStyle(fontSize: 11);
  static const badge  = TextStyle(fontSize: 10, fontWeight: FontWeight.w600, fontFamily: 'monospace');
}
