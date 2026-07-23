import 'package:flutter/material.dart';
import '../constants/app_colors.dart';

class Topbar extends StatelessWidget {
  final String currentPage;
  const Topbar({super.key, required this.currentPage});

  static const _t = {
    'dashboard': 'Dashboard',
    'orders':    'Order Management',
    'qr':        'QR Gallon Tracking',
    'delivery':  'Delivery & GPS Route',
    'inventory': 'Inventory Management',
    'customers': 'Customer Management',
    'analytics': 'Profit Analytics',
  };

  static const _b = {
    'dashboard': 'Home / Dashboard',
    'orders':    'Home / Orders',
    'qr':        'Home / QR Tracking',
    'delivery':  'Home / Delivery',
    'inventory': 'Home / Inventory',
    'customers': 'Home / Customers',
    'analytics': 'Home / Analytics',
  };

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 56,
      padding: const EdgeInsets.symmetric(horizontal: 20),
      decoration: BoxDecoration(
        color: AppColors.surface,
        border: Border(bottom: BorderSide(color: AppColors.border)),
      ),
      child: Row(children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(_t[currentPage] ?? 'AquaLink PH',
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: AppColors.text)),
            Text(_b[currentPage] ?? 'Home',
                style: TextStyle(fontSize: 10, color: AppColors.muted, fontFamily: 'monospace')),
          ],
        ),
        const Spacer(),
        Container(
          width: 200, height: 32,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            color: AppColors.surface2,
            border: Border.all(color: AppColors.border),
            borderRadius: BorderRadius.circular(6),
          ),
          child: Row(children: [
            Icon(Icons.search, size: 14, color: AppColors.muted),
            const SizedBox(width: 6),
            Text('Search...', style: TextStyle(fontSize: 12, color: AppColors.muted)),
          ]),
        ),
        const SizedBox(width: 8),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
          decoration: BoxDecoration(
            color: AppColors.accent,
            borderRadius: BorderRadius.circular(6),
          ),
          child: const Text('+ New Order',
              style: TextStyle(fontSize: 12, color: Colors.white, fontWeight: FontWeight.w600)),
        ),
        const SizedBox(width: 8),
        Container(
          width: 32, height: 32,
          decoration: BoxDecoration(
            color: AppColors.surface2,
            border: Border.all(color: AppColors.border),
            borderRadius: BorderRadius.circular(6),
          ),
          child: Stack(alignment: Alignment.center, children: [
            Icon(Icons.notifications_outlined, size: 16, color: AppColors.text2),
            Positioned(
              top: 4, right: 4,
              child: Container(
                width: 7, height: 7,
                decoration: BoxDecoration(
                  color: AppColors.danger, shape: BoxShape.circle),
              ),
            ),
          ]),
        ),
      ]),
    );
  }
}
