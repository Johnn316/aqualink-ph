import 'dart:async';
import 'package:flutter_application_1/core/debug/test_hooks.dart';
import 'package:flutter_application_1/core/customer/customer_portal_state.dart';
import 'package:flutter_application_1/core/routing/url_sync.dart';
import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_application_1/core/services/firestore_service.dart';
import 'package:flutter_application_1/core/services/household_service.dart';
import 'package:flutter_application_1/features/household/models/household_model.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:web/web.dart' as web;
import 'package:flutter_application_1/core/constants/app_colors.dart';
import 'package:flutter_application_1/core/services/auth_service.dart';
import 'package:flutter_application_1/core/services/customer_order_notification_service.dart';
import 'package:flutter_application_1/features/auth/screens/force_password_change_screen.dart';
import 'package:flutter_application_1/features/customer_portal/screens/customer_home_screen.dart';
import 'package:flutter_application_1/features/customer_portal/screens/customer_order_screen.dart';
import 'package:flutter_application_1/features/customer_portal/screens/customer_my_gallons_screen.dart';
import 'package:flutter_application_1/features/customer_portal/screens/customer_history_screen.dart';
import 'package:flutter_application_1/features/customer_portal/screens/customer_track_screen.dart';
import 'package:flutter_application_1/features/customer_portal/screens/customer_rewards_screen.dart';
import 'package:flutter_application_1/features/customer_portal/screens/customer_profile_screen.dart';
import 'package:flutter_application_1/features/customer_portal/screens/customer_onboarding_screen.dart';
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
  StreamSubscription<String>? _popSub;

  // Toast stack (max 3, newest on top) — customer status-change notifications
  final _toasts = <_CustToastEntry>[];
  StreamSubscription<OrderStatusChange>? _statusSub;

  static const int _profileIndex = 7;

  final List<_NavItem> _navItems = [
    _NavItem(icon: Icons.home_rounded, label: 'Home', shortLabel: 'Home'),
    _NavItem(
      icon: Icons.shopping_cart_rounded,
      label: 'Order',
      shortLabel: 'Order',
    ),
    _NavItem(
      icon: Icons.water_drop_rounded,
      label: 'My Gallons',
      shortLabel: 'Gallons',
    ),
    _NavItem(
      icon: Icons.receipt_long_rounded,
      label: 'History',
      shortLabel: 'History',
    ),
    _NavItem(
      icon: Icons.local_shipping_rounded,
      label: 'Track',
      shortLabel: 'Track',
    ),
    _NavItem(
      icon: Icons.card_giftcard_rounded,
      label: 'Rewards',
      shortLabel: 'Rewards',
    ),
    _NavItem(
      icon: Icons.chat_bubble_outline_rounded,
      label: 'Messages',
      shortLabel: 'Messages',
    ),
    _NavItem(
      icon: Icons.manage_accounts_outlined,
      label: 'My Profile',
      shortLabel: 'Profile',
    ),
  ];

  @override
  void initState() {
    super.initState();
    themeNotifier.addListener(_onTheme);
    if (kUseEmulators) TestHooks.screenRequest.addListener(_onTestScreen);
    // Order screen follows the optional credit limit (config/credit).
    FirestoreService.initCredit();
    _loadName();
    HouseholdService.instance.init(
      FirebaseAuth.instance.currentUser?.uid ?? '',
    );
    final uid = FirebaseAuth.instance.currentUser?.uid ?? '';
    _customerStream = FirebaseFirestore.instance
        .collection('customers')
        .doc(uid)
        .snapshots();
    // Start the order-status notification listener.
    if (uid.isNotEmpty) {
      final svc = CustomerOrderNotificationService.instance;
      svc.init(uid);
      svc.unconfirmedCount.addListener(_onUnconfirmedChanged);
      _statusSub = svc.onStatusChange.listen(_onStatusChange);
    }
    // Initialize screens once — closures are stable, no re-creation on rebuild.
    _screens = [
      CustomerHomeScreen(
        onPlaceOrder: () => _navigateTo(1),
        onTrackOrder: () => _navigateTo(4),
        onRewards: () => _navigateTo(5),
        onMessage: () => _navigateTo(6),
        onBalanceDetails: () => _navigateTo(3),
      ),
      CustomerOrderScreen(
        onTrackOrder: () => _navigateTo(4),
        onGoHome: () => _navigateTo(0),
        onMessage: () => _navigateTo(6),
      ),
      const CustomerMyGallonsScreen(),
      CustomerHistoryScreen(onTrackOrder: () => _navigateTo(4)),
      CustomerTrackScreen(onMessage: () => _navigateTo(6)),
      const CustomerRewardsScreen(),
      const CustomerMessagesScreen(),
      const CustomerProfileScreen(),
    ];
    // URL sync: read initial path, normalize, listen to Back/Forward.
    UrlSync.init();
    final initIdx = UrlSync.customerIndexFromPath(UrlSync.currentPath);
    if (initIdx != null) _selectedIndex = initIdx;
    UrlSync.replace(UrlSync.customerPathForIndex(_selectedIndex));
    _popSub = UrlSync.pops.listen((path) {
      if (!mounted) return;
      final i = UrlSync.customerIndexFromPath(path);
      if (i != null) setState(() => _selectedIndex = i);
    });
  }

  void _navigateTo(int index) {
    if (index < 0 || index >= _navItems.length) return;
    setState(() => _selectedIndex = index);
    UrlSync.push(UrlSync.customerPathForIndex(index));
  }

  void _onTestScreen() {
    final id = TestHooks.screenRequest.value?.toLowerCase();
    final i = _navItems.indexWhere(
      (n) => n.label.toLowerCase() == id || n.shortLabel.toLowerCase() == id,
    );
    if (i >= 0 && mounted) _navigateTo(i);
  }

  @override
  void dispose() {
    TestHooks.screenRequest.removeListener(_onTestScreen);
    themeNotifier.removeListener(_onTheme);
    _statusSub?.cancel();
    CustomerOrderNotificationService.instance.unconfirmedCount.removeListener(
      _onUnconfirmedChanged,
    );
    CustomerOrderNotificationService.instance.dispose();
    HouseholdService.instance.stop();
    _popSub?.cancel();
    for (final t in _toasts) {
      t.dispose();
    }
    _toasts.clear();
    super.dispose();
  }

  void _onTheme() => setState(() {});

  void _onUnconfirmedChanged() {
    if (!mounted) return;
    final n = CustomerOrderNotificationService.instance.unconfirmedCount.value;
    try {
      web.document.title = n > 0 ? '($n) AquaLink PH' : 'AquaLink PH';
    } catch (_) {}
    setState(() {});
  }

  void _onStatusChange(OrderStatusChange change) {
    if (!mounted) return;
    _addToast(
      id: change.orderId,
      orderId: change.orderId,
      status: change.newStatus,
    );
  }

  void _addToast({
    required String id,
    required String orderId,
    required String status,
  }) {
    final existing = _toasts.indexWhere((t) => t.id == id);
    if (existing >= 0) {
      _toasts[existing].dispose();
      _toasts.removeAt(existing);
    }
    while (_toasts.length >= 3) {
      _toasts.first.dispose();
      _toasts.removeAt(0);
    }
    final entry = _CustToastEntry(id: id, status: status);
    entry.startTimer(() => _removeToast(id));
    if (mounted) setState(() => _toasts.add(entry));
  }

  void _removeToast(String id) {
    if (!mounted) return;
    final idx = _toasts.indexWhere((t) => t.id == id);
    if (idx < 0) return;
    _toasts[idx].dispose();
    setState(() => _toasts.removeAt(idx));
  }

  Future<void> _loadName() async {
    final name = await AuthService.getDisplayName();
    if (mounted) setState(() => _displayName = name);
  }

  void _toggleTheme() {
    themeNotifier.value = themeNotifier.value == ThemeMode.dark
        ? ThemeMode.light
        : ThemeMode.dark;
  }

  String get _initials {
    if (_displayName == null || _displayName!.isEmpty) return 'C';
    final parts = _displayName!
        .trim()
        .split(' ')
        .where((p) => p.isNotEmpty)
        .toList();
    if (parts.length >= 2) {
      return '${parts.first[0]}${parts.last[0]}'.toUpperCase();
    }
    return parts.first[0].toUpperCase();
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<DocumentSnapshot>(
      stream: _customerStream,
      builder: (context, snap) {
        final data = snap.data?.data() as Map<String, dynamic>?;
        final stage = CustomerAccountGate.resolve(
          profileResolved: snap.hasData || snap.hasError,
          profileExists: snap.data?.exists == true,
          hasError: snap.hasError,
          profile: data,
        );
        return switch (stage) {
          CustomerAccountStage.profileLoading => _buildAccountGate(
            icon: Icons.water_drop_rounded,
            title: 'Loading your account…',
            message: 'We’re getting your profile ready.',
            loading: true,
          ),
          CustomerAccountStage.profileError => _buildAccountGate(
            icon: Icons.cloud_off_outlined,
            title: 'We couldn’t load your account',
            message: 'Check your connection, then try again.',
            actionLabel: 'Retry',
            onAction: () => web.window.location.reload(),
          ),
          CustomerAccountStage.missingProfile => _buildAccountGate(
            icon: Icons.manage_accounts_outlined,
            title: 'Your profile needs attention',
            message:
                'Your sign-in is valid, but the customer profile is missing. Please contact the station or sign out and try the correct account.',
            actionLabel: 'Sign out',
            onAction: AuthService.signOut,
          ),
          CustomerAccountStage.forcePasswordChange =>
            const ForcePasswordChangeScreen(),
          CustomerAccountStage.onboardingRequired =>
            const CustomerOnboardingScreen(),
          CustomerAccountStage.dashboardReady => _buildPortal(context),
        };
      },
    );
  }

  Widget _buildAccountGate({
    required IconData icon,
    required String title,
    required String message,
    bool loading = false,
    String? actionLabel,
    VoidCallback? onAction,
  }) => Scaffold(
    backgroundColor: AppColors.bg,
    body: SafeArea(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (loading)
                  const SizedBox(
                    width: 40,
                    height: 40,
                    child: CircularProgressIndicator(strokeWidth: 3),
                  )
                else
                  Icon(icon, size: 48, color: AppColors.accent),
                const SizedBox(height: 18),
                Text(
                  title,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: AppColors.text,
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  message,
                  textAlign: TextAlign.center,
                  style: TextStyle(color: AppColors.muted, height: 1.45),
                ),
                if (actionLabel != null && onAction != null) ...[
                  const SizedBox(height: 20),
                  ElevatedButton(onPressed: onAction, child: Text(actionLabel)),
                ],
              ],
            ),
          ),
        ),
      ),
    ),
  );

  // Bottom nav items: Home, Order, Track, Rewards, Messages
  static const _bottomNavIndices = [0, 1, 4, 5, 6];
  // Drawer order: Home, Order, Track, History, My Gallons, Rewards, Messages, Profile
  static const _drawerOrder = [0, 1, 4, 3, 2, 5, 6, 7];

  Widget _buildPortal(BuildContext context) {
    final width = MediaQuery.of(context).size.width;
    final isNarrow = width <= 1024;

    return Scaffold(
      backgroundColor: AppColors.bg,
      bottomNavigationBar: isNarrow ? _buildBottomNav() : null,
      drawer: isNarrow ? _buildCustomerDrawer() : null,
      body: SafeArea(
        child: Stack(
          children: [
            Column(
              children: [
                isNarrow
                    ? Builder(builder: (ctx) => _buildMobileTopBar(ctx))
                    : _buildDesktopTopNav(),
                Expanded(child: _screens[_selectedIndex]),
              ],
            ),
            if (_toasts.isNotEmpty) _buildToastLayer(isNarrow),
          ],
        ),
      ),
    );
  }

  Widget _buildToastLayer(bool isNarrow) {
    return Positioned(
      top: 8,
      right: 8,
      left: isNarrow ? 8 : null,
      width: isNarrow ? null : 340,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.end,
        mainAxisSize: MainAxisSize.min,
        children: _toasts.reversed
            .map(
              (e) => Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: _CustToastWidget(
                  entry: e,
                  onDismiss: () => _removeToast(e.id),
                  onHoverEnter: () => e.pauseTimer(),
                  onHoverExit: () => e.startTimer(() => _removeToast(e.id)),
                  onView: () => _navigateTo(4),
                ),
              ),
            )
            .toList(),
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
      child: Row(
        children: [
          // Logo
          Row(
            children: [
              AppLogo(size: 30, iconSize: 15),
              const SizedBox(width: 10),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(
                    'AquaLink PH',
                    style: TextStyle(
                      color: AppColors.text,
                      fontSize: 14,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  Text(
                    'Water Station',
                    style: TextStyle(color: AppColors.muted, fontSize: 10),
                  ),
                ],
              ),
            ],
          ),

          const SizedBox(width: 32),

          // Nav links — first 5 items
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(children: List.generate(7, (i) => _desktopNavLink(i))),
            ),
          ),

          // Right side: theme toggle + avatar
          const SizedBox(width: 12),
          IconButton(
            icon: Icon(
              AppColors.isDark
                  ? Icons.light_mode_outlined
                  : Icons.dark_mode_outlined,
              color: AppColors.muted,
              size: 18,
            ),
            onPressed: _toggleTheme,
            tooltip: AppColors.isDark ? 'Light Mode' : 'Dark Mode',
          ),
          const SizedBox(width: 4),
          _avatarButton(),
        ],
      ),
    );
  }

  Widget _desktopNavLink(int index) {
    final item = _navItems[index];
    final isActive = _selectedIndex == index;
    // "Order" gets a special filled CTA style
    final isOrderBtn = index == 1;

    return GestureDetector(
      onTap: () => _navigateTo(index),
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
              ? Border.all(
                  color: AppColors.accent.withValues(alpha: isActive ? 1 : 0.4),
                )
              : Border.all(color: Colors.transparent),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              item.icon,
              size: 15,
              color: isOrderBtn
                  ? (isActive ? AppColors.onAccent : AppColors.accent)
                  : isActive
                  ? AppColors.accent
                  : AppColors.muted,
            ),
            const SizedBox(width: 6),
            Text(
              item.label,
              style: TextStyle(
                fontSize: 13,
                color: isOrderBtn
                    ? (isActive ? AppColors.onAccent : AppColors.accent)
                    : isActive
                    ? AppColors.accent
                    : AppColors.muted,
                fontWeight: (isActive || isOrderBtn)
                    ? FontWeight.w600
                    : FontWeight.normal,
              ),
            ),
          ],
        ),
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
      child: Row(
        children: [
          // Hamburger
          IconButton(
            icon: Icon(Icons.menu, color: AppColors.text, size: 22),
            onPressed: () => Scaffold.of(ctx).openDrawer(),
            tooltip: 'Menu',
          ),
          // Logo
          AppLogo(size: 26, iconSize: 13),
          const SizedBox(width: 6),
          Text(
            'AquaLink PH',
            style: TextStyle(
              color: AppColors.text,
              fontSize: 14,
              fontWeight: FontWeight.bold,
            ),
          ),

          const Spacer(),

          // Theme toggle
          IconButton(
            icon: Icon(
              AppColors.isDark
                  ? Icons.light_mode_outlined
                  : Icons.dark_mode_outlined,
              color: AppColors.muted,
              size: 18,
            ),
            onPressed: _toggleTheme,
            tooltip: AppColors.isDark ? 'Light Mode' : 'Dark Mode',
          ),
          _avatarButton(),
          const SizedBox(width: 4),
        ],
      ),
    );
  }

  // ── Customer drawer ────────────────────────────────────────────────────────

  Widget _buildCustomerDrawer() {
    return Drawer(
      backgroundColor: AppColors.surface,
      child: SafeArea(
        child: Column(
          children: [
            // Logo header
            Container(
              height: 64,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              alignment: Alignment.centerLeft,
              child: Row(
                children: [
                  AppLogo(size: 28, iconSize: 14),
                  const SizedBox(width: 8),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        'AquaLink PH',
                        style: TextStyle(
                          color: AppColors.text,
                          fontSize: 13,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      Text(
                        'Water Station',
                        style: TextStyle(color: AppColors.muted, fontSize: 10),
                      ),
                    ],
                  ),
                ],
              ),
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
              child: Row(
                children: [
                  Container(
                    width: 28,
                    height: 28,
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        colors: [AppColors.accent, AppColors.accent2],
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                      ),
                      shape: BoxShape.circle,
                    ),
                    child: Center(
                      child: Text(
                        _initials,
                        style: TextStyle(
                          color: AppColors.onAccent,
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _displayName ?? '—',
                          style: TextStyle(
                            fontSize: 13,
                            color: AppColors.text,
                            fontWeight: FontWeight.w500,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                        Text(
                          'Customer',
                          style: TextStyle(
                            fontSize: 11,
                            color: AppColors.muted,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 4),
            // Nav items in spec order
            Expanded(
              child: ListView(
                padding: EdgeInsets.zero,
                children: _drawerOrder.map((idx) {
                  final item = _navItems[idx];
                  final isActive = _selectedIndex == idx;
                  return GestureDetector(
                    onTap: () {
                      _navigateTo(idx);
                      Navigator.pop(context);
                    },
                    child: Container(
                      margin: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 2,
                      ),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 10,
                      ),
                      decoration: BoxDecoration(
                        color: isActive
                            ? AppColors.accent.withValues(alpha: 0.15)
                            : Colors.transparent,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Row(
                        children: [
                          ValueListenableBuilder<List<HouseholdRequestModel>>(
                            valueListenable:
                                HouseholdService.instance.pendingRequests,
                            builder: (_, reqs, _) => Stack(
                              clipBehavior: Clip.none,
                              children: [
                                Icon(
                                  item.icon,
                                  size: 16,
                                  color: isActive
                                      ? AppColors.accent
                                      : AppColors.muted,
                                ),
                                if (idx == _profileIndex && reqs.isNotEmpty)
                                  Positioned(
                                    top: -7,
                                    right: -9,
                                    child: _countBadge(reqs.length),
                                  ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 10),
                          Text(
                            item.label,
                            style: TextStyle(
                              fontSize: 13,
                              color: isActive
                                  ? AppColors.accent
                                  : AppColors.muted,
                              fontWeight: isActive
                                  ? FontWeight.w600
                                  : FontWeight.normal,
                            ),
                          ),
                        ],
                      ),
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
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 10,
                ),
                child: Row(
                  children: [
                    Icon(
                      AppColors.isDark
                          ? Icons.light_mode_outlined
                          : Icons.dark_mode_outlined,
                      size: 16,
                      color: AppColors.muted,
                    ),
                    const SizedBox(width: 10),
                    Text(
                      AppColors.isDark ? 'Light Mode' : 'Dark Mode',
                      style: TextStyle(fontSize: 13, color: AppColors.muted),
                    ),
                  ],
                ),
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
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 10,
                ),
                child: Row(
                  children: [
                    Icon(Icons.logout, size: 16, color: AppColors.danger),
                    const SizedBox(width: 10),
                    Text(
                      'Logout',
                      style: TextStyle(fontSize: 13, color: AppColors.danger),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
          ],
        ),
      ),
    );
  }

  /// Number of pending household join requests (owner only).
  Widget _countBadge(int n) => Container(
    constraints: const BoxConstraints(minWidth: 18, minHeight: 18),
    padding: const EdgeInsets.symmetric(horizontal: 5),
    decoration: BoxDecoration(
      color: AppColors.danger,
      borderRadius: BorderRadius.circular(9),
      border: Border.all(color: AppColors.surface, width: 1.5),
    ),
    alignment: Alignment.center,
    child: Text(
      n > 9 ? '9+' : '$n',
      style: const TextStyle(
        fontSize: 12,
        height: 1.1,
        color: Colors.white,
        fontWeight: FontWeight.w700,
      ),
    ),
  );

  // ── Shared avatar button ───────────────────────────────────────────────────

  Widget _avatarButton() {
    final isProfile = _selectedIndex == _profileIndex;
    return Tooltip(
      message: 'My Profile',
      child: GestureDetector(
        onTap: () => _navigateTo(_profileIndex),
        child: ValueListenableBuilder<List<HouseholdRequestModel>>(
          valueListenable: HouseholdService.instance.pendingRequests,
          builder: (_, reqs, _) => Stack(
            clipBehavior: Clip.none,
            children: [
              AnimatedContainer(
                duration: const Duration(milliseconds: 150),
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: isProfile
                        ? [AppColors.accent, AppColors.accent2]
                        : [
                            AppColors.accent2,
                            AppColors.accent.withValues(alpha: 0.6),
                          ],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                  shape: BoxShape.circle,
                  border: isProfile
                      ? Border.all(
                          color: AppColors.accent.withValues(alpha: 0.5),
                          width: 2,
                        )
                      : null,
                  boxShadow: [
                    BoxShadow(
                      color: AppColors.accent.withValues(alpha: 0.25),
                      blurRadius: 8,
                      offset: const Offset(0, 2),
                    ),
                  ],
                ),
                child: Center(
                  child: Text(
                    _initials,
                    style: TextStyle(
                      color: AppColors.onAccent,
                      fontSize: 13,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ),
              if (reqs.isNotEmpty)
                Positioned(top: -4, right: -6, child: _countBadge(reqs.length)),
            ],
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
              final item = _navItems[navIdx];
              final isActive = _selectedIndex == navIdx;
              return Expanded(
                child: Semantics(
                  label: item.label,
                  button: true,
                  child: GestureDetector(
                    onTap: () => _navigateTo(navIdx),
                    behavior: HitTestBehavior.opaque,
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        AnimatedContainer(
                          duration: const Duration(milliseconds: 200),
                          curve: Curves.easeOutCubic,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 5,
                          ),
                          decoration: BoxDecoration(
                            color: isActive
                                ? AppColors.accent.withValues(alpha: 0.12)
                                : Colors.transparent,
                            borderRadius: BorderRadius.circular(20),
                          ),
                          child: ValueListenableBuilder<int>(
                            valueListenable: CustomerOrderNotificationService
                                .instance
                                .unconfirmedCount,
                            builder: (_, cnt, _) => Stack(
                              clipBehavior: Clip.none,
                              children: [
                                Icon(
                                  item.icon,
                                  size: 22,
                                  color: isActive
                                      ? AppColors.accent
                                      : AppColors.muted,
                                ),
                                if (navIdx == 4 && cnt > 0)
                                  Positioned(
                                    top: -3,
                                    right: -5,
                                    child: Container(
                                      width: 8,
                                      height: 8,
                                      decoration: BoxDecoration(
                                        color: AppColors.danger,
                                        shape: BoxShape.circle,
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                        if (isActive) ...[
                          const SizedBox(height: 2),
                          Text(
                            item.shortLabel,
                            style: TextStyle(
                              fontSize: 10,
                              color: AppColors.accent,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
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
  const _NavItem({
    required this.icon,
    required this.label,
    required this.shortLabel,
  });
}

// ── Customer toast entry (timer holder) ───────────────────────────────────────

class _CustToastEntry {
  final String id;
  final String status;
  Timer? _timer;

  _CustToastEntry({required this.id, required this.status});

  void startTimer(VoidCallback onExpire) {
    _timer?.cancel();
    _timer = Timer(const Duration(seconds: 6), onExpire);
  }

  void pauseTimer() => _timer?.cancel();

  void dispose() {
    _timer?.cancel();
    _timer = null;
  }
}

// ── Customer toast widget ─────────────────────────────────────────────────────

class _CustToastWidget extends StatelessWidget {
  final _CustToastEntry entry;
  final VoidCallback onDismiss;
  final VoidCallback onHoverEnter;
  final VoidCallback onHoverExit;
  final VoidCallback onView;

  const _CustToastWidget({
    required this.entry,
    required this.onDismiss,
    required this.onHoverEnter,
    required this.onHoverExit,
    required this.onView,
  });

  static IconData _iconFor(String status) {
    switch (status) {
      case 'Confirmed':
        return Icons.thumb_up_rounded;
      case 'In Transit':
        return Icons.local_shipping_rounded;
      case 'Delivered':
        return Icons.check_circle_rounded;
      case 'Picked Up':
        return Icons.check_circle_rounded;
      case 'Ready for Pickup':
        return Icons.store_rounded;
      case 'On the Way to Pick Up':
        return Icons.directions_bike_rounded;
      default:
        return Icons.notifications_rounded;
    }
  }

  static Color _colorFor(String status) {
    if (status == 'Delivered' || status == 'Picked Up') {
      return AppColors.accent2;
    }
    return AppColors.accent;
  }

  @override
  Widget build(BuildContext context) {
    final color = _colorFor(entry.status);
    return MouseRegion(
      onEnter: (_) => onHoverEnter(),
      onExit: (_) => onHoverExit(),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: AppColors.border),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.14),
              blurRadius: 14,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: Row(
          children: [
            Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Icon(_iconFor(entry.status), color: color, size: 17),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                'Order ${entry.status}',
                style: TextStyle(
                  fontSize: 12,
                  color: AppColors.text,
                  fontWeight: FontWeight.w500,
                ),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const SizedBox(width: 8),
            GestureDetector(
              onTap: () {
                onDismiss();
                onView();
              },
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 5,
                ),
                decoration: BoxDecoration(
                  color: AppColors.accent,
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  'Track',
                  style: TextStyle(
                    fontSize: 11,
                    color: AppColors.onAccent,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 6),
            GestureDetector(
              onTap: onDismiss,
              child: Icon(Icons.close, size: 14, color: AppColors.muted),
            ),
          ],
        ),
      ),
    );
  }
}
