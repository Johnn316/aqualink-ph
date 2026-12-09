import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_application_1/features/orders/models/order_model.dart';

class CustomerFeedbackEntry {
  const CustomerFeedbackEntry({
    required this.customerName,
    required this.rating,
    required this.comment,
    required this.createdAt,
  });

  final String customerName;
  final int rating;
  final String comment;
  final DateTime? createdAt;
}

class CustomerFeedbackSummary {
  const CustomerFeedbackSummary({
    required this.averageRating,
    required this.totalRatings,
    required this.recent,
  });

  final double averageRating;
  final int totalRatings;
  final List<CustomerFeedbackEntry> recent;

  factory CustomerFeedbackSummary.fromOrders(
    List<OrderModel> orders, {
    int recentLimit = 3,
  }) {
    final entries = <CustomerFeedbackEntry>[];
    for (final order in orders) {
      final feedback = order.feedback;
      final rating = (feedback?['rating'] as num?)?.toInt();
      if (feedback == null || rating == null || rating < 1 || rating > 5) {
        continue;
      }
      final timestamp = feedback['createdAt'];
      entries.add(
        CustomerFeedbackEntry(
          customerName: order.customerName.trim().isEmpty
              ? 'Customer'
              : order.customerName,
          rating: rating,
          comment: (feedback['comment'] as String? ?? '').trim(),
          createdAt: timestamp is Timestamp ? timestamp.toDate() : null,
        ),
      );
    }

    entries.sort((a, b) {
      if (a.createdAt == null && b.createdAt == null) return 0;
      if (a.createdAt == null) return 1;
      if (b.createdAt == null) return -1;
      return b.createdAt!.compareTo(a.createdAt!);
    });
    final total = entries.length;
    final average = total == 0
        ? 0.0
        : entries.fold<int>(
                0,
                (ratingTotal, entry) => ratingTotal + entry.rating,
              ) /
              total;
    return CustomerFeedbackSummary(
      averageRating: average,
      totalRatings: total,
      recent: entries.take(recentLimit).toList(growable: false),
    );
  }
}
