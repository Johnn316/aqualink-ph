import 'dart:async';
import 'package:web/web.dart' as web;
import 'package:flutter/material.dart';
import 'package:flutter_application_1/core/routing/url_sync.dart';
import 'package:flutter_application_1/core/routing/staff_navigation.dart';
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
import 'package:flutter_application_1/core/debug/test_hooks.dart';
import 'package:flutter_application_1/core/models/staff_role.dart';
import 'package:flutter_application_1/core/services/current_user.dart';
import 'package:flutter_application_1/features/admin/screens/admin_settings_hub_screen.dart';
import 'package:flutter_application_1/core/services/branding_service.dart';
import 'package:flutter_application_1/features/logbook/screens/logbook_screen.dart';
import 'package:flutter_application_1/features/messaging/screens/staff_conversations_screen.dart';
import 'package:flutter_application_1/features/sms/screens/sms_screen.dart';
import 'package:flutter_application_1/core/services/firestore_service.dart';
import 'package:flutter_application_1/core/widgets/app_logo.dart';
import 'package:flutter_application_1/core/widgets/staff_header_theme_button.dart';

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
  late final bool _isAdmin;
  StreamSubscription<String>? _popSub;
  // Set in initState when the launch URL maps to a nav item this role can't see.
  bool _showAccessDenied = false;
  final _scaffoldKey = GlobalKey<ScaffoldState>();
  String _settingsSection = 'store-payments';
  bool _dailyExpanded = true;
  bool _businessExpanded = true;

  // Screens are keyed by id; which ones exist depends on the role and, for
  // staff, the staff role (StaffRole.canSee). -1 = not available.
  int _idx(String id) => _navItems.indexWhere((n) => n.id == id);
  int get _ordersIdx => _idx('orders');
  int get _deliveryIdx => _idx('delivery');
  int get _inboxIdx => _idx('inbox');
  int get _settingsIdx => _idx('settings');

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
    final entry = _ToastEntry(
      id: id,
      isMessage: isMessage,
      message: message,
      onView: onView,
    );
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

  void _selectScreen(int index, {bool fromPop = false}) {
    if (index < 0 || index >= _navItems.length) return;
    setState(() => _selectedIndex = index);
    if (!fromPop) {
      final id = _navItems[index].id;
      UrlSync.push(
        id == 'settings'
            ? UrlSync.staffPathForSettingsSection(
                _settingsSection,
                isAdmin: _isAdmin,
              )
            : UrlSync.staffPathForId(id, isAdmin: _isAdmin),
      );
    }
    _markSeenTimer?.cancel();
    if (index == _ordersIdx || index == _deliveryIdx) {
      _markSeenTimer = Timer(const Duration(seconds: 5), () {
        NewOrderService.instance.markSeen();
      });
    }
  }

  bool _settingsSectionAllowed(String section) =>
      section != 'branding' || CurrentUser.isSuperAdmin;

  void _openSettings([String section = 'store-payments']) {
    if (!_settingsSectionAllowed(section)) {
      setState(() => _showAccessDenied = true);
      return;
    }
    setState(() => _settingsSection = section);
    _selectScreen(_settingsIdx);
  }

  void _changeSettingsSection(String section) {
    if (!_settingsSectionAllowed(section)) return;
    setState(() => _settingsSection = section);
    UrlSync.push(
      UrlSync.staffPathForSettingsSection(section, isAdmin: _isAdmin),
    );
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
    _isAdmin = isAdmin;
    final staffRole = CurrentUser.staffRole;
    bool can(String id) => StaffRole.canSee(widget.role, staffRole, id);
    final all = <(_NavItem, Widget Function())>[
      (
        const _NavItem(
          id: 'dashboard',
          icon: Icons.dashboard_rounded,
          label: 'Dashboard',
        ),
        () => DashboardScreen(
          onNavigateToOrders: () => _selectScreen(_ordersIdx),
          onNavigateToDelivery: () => _selectScreen(_deliveryIdx),
        ),
      ),
      // Orders is rebuilt on every visit (see _currentScreen).
      (
        const _NavItem(
          id: 'orders',
          icon: Icons.receipt_long_rounded,
          label: 'Orders',
        ),
        () => const SizedBox.shrink(),
      ),
      (
        const _NavItem(
          id: 'qr',
          icon: Icons.qr_code_rounded,
          label: 'QR Tracking',
        ),
        () => const QrScreen(),
      ),
      (
        const _NavItem(
          id: 'delivery',
          icon: Icons.local_shipping_rounded,
          label: 'Delivery',
        ),
        () => const DeliveryScreen(),
      ),
      (
        const _NavItem(
          id: 'inventory',
          icon: Icons.inventory_2_rounded,
          label: 'Inventory',
        ),
        () => InventoryScreen(
          role: widget.role,
          onEditPrices: isAdmin ? () => _openSettings() : null,
        ),
      ),
      (
        const _NavItem(
          id: 'customers',
          icon: Icons.people_rounded,
          label: 'Customers',
        ),
        () => CustomersScreen(role: widget.role),
      ),
      (
        const _NavItem(
          id: 'inbox',
          icon: Icons.chat_bubble_outline_rounded,
          label: 'Inbox',
        ),
        () => StaffConversationsScreen(role: widget.role),
      ),
      (
        const _NavItem(id: 'sms', icon: Icons.sms_outlined, label: 'SMS'),
        () => SmsScreen(role: widget.role),
      ),
      (
        const _NavItem(
          id: 'analytics',
          icon: Icons.bar_chart_rounded,
          label: 'Analytics',
        ),
        () => const AnalyticsScreen(),
      ),
      (
        const _NavItem(
          id: 'expenses',
          icon: Icons.payments_rounded,
          label: 'Expenses',
        ),
        () => const ExpensesScreen(),
      ),
      (
        const _NavItem(
          id: 'logbook',
          icon: Icons.book_outlined,
          label: 'Logbook',
        ),
        () => const LogbookScreen(),
      ),
      (
        const _NavItem(
          id: 'settings',
          icon: Icons.settings_outlined,
          label: 'Settings',
        ),
        () => const SizedBox.shrink(),
      ),
    ];
    final visible = all.where((e) => can(e.$1.id)).toList();
    _navItems = [for (final e in visible) e.$1];
    _screens = [for (final e in visible) e.$2()];
    if (kUseEmulators) TestHooks.screenRequest.addListener(_onTestScreen);
    // URL sync: read initial path, normalize, listen to Back/Forward.
    // consumeRedirectPath() recovers the URL saved before login (gap c).
    UrlSync.init();
    final targetPath = UrlSync.consumeRedirectPath() ?? UrlSync.currentPath;
    final initId = UrlSync.staffIdFromPath(targetPath, isAdmin: _isAdmin);
    final initialSection = UrlSync.settingsSectionFromPath(
      targetPath,
      isAdmin: _isAdmin,
    );
    if (initialSection != null && _settingsSectionAllowed(initialSection)) {
      _settingsSection = initialSection;
    } else if (initialSection == 'branding') {
      _showAccessDenied = true;
    }
    if (initId != null) {
      final i = _idx(initId);
      if (i >= 0) {
        _selectedIndex = i;
      } else {
        // URL was a valid portal path but this role can't see it (gap d).
        _showAccessDenied = true;
      }
    }
    final selectedId = _navItems[_selectedIndex].id;
    UrlSync.replace(
      selectedId == 'settings'
          ? UrlSync.staffPathForSettingsSection(
              _settingsSection,
              isAdmin: _isAdmin,
            )
          : UrlSync.staffPathForId(selectedId, isAdmin: _isAdmin),
    );
    _popSub = UrlSync.pops.listen((path) {
      if (!mounted) return;
      final id = UrlSync.staffIdFromPath(path, isAdmin: _isAdmin);
      if (id == null) return;
      final i = _idx(id);
      if (i >= 0) {
        final section = UrlSync.settingsSectionFromPath(
          path,
          isAdmin: _isAdmin,
        );
        if (section != null && !_settingsSectionAllowed(section)) {
          UrlSync.replace(
            UrlSync.staffPathForSettingsSection(
              _settingsSection,
              isAdmin: _isAdmin,
            ),
          );
          setState(() => _showAccessDenied = true);
          return;
        }
        if (section != null) _settingsSection = section;
        _selectScreen(i, fromPop: true);
      } else {
        // Navigated (via Back/Forward) to a restricted page; stay put and normalize.
        UrlSync.replace(
          UrlSync.staffPathForId(
            _navItems[_selectedIndex].id,
            isAdmin: _isAdmin,
          ),
        );
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('You don\'t have access to that page.'),
              duration: Duration(seconds: 3),
            ),
          );
        }
      }
    });
  }

  void _onTestScreen() {
    final id = TestHooks.screenRequest.value;
    if (id != null && mounted) _selectScreen(_idx(id));
  }

  List<int> _indicesFor(List<String> ids) => [
    for (final id in ids)
      if (_idx(id) >= 0) _idx(id),
  ];

  List<int> get _dailyIndices => _indicesFor(StaffNavigation.dailyIds);
  List<int> get _businessIndices => _indicesFor(StaffNavigation.businessIds);

  @override
  void dispose() {
    TestHooks.screenRequest.removeListener(_onTestScreen);
    themeNotifier.removeListener(_onTheme);
    NewOrderService.instance.unseenCount.removeListener(_onCountChanged);
    NewCustomerService.instance.unseenCount.removeListener(_onCountChanged);
    NewInboxService.instance.unseenCount.removeListener(_onCountChanged);
    _newOrderSub?.cancel();
    _newInboxSub?.cancel();
    NewOrderService.instance.dispose();
    NewCustomerService.instance.dispose();
    NewInboxService.instance.dispose();
    _markSeenTimer?.cancel();
    _popSub?.cancel();
    for (final t in _toasts) {
      t.dispose();
    }
    _toasts.clear();
    super.dispose();
  }

  void _onTheme() => setState(() {});

  void _onCountChanged() {
    if (!mounted) return;
    setState(() {});
    final orders = NewOrderService.instance.unseenCount.value;
    final inbox = NewInboxService.instance.unseenCount.value;
    final total = orders + inbox;
    try {
      web.document.title = total > 0
          ? '($total) ${BrandingService.stationName} · AquaLink PH'
          : '${BrandingService.stationName} · AquaLink PH';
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
      onView: () =>
          _selectScreen(o.type == 'Delivery' ? _deliveryIdx : _ordersIdx),
    );
  }

  void _onNewMessage(InboxEvent e) {
    if (!mounted) return;
    final raw = e.preview;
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
    if (_navItems.isEmpty) {
      return const Center(child: Text('No screens are enabled for your role.'));
    }
    if (_selectedIndex == _ordersIdx) return const OrdersScreen();
    if (_selectedIndex == _settingsIdx) {
      return AdminSettingsHubScreen(
        section: _settingsSection,
        isSuperAdmin: CurrentUser.isSuperAdmin,
        onSectionChanged: _changeSettingsSection,
      );
    }
    return _screens[_selectedIndex];
  }

  Future<void> _logout() async {
    await AuthService.signOut();
  }

  void _toggleTheme() {
    themeNotifier.value = themeNotifier.value == ThemeMode.dark
        ? ThemeMode.light
        : ThemeMode.dark;
  }

  void _showProfileDialog(BuildContext context) {
    showDialog(
      context: context,
      builder: (_) => AlertDialog(
        backgroundColor: AppColors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: BorderSide(color: AppColors.border),
        ),
        title: Text(
          'Profile',
          style: TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w700,
            color: AppColors.text,
          ),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _profileRow(
              Icons.person_outline,
              'Name',
              _userName.isNotEmpty ? _userName : '—',
            ),
            const SizedBox(height: 10),
            _profileRow(
              Icons.badge_outlined,
              'Role',
              widget.role[0].toUpperCase() + widget.role.substring(1),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(
              'Close',
              style: TextStyle(color: AppColors.accent, fontSize: 12),
            ),
          ),
        ],
      ),
    );
  }

  Widget _profileRow(IconData icon, String label, String value) => Row(
    children: [
      Icon(icon, size: 14, color: AppColors.muted),
      const SizedBox(width: 8),
      Text('$label: ', style: TextStyle(fontSize: 12, color: AppColors.muted)),
      Expanded(
        child: Text(
          value,
          style: TextStyle(
            fontSize: 12,
            color: AppColors.text,
            fontWeight: FontWeight.w500,
          ),
          overflow: TextOverflow.ellipsis,
        ),
      ),
    ],
  );

  List<int> get _bottomNavIndices {
    final ids = StaffNavigation.bottomPrimaryIds(
      _navItems.map((item) => item.id),
    );
    return [for (final id in ids) _idx(id)];
  }

  @override
  Widget build(BuildContext context) {
    if (_showAccessDenied) {
      _showAccessDenied = false;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('You don\'t have access to that page.'),
              duration: Duration(seconds: 3),
            ),
          );
        }
      });
    }
    final isNarrow =
        StaffNavigation.modeForWidth(MediaQuery.sizeOf(context).width) ==
        StaffNavigationMode.bottom;
    return Scaffold(
      key: _scaffoldKey,
      backgroundColor: AppColors.bg,
      bottomNavigationBar: isNarrow ? _buildBottomNav() : null,
      drawer: isNarrow ? _buildDrawer() : null,
      body: SafeArea(
        child: Stack(
          children: [
            isNarrow ? _buildMobileBody() : _buildDesktopBody(),
            if (_toasts.isNotEmpty) _buildToastLayer(isNarrow),
          ],
        ),
      ),
    );
  }

  Widget _buildDesktopBody() {
    return Row(
      children: [
        _buildSidebar(),
        Expanded(
          child: Container(
            color: AppColors.bg,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _buildTopBar(false),
                Expanded(child: _currentScreen),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildMobileBody() {
    return Container(
      color: AppColors.bg,
      child: Column(
        children: [
          _buildTopBar(true),
          Expanded(child: _currentScreen),
        ],
      ),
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
        children: _toasts.reversed
            .map(
              (e) => Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: _ToastWidget(
                  entry: e,
                  onDismiss: () => _removeToast(e.id),
                  onHoverEnter: () => e.pauseTimer(),
                  onHoverExit: () => e.startTimer(() => _removeToast(e.id)),
                ),
              ),
            )
            .toList(),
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
      child: Row(
        children: [
          if (isMobile)
            Builder(
              builder: (ctx) => IconButton(
                icon: Icon(Icons.menu, color: AppColors.text, size: 20),
                onPressed: () => Scaffold.of(ctx).openDrawer(),
              ),
            ),
          if (!isMobile) ...[
            Icon(Icons.water_drop, color: AppColors.accent, size: 18),
            const SizedBox(width: 6),
          ],
          Expanded(
            child: Text(
              _navItems.isEmpty ? 'AquaLink' : _navItems[_selectedIndex].label,
              style: TextStyle(
                color: AppColors.text,
                fontSize: 15,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
          StaffHeaderThemeButton(
            mode: themeNotifier.value,
            onPressed: _toggleTheme,
            color: AppColors.muted,
          ),
          const SizedBox(width: 4),
          PopupMenuButton<String>(
            offset: const Offset(0, 36),
            color: AppColors.surface,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(8),
              side: BorderSide(color: AppColors.border),
            ),
            onSelected: (val) {
              if (val == 'profile') _showProfileDialog(context);
              if (val == 'sound') {
                NewOrderService.instance.setSoundEnabled(
                  !NewOrderService.instance.soundEnabled.value,
                );
                setState(() {});
              }
            },
            itemBuilder: (_) => [
              PopupMenuItem(
                value: 'profile',
                child: Row(
                  children: [
                    Icon(
                      Icons.person_outline,
                      size: 15,
                      color: AppColors.text2,
                    ),
                    const SizedBox(width: 8),
                    Text(
                      'View Profile',
                      style: TextStyle(fontSize: 12, color: AppColors.text),
                    ),
                  ],
                ),
              ),
              PopupMenuItem(
                value: 'sound',
                child: Row(
                  children: [
                    Icon(
                      NewOrderService.instance.soundEnabled.value
                          ? Icons.volume_up_outlined
                          : Icons.volume_off_outlined,
                      size: 15,
                      color: AppColors.text2,
                    ),
                    const SizedBox(width: 8),
                    Text(
                      NewOrderService.instance.soundEnabled.value
                          ? 'Sound Alerts: ON'
                          : 'Sound Alerts: OFF',
                      style: TextStyle(fontSize: 12, color: AppColors.text),
                    ),
                  ],
                ),
              ),
            ],
            child: Container(
              width: 32,
              height: 32,
              decoration: BoxDecoration(
                color: AppColors.accent,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Center(
                child: Text(
                  _userName.isNotEmpty
                      ? _userName[0].toUpperCase()
                      : widget.role[0].toUpperCase(),
                  style: TextStyle(
                    color: AppColors.onAccent,
                    fontSize: 14,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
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
      // Scrolls when the window is shorter than the nav (laptop heights,
      // browser zoom); otherwise the Spacer keeps the profile at the bottom.
      child: LayoutBuilder(
        builder: (context, c) => SingleChildScrollView(
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: c.maxHeight),
            child: IntrinsicHeight(
              child: Column(
                children: [
                  Container(
                    height: 64,
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    alignment: Alignment.centerLeft,
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        AppLogo(size: 28, iconSize: 14),
                        const SizedBox(width: 8),
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            ListenableBuilder(
                              listenable: BrandingService.notifier,
                              builder: (_, x) => Text(
                                BrandingService.stationName,
                                style: TextStyle(
                                  color: AppColors.text,
                                  fontSize: 13,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                            RichText(
                              text: TextSpan(
                                style: TextStyle(
                                  fontSize: 9,
                                  color: AppColors.muted,
                                ),
                                children: [
                                  const TextSpan(text: 'by '),
                                  TextSpan(
                                    text: 'AquaLink PH',
                                    style: TextStyle(
                                      color: AppColors.accent,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 8),
                  if (_dailyIndices.isNotEmpty)
                    _sidebarGroup(
                      'DAILY',
                      _dailyIndices,
                      expanded: _dailyExpanded,
                      onToggle: () =>
                          setState(() => _dailyExpanded = !_dailyExpanded),
                    ),
                  if (_businessIndices.isNotEmpty)
                    _sidebarGroup(
                      'BUSINESS',
                      _businessIndices,
                      expanded: _businessExpanded,
                      onToggle: () => setState(
                        () => _businessExpanded = !_businessExpanded,
                      ),
                    ),
                  if (_settingsIdx >= 0) ...[
                    const SizedBox(height: 4),
                    _sidebarItem(_settingsIdx),
                  ],
                  const Spacer(),
                  _profileMenuCard(),
                  const SizedBox(height: 12),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _sidebarGroup(
    String label,
    List<int> indices, {
    required bool expanded,
    required VoidCallback onToggle,
  }) {
    return Column(
      children: [
        InkWell(
          onTap: onToggle,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 7, 10, 5),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    label,
                    style: TextStyle(
                      fontSize: 9,
                      color: AppColors.muted,
                      letterSpacing: 1.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                Icon(
                  expanded ? Icons.expand_less : Icons.expand_more,
                  size: 15,
                  color: AppColors.muted,
                ),
              ],
            ),
          ),
        ),
        if (expanded)
          for (final index in indices) _sidebarItem(index),
      ],
    );
  }

  void _handleProfileAction(String value) {
    if (value == 'profile') _showProfileDialog(context);
    if (value == 'theme') _toggleTheme();
    if (value == 'logout') _logout();
    if (value == 'sound') {
      NewOrderService.instance.setSoundEnabled(
        !NewOrderService.instance.soundEnabled.value,
      );
      setState(() {});
    }
  }

  List<PopupMenuEntry<String>> _profileMenuItems() => [
    _profileMenuItem('profile', Icons.person_outline, 'View Profile'),
    _profileMenuItem(
      'theme',
      AppColors.isDark ? Icons.light_mode_outlined : Icons.dark_mode_outlined,
      AppColors.isDark ? 'Light Mode' : 'Dark Mode',
    ),
    _profileMenuItem(
      'sound',
      NewOrderService.instance.soundEnabled.value
          ? Icons.volume_up_outlined
          : Icons.volume_off_outlined,
      NewOrderService.instance.soundEnabled.value
          ? 'Sound Alerts: ON'
          : 'Sound Alerts: OFF',
    ),
    _profileMenuItem('logout', Icons.logout, 'Logout'),
  ];

  PopupMenuItem<String> _profileMenuItem(
    String value,
    IconData icon,
    String label,
  ) => PopupMenuItem(
    value: value,
    child: Row(
      children: [
        Icon(icon, size: 16, color: AppColors.text2),
        const SizedBox(width: 9),
        Text(label, style: TextStyle(fontSize: 12, color: AppColors.text)),
      ],
    ),
  );

  Widget _profileMenuCard() {
    return PopupMenuButton<String>(
      onSelected: _handleProfileAction,
      itemBuilder: (_) => _profileMenuItems(),
      color: AppColors.surface,
      offset: const Offset(0, -180),
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
        decoration: BoxDecoration(
          color: AppColors.surface2,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: AppColors.border),
        ),
        child: Row(
          children: [
            CircleAvatar(
              radius: 13,
              backgroundColor: AppColors.accent.withValues(alpha: 0.2),
              child: Text(
                _userName.isNotEmpty ? _userName[0].toUpperCase() : '?',
                style: TextStyle(
                  color: AppColors.accent,
                  fontWeight: FontWeight.bold,
                  fontSize: 12,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _userName.isNotEmpty ? _userName : '—',
                    style: TextStyle(
                      fontSize: 11,
                      color: AppColors.text,
                      fontWeight: FontWeight.w600,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                  Text(
                    widget.role[0].toUpperCase() + widget.role.substring(1),
                    style: TextStyle(fontSize: 10, color: AppColors.muted),
                  ),
                ],
              ),
            ),
            Icon(Icons.more_vert, size: 16, color: AppColors.muted),
          ],
        ),
      ),
    );
  }

  int _badgeCountFor(int index) {
    final orderCount = NewOrderService.instance.unseenCount.value;
    final custCount = NewCustomerService.instance.unseenCount.value;
    final inboxCount = NewInboxService.instance.unseenCount.value;
    if (index == _ordersIdx || index == _deliveryIdx) return orderCount;
    if (index == _idx('customers')) return custCount;
    if (index == _inboxIdx) return inboxCount;
    return 0;
  }

  Widget _sidebarItem(int index) {
    final item = _navItems[index];
    final isActive = _selectedIndex == index;
    final count = _badgeCountFor(index);
    final hasBadge = count > 0;
    return GestureDetector(
      onTap: () => _selectScreen(index),
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
        decoration: BoxDecoration(
          color: isActive
              ? AppColors.accent.withValues(alpha: 0.15)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(8),
          border: isActive
              ? Border.all(color: AppColors.accent.withValues(alpha: 0.3))
              : Border.all(color: Colors.transparent),
        ),
        child: Row(
          children: [
            Icon(
              item.icon,
              size: 16,
              color: isActive ? AppColors.accent : AppColors.muted,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                item.label,
                style: TextStyle(
                  fontSize: 12,
                  color: isActive ? AppColors.accent : AppColors.muted,
                  fontWeight: isActive ? FontWeight.w600 : FontWeight.normal,
                ),
              ),
            ),
            if (hasBadge)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                constraints: const BoxConstraints(minWidth: 18),
                decoration: BoxDecoration(
                  color: AppColors.accent,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  '$count',
                  style: const TextStyle(
                    fontSize: 9,
                    color: Colors.white,
                    fontWeight: FontWeight.bold,
                  ),
                  textAlign: TextAlign.center,
                ),
              ),
          ],
        ),
      ),
    );
  }

  // ── Drawer (mobile/tablet) ─────────────────────────────────────────────────

  Widget _drawerItem(int index) {
    final item = _navItems[index];
    final isActive = _selectedIndex == index;
    final count = _badgeCountFor(index);
    final hasBadge = count > 0;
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
        child: Row(
          children: [
            Icon(
              item.icon,
              size: 16,
              color: isActive ? AppColors.accent : AppColors.muted,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                item.label,
                style: TextStyle(
                  fontSize: 13,
                  color: isActive ? AppColors.accent : AppColors.muted,
                  fontWeight: isActive ? FontWeight.w600 : FontWeight.normal,
                ),
              ),
            ),
            if (hasBadge)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                constraints: const BoxConstraints(minWidth: 18),
                decoration: BoxDecoration(
                  color: AppColors.accent,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  '$count',
                  style: const TextStyle(
                    fontSize: 9,
                    color: Colors.white,
                    fontWeight: FontWeight.bold,
                  ),
                  textAlign: TextAlign.center,
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildDrawer() {
    return Drawer(
      backgroundColor: AppColors.surface,
      child: SafeArea(
        child: Column(
          children: [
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
                      ListenableBuilder(
                        listenable: BrandingService.notifier,
                        builder: (_, x) => Text(
                          BrandingService.stationName,
                          style: TextStyle(
                            color: AppColors.text,
                            fontSize: 13,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                      RichText(
                        text: TextSpan(
                          style: TextStyle(fontSize: 9, color: AppColors.muted),
                          children: [
                            const TextSpan(text: 'by '),
                            TextSpan(
                              text: 'AquaLink PH',
                              style: TextStyle(
                                color: AppColors.accent,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            Expanded(
              child: ListView(
                padding: EdgeInsets.zero,
                children: [
                  if (_dailyIndices.isNotEmpty) ...[
                    _drawerHeader('DAILY'),
                    for (final i in _dailyIndices) _drawerItem(i),
                  ],
                  if (_businessIndices.isNotEmpty) ...[
                    _drawerHeader('BUSINESS'),
                    for (final i in _businessIndices) _drawerItem(i),
                  ],
                  if (_settingsIdx >= 0) _drawerItem(_settingsIdx),
                ],
              ),
            ),
            _profileMenuCard(),
            const SizedBox(height: 12),
          ],
        ),
      ),
    );
  }

  Widget _drawerHeader(String label) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
    child: Text(
      label,
      style: TextStyle(
        fontSize: 9,
        color: AppColors.muted,
        letterSpacing: 1.5,
        fontWeight: FontWeight.w700,
      ),
    ),
  );

  // ── Bottom nav (mobile/tablet) ─────────────────────────────────────────────

  Widget _buildBottomNav() {
    return Container(
      decoration: BoxDecoration(
        color: AppColors.surface,
        border: Border(top: BorderSide(color: AppColors.border, width: 0.5)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.08),
            blurRadius: 12,
            offset: const Offset(0, -2),
          ),
        ],
      ),
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: 62,
          child: Row(
            children: [
              ..._bottomNavIndices.map((navIdx) {
                if (navIdx >= _navItems.length) return const SizedBox.shrink();
                final item = _navItems[navIdx];
                final isActive = _selectedIndex == navIdx;
                final count = _badgeCountFor(navIdx);
                final hasBadge = count > 0;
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
                              horizontal: 12,
                              vertical: 5,
                            ),
                            decoration: BoxDecoration(
                              color: isActive
                                  ? AppColors.accent.withValues(alpha: 0.12)
                                  : Colors.transparent,
                              borderRadius: BorderRadius.circular(20),
                            ),
                            child: Stack(
                              clipBehavior: Clip.none,
                              children: [
                                Icon(
                                  item.icon,
                                  size: 22,
                                  color: isActive
                                      ? AppColors.accent
                                      : AppColors.muted,
                                ),
                                if (hasBadge)
                                  Positioned(
                                    top: -3,
                                    right: -5,
                                    child: Container(
                                      width: 8,
                                      height: 8,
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
                            Text(
                              item.label,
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
              }),
              _buildMoreNavItem(),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildMoreNavItem() {
    final primary = _bottomNavIndices.toSet();
    final isActive = !primary.contains(_selectedIndex);
    final hiddenBadgeCount = [
      for (var i = 0; i < _navItems.length; i++)
        if (!primary.contains(i)) _badgeCountFor(i),
    ].fold<int>(0, (sum, count) => sum + count);
    return Expanded(
      child: Semantics(
        label: 'More',
        button: true,
        child: GestureDetector(
          onTap: () => _scaffoldKey.currentState?.openDrawer(),
          behavior: HitTestBehavior.opaque,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              AnimatedContainer(
                duration: const Duration(milliseconds: 200),
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 5,
                ),
                decoration: BoxDecoration(
                  color: isActive
                      ? AppColors.accent.withValues(alpha: 0.12)
                      : Colors.transparent,
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    Icon(
                      Icons.more_horiz,
                      size: 22,
                      color: isActive ? AppColors.accent : AppColors.muted,
                    ),
                    if (hiddenBadgeCount > 0)
                      Positioned(
                        top: -3,
                        right: -5,
                        child: Container(
                          width: 8,
                          height: 8,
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
                Text(
                  'More',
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
  }
}

// ── Nav item ──────────────────────────────────────────────────────────────────

class _NavItem {
  final String id;
  final IconData icon;
  final String label;
  const _NavItem({required this.id, required this.icon, required this.label});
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
  final _ToastEntry entry;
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
                color: AppColors.accent.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Icon(
                entry.isMessage
                    ? Icons.chat_bubble_rounded
                    : Icons.shopping_bag_rounded,
                color: AppColors.accent,
                size: 17,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                entry.message,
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
            if (entry.onView != null)
              GestureDetector(
                onTap: () {
                  onDismiss();
                  entry.onView!();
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
                    'View',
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
              child: Padding(
                padding: const EdgeInsets.all(4),
                child: Icon(Icons.close, size: 14, color: AppColors.muted),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
