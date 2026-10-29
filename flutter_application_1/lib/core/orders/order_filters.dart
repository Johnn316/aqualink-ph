import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_application_1/core/orders/order_debt.dart';
import 'package:flutter_application_1/core/widgets/list_toolbar.dart';
import 'package:flutter_application_1/features/customers/models/customer_model.dart';
import 'package:flutter_application_1/features/orders/models/order_model.dart';

const kActiveStatuses = [
  'Pending', 'Confirmed', 'On the Way to Pick Up', 'Gallons Collected',
  'Refilling', 'In Transit', 'Ready for Pickup',
];
const kFinishedStatuses = ['Delivered', 'Picked Up', 'Completed', 'Cancelled'];

/// Filters shared by the Orders and Delivery toolbars. One instance drives
/// both the live "in progress" section (filtered in memory) and the
/// server-paginated history query ([query]).
class OrderFilters {
  String search = '';
  String sort = 'newest';     // newest | oldest | amount
  String status = '';         // a status, or ''
  String payment = '';        // paid | unpaid | partial | pod | ''
  String type = '';           // Delivery | Pick-up | Walk-in | Reward | ''
  DateFilterValue? date;

  bool get isEmpty =>
      search.isEmpty && status.isEmpty && payment.isEmpty && type.isEmpty && date == null;

  void clear() {
    search = ''; status = ''; payment = ''; type = ''; date = null;
  }

  Map<String, String> get values => {'status': status, 'payment': payment, 'type': type};

  void set(String key, String value) {
    switch (key) {
      case 'status':  status = value;
      case 'payment': payment = value;
      case 'type':    type = value;
    }
  }

  static const sortOptions = [
    ToolbarOption('newest', 'Newest'),
    ToolbarOption('oldest', 'Oldest'),
    ToolbarOption('amount', 'Amount'),
  ];

  static List<ToolbarFilter> toolbarFilters({List<String> statuses = const [
      ...kActiveStatuses, ...kFinishedStatuses]}) => [
    ToolbarFilter(key: 'status', label: 'Status', icon: Icons.flag_outlined,
        options: [for (final s in statuses) ToolbarOption(s, s)]),
    const ToolbarFilter(key: 'payment', label: 'Payment', icon: Icons.payments_outlined, options: [
      ToolbarOption('paid', 'Paid'),
      ToolbarOption('unpaid', 'Unpaid / outstanding'),
      ToolbarOption('partial', 'Partially paid'),
      ToolbarOption('pod', 'Pay on delivery'),
    ]),
    const ToolbarFilter(key: 'type', label: 'Type', icon: Icons.local_shipping_outlined, options: [
      ToolbarOption('Delivery', 'Delivery'),
      ToolbarOption('Pick-up', 'Pick-up'),
      ToolbarOption('Walk-in', 'Walk-in'),
      ToolbarOption('Reward', 'Reward'),
    ]),
  ];

  /// Statuses this filter set allows within [scope] (active or finished).
  /// Empty = nothing can match (skip the query).
  List<String> statusesWithin(List<String> scope) {
    var s = scope.toSet();
    if (status.isNotEmpty) s = s.intersection({status});
    if (payment == 'unpaid') s = s.intersection(kDebtStatuses.toSet());
    if (payment == 'partial') s = s.intersection(kDebtStatuses.toSet());
    if (payment == 'pod') s = s.intersection(kActiveStatuses.toSet());
    return [for (final x in scope) if (s.contains(x)) x];
  }

  /// First typed word, lower-case — matched against server `searchKeys`.
  String get searchToken {
    final w = search.toLowerCase().trim().split(RegExp(r'\s+'))
        .firstWhere((w) => w.isNotEmpty, orElse: () => '');
    return w.length > 15 && !w.contains('-') ? w.substring(0, 15) : w;
  }

  /// Amount sort cannot be combined with a date range in one Firestore
  /// query (the range field must be sorted first); the date wins.
  String get effectiveSort => sort == 'amount' && date != null ? 'newest' : sort;

  /// Server query for [statuses] (from [statusesWithin]) with every filter,
  /// sort and the search token. Caller adds limit/cursors (PagedQuery).
  Query<Map<String, dynamic>> query(List<String> statuses, {bool includeSort = true}) {
    Query<Map<String, dynamic>> q = FirebaseFirestore.instance.collection('orders')
        .where('isHistorical', isEqualTo: false);
    q = statuses.length == 1
        ? q.where('status', isEqualTo: statuses.first)
        : q.where('status', whereIn: statuses);
    if (payment == 'paid') q = q.where('paymentStatus', isEqualTo: 'Paid');
    if (payment == 'unpaid' || payment == 'partial' || payment == 'pod') {
      q = q.where('paymentStatus', isEqualTo: 'Unpaid');
    }
    if (payment == 'partial') q = q.where('amountPaid', isGreaterThan: 0);
    if (type == 'Reward') {
      q = q.where('orderCategory', isEqualTo: 'Reward');
    } else if (type.isNotEmpty) {
      q = q.where('type', isEqualTo: type);
    }
    final token = searchToken;
    if (token.isNotEmpty) q = q.where('searchKeys', arrayContains: token);
    if (date != null) {
      q = q.where('createdAt', isGreaterThanOrEqualTo: Timestamp.fromDate(date!.start))
           .where('createdAt', isLessThan: Timestamp.fromDate(date!.end));
    }
    if (!includeSort) return q;
    // Firestore range queries must order by amountPaid first. The selected
    // list sort remains the deterministic secondary order.
    if (payment == 'partial') {
      q = q.orderBy('amountPaid', descending: true);
      return effectiveSort == 'oldest'
          ? q.orderBy('createdAt')
          : q.orderBy('createdAt', descending: true);
    }
    return switch (effectiveSort) {
      'oldest' => q.orderBy('createdAt'),
      'amount' => q.orderBy('amount', descending: true).orderBy('createdAt', descending: true),
      _        => q.orderBy('createdAt', descending: true),
    };
  }

  /// Same filters in memory (live in-progress section).
  bool matches(OrderModel o, {String contact = ''}) {
    if (status.isNotEmpty && o.status != status) return false;
    if (payment == 'paid' && o.paymentStatus != 'Paid') return false;
    if (payment == 'unpaid' && !isDebt(o)) return false;
    if (payment == 'partial' && (!isDebt(o) || o.amountPaid <= 0)) return false;
    if (payment == 'pod' && !isPayOnDelivery(o)) return false;
    if (type == 'Reward' && !o.isReward) return false;
    if (type.isNotEmpty && type != 'Reward' && o.type != type) return false;
    if (date != null) {
      final c = o.createdAt;
      if (c == null || c.isBefore(date!.start) || !c.isBefore(date!.end)) return false;
    }
    final qs = search.trim().toLowerCase();
    if (qs.isNotEmpty) {
      final digits = (contact.isNotEmpty ? contact : o.customerContact).replaceAll(RegExp(r'\D'), '');
      final hay = '${o.customerName} ${o.displayId} ${o.id} '
          '${CustomerModel.codeFromId(o.customerId)} $digits ${o.gallonCodes.join(' ')}'
          .toLowerCase();
      for (final w in qs.split(RegExp(r'\s+'))) {
        if (!hay.contains(w)) return false;
      }
    }
    return true;
  }

  int compare(OrderModel a, OrderModel b) {
    final ta = a.createdAt?.millisecondsSinceEpoch ?? 0;
    final tb = b.createdAt?.millisecondsSinceEpoch ?? 0;
    return switch (effectiveSort) {
      'oldest' => ta.compareTo(tb),
      'amount' => b.amount != a.amount ? b.amount.compareTo(a.amount) : tb.compareTo(ta),
      _        => tb.compareTo(ta),
    };
  }
}
