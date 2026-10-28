import 'package:flutter_application_1/features/orders/models/order_model.dart';

// Single source of truth for order status sequences and display labels.
class OrderFlow {
  OrderFlow._();

  // ── Step sequences ─────────────────────────────────────────────────────────

  static const _refillDelivery = [
    'Pending', 'Confirmed', 'On the Way to Pick Up',
    'Gallons Collected', 'Refilling', 'In Transit', 'Delivered',
  ];

  static const _newGallonDelivery = [
    'Pending', 'Confirmed', 'Refilling', 'In Transit', 'Delivered',
  ];

  // Both Refill and New Gallon pick-up share the same status sequence.
  static const _pickup = [
    'Pending', 'Confirmed', 'Refilling', 'Ready for Pickup', 'Picked Up',
  ];

  static List<String> stepsFor(String type, bool isRefill) {
    if (type == 'Walk-in') return const ['Completed'];
    if (type == 'Delivery') return isRefill ? _refillDelivery : _newGallonDelivery;
    return _pickup;
  }

  // ── Next / previous status ─────────────────────────────────────────────────

  static String? nextStatus(OrderModel order) {
    final steps = stepsFor(order.type, order.isRefill);
    final idx = steps.indexOf(order.status);
    if (idx < 0 || idx >= steps.length - 1) return null;
    return steps[idx + 1];
  }

  static String? prevStatus(OrderModel order) {
    final steps = stepsFor(order.type, order.isRefill);
    final idx = steps.indexOf(order.status);
    if (idx <= 0) return null;
    return steps[idx - 1];
  }

  // ── Display labels (short, for buttons/chips) ──────────────────────────────

  static String displayLabel(String status, {String? orderCategory}) {
    // Only refills are "refilled"; New Gallon and Reward orders are prepared.
    if (status == 'Refilling' && orderCategory != null && orderCategory != 'Refill') {
      return 'Preparing';
    }
    return switch (status) {
      'Pending'               => 'Pending',
      'Confirmed'             => 'Confirmed',
      'On the Way to Pick Up' => 'Heading Out',
      'Gallons Collected'     => 'Gallons Collected',
      'Refilling'             => 'Refilling',
      'In Transit'            => 'Out for Delivery',
      'Delivered'             => 'Delivered',
      'Ready for Pickup'      => 'Ready for Pickup',
      'Picked Up'             => 'Picked Up',
      'Completed'             => 'Completed',
      'Cancelled'             => 'Cancelled',
      _                       => status,
    };
  }

  // ── Friendly customer-facing lines (for Track stepper) ────────────────────

  static String friendlyStepLine(String status, {String? orderCategory}) {
    final isNew = orderCategory == 'New Gallon';
    return switch (status) {
      'Pending'               => 'Order placed',
      'Confirmed'             => 'Order confirmed',
      'On the Way to Pick Up' => 'Rider is on the way to collect your empty gallons',
      'Gallons Collected'     => 'Your gallons have been collected',
      'Refilling'             => isNew
          ? 'Your new gallons are being prepared'
          : 'Your gallons are being refilled',
      'In Transit'            => 'Your water is on the way',
      'Delivered'             => 'Delivered!',
      'Ready for Pickup'      => 'Ready for pickup at the station',
      'Picked Up'             => 'Picked up — enjoy!',
      'Completed'             => 'Completed',
      _                       => status,
    };
  }

  // ── Stage chip (delivery screen cards) ────────────────────────────────────

  static String? stageChip(OrderModel order) {
    if (order.type != 'Delivery') return null;
    if (order.isRefill) {
      return switch (order.status) {
        'Pending' || 'Confirmed' || 'On the Way to Pick Up' => 'Pick-up',
        'Gallons Collected' || 'Refilling'                  => 'Refilling',
        'In Transit'                                         => 'Out for Delivery',
        _                                                    => null,
      };
    }
    return switch (order.status) {
      'Pending' || 'Confirmed' || 'Refilling' => 'Preparing',
      'In Transit'                            => 'Out for Delivery',
      _                                       => null,
    };
  }
}
