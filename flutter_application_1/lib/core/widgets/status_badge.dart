import 'package:flutter/material.dart';
import '../constants/app_text_styles.dart';

enum BadgeType { delivered, transit, pending, cancelled, damaged, ok, low, inUse, available, walkin, newCustomer }

class _BC { final Color bg, bd, fg; const _BC(this.bg, this.bd, this.fg); }

class StatusBadge extends StatelessWidget {
  final String label;
  final BadgeType type;
  const StatusBadge({super.key, required this.label, required this.type});

  @override
  Widget build(BuildContext context) {
    final c = _c(type);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(color: c.bg, border: Border.all(color: c.bd), borderRadius: BorderRadius.circular(4)),
      child: Text(label, style: AppTextStyles.badge.copyWith(color: c.fg)),
    );
  }

  _BC _c(BadgeType t) {
    switch (t) {
      case BadgeType.delivered:   return const _BC(Color(0x1A0EF0A0), Color(0x4D0EF0A0), Color(0xFF0EF0A0));
      case BadgeType.transit:     return const _BC(Color(0x1A1EA7FF), Color(0x4D1EA7FF), Color(0xFF1EA7FF));
      case BadgeType.pending:     return const _BC(Color(0x1AF0A80E), Color(0x4DF0A80E), Color(0xFFF0A80E));
      case BadgeType.cancelled:   return const _BC(Color(0x1AF05050), Color(0x4DF05050), Color(0xFFF05050));
      case BadgeType.damaged:     return const _BC(Color(0x1AF05050), Color(0x4DF05050), Color(0xFFF05050));
      case BadgeType.ok:          return const _BC(Color(0x1A0EF0A0), Color(0x4D0EF0A0), Color(0xFF0EF0A0));
      case BadgeType.low:         return const _BC(Color(0x1AF0A80E), Color(0x4DF0A80E), Color(0xFFF0A80E));
      case BadgeType.inUse:       return const _BC(Color(0x1A1EA7FF), Color(0x4D1EA7FF), Color(0xFF1EA7FF));
      case BadgeType.available:   return const _BC(Color(0x1A0EF0A0), Color(0x4D0EF0A0), Color(0xFF0EF0A0));
      case BadgeType.walkin:      return const _BC(Color(0xFF30363D), Color(0xFF30363D), Color(0xFF8B949E));
      case BadgeType.newCustomer: return const _BC(Color(0x1AF0A80E), Color(0x4DF0A80E), Color(0xFFF0A80E));
    }
  }
}
