import 'package:flutter/material.dart';
import 'app_colors.dart';

class AppTextStyles {
  AppTextStyles._();

  // ── New scale (customer portal pass; admin pass will retrofit the legacy tokens below) ──

  // 28px — large KPI numbers, gallon quantities
  static TextStyle get display      => TextStyle(fontSize: 28, fontWeight: FontWeight.w700,
                                           color: AppColors.text, fontFeatures: const [FontFeature('tnum')]);
  // 22px — page/screen titles
  static TextStyle get heading1     => TextStyle(fontSize: 22, fontWeight: FontWeight.w700,
                                           color: AppColors.text);
  // 16px — card and section headings
  static TextStyle get heading2     => TextStyle(fontSize: 16, fontWeight: FontWeight.w600,
                                           color: AppColors.text);
  // 15px — general body; admin screens (later pass)
  static TextStyle get body         => TextStyle(fontSize: 15, color: AppColors.text);
  // 16px — customer-facing body floor; used on all customer_* screens
  static TextStyle get bodyCustomer => TextStyle(fontSize: 16, color: AppColors.text);
  // 13px — secondary body, helper text, less prominent content
  static TextStyle get bodySmall    => TextStyle(fontSize: 13, color: AppColors.text2);
  // 12px — absolute minimum anywhere in the app: labels, badges, section group labels
  static TextStyle get labelMd      => TextStyle(fontSize: 12, fontWeight: FontWeight.w600,
                                           color: AppColors.muted, letterSpacing: 0.5);
  // 11px — chart axis labels ONLY; forbidden in customer-facing UI
  static TextStyle get micro        => TextStyle(fontSize: 11, color: AppColors.muted);
  // 20px bold — any customer-facing price: ₱/gal rates, amounts shown as currency
  // No color baked in — callers use .copyWith(color:) when state drives color
  static TextStyle get price        => TextStyle(fontSize: 20, fontWeight: FontWeight.w700,
                                           color: AppColors.text);

  // ── Legacy tokens — admin screens only; do not change until admin pass ──────

  static TextStyle get pageTitle => TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: AppColors.text);
  static TextStyle get pageSub   => TextStyle(fontSize: 11, color: AppColors.muted);
  static TextStyle get cardTitle => TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: AppColors.text);
  static TextStyle get label     => TextStyle(fontSize: 10, color: AppColors.muted, letterSpacing: 0.5);
  static TextStyle get kpiValue  => TextStyle(fontSize: 24, fontWeight: FontWeight.w700, color: AppColors.text, fontFeatures: const [FontFeature('tnum')]);
  static TextStyle get tableHead => TextStyle(fontSize: 10, color: AppColors.muted, fontWeight: FontWeight.w600, letterSpacing: 0.4);
  static TextStyle get tableCell => TextStyle(fontSize: 12, color: AppColors.text2);
  static TextStyle get navItem   => TextStyle(fontSize: 13, color: AppColors.text2);
  static TextStyle get navActive => TextStyle(fontSize: 13, color: AppColors.accent, fontWeight: FontWeight.w600);

  static const kpiSub = TextStyle(fontSize: 11);
  static const badge  = TextStyle(fontSize: 10, fontWeight: FontWeight.w600, fontFeatures: [FontFeature('tnum')]);
}
