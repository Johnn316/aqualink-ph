import 'package:flutter/material.dart';
import 'package:flutter_application_1/core/constants/app_colors.dart';

class Sidebar extends StatelessWidget {
  final String currentPage;
  final Function(String) onNavigate;
  const Sidebar({super.key, required this.currentPage, required this.onNavigate});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 220,
      color: AppColors.surface,
      child: Column(children: [
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: AppColors.border)),
          ),
          child: Row(children: [
            Container(
              width: 32, height: 32,
              decoration: BoxDecoration(
                gradient: LinearGradient(colors: [AppColors.accent, AppColors.accent2]),
                borderRadius: BorderRadius.circular(8),
              ),
              child: const Center(child: Text('A', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 16))),
            ),
            const SizedBox(width: 10),
            Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('AquaLink PH', style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: AppColors.text, fontFeatures: const [FontFeature('tnum')])),
              Text('Water Station', style: TextStyle(fontSize: 10, color: AppColors.muted)),
            ]),
          ]),
        ),
        Expanded(child: ListView(padding: const EdgeInsets.symmetric(vertical: 8), children: [
          _section('MAIN'),
          _item('dashboard', 'Dashboard',         Icons.grid_view_rounded),
          _item('orders',    'Order Management',   Icons.receipt_long_rounded),
          _item('qr',        'QR Gallon Tracking', Icons.qr_code_rounded),
          _item('delivery',  'Delivery & GPS',     Icons.local_shipping_rounded),
          _item('inventory', 'Inventory',          Icons.inventory_2_rounded),
          _item('customers', 'Customers',          Icons.people_rounded),
          _item('analytics', 'Sales Analytics',    Icons.bar_chart_rounded),
          _section('SYSTEM'),
          _item('logout',    'Logout',             Icons.logout_rounded),
        ])),
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            border: Border(top: BorderSide(color: AppColors.border)),
          ),
          child: Row(children: [
            CircleAvatar(radius: 14, backgroundColor: AppColors.surface2,
                child: Icon(Icons.person, size: 16, color: AppColors.muted)),
            const SizedBox(width: 8),
            Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Admin User', style: TextStyle(fontSize: 11, color: AppColors.text, fontWeight: FontWeight.w500)),
              Text('Administrator', style: TextStyle(fontSize: 10, color: AppColors.muted)),
            ]),
          ]),
        ),
      ]),
    );
  }

  Widget _section(String label) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
    child: Text(label, style: TextStyle(fontSize: 9, color: AppColors.muted,
        letterSpacing: 1.5, fontWeight: FontWeight.w600)),
  );

  Widget _item(String page, String label, IconData icon) {
    final active = currentPage == page;
    return GestureDetector(
      onTap: () => onNavigate(page),
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 1),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
        decoration: BoxDecoration(
          color: active ? AppColors.accent.withValues(alpha: 0.15) : Colors.transparent,
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: active ? AppColors.accent.withValues(alpha: 0.3) : Colors.transparent),
        ),
        child: Row(children: [
          Icon(icon, size: 16, color: active ? AppColors.accent : AppColors.muted),
          const SizedBox(width: 10),
          Text(label, style: TextStyle(fontSize: 12, color: active ? AppColors.accent : AppColors.text2,
              fontWeight: active ? FontWeight.w600 : FontWeight.normal)),
        ]),
      ),
    );
  }
}
