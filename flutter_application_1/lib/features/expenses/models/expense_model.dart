import 'package:cloud_firestore/cloud_firestore.dart';

const kExpenseCategories = [
  'Supplies',
  'Utilities',
  'Maintenance',
  'Labor',
  'Rent',
  'Other',
];

class ExpenseModel {
  final String?  id;
  final double   amount;
  final String   category;
  final String   description;
  final DateTime date;
  final String   createdBy;
  final DateTime? createdAt;

  const ExpenseModel({
    this.id,
    required this.amount,
    required this.category,
    required this.description,
    required this.date,
    required this.createdBy,
    this.createdAt,
  });

  factory ExpenseModel.fromMap(String id, Map<String, dynamic> d) => ExpenseModel(
    id:          id,
    amount:      (d['amount']      as num?   ?? 0).toDouble(),
    category:    d['category']     as String? ?? 'Other',
    description: d['description']  as String? ?? '',
    date:        d['date'] is Timestamp
                   ? (d['date'] as Timestamp).toDate()
                   : (d['createdAt'] as Timestamp?)?.toDate() ?? DateTime.now(),
    createdBy:   d['createdBy']    as String? ?? '',
    createdAt:   (d['createdAt']   as Timestamp?)?.toDate(),
  );

  Map<String, dynamic> toMap() => {
    'amount':      amount,
    'category':    category,
    'description': description,
    'date':        Timestamp.fromDate(date),
    'createdBy':   createdBy,
  };
}
