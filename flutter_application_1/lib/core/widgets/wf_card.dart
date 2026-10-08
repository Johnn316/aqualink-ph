import 'package:flutter/material.dart';
import '../constants/app_colors.dart';
import '../constants/app_dimensions.dart';
import '../constants/app_text_styles.dart';

class WfCard extends StatelessWidget {
  final String title;
  final Widget? action;
  final Widget child;
  final EdgeInsets? padding;

  const WfCard({super.key, required this.title, this.action, required this.child, this.padding});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: padding ?? const EdgeInsets.all(kSpace4),
      decoration: BoxDecoration(
        color: AppColors.surface,
        border: Border.all(color: AppColors.border),
        borderRadius: BorderRadius.circular(kRadiusMd),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
          Expanded(child: Text(title, style: AppTextStyles.cardTitle,
              overflow: TextOverflow.ellipsis)),
          ?action,
        ]),
        Divider(color: AppColors.border, height: 20),
        child,
      ]),
    );
  }
}
