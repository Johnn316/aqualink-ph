import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_application_1/core/constants/app_colors.dart';
import 'package:flutter_application_1/core/services/auth_service.dart';
import 'package:flutter_application_1/features/auth/screens/force_password_change_screen.dart';
import 'package:flutter_application_1/features/customer_portal/screens/customer_home_screen.dart';
import 'package:flutter_application_1/features/customer_portal/screens/customer_order_screen.dart';
import 'package:flutter_application_1/features/customer_portal/screens/customer_my_gallons_screen.dart';
import 'package:flutter_application_1/features/customer_portal/screens/customer_history_screen.dart';
import 'package:flutter_application_1/features/customer_portal/screens/customer_track_screen.dart';
import 'package:flutter_application_1/features/customer_portal/screens/customer_rewards_screen.dart';
import 'package:flutter_application_1/features/customer_portal/screens/customer_profile_screen.dart';
import 'package:flutter_application_1/features/messaging/screens/customer_messages_screen.dart';
import 'package:flutter_application_1/core/widgets/app_logo.dart';

class CustomerLayout extends StatefulWidget {
  const CustomerLayout({super.key});
  @override
  State<CustomerLayout> createState() => _CustomerLayoutState();
}

class _CustomerLayoutState extends State<CustomerLayout> {
  int _selectedIndex = 0;
  String? _displayName;
  late final List<Widget> _screens;
  late final Stream<DocumentSnapshot> _customerStream;

  static const int _profileIndex = 7;

  final List<_NavItem> _navItems = [
    _NavItem(icon: Icons.home_rounded,                label: 'Home',       shortLabel: 'Home'),
    _NavItem(icon: Icons.shopping_cart_rounded,       label: 'Order',      shortLabel: 'Order'),
    _NavItem(icon: Icons.water_drop_rounded,          label: 'My Gallons', shortLabel: 'Gallons'),
    _NavItem(icon: Icons.receipt_long_rounded,        label: 'History',    shortLabel: 'History'),
    _NavItem(icon: Icons.local_shipping_rounded,      label: 'Track',      shortLabel: 'Track'),
    _NavItem(icon: Icons.card_giftcard_rounded,          label: 'Rewards',    shortLabel: 'Rewards'),
    _NavItem(icon: Icons.chat_bubble_outline_rounded,    label: 'Messages',   shortLabel: 'Messages'),
    _NavItem(icon: Icons.manage_accounts_outlined,       label: 'My Profile', shortLabel: 'Profile'),
  ];

  @override
  void initState() {
    super.initState();
    themeNotifier.addListener(_onTheme);
    _loadName();
    final uid = FirebaseAuth.instance.currentUser?.uid ?? '';
    _customerStream = FirebaseFirestore.instance
        .collection('customers')
        .doc(uid)
        .snapshots();
    // Initialize screens once — closures are stable, no re-creation on rebuild.
    _screens = [
      CustomerHomeScreen(
        onPlaceOrder: () => setState(() => _selectedIndex = 1),
        onTrackOrder: () => setState(() => _selectedIndex = 4),
        onRewards:    () => setState(() => _selectedIndex = 5),
        onMessage:    () => setState(() => _selectedIndex = 6),
        onProfile:    () => setState(() => _selectedIndex = _profileIndex),
      ),
      CustomerOrderScreen(
        onTrackOrder: () => setState(() => _selectedIndex = 4),
        onGoHome:     () => setState(() => _selectedIndex = 0),
        onMessage:    () => setState(() => _selectedIndex = 6),
      ),
      const CustomerMyGallonsScreen(),
      CustomerHistoryScreen(
        onTrackOrder: () => setState(() => _selectedIndex = 4),
      ),
      CustomerTrackScreen(
        onMessage: () => setState(() => _selectedIndex = 6),
      ),
      const CustomerRewardsScreen(),
      const CustomerMessagesScreen(),
      const CustomerProfileScreen(),
    ];
  }

  @override
  void dispose() {
    themeNotifier.removeListener(_onTheme);
    super.dispose();
  }

  void _onTheme() => setState(() {});

  Future<void> _loadName() async {
    final name = await AuthService.getDisplayName();
    if (mounted) setState(() => _displayName = name);
  }

  void _toggleTheme() {
    themeNotifier.value =
        themeNotifier.value == ThemeMode.dark ? ThemeMode.light : ThemeMode.dark;
  }

  String get _initials {
    if (_displayName == null || _displayName!.isEmpty) return 'C';
    final parts = _displayName!.trim().split(' ').where((p) => p.isNotEmpty).toList();
    if (parts.length >= 2) return '${parts.first[0]}${parts.last[0]}'.toUpperCase();
    return parts.first[0].toUpperCase();
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<DocumentSnapshot>(
      stream: _customerStream,
      builder: (context, snap) {
        final mustChange =
            snap.data?.data() != null &&
            (snap.data!.data() as Map<String, dynamic>)['mustChangePassword'] == true;
        if (mustChange) {
          return const ForcePasswordChangeScreen();
        }
        return _buildPortal(context);
      },
    );
  }

  // Bottom nav items: Home, Order, Track, Rewards, Messages
  static const _bottomNavIndices = [0, 1, 4, 5, 6];
  // Drawer order: Home, Order, Track, History, My Gallons, Rewards, Messages, Profile
  static const _drawerOrder = [0, 1, 4, 3, 2, 5, 6, 7];

  Widget _buildPortal(BuildContext context) {
    final width    = MediaQuery.of(context).size.width;
    final isNarrow = width <= 1024;

    return Scaffold(
      backgroundColor: AppColors.bg,
      bottomNavigationBar: isNarrow ? _buildBottomNav() : null,
      drawer: isNarrow ? _buildCustomerDrawer() : null,
      body: SafeArea(
        child: Column(children: [
          isNarrow
              ? Builder(builder: (ctx) => _buildMobileTopBar(ctx))
              : _buildDesktopTopNav(),
          Expanded(child: _screens[_selectedIndex]),
        ]),
      ),
    );
  }

  // ── Desktop: horizontal top navigation (consumer website style) ────────────

  Widget _buildDesktopTopNav() {
    return Container(
      height: 64,
      padding: const EdgeInsets.symmetric(horizontal: 28),
      decoration: BoxDecoration(
        // Match admin/staff: top bar uses content-area bg; border provides the
        // horizontal separation. Mobile stays surface (unchanged).
        color: AppColors.bg,
        border: Border(bottom: BorderSide(color: AppColors.border)),
      ),
      child: Row(children: [
        // Logo
        Row(children: [
          AppLogo(size: 30, iconSize: 15),
          const SizedBox(width: 10),
          Column(crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center, children: [
            Text('AquaLink PH',
                style: TextStyle(color: AppColors.text, fontSize: 14,
                    fontWeight: FontWeight.bold)),
            Text('Water Station',
                style: TextStyle(color: AppColors.muted, fontSize: 10)),
          ]),
        ]),

        const SizedBox(width: 32),

        // Nav links — first 5 items
        Expanded(
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: List.generate(7, (i) => _desktopNavLink(i)),
            ),
          ),
        ),

        // Right side: theme toggle + avatar
        const SizedBox(width: 12),
        IconButton(
          icon: Icon(
            AppColors.isDark ? Icons.light_mode_outlined : Icons.dark_mode_outlined,
            color: AppColors.muted, size: 18,
          ),
          onPressed: _toggleTheme,
          tooltip: AppColors.isDark ? 'Light Mode' : 'Dark Mode',
        ),
        const SizedBox(width: 4),
        _avatarButton(),
      ]),
    );
  }

  Widget _desktopNavLink(int index) {
    final item = _navItems[index];
    final isActive = _selectedIndex == index;
    // "Order" gets a special filled CTA style
    final isOrderBtn = index == 1;

    return GestureDetector(
      onTap: () => setState(() => _selectedIndex = index),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        margin: const EdgeInsets.symmetric(horizontal: 3),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
        decoration: BoxDecoration(
          color: isOrderBtn && isActive
              ? AppColors.accent
              : isOrderBtn
                  ? AppColors.accent.withValues(alpha: 0.1)
                  : isActive
                      ? AppColors.accent.withValues(alpha: 0.1)
                      : Colors.transparent,
          borderRadius: BorderRadius.circular(20),
          border: isOrderBtn
              ? Border.all(color: AppColors.accent.withValues(alpha: isActive ? 1 : 0.4))
              : Border.all(color: Colors.transparent),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(item.icon, size: 15,
              color: isOrderBtn
                  ? (isActive ? AppColors.onAccent : AppColors.accent)
                  : isActive
                      ? AppColors.accent
                      : AppColors.muted),
          const SizedBox(width: 6),
          Text(item.label,
              style: TextStyle(
                  fontSize: 13,
                  color: isOrderBtn
                      ? (isActive ? AppColors.onAccent : AppColors.accent)
                      : isActive
                          ? AppColors.accent
                          : AppColors.muted,
                  fontWeight: (isActive || isOrderBtn)
                      ? FontWeight.w600
                      : FontWeight.normal)),
        ]),
      ),
    );
  }

  // ── Mobile: top bar with ☰ drawer button ─────────────────────────────────

  Widget _buildMobileTopBar(BuildContext ctx) {
    return Container(
      height: 64,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      decoration: BoxDecoration(
        color: AppColors.surface,
        border: Border(bottom: BorderSide(color: AppColors.border)),
      ),
      child: Row(children: [
        // Hamburger
        IconButton(
          icon: Icon(Icons.menu, color: AppColors.text, size: 22),
          onPressed: () => Scaffold.of(ctx).openDrawer(),
          tooltip: 'Menu',
        ),
        // Logo
        AppLogo(size: 26, iconSize: 13),
        const SizedBox(width: 6),
        Text('AquaLink PH',
            style: TextStyle(color: AppColors.text, fontSize: 14,
                fontWeight: FontWeight.bold)),

        const Spacer(),

        // Theme toggle
        IconButton(
          icon: Icon(
            AppColors.isDark ? Icons.light_mode_outlined : Icons.dark_mode_outlined,
            color: AppColors.muted, size: 18,
          ),
          onPressed: _toggleTheme,
          tooltip: AppColors.isDark ? 'Light Mode' : 'Dark Mode',
        ),
        _avatarButton(),
        const SizedBox(width: 4),
      ]),
    );
  }

  // ── Customer drawer ────────────────────────────────────────────────────────

  Widget _buildCustomerDrawer() {
    return Drawer(
      backgroundColor: AppColors.surface,
      child: SafeArea(
        child: Column(children: [
          // Logo header
          Container(
            height: 64,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            alignment: Alignment.centerLeft,
            child: Row(children: [
              AppLogo(size: 28, iconSize: 14),
              const SizedBox(width: 8),
              Column(crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min, children: [
                Text('AquaLink PH', style: TextStyle(color: AppColors.text,
                    fontSize: 13, fontWeight: FontWeight.bold)),
                Text('Water Station',
                    style: TextStyle(color: AppColors.muted, fontSize: 10)),
              ]),
            ]),
          ),
          // User name card
          Container(
            margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              color: AppColors.surface2,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: AppColors.border),
            ),
            child: Row(children: [
              Container(
                width: 28, height: 28,
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: [AppColors.accent, AppColors.accent2],
                    begin: Alignment.topLeft, end: Alignment.bottomRight,
                  ),
                  shape: BoxShape.circle,
                ),
                child: Center(
                  child: Text(_initials,
                      style: TextStyle(color: AppColors.onAccent,
                          fontSize: 12, fontWeight: FontWeight.bold)),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(_displayName ?? '—',
                    style: TextStyle(fontSize: 13, color: AppColors.text,
                        fontWeight: FontWeight.w500),
                    overflow: TextOverflow.ellipsis),
                Text('Customer',
                    style: TextStyle(fontSize: 11, color: AppColors.muted)),
              ])),
            ]),
          ),
          const SizedBox(height: 4),
          // Nav items in spec order
          Expanded(
            child: ListView(
              padding: EdgeInsets.zero,
              children: _drawerOrder.map((idx) {
                final item     = _navItems[idx];
                final isActive = _selectedIndex == idx;
                return GestureDetector(
                  onTap: () {
                    setState(() => _selectedIndex = idx);
                    Navigator.pop(context);
                  },
                  child: Container(
                    margin: const EdgeInsets.symmetric(
                        horizontal: 8, vertical: 2),
                    padding: const EdgeInsets.symmetric(
                        horizontal: 10, vertical: 10),
                    decoration: BoxDecoration(
                      color: isActive
                          ? AppColors.accent.withValues(alpha: 0.15)
                          : Colors.transparent,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Row(children: [
                      Icon(item.icon, size: 16,
                          color: isActive ? AppColors.accent : AppColors.muted),
                      const SizedBox(width: 10),
                      Text(item.label, style: TextStyle(
                          fontSize: 13,
                          color: isActive ? AppColors.accent : AppColors.muted,
                          fontWeight:
                              isActive ? FontWeight.w600 : FontWeight.normal)),
                    ]),
                  ),
                );
              }).toList(),
            ),
          ),
          // Dark Mode toggle
          GestureDetector(
            onTap: _toggleTheme,
            child: Container(
              margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
              child: Row(children: [
                Icon(
                  AppColors.isDark
                      ? Icons.light_mode_outlined
                      : Icons.dark_mode_outlined,
                  size: 16, color: AppColors.muted,
                ),
                const SizedBox(width: 10),
                Text(AppColors.isDark ? 'Light Mode' : 'Dark Mode',
                    style: TextStyle(fontSize: 13, color: AppColors.muted)),
              ]),
            ),
          ),
          // Logout
          GestureDetector(
            onTap: () async {
              Navigator.pop(context);
              await AuthService.signOut();
            },
            child: Container(
              margin: const EdgeInsets.all(8),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
              child: Row(children: [
                Icon(Icons.logout, size: 16, color: AppColors.danger),
                const SizedBox(width: 10),
                Text('Logout',
                    style: TextStyle(fontSize: 13, color: AppColors.danger)),
              ]),
            ),
          ),
          const SizedBox(height: 12),
        ]),
      ),
    );
  }

  // ── Shared avatar button ───────────────────────────────────────────────────

  Widget _avatarButton() {
    final isProfile = _selectedIndex == _profileIndex;
    return Tooltip(
      message: 'My Profile',
      child: GestureDetector(
        onTap: () => setState(() => _selectedIndex = _profileIndex),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          width: 36, height: 36,
          decoration: BoxDecoration(
            gradient: LinearGradient(
              colors: isProfile
                  ? [AppColors.accent, AppColors.accent2]
                  : [AppColors.accent2, AppColors.accent.withValues(alpha: 0.6)],
              begin: Alignment.topLeft, end: Alignment.bottomRight,
            ),
            shape: BoxShape.circle,
            border: isProfile
                ? Border.all(color: AppColors.accent.withValues(alpha: 0.5), width: 2)
                : null,
            boxShadow: [
              BoxShadow(
                  color: AppColors.accent.withValues(alpha: 0.25),
                  blurRadius: 8, offset: const Offset(0, 2)),
            ],
          ),
          child: Center(
            child: Text(_initials,
                style: TextStyle(color: AppColors.onAccent, fontSize: 13,
                    fontWeight: FontWeight.bold)),
          ),
        ),
      ),
    );
  }

  // ── Mobile: pill-style bottom navigation (5 most-used items) ─────────────

  Widget _buildBottomNav() {
    return Container(
      decoration: BoxDecoration(
        color: AppColors.surface,
        border: Border(top: BorderSide(color: AppColors.border, width: 0.5)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.15),
            blurRadius: 20,
            offset: const Offset(0, -4),
          ),
        ],
      ),
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: 62,
          child: Row(
            children: _bottomNavIndices.map((navIdx) {
              final item     = _navItems[navIdx];
              final isActive = _selectedIndex == navIdx;
              return Expanded(
                child: Semantics(
                  label: item.label,
                  button: true,
                  child: GestureDetector(
                    onTap: () => setState(() => _selectedIndex = navIdx),
                    behavior: HitTestBehavior.opaque,
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        AnimatedContainer(
                          duration: const Duration(milliseconds: 200),
                          curve: Curves.easeOutCubic,
                          padding: const EdgeInsets.symmetric(
                              horizontal: 16, vertical: 5),
                          decoration: BoxDecoration(
                            color: isActive
                                ? AppColors.accent.withValues(alpha: 0.12)
                                : Colors.transparent,
                            borderRadius: BorderRadius.circular(20),
                          ),
                          child: Icon(item.icon, size: 22,
                              color: isActive
                                  ? AppColors.accent
                                  : AppColors.muted),
                        ),
                        if (isActive) ...[
                          const SizedBox(height: 2),
                          Text(item.shortLabel,
                              style: TextStyle(
                                  fontSize: 10,
                                  color: AppColors.accent,
                                  fontWeight: FontWeight.w700)),
                        ],
                      ],
                    ),
                  ),
                ),
              );
            }).toList(),
          ),
        ),
      ),
    );
  }
}

class _NavItem {
  final IconData icon;
  final String label;
  final String shortLabel;
  const _NavItem({required this.icon, required this.label, required this.shortLabel});
}
