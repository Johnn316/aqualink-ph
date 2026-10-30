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

class OrderTypeBreakdown {
  const OrderTypeBreakdown({
    required this.delivery,
    required this.walkIn,
    required this.pickup,
  });

  final int delivery;
  final int walkIn;
  final int pickup;

  int get total => delivery + walkIn + pickup;
  double percent(int value) => total == 0 ? 0 : value / total * 100;
}

class AnalyticsMetrics {
  const AnalyticsMetrics({
    required this.averageOrderValue,
    required this.repeatRate,
    required this.cancellationRate,
    required this.topCancellationReasons,
    required this.medianDeliveryMinutes,
    required this.deliverySampleSize,
    required this.deliveryOmittedCount,
    required this.deliveryExtremeCount,
    required this.gallonsPerIdentifiedCustomer,
    required this.identifiedCustomerCount,
    required this.orderCollectionRate,
    required this.cohortChargeAmount,
    required this.cohortCollectedAmount,
    required this.collectionInconsistentCount,
    required this.outstanding,
    required this.outstandingChange,
    required this.rewardsRedeemed,
    required this.topCustomers,
  });

  final double averageOrderValue;
  final double repeatRate;
  final double cancellationRate;
  final Map<String, int> topCancellationReasons;

  /// Median from non-historical Delivery orders with both createdAt and a
  /// real Delivered status-history timestamp. Extreme values remain in the
  /// sample because the median is robust; values over 24 hours are disclosed.
  final double? medianDeliveryMinutes;
  final int deliverySampleSize;
  final int deliveryOmittedCount;
  final int deliveryExtremeCount;

  final double gallonsPerIdentifiedCustomer;
  final int identifiedCustomerCount;

  /// Net payments associated with orders created in this cohort, divided by
  /// those orders' charges, measured as of now. Invalid payment evidence is
  /// omitted from both numerator and denominator and disclosed separately.
  final double? orderCollectionRate;
  final double cohortChargeAmount;
  final double cohortCollectedAmount;
  final int collectionInconsistentCount;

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

    final deliveryDurations = <double>[];
    var deliveryOmitted = 0;
    var deliveryExtreme = 0;
    for (final order in sales.where((o) => o.type == 'Delivery')) {
      if (order.isHistorical) {
        deliveryOmitted++;
        continue;
      }
      final completed = _deliveredTime(order);
      final created = order.createdAt;
      if (completed == null || created == null) {
        deliveryOmitted++;
        continue;
      }
      final minutes = completed.difference(created).inSeconds / 60;
      if (!minutes.isFinite || minutes < 0) {
        deliveryOmitted++;
        continue;
      }
      if (minutes > const Duration(hours: 24).inMinutes) deliveryExtreme++;
      deliveryDurations.add(minutes);
    }
    deliveryDurations.sort();

    var identifiedGallons = 0;
    for (final order in sales) {
      if (order.customerId.trim().isNotEmpty) {
        identifiedGallons += order.quantity;
      }
    }

    var cohortCharges = 0.0;
    var cohortCollected = 0.0;
    var inconsistentCollections = 0;
    for (final order in sales) {
      final charge = order.amount;
      if (!charge.isFinite || charge <= 0) {
        inconsistentCollections++;
        continue;
      }
      final movements = LedgerCalc.movementsOf(order);
      final netPayments = movements.isEmpty && order.amountPaid > 0
          ? order.amountPaid
          : movements.fold(0.0, (total, movement) => total + movement.amount);
      if (!netPayments.isFinite ||
          netPayments < -0.01 ||
          netPayments > charge + 0.01) {
        inconsistentCollections++;
        continue;
      }
      cohortCharges += charge;
      cohortCollected += netPayments.abs() < 0.01 ? 0 : netPayments;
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
      medianDeliveryMinutes: _median(deliveryDurations),
      deliverySampleSize: deliveryDurations.length,
      deliveryOmittedCount: deliveryOmitted,
      deliveryExtremeCount: deliveryExtreme,
      gallonsPerIdentifiedCustomer: byCustomer.isEmpty
          ? 0
          : identifiedGallons / byCustomer.length,
      identifiedCustomerCount: byCustomer.length,
      orderCollectionRate: cohortCharges <= 0
          ? null
          : cohortCollected / cohortCharges * 100,
      cohortChargeAmount: cohortCharges,
      cohortCollectedAmount: cohortCollected,
      collectionInconsistentCount: inconsistentCollections,
      outstanding: totals.unpaid,
      outstandingChange: totals.unpaid - previousTotals.unpaid,
      rewardsRedeemed: totals.rewardsRedeemed,
      topCustomers: topCustomers.take(10).toList(),
    );
  }

  static DateTime? _deliveredTime(OrderModel order) {
    final value = order.statusHistory['Delivered'];
    if (value is Timestamp) return value.toDate();
    if (value is DateTime) return value;
    return null;
  }

  static double? _median(List<double> sortedValues) {
    if (sortedValues.isEmpty) return null;
    final middle = sortedValues.length ~/ 2;
    if (sortedValues.length.isOdd) return sortedValues[middle];
    return (sortedValues[middle - 1] + sortedValues[middle]) / 2;
  }
}

class AnalyticsInsights {
  const AnalyticsInsights._();

  static List<String> generate(AnalyticsMetrics metrics) {
    final result = <String>[];
    final delivery = metrics.medianDeliveryMinutes;
    if (delivery != null) {
      result.add(
        'Median delivery time is ${formatMinutes(delivery)} from '
        '${metrics.deliverySampleSize} valid deliveries.',
      );
    }
    if (metrics.cancellationRate > 5) {
      result.add(
        'Cancellation rate is ${metrics.cancellationRate.toStringAsFixed(1)}%; '
        'the leading recorded reason is '
        '${metrics.topCancellationReasons.keys.firstOrNull ?? 'not specified'}.',
      );
    }
    final collectionRate = metrics.orderCollectionRate;
    if (collectionRate != null) {
      result.add(
        '${collectionRate.toStringAsFixed(0)}% of eligible charges for orders '
        'created in this period have been collected as of now.',
      );
    }
    if (result.isEmpty && metrics.averageOrderValue > 0) {
      result.add(
        'Average order value is ₱${metrics.averageOrderValue.toStringAsFixed(0)} '
        'for the selected period.',
      );
    }
    return result.take(3).toList();
  }

  static List<String> recommendations(AnalyticsMetrics metrics) {
    final result = <String>[];
    if (metrics.cancellationRate > 5 &&
        metrics.topCancellationReasons.isNotEmpty) {
      result.add(
        'Review “${metrics.topCancellationReasons.keys.first}” cancellations first.',
      );
    }
    if ((metrics.orderCollectionRate ?? 100) < 90) {
      result.add(
        'Review follow-ups for delivered orders with remaining balances.',
      );
    }
    if (metrics.deliveryExtremeCount > 0) {
      result.add(
        'Review the ${metrics.deliveryExtremeCount} delivery records longer than 24 hours.',
      );
    }
    return result.take(3).toList();
  }

  static String short(AnalyticsMetrics metrics) =>
      generate(metrics).take(2).join(' ');
}

List<OrderModel> filterAnalyticsOrders(
  Iterable<OrderModel> orders, {
  required bool excludeTestOrders,
}) => excludeTestOrders
    ? orders.where((order) => !order.isTestData).toList()
    : orders.toList();

String formatMinutes(double value) {
  final minutes = value.round();
  if (minutes < 60) return '$minutes min';
  final hours = minutes ~/ 60;
  final remainder = minutes % 60;
  return remainder == 0 ? '$hours hr' : '$hours hr $remainder min';
}

OrderTypeBreakdown orderTypeBreakdown(Iterable<OrderModel> periodOrders) {
  var delivery = 0;
  var walkIn = 0;
  var pickup = 0;
  for (final order in periodOrders.where(LedgerCalc.isSale)) {
    switch (order.type) {
      case 'Delivery':
        delivery++;
      case 'Walk-in':
        walkIn++;
      case 'Pick-up':
        pickup++;
    }
  }
  return OrderTypeBreakdown(delivery: delivery, walkIn: walkIn, pickup: pickup);
}

Map<int, int> hourlyOrdersInManila(Iterable<OrderModel> periodOrders) {
  final result = <int, int>{};
  for (final order in periodOrders.where(LedgerCalc.isSale)) {
    final created = order.createdAt;
    if (created == null) continue;
    final hour = created.toUtc().add(const Duration(hours: 8)).hour;
    result[hour] = (result[hour] ?? 0) + 1;
  }
  return result;
}

List<MapEntry<int, int>> peakHours(Map<int, int> hourly, {int count = 5}) {
  final sorted = hourly.entries.where((entry) => entry.value > 0).toList()
    ..sort((a, b) {
      final byCount = b.value.compareTo(a.value);
      return byCount != 0 ? byCount : a.key.compareTo(b.key);
    });
  return sorted.take(count).toList();
}
