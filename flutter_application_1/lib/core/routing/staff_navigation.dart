enum StaffNavigationMode { sidebar, bottom }

class StaffNavigation {
  StaffNavigation._();

  static const dailyIds = <String>[
    'dashboard',
    'orders',
    'delivery',
    'qr',
    'customers',
    'inbox',
  ];

  static const businessIds = <String>[
    'inventory',
    'expenses',
    'logbook',
    'analytics',
    'sms',
  ];

  static StaffNavigationMode modeForWidth(double width) =>
      width <= 1024 ? StaffNavigationMode.bottom : StaffNavigationMode.sidebar;

  static List<String> visibleGroup(
    Iterable<String> visibleIds,
    List<String> group,
  ) {
    final visible = visibleIds.toSet();
    return [
      for (final id in group)
        if (visible.contains(id)) id,
    ];
  }

  static List<String> bottomPrimaryIds(Iterable<String> visibleIds) {
    final visible = visibleIds.toSet();
    const preferred = [
      'dashboard',
      'orders',
      'delivery',
      'inbox',
      'customers',
      'qr',
      'inventory',
      'sms',
      'expenses',
      'logbook',
      'analytics',
    ];
    return [
      for (final id in preferred)
        if (visible.contains(id)) id,
    ].take(4).toList();
  }
}
