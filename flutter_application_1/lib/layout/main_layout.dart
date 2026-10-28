import 'dart:async';
import 'package:web/web.dart' as web;
import 'package:flutter/material.dart';
import 'package:flutter_application_1/core/constants/app_colors.dart';
import 'package:flutter_application_1/core/services/auth_service.dart';
import 'package:flutter_application_1/core/services/new_customer_service.dart';
import 'package:flutter_application_1/core/services/new_order_service.dart';
import 'package:flutter_application_1/core/services/new_inbox_service.dart';
import 'package:flutter_application_1/features/orders/models/order_model.dart';
import 'package:flutter_application_1/features/dashboard/screens/dashboard_screen.dart';
import 'package:flutter_application_1/features/orders/screens/orders_screen.dart';
import 'package:flutter_application_1/features/qr_tracking/screens/qr_screen.dart';
import 'package:flutter_application_1/features/delivery/screens/delivery_screen.dart';
import 'package:flutter_application_1/features/inventory/screens/inventory_screen.dart';
import 'package:flutter_application_1/features/customers/screens/customers_screen.dart';
import 'package:flutter_application_1/features/analytics/screens/analytics_screen.dart';
import 'package:flutter_application_1/features/expenses/screens/expenses_screen.dart';
import 'package:flutter_application_1/features/admin/screens/admin_manage_staff_screen.dart';
import 'package:flutter_application_1/features/admin/screens/admin_password_resets_screen.dart';
import 'package:flutter_application_1/features/admin/screens/admin_payment_settings_screen.dart';
import 'package:flutter_application_1/features/logbook/screens/logbook_screen.dart';
import 'package:flutter_application_1/features/messaging/screens/staff_conversations_screen.dart';
import 'package:flutter_application_1/features/sms/screens/sms_screen.dart';
import 'package:flutter_application_1/core/services/firestore_service.dart';
import 'package:flutter_application_1/core/widgets/app_logo.dart';

class MainLayout extends StatefulWidget {
  final String role;
  const MainLayout({super.key, this.role = 'admin'});
  @override
  State<MainLayout> createState() => _MainLayoutState();
}

class _MainLayoutState extends State<MainLayout> {
  int _selectedIndex = 0;
  late final List<_NavItem> _navItems;
  late final List<Widget> _screens;
  String _userName = '';

  // Orders screen is always at nav index 1.
  static const _ordersIdx   = 1;
  // Delivery screen index.
  static const _deliveryIdx = 3;
  // Inbox screen index.
  static const _inboxIdx    = 6;

  StreamSubscription<OrderModel>? _newOrderSub;
  StreamSubscription<InboxEvent>? _newInboxSub;
  Timer? _markSeenTimer;

  // ── Toast stack (max 3, newest on top) ────────────────────────────────────
  final _toasts = <_ToastEntry>[];

  void _addToast({
    required String id,
    required bool isMessage,
    required String message,
    VoidCallback? onView,
  }) {
    // Replace existing toast with same id (e.g. rapid messages from same customer)
    final existing = _toasts.indexWhere((t) => t.id == id);
    if (existing >= 0) {
      _toasts[existing].dispose();
      _toasts.removeAt(existing);
    }
    // Cap at 3 — drop oldest
    while (_toasts.length >= 3) {
      _toasts.first.dispose();
      _toasts.removeAt(0);
    }
    final entry = _ToastEntry(id: id, isMessage: isMessage, message: message, onView: onView);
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

  // ── Init helpers ──────────────────────────────────────────────────────────

  void _loadUserName() async {
    final name = await AuthService.getDisplayName();
    if (mounted) setState(() => _userName = name ?? '');
  }

  void _selectScreen(int index) {
    setState(() => _selectedIndex = index);
    _markSeenTimer?.cancel();
    if (index == _ordersIdx || index == _deliveryIdx) {
      _markSeenTimer = Timer(const Duration(seconds: 5), () {
        NewOrderService.instance.markSeen();
      });
    }
  }

  @override
  void initState() {
    super.initState();
    themeNotifier.addListener(_onTheme);
    _loadUserName();
    final uid = AuthService.currentUser?.uid;
    if (uid != null) {
      NewOrderService.instance.init(uid);
      NewCustomerService.instance.init(uid);
      NewInboxService.instance.init(uid);
    }
    FirestoreService.initCredit();
    NewOrderService.instance.unseenCount.addListener(_onCountChanged);
    NewCustomerService.instance.unseenCount.addListener(_onCountChanged);
    NewInboxService.instance.unseenCount.addListener(_onCountChanged);
    _newOrderSub = NewOrderService.instance.onNewOrder.listen(_onNewOrder);
    _newInboxSub = NewInboxService.instance.onNewMessage.listen(_onNewMessage);
    final isAdmin = widget.role == 'admin';
    _navItems = [
      _NavItem(icon: Icons.dashboard_rounded,      label: 'Dashboard'),
      _NavItem(icon: Icons.receipt_long_rounded,   label: 'Orders'),
      _NavItem(icon: Icons.qr_code_rounded,        label: 'QR Tracking'),
      _NavItem(icon: Icons.local_shipping_rounded, label: 'Delivery'),
      _NavItem(icon: Icons.inventory_2_rounded,    label: 'Inventory'),
      _NavItem(icon: Icons.people_rounded,                    label: 'Customers'),
      _NavItem(icon: Icons.chat_bubble_outline_rounded,       label: 'Inbox'),
      _NavItem(icon: Icons.sms_outlined,                       label: 'SMS'),
      if (isAdmin)
        _NavItem(icon: Icons.bar_chart_rounded,    label: 'Analytics'),
      if (isAdmin)
        _NavItem(icon: Icons.payments_rounded,     label: 'Expenses'),
      if (isAdmin)
        _NavItem(icon: Icons.book_outlined,        label: 'Logbook'),
      if (isAdmin)
        _NavItem(icon: Icons.manage_accounts_outlined, label: 'Manage Staff'),
      if (isAdmin)
        _NavItem(icon: Icons.lock_reset_outlined,      label: 'Password Resets'),
      if (isAdmin)
        _NavItem(icon: Icons.payment_outlined,         label: 'Payment Settings'),
    ];
    _screens = [
      DashboardScreen(
        onNavigateToOrders:   () => _selectScreen(_ordersIdx),
        onNavigateToDelivery: () => _selectScreen(_deliveryIdx),
      ),
      const SizedBox.shrink(), // placeholder at index 1; never rendered
      const QrScreen(),
      const DeliveryScreen(),
      InventoryScreen(
        role: widget.role,
        onEditPrices: isAdmin ? () {
          final idx = _navItems.indexWhere((n) => n.label == 'Payment Settings');
          if (idx >= 0) _selectScreen(idx);
        } : null,
      ),
      CustomersScreen(role: widget.role),
      StaffConversationsScreen(role: widget.role),
      SmsScreen(role: widget.role),
      if (isAdmin) const AnalyticsScreen(),
      if (isAdmin) const ExpensesScreen(),
      if (isAdmin) const LogbookScreen(),
      if (isAdmin) const AdminManageStaffScreen(),
      if (isAdmin) const AdminPasswordResetsScreen(),
      if (isAdmin) const AdminPaymentSettingsScreen(),
    ];
  }

  @override
  void dispose() {
    themeNotifier.removeListener(_onTheme);
    NewOrderService.instance.unseenCount.removeListener(_onCountChanged);
    NewCustomerService.instance.unseenCount.removeListener(_onCountChanged);
    NewInboxService.instance.unseenCount.removeListener(_onCountChanged);
    _newOrderSub?.cancel();
    _newInboxSub?.cancel();
    _markSeenTimer?.cancel();
    for (final t in _toasts) { t.dispose(); }
    _toasts.clear();
    super.dispose();
  }

  void _onTheme() => setState(() {});

  void _onCountChanged() {
    if (!mounted) return;
    setState(() {});
    final orders = NewOrderService.instance.unseenCount.value;
    final inbox  = NewInboxService.instance.unseenCount.value;
    final total  = orders + inbox;
    try {
      web.document.title = total > 0
          ? '($total) Edelycalie · AquaLink PH'
          : 'Edelycalie Water Station · AquaLink PH';
    } catch (_) {}
  }

  void _onNewOrder(OrderModel o) {
    if (!mounted) return;
    final qty = o.isReward
        ? o.categoryLabel
        : '${o.quantity} gal ${o.isRefill ? 'Refill' : 'New'}';
    _addToast(
      id: o.id ?? 'order_${DateTime.now().millisecondsSinceEpoch}',
      isMessage: false,
      message: 'New order: ${o.customerName} · $qty · ${o.type}',
      onView: () => _selectScreen(
        o.type == 'Delivery' ? _deliveryIdx : _ordersIdx,
      ),
    );
  }

  void _onNewMessage(InboxEvent e) {
    if (!mounted) return;
    final raw     = e.preview;
    final preview = raw.length > 40 ? '${raw.substring(0, 40)}…' : raw;
    _addToast(
      id: 'msg_${e.customerId}',
      isMessage: true,
      message: 'New message from ${e.customerName}: $preview',
      onView: () {
        StaffConversationsScreen.requestOpen(e.customerId, e.customerName);
        _selectScreen(_inboxIdx);
      },
    );
  }

  Widget get _currentScreen {
    if (_selectedIndex == _ordersIdx) return const OrdersScreen();
    return _screens[_selectedIndex];
  }

  Future<void> _logout() async {
    await AuthService.signOut();
  }

  void _toggleTheme() {
    themeNotifier.value =
        themeNotifier.value == ThemeMode.dark ? ThemeMode.light : ThemeMode.dark;
  }

  void _showProfileDialog(BuildContext context) {
    showDialog(
      context: context,
      builder: (_) => AlertDialog(
        backgroundColor: AppColors.surface,
        shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
            side: BorderSide(color: AppColors.border)),
        title: Text('Profile',
            style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700,
                color: AppColors.text)),
        content: Column(mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start, children: [
          _profileRow(Icons.person_outline, 'Name',
              _userName.isNotEmpty ? _userName : '—'),
          const SizedBox(height: 10),
          _profileRow(Icons.badge_outlined, 'Role',
              widget.role[0].toUpperCase() + widget.role.substring(1)),
        ]),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text('Close',
                style: TextStyle(color: AppColors.accent, fontSize: 12)),
          ),
        ],
      ),
    );
  }

  Widget _profileRow(IconData icon, String label, String value) =>
      Row(children: [
        Icon(icon, size: 14, color: AppColors.muted),
        const SizedBox(width: 8),
        Text('$label: ', style: TextStyle(fontSize: 12, color: AppColors.muted)),
        Expanded(child: Text(value,
            style: TextStyle(fontSize: 12, color: AppColors.text,
                fontWeight: FontWeight.w500),
            overflow: TextOverflow.ellipsis)),
      ]);

  // Indices shown in the bottom nav (Dashboard, Orders, Delivery, Inbox, Customers).
  // Inbox replaces QR Tracking; QR remains accessible via the drawer.
  static const _bottomNavIndices = [0, 1, 3, 6, 5];

  @override
  Widget build(BuildContext context) {
    final isNarrow = MediaQuery.of(context).size.width <= 1024;
    return Scaffold(
      backgroundColor: AppColors.bg,
      bottomNavigationBar: isNarrow ? _buildBottomNav() : null,
      drawer: isNarrow ? _buildDrawer() : null,
      body: SafeArea(
        child: Stack(children: [
          isNarrow ? _buildMobileBody() : _buildDesktopBody(),
          if (_toasts.isNotEmpty) _buildToastLayer(isNarrow),
        ]),
      ),
    );
  }

  Widget _buildDesktopBody() {
    return Row(children: [
      _buildSidebar(),
      Expanded(
        child: Container(
          color: AppColors.bg,
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            _buildTopBar(false),
            Expanded(child: _currentScreen),
          ]),
        ),
      ),
    ]);
  }

  Widget _buildMobileBody() {
    return Container(
      color: AppColors.bg,
      child: Column(children: [
        _buildTopBar(true),
        Expanded(child: _currentScreen),
      ]),
    );
  }

  // ── Toast layer ────────────────────────────────────────────────────────────

  Widget _buildToastLayer(bool isNarrow) {
    return Positioned(
      top: 8,
      right: 8,
      left: isNarrow ? 8 : null,
      width: isNarrow ? null : 360,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.end,
        mainAxisSize: MainAxisSize.min,
        // Reverse so newest (last in list) renders at the visual top.
        children: _toasts.reversed.map((e) => Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: _ToastWidget(
            entry:        e,
            onDismiss:    () => _removeToast(e.id),
            onHoverEnter: () => e.pauseTimer(),
            onHoverExit:  () => e.startTimer(() => _removeToast(e.id)),
          ),
        )).toList(),
      ),
    );
  }

  // ── Top bar ────────────────────────────────────────────────────────────────

  Widget _buildTopBar(bool isMobile) {
    return Container(
      height: 64,
      padding: const EdgeInsets.symmetric(horizontal: 16),
      decoration: BoxDecoration(
        color: isMobile ? AppColors.surface : AppColors.bg,
        border: Border(bottom: BorderSide(color: AppColors.border)),
      ),
      child: Row(children: [
        if (isMobile)
          Builder(builder: (ctx) => IconButton(
            icon: Icon(Icons.menu, color: AppColors.text, size: 20),
            onPressed: () => Scaffold.of(ctx).openDrawer(),
          )),
        if (!isMobile) ...[
          Icon(Icons.water_drop, color: AppColors.accent, size: 18),
          const SizedBox(width: 6),
        ],
        Expanded(
          child: Text(
            _navItems[_selectedIndex].label,
            style: TextStyle(color: AppColors.text, fontSize: 15, fontWeight: FontWeight.bold),
          ),
        ),
        IconButton(
          icon: Icon(
            AppColors.isDark ? Icons.light_mode_outlined : Icons.dark_mode_outlined,
            color: AppColors.muted,
            size: 18,
          ),
          onPressed: _toggleTheme,
          tooltip: AppColors.isDark ? 'Switch to Light Mode' : 'Switch to Dark Mode',
        ),
        const SizedBox(width: 8),
        PopupMenuButton<String>(
          offset: const Offset(0, 36),
          color: AppColors.surface,
          shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(8),
              side: BorderSide(color: AppColors.border)),
          onSelected: (val) {
            if (val == 'logout')  _logout();
            if (val == 'profile') _showProfileDialog(context);
            if (val == 'sound') {
              NewOrderService.instance.setSoundEnabled(
                  !NewOrderService.instance.soundEnabled.value);
              setState(() {});
            }
          },
          itemBuilder: (_) => [
            PopupMenuItem(
              value: 'profile',
              child: Row(children: [
                Icon(Icons.person_outline, size: 15, color: AppColors.text2),
                const SizedBox(width: 8),
                Text('View Profile',
                    style: TextStyle(fontSize: 12, color: AppColors.text)),
              ]),
            ),
            PopupMenuItem(
              value: 'sound',
              child: Row(children: [
                Icon(
                  NewOrderService.instance.soundEnabled.value
                      ? Icons.volume_up_outlined
                      : Icons.volume_off_outlined,
                  size: 15, color: AppColors.text2,
                ),
                const SizedBox(width: 8),
                Text(
                  NewOrderService.instance.soundEnabled.value
                      ? 'Sound Alerts: ON'
                      : 'Sound Alerts: OFF',
                  style: TextStyle(fontSize: 12, color: AppColors.text),
                ),
              ]),
            ),
            PopupMenuItem(
              value: 'logout',
              child: Row(children: [
                Icon(Icons.logout, size: 15, color: AppColors.danger),
                const SizedBox(width: 8),
                Text('Logout',
                    style: TextStyle(fontSize: 12, color: AppColors.danger)),
              ]),
            ),
          ],
          child: Container(
            width: 32, height: 32,
            decoration: BoxDecoration(
              color: AppColors.accent,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Center(
              child: Text(
                _userName.isNotEmpty
                    ? _userName[0].toUpperCase()
                    : widget.role[0].toUpperCase(),
                style: TextStyle(color: AppColors.onAccent,
                    fontSize: 14, fontWeight: FontWeight.bold)),
            ),
          ),
        ),
      ]),
    );
  }

  // ── Sidebar (desktop) ──────────────────────────────────────────────────────

  Widget _buildSidebar() {
    return Container(
      width: 200,
      decoration: BoxDecoration(
        color: AppColors.surface,
        border: Border(right: BorderSide(color: AppColors.border, width: 1)),
      ),
      child: Column(children: [
        Container(
          height: 64,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          alignment: Alignment.centerLeft,
          child: Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
            AppLogo(size: 28, iconSize: 14),
            const SizedBox(width: 8),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('Edelycalie', style: TextStyle(color: AppColors.text,
                    fontSize: 13, fontWeight: FontWeight.bold)),
                RichText(text: TextSpan(
                  style: TextStyle(fontSize: 9, color: AppColors.muted),
                  children: [
                    const TextSpan(text: 'by '),
                    TextSpan(text: 'AquaLink PH',
                        style: TextStyle(color: AppColors.accent,
                            fontWeight: FontWeight.w600)),
                  ],
                )),
              ],
            ),
          ]),
        ),
        const SizedBox(height: 8),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
          child: Align(
            alignment: Alignment.centerLeft,
            child: Text('MAIN', style: TextStyle(fontSize: 9, color: AppColors.muted,
                letterSpacing: 1.5, fontWeight: FontWeight.w600)),
          ),
        ),
        ...List.generate(
          widget.role == 'admin' ? _navItems.length - 2 : _navItems.length,
          (i) => _sidebarItem(i),
        ),
        const Spacer(),
        Container(
          margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(
            color: AppColors.surface2,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: AppColors.border),
          ),
          child: Row(children: [
            CircleAvatar(
              radius: 13,
              backgroundColor: AppColors.accent.withValues(alpha: 0.2),
              child: Text(
                _userName.isNotEmpty ? _userName[0].toUpperCase() : '?',
                style: TextStyle(color: AppColors.accent,
                    fontWeight: FontWeight.bold, fontSize: 12),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(child: Column(
                crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(
                _userName.isNotEmpty ? _userName : '—',
                style: TextStyle(fontSize: 11, color: AppColors.text,
                    fontWeight: FontWeight.w500),
                overflow: TextOverflow.ellipsis,
              ),
              Text(
                widget.role[0].toUpperCase() + widget.role.substring(1),
                style: TextStyle(fontSize: 10, color: AppColors.muted),
              ),
            ])),
          ]),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
          child: Align(
            alignment: Alignment.centerLeft,
            child: Text('SYSTEM', style: TextStyle(fontSize: 9, color: AppColors.muted,
                letterSpacing: 1.5, fontWeight: FontWeight.w600)),
          ),
        ),
        if (widget.role == 'admin') _sidebarItem(_navItems.length - 2),
        if (widget.role == 'admin') _sidebarItem(_navItems.length - 1),
        _logoutItem(),
        const SizedBox(height: 12),
      ]),
    );
  }

  int _badgeCountFor(int index) {
    final orderCount = NewOrderService.instance.unseenCount.value;
    final custCount  = NewCustomerService.instance.unseenCount.value;
    final inboxCount = NewInboxService.instance.unseenCount.value;
    if (index == _ordersIdx || index == _deliveryIdx) return orderCount;
    if (index == 5)          return custCount;
    if (index == _inboxIdx)  return inboxCount;
    return 0;
  }

  Widget _sidebarItem(int index) {
    final item      = _navItems[index];
    final isActive  = _selectedIndex == index;
    final count     = _badgeCountFor(index);
    final hasBadge  = count > 0;
    return GestureDetector(
      onTap: () => _selectScreen(index),
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
        decoration: BoxDecoration(
          color: isActive ? AppColors.accent.withValues(alpha: 0.15) : Colors.transparent,
          borderRadius: BorderRadius.circular(8),
          border: isActive ? Border.all(color: AppColors.accent.withValues(alpha: 0.3))
              : Border.all(color: Colors.transparent),
        ),
        child: Row(children: [
          Icon(item.icon, size: 16, color: isActive ? AppColors.accent : AppColors.muted),
          const SizedBox(width: 10),
          Expanded(
            child: Text(item.label, style: TextStyle(
                fontSize: 12,
                color: isActive ? AppColors.accent : AppColors.muted,
                fontWeight: isActive ? FontWeight.w600 : FontWeight.normal)),
          ),
          if (hasBadge)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
              constraints: const BoxConstraints(minWidth: 18),
              decoration: BoxDecoration(
                color: AppColors.accent,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text('$count',
                  style: const TextStyle(fontSize: 9, color: Colors.white,
                      fontWeight: FontWeight.bold),
                  textAlign: TextAlign.center),
            ),
        ]),
      ),
    );
  }

  Widget _logoutItem() {
    return GestureDetector(
      onTap: _logout,
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
        decoration: BoxDecoration(borderRadius: BorderRadius.circular(8)),
        child: Row(children: [
          Icon(Icons.logout, size: 16, color: AppColors.danger),
          const SizedBox(width: 10),
          Text('Logout', style: TextStyle(fontSize: 12, color: AppColors.danger)),
        ]),
      ),
    );
  }

  // ── Drawer (mobile/tablet) ─────────────────────────────────────────────────

  Widget _drawerItem(int index) {
    final item      = _navItems[index];
    final isActive  = _selectedIndex == index;
    final count     = _badgeCountFor(index);
    final hasBadge  = count > 0;
    return GestureDetector(
      onTap: () {
        _selectScreen(index);
        Navigator.pop(context);
      },
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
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
          Expanded(
            child: Text(item.label, style: TextStyle(
                fontSize: 13,
                color: isActive ? AppColors.accent : AppColors.muted,
                fontWeight: isActive ? FontWeight.w600 : FontWeight.normal)),
          ),
          if (hasBadge)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
              constraints: const BoxConstraints(minWidth: 18),
              decoration: BoxDecoration(
                color: AppColors.accent,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text('$count',
                  style: const TextStyle(fontSize: 9, color: Colors.white,
                      fontWeight: FontWeight.bold),
                  textAlign: TextAlign.center),
            ),
        ]),
      ),
    );
  }

  Widget _buildDrawer() {
    final isAdmin   = widget.role == 'admin';
    final mainCount = isAdmin ? _navItems.length - 2 : _navItems.length;
    return Drawer(
      backgroundColor: AppColors.surface,
      child: SafeArea(
        child: Column(children: [
          Container(
            height: 64,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            alignment: Alignment.centerLeft,
            child: Row(children: [
              AppLogo(size: 28, iconSize: 14),
              const SizedBox(width: 8),
              Column(crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min, children: [
                Text('Edelycalie', style: TextStyle(color: AppColors.text,
                    fontSize: 13, fontWeight: FontWeight.bold)),
                RichText(text: TextSpan(
                  style: TextStyle(fontSize: 9, color: AppColors.muted),
                  children: [
                    const TextSpan(text: 'by '),
                    TextSpan(text: 'AquaLink PH',
                        style: TextStyle(color: AppColors.accent,
                            fontWeight: FontWeight.w600)),
                  ],
                )),
              ]),
            ]),
          ),
          Container(
            margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              color: AppColors.surface2,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: AppColors.border),
            ),
            child: Row(children: [
              CircleAvatar(
                radius: 14,
                backgroundColor: AppColors.accent.withValues(alpha: 0.2),
                child: Text(
                  _userName.isNotEmpty ? _userName[0].toUpperCase() : '?',
                  style: TextStyle(color: AppColors.accent,
                      fontWeight: FontWeight.bold, fontSize: 13),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(_userName.isNotEmpty ? _userName : '—',
                    style: TextStyle(fontSize: 13, color: AppColors.text,
                        fontWeight: FontWeight.w500),
                    overflow: TextOverflow.ellipsis),
                Text(widget.role[0].toUpperCase() + widget.role.substring(1),
                    style: TextStyle(fontSize: 11, color: AppColors.muted)),
              ])),
            ]),
          ),
          const SizedBox(height: 4),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text('MAIN', style: TextStyle(fontSize: 9,
                  color: AppColors.muted, letterSpacing: 1.5,
                  fontWeight: FontWeight.w600)),
            ),
          ),
          Expanded(
            child: ListView(
              padding: EdgeInsets.zero,
              children: [
                ...List.generate(mainCount, (i) => _drawerItem(i)),
                if (isAdmin) ...[
                  Padding(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 16, vertical: 4),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Text('SYSTEM', style: TextStyle(fontSize: 9,
                          color: AppColors.muted, letterSpacing: 1.5,
                          fontWeight: FontWeight.w600)),
                    ),
                  ),
                  _drawerItem(_navItems.length - 2),
                  _drawerItem(_navItems.length - 1),
                ],
              ],
            ),
          ),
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
          GestureDetector(
            onTap: _logout,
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

  // ── Bottom nav (mobile/tablet) ─────────────────────────────────────────────

  Widget _buildBottomNav() {
    return Container(
      decoration: BoxDecoration(
        color: AppColors.surface,
        border: Border(top: BorderSide(color: AppColors.border, width: 0.5)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.08),
            blurRadius: 12, offset: const Offset(0, -2),
          ),
        ],
      ),
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: 62,
          child: Row(
            children: _bottomNavIndices.map((navIdx) {
              if (navIdx >= _navItems.length) return const SizedBox.shrink();
              final item      = _navItems[navIdx];
              final isActive  = _selectedIndex == navIdx;
              final count     = _badgeCountFor(navIdx);
              final hasBadge  = count > 0;
              return Expanded(
                child: Semantics(
                  label: item.label,
                  button: true,
                  child: GestureDetector(
                    onTap: () => _selectScreen(navIdx),
                    behavior: HitTestBehavior.opaque,
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        AnimatedContainer(
                          duration: const Duration(milliseconds: 200),
                          curve: Curves.easeOutCubic,
                          padding: const EdgeInsets.symmetric(
                              horizontal: 12, vertical: 5),
                          decoration: BoxDecoration(
                            color: isActive
                                ? AppColors.accent.withValues(alpha: 0.12)
                                : Colors.transparent,
                            borderRadius: BorderRadius.circular(20),
                          ),
                          child: Stack(
                            clipBehavior: Clip.none,
                            children: [
                              Icon(item.icon, size: 22,
                                  color: isActive
                                      ? AppColors.accent
                                      : AppColors.muted),
                              if (hasBadge)
                                Positioned(
                                  top: -3, right: -5,
                                  child: Container(
                                    width: 8, height: 8,
                                    decoration: BoxDecoration(
                                      color: AppColors.accent,
                                      shape: BoxShape.circle,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                        if (isActive) ...[
                          const SizedBox(height: 2),
                          Text(item.label,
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

// ── Nav item ──────────────────────────────────────────────────────────────────

class _NavItem {
  final IconData icon;
  final String label;
  const _NavItem({required this.icon, required this.label});
}

// ── Toast entry (timer holder) ────────────────────────────────────────────────

class _ToastEntry {
  final String id;
  final bool isMessage;
  final String message;
  final VoidCallback? onView;
  Timer? _timer;

  _ToastEntry({
    required this.id,
    required this.isMessage,
    required this.message,
    this.onView,
  });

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

// ── Toast widget ──────────────────────────────────────────────────────────────

class _ToastWidget extends StatelessWidget {
  final _ToastEntry  entry;
  final VoidCallback onDismiss;
  final VoidCallback onHoverEnter;
  final VoidCallback onHoverExit;

  const _ToastWidget({
    required this.entry,
    required this.onDismiss,
    required this.onHoverEnter,
    required this.onHoverExit,
  });

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      onEnter: (_) => onHoverEnter(),
      onExit:  (_) => onHoverExit(),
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
        child: Row(children: [
          Container(
            width: 34, height: 34,
            decoration: BoxDecoration(
              color: AppColors.accent.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Icon(
              entry.isMessage
                  ? Icons.chat_bubble_rounded
                  : Icons.shopping_bag_rounded,
              color: AppColors.accent, size: 17,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              entry.message,
              style: TextStyle(
                  fontSize: 12,
                  color: AppColors.text,
                  fontWeight: FontWeight.w500),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          const SizedBox(width: 8),
          if (entry.onView != null)
            GestureDetector(
              onTap: () { onDismiss(); entry.onView!(); },
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: AppColors.accent,
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text('View',
                    style: TextStyle(
                        fontSize: 11,
                        color: AppColors.onAccent,
                        fontWeight: FontWeight.w600)),
              ),
            ),
          const SizedBox(width: 6),
          GestureDetector(
            onTap: onDismiss,
            child: Padding(
              padding: const EdgeInsets.all(4),
              child: Icon(Icons.close, size: 14, color: AppColors.muted),
            ),
          ),
        ]),
      ),
    );
  }
}
