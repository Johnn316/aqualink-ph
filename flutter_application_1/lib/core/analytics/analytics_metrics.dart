import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_application_1/core/services/ledger_calc.dart';
import 'package:flutter_application_1/features/orders/models/order_model.dart';

class CustomerSales {
  const CustomerSales(this.id, this.name, this.orders, this.sales);

  final String id;
  final String name;
  final int orders;
  final double sales;
}

class AnalyticsMetrics {
  const AnalyticsMetrics({
    required this.averageOrderValue,
    required this.repeatRate,
    required this.cancellationRate,
    required this.topCancellationReasons,
    required this.averageDeliveryMinutes,
    required this.gallonsPerCustomer,
    required this.collectionRate,
    required this.outstanding,
    required this.outstandingChange,
    required this.rewardsRedeemed,
    required this.topCustomers,
  });

  final double averageOrderValue;
  final double repeatRate;
  final double cancellationRate;
  final Map<String, int> topCancellationReasons;
  final double averageDeliveryMinutes;
  final double gallonsPerCustomer;
  final double collectionRate;
  final double outstanding;
  final double outstandingChange;
  final int rewardsRedeemed;
  final List<CustomerSales> topCustomers;

  static AnalyticsMetrics calculate({
    required Iterable<OrderModel> periodOrders,
    required LedgerTotals totals,
    required LedgerTotals previousTotals,
  }) {
    final orders = periodOrders.toList();
    final sales = orders.where(LedgerCalc.isSale).toList();
    final cancelled = orders.where((o) => o.status == 'Cancelled').toList();
    final considered = sales.length + cancelled.length;

    final byCustomer = <String, List<OrderModel>>{};
    for (final order in sales) {
      final id = order.customerId.trim();
      if (id.isEmpty) continue;
      byCustomer.putIfAbsent(id, () => []).add(order);
    }
    final repeatCustomers = byCustomer.values
        .where((customerOrders) => customerOrders.length > 1)
        .length;

    final reasons = <String, int>{};
    for (final order in cancelled) {
      final reason = order.cancelReason?.trim();
      final label = reason == null || reason.isEmpty ? 'Not specified' : reason;
      reasons[label] = (reasons[label] ?? 0) + 1;
    }
    final sortedReasons = reasons.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));

    var deliveryMinutes = 0.0;
    var deliveredCount = 0;
    for (final order in sales.where((o) => o.type == 'Delivery')) {
      final completed = _completionTime(order);
      if (completed == null || order.createdAt == null) continue;
      final minutes = completed.difference(order.createdAt!).inMinutes;
      if (minutes < 0) continue;
      deliveryMinutes += minutes;
      deliveredCount++;
    }

    final topCustomers = byCustomer.entries.map((entry) {
      final customerOrders = entry.value;
      return CustomerSales(
        entry.key,
        customerOrders.first.customerName.trim().isEmpty
            ? 'Unnamed customer'
            : customerOrders.first.customerName,
        customerOrders.length,
        customerOrders.fold(0.0, (total, order) => total + order.amount),
      );
    }).toList()..sort((a, b) => b.sales.compareTo(a.sales));

    return AnalyticsMetrics(
      averageOrderValue: totals.orderCount == 0
          ? 0
          : totals.sales / totals.orderCount,
      repeatRate: byCustomer.isEmpty
          ? 0
          : repeatCustomers / byCustomer.length * 100,
      cancellationRate: considered == 0
          ? 0
          : cancelled.length / considered * 100,
      topCancellationReasons: Map.fromEntries(sortedReasons.take(3)),
      averageDeliveryMinutes: deliveredCount == 0
          ? 0
          : deliveryMinutes / deliveredCount,
      gallonsPerCustomer: byCustomer.isEmpty
          ? 0
          : totals.gallonsSold / byCustomer.length,
      collectionRate: totals.sales <= 0
          ? 0
          : (totals.collected / totals.sales * 100).clamp(0, 100),
      outstanding: totals.unpaid,
      outstandingChange: totals.unpaid - previousTotals.unpaid,
      rewardsRedeemed: totals.rewardsRedeemed,
      topCustomers: topCustomers.take(10).toList(),
    );
  }

  static DateTime? _completionTime(OrderModel order) {
    final value =
        order.statusHistory['Delivered'] ??
        order.statusHistory['Picked Up'] ??
        order.statusHistory['Completed'];
    if (value is Timestamp) return value.toDate();
    if (value is DateTime) return value;
    return order.customerConfirmedAt;
  }
}

class AnalyticsInsights {
  const AnalyticsInsights._();

  static List<String> generate(AnalyticsMetrics metrics) {
    final result = <String>[];
    if (metrics.averageOrderValue > 0) {
      result.add(
        'Average order value is ₱${metrics.averageOrderValue.toStringAsFixed(0)} for the selected period.',
      );
    } else {
      result.add('There are no completed sales to summarize for this period.');
    }
    result.add(
      metrics.repeatRate >= 50
          ? '${metrics.repeatRate.toStringAsFixed(0)}% of customers ordered more than once, showing strong repeat demand.'
          : 'Repeat customers account for ${metrics.repeatRate.toStringAsFixed(0)}% of customers, leaving room to improve retention.',
    );
    result.add(
      metrics.cancellationRate <= 5
          ? 'The cancellation rate is controlled at ${metrics.cancellationRate.toStringAsFixed(1)}%.'
          : 'Cancellations are elevated at ${metrics.cancellationRate.toStringAsFixed(1)}%; review the leading reasons.',
    );
    result.add(
      metrics.collectionRate >= 90
          ? '${metrics.collectionRate.toStringAsFixed(0)}% of sales were collected in the period.'
          : 'Only ${metrics.collectionRate.toStringAsFixed(0)}% of sales were collected; follow up outstanding balances.',
    );
    if (metrics.averageDeliveryMinutes > 0) {
      result.add(
        'Average delivery time is ${formatMinutes(metrics.averageDeliveryMinutes)} from order creation to completion.',
      );
    }
    return result.take(5).toList();
  }

  static List<String> recommendations(AnalyticsMetrics metrics) {
    final result = <String>[];
    if (metrics.collectionRate < 90) {
      result.add(
        'Prioritize reminders and collection for delivered unpaid orders.',
      );
    }
    if (metrics.cancellationRate > 5) {
      result.add(
        'Address “${metrics.topCancellationReasons.keys.firstOrNull ?? 'Not specified'}” cancellations first.',
      );
    }
    if (metrics.repeatRate < 50) {
      result.add('Promote rewards to first-time customers after delivery.');
    }
    if (metrics.averageDeliveryMinutes > 120) {
      result.add('Review route batching and staffing during peak hours.');
    }
    if (result.isEmpty) {
      result.add('Maintain current service and collection performance.');
    }
    return result.take(3).toList();
  }

  static String short(AnalyticsMetrics metrics) =>
      generate(metrics).take(2).join(' ');
}

String formatMinutes(double value) {
  final minutes = value.round();
  if (minutes < 60) return '$minutes min';
  final hours = minutes ~/ 60;
  final remainder = minutes % 60;
  return remainder == 0 ? '$hours hr' : '$hours hr $remainder min';
}

List<MapEntry<int, int>> peakHours(Map<int, int> hourly, {int count = 5}) {
  final sorted = hourly.entries.where((entry) => entry.value > 0).toList()
    ..sort((a, b) {
      final byCount = b.value.compareTo(a.value);
      return byCount != 0 ? byCount : a.key.compareTo(b.key);
    });
  return sorted.take(count).toList();
}
