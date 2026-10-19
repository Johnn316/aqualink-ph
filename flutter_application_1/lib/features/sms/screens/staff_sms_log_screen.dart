import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_application_1/core/constants/app_colors.dart';
import 'package:flutter_application_1/core/constants/app_text_styles.dart';

class StaffSmsLogScreen extends StatefulWidget {
  const StaffSmsLogScreen({super.key});

  @override
  State<StaffSmsLogScreen> createState() => _StaffSmsLogScreenState();
}

class _StaffSmsLogScreenState extends State<StaffSmsLogScreen> {
  static final _db = FirebaseFirestore.instance;

  Stream<QuerySnapshot> get _stream => _db
      .collection('smsLog')
      .orderBy('sentAt', descending: true)
      .limit(100)
      .snapshots();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.bg,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _header(),
          Expanded(child: _body()),
        ],
      ),
    );
  }

  Widget _header() => Container(
    width: double.infinity,
    padding: const EdgeInsets.fromLTRB(24, 20, 24, 16),
    decoration: BoxDecoration(
      color: AppColors.surface,
      border: Border(bottom: BorderSide(color: AppColors.border, width: 1)),
    ),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text('SMS Log', style: AppTextStyles.pageTitle),
      const SizedBox(height: 2),
      Text('Recent SMS notifications sent to customers',
          style: AppTextStyles.pageSub),
    ]),
  );

  Widget _body() => StreamBuilder<QuerySnapshot>(
    stream: _stream,
    builder: (context, snap) {
      if (snap.connectionState == ConnectionState.waiting) {
        return const Center(child: CircularProgressIndicator());
      }
      if (snap.hasError) {
        return Center(
          child: Text('Error loading SMS log',
              style: TextStyle(color: AppColors.danger)),
        );
      }
      final docs = snap.data?.docs ?? [];
      if (docs.isEmpty) {
        return Center(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.sms_outlined, size: 48, color: AppColors.muted),
            const SizedBox(height: 12),
            Text('No SMS messages sent yet.',
                style: AppTextStyles.body.copyWith(color: AppColors.muted)),
          ]),
        );
      }
      return ListView.separated(
        padding: const EdgeInsets.all(16),
        itemCount: docs.length,
        separatorBuilder: (context, i) => const SizedBox(height: 6),
        itemBuilder: (_, i) => _SmsLogTile(doc: docs[i]),
      );
    },
  );
}

class _SmsLogTile extends StatelessWidget {
  final QueryDocumentSnapshot doc;
  const _SmsLogTile({required this.doc});

  String _fmt(DateTime dt) {
    const months = ['Jan','Feb','Mar','Apr','May','Jun',
                    'Jul','Aug','Sep','Oct','Nov','Dec'];
    final h    = dt.hour > 12 ? dt.hour - 12 : (dt.hour == 0 ? 12 : dt.hour);
    final m    = dt.minute.toString().padLeft(2, '0');
    final ampm = dt.hour >= 12 ? 'PM' : 'AM';
    return '${months[dt.month - 1]} ${dt.day}\n$h:$m $ampm';
  }

  @override
  Widget build(BuildContext context) {
    final d            = doc.data() as Map<String, dynamic>;
    final success      = d['success']      as bool?   ?? false;
    final manual       = d['manual']       as bool?   ?? false;
    final status       = d['status']       as String? ?? '—';
    final customerName = d['customerName'] as String? ?? '—';
    final orderId      = d['orderId']      as String? ?? '';
    final errorMsg     = d['errorMessage'] as String?;
    final sentAt       = (d['sentAt'] as Timestamp?)?.toDate();
    final displayId    = orderId.length >= 6
        ? 'ORD-${orderId.substring(0, 6).toUpperCase()}'
        : 'ORD-${orderId.toUpperCase()}';

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppColors.border),
      ),
      child: Row(children: [
        // Status icon
        Container(
          width: 32,
          height: 32,
          decoration: BoxDecoration(
            color: (success ? AppColors.accent2 : AppColors.danger)
                .withValues(alpha: 0.12),
            shape: BoxShape.circle,
          ),
          child: Icon(
            success ? Icons.check_circle_outline : Icons.error_outline,
            size: 16,
            color: success ? AppColors.accent2 : AppColors.danger,
          ),
        ),
        const SizedBox(width: 10),

        // Main info
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(children: [
                Expanded(
                  child: Text(
                    customerName,
                    style: AppTextStyles.cardTitle,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(width: 6),
                _badge(
                  manual ? 'Manual' : 'Auto',
                  manual ? AppColors.accent : AppColors.muted,
                ),
              ]),
              const SizedBox(height: 2),
              Text(
                '$displayId · $status',
                style: AppTextStyles.tableCell,
              ),
              if (!success && errorMsg != null && errorMsg.isNotEmpty) ...[
                const SizedBox(height: 2),
                Text(
                  errorMsg,
                  style: AppTextStyles.micro.copyWith(color: AppColors.danger),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ],
          ),
        ),

        // Timestamp
        if (sentAt != null) ...[
          const SizedBox(width: 8),
          Text(
            _fmt(sentAt),
            style: AppTextStyles.label,
            textAlign: TextAlign.right,
          ),
        ],
      ]),
    );
  }

  Widget _badge(String label, Color color) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.12),
      borderRadius: BorderRadius.circular(4),
    ),
    child: Text(
      label,
      style: TextStyle(
        fontSize: 10,
        fontWeight: FontWeight.w600,
        color: color,
        letterSpacing: 0.3,
      ),
    ),
  );
}
