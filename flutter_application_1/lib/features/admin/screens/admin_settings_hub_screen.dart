import 'package:flutter/material.dart';
import 'package:flutter_application_1/core/constants/app_colors.dart';
import 'package:flutter_application_1/features/admin/screens/admin_branding_screen.dart';
import 'package:flutter_application_1/features/admin/screens/admin_faq_screen.dart';
import 'package:flutter_application_1/features/admin/screens/admin_manage_staff_screen.dart';
import 'package:flutter_application_1/features/admin/screens/admin_password_resets_screen.dart';
import 'package:flutter_application_1/features/admin/screens/admin_payment_settings_screen.dart';
import 'package:flutter_application_1/features/admin/screens/admin_trust_screen.dart';
import 'package:flutter_application_1/features/admin/screens/archive_screen.dart';
import 'package:flutter_application_1/features/admin/screens/audit_log_screen.dart';

class AdminSettingsHubScreen extends StatefulWidget {
  const AdminSettingsHubScreen({
    super.key,
    required this.section,
    required this.isSuperAdmin,
    required this.onSectionChanged,
  });

  final String section;
  final bool isSuperAdmin;
  final ValueChanged<String> onSectionChanged;

  @override
  State<AdminSettingsHubScreen> createState() => _AdminSettingsHubScreenState();
}

class _AdminSettingsHubScreenState extends State<AdminSettingsHubScreen> {
  late final List<_SettingsSection> _sections;
  late final List<Widget> _pages;

  @override
  void initState() {
    super.initState();
    _sections = [
      const _SettingsSection(
        'store-payments',
        'Store & Payments',
        Icons.store_outlined,
      ),
      if (widget.isSuperAdmin)
        const _SettingsSection('branding', 'Branding', Icons.palette_outlined),
      const _SettingsSection(
        'quality',
        'Quality & Permits',
        Icons.verified_outlined,
      ),
      const _SettingsSection('faq', 'FAQ', Icons.help_outline_rounded),
      const _SettingsSection('staff', 'Staff', Icons.manage_accounts_outlined),
      const _SettingsSection('records', 'Records', Icons.inventory_2_outlined),
    ];
    _pages = [
      const AdminPaymentSettingsScreen(),
      if (widget.isSuperAdmin) const AdminBrandingScreen(),
      const AdminTrustScreen(),
      const AdminFaqScreen(),
      const _StaffSettingsSection(),
      const _RecordsSettingsSection(),
    ];
  }

  int get _selectedIndex {
    final index = _sections.indexWhere((item) => item.id == widget.section);
    return index < 0 ? 0 : index;
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Container(
          width: double.infinity,
          color: AppColors.surface,
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (var i = 0; i < _sections.length; i++) ...[
                  _sectionButton(i),
                  if (i != _sections.length - 1) const SizedBox(width: 8),
                ],
              ],
            ),
          ),
        ),
        Divider(height: 1, color: AppColors.border),
        Expanded(
          child: IndexedStack(index: _selectedIndex, children: _pages),
        ),
      ],
    );
  }

  Widget _sectionButton(int index) {
    final item = _sections[index];
    final selected = index == _selectedIndex;
    return Semantics(
      button: true,
      selected: selected,
      label: item.label,
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: () => widget.onSectionChanged(item.id),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
          decoration: BoxDecoration(
            color: selected
                ? AppColors.accent.withValues(alpha: 0.12)
                : AppColors.surface2,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: selected ? AppColors.accent : AppColors.border,
            ),
          ),
          child: Row(
            children: [
              Icon(
                item.icon,
                size: 16,
                color: selected ? AppColors.accent : AppColors.muted,
              ),
              const SizedBox(width: 7),
              Text(
                item.label,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  color: selected ? AppColors.accent : AppColors.text2,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _StaffSettingsSection extends StatelessWidget {
  const _StaffSettingsSection();

  @override
  Widget build(BuildContext context) => const DefaultTabController(
    length: 2,
    child: Column(
      children: [
        _InnerTabBar(
          tabs: [
            Tab(text: 'Manage Staff'),
            Tab(text: 'Password Resets'),
          ],
        ),
        Expanded(
          child: TabBarView(
            children: [AdminManageStaffScreen(), AdminPasswordResetsScreen()],
          ),
        ),
      ],
    ),
  );
}

class _RecordsSettingsSection extends StatelessWidget {
  const _RecordsSettingsSection();

  @override
  Widget build(BuildContext context) => const DefaultTabController(
    length: 2,
    child: Column(
      children: [
        _InnerTabBar(
          tabs: [
            Tab(text: 'Archive'),
            Tab(text: 'Audit Log'),
          ],
        ),
        Expanded(
          child: TabBarView(children: [ArchiveScreen(), AuditLogScreen()]),
        ),
      ],
    ),
  );
}

class _InnerTabBar extends StatelessWidget {
  const _InnerTabBar({required this.tabs});
  final List<Tab> tabs;

  @override
  Widget build(BuildContext context) => Material(
    color: AppColors.surface,
    child: TabBar(
      tabs: tabs,
      isScrollable: true,
      tabAlignment: TabAlignment.start,
      labelColor: AppColors.accent,
      unselectedLabelColor: AppColors.muted,
      indicatorColor: AppColors.accent,
      dividerColor: AppColors.border,
    ),
  );
}

class _SettingsSection {
  const _SettingsSection(this.id, this.label, this.icon);
  final String id;
  final String label;
  final IconData icon;
}
