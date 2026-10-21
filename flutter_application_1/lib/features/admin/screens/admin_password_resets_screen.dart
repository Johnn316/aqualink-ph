import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_application_1/core/constants/app_colors.dart';
import 'package:flutter_application_1/core/constants/app_text_styles.dart';
import 'package:flutter_application_1/core/services/firestore_service.dart';
import 'package:flutter_application_1/core/widgets/pagination_bar.dart';

class AdminPasswordResetsScreen extends StatefulWidget {
  const AdminPasswordResetsScreen({super.key});
  @override
  State<AdminPasswordResetsScreen> createState() =>
      _AdminPasswordResetsScreenState();
}

class _AdminPasswordResetsScreenState
    extends State<AdminPasswordResetsScreen> {
  int _currentPage = 1;
  int _pageSize    = 25;
  final _scrollCtrl = ScrollController();
  late final Stream<QuerySnapshot> _stream;

  @override
  void initState() {
    super.initState();
    _stream = FirestoreService.streamPasswordResetLog();
  }

  void _onPageChanged(int page) {
    setState(() => _currentPage = page);
    if (_scrollCtrl.hasClients) {
      _scrollCtrl.animateTo(0,
          duration: const Duration(milliseconds: 200), curve: Curves.easeOut);
    }
  }

  @override
  void dispose() {
    _scrollCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.bg,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 24, 24, 0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Password Resets', style: AppTextStyles.pageTitle),
                const SizedBox(height: 4),
                Text(
                  'Audit log of admin-initiated temporary password resets  ·  Last 90 days',
                  style: AppTextStyles.pageSub,
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          Expanded(
            child: StreamBuilder<QuerySnapshot>(
              stream: _stream,
              builder: (context, snap) {
                if (snap.connectionState == ConnectionState.waiting) {
                  return const Center(child: CircularProgressIndicator());
                }
                final docs = snap.data?.docs ?? [];
                if (docs.isEmpty) {
                  return Center(
                    child: Text(
                      'No password resets recorded yet.',
                      style: AppTextStyles.bodySmall
                          .copyWith(color: AppColors.muted),
                    ),
                  );
                }

                final totalPages = (docs.length / _pageSize).ceil().clamp(1, 999999);
                final page = _currentPage.clamp(1, totalPages);
                final paged = docs
                    .skip((page - 1) * _pageSize)
                    .take(_pageSize)
                    .toList();

                return Column(
                  children: [
                    Expanded(
                      child: ListView.separated(
                        controller: _scrollCtrl,
                        padding: const EdgeInsets.symmetric(
                            horizontal: 24, vertical: 8),
                        itemCount: paged.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 8),
                        itemBuilder: (context, i) {
                          final d = paged[i].data() as Map<String, dynamic>;
                          final createdAt =
                              (d['createdAt'] as Timestamp?)?.toDate();
                          final checks =
                              d['verificationChecks'] as Map<dynamic, dynamic>?;
                          final phoneOk   = checks?['phone']   == true;
                          final addressOk = checks?['address'] == true;
                          final orderOk   = checks?['order']   == true;
                          return Container(
                            padding: const EdgeInsets.all(14),
                            decoration: BoxDecoration(
                              color: AppColors.surface,
                              border: Border.all(color: AppColors.border),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Container(
                                  width: 36,
                                  height: 36,
                                  decoration: BoxDecoration(
                                    color: AppColors.surface2,
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  child: Icon(Icons.lock_reset_outlined,
                                      size: 18, color: AppColors.accent),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        d['targetName'] as String? ?? '—',
                                        style: AppTextStyles.cardTitle,
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        'Reset by ${d['resetByName'] ?? '—'}',
                                        style: AppTextStyles.micro
                                            .copyWith(color: AppColors.muted),
                                      ),
                                      const SizedBox(height: 6),
                                      Wrap(
                                        spacing: 6,
                                        runSpacing: 4,
                                        children: [
                                          _verifyChip('Phone',   phoneOk),
                                          _verifyChip('Address', addressOk),
                                          _verifyChip('Order',   orderOk),
                                        ],
                                      ),
                                    ],
                                  ),
                                ),
                                if (createdAt != null)
                                  Text(
                                    _formatDateTime(createdAt),
                                    style: AppTextStyles.micro
                                        .copyWith(color: AppColors.muted),
                                    textAlign: TextAlign.right,
                                  ),
                              ],
                            ),
                          );
                        },
                      ),
                    ),
                    PaginationBar(
                      currentPage:       page,
                      totalItems:        docs.length,
                      pageSize:          _pageSize,
                      onPageChanged:     _onPageChanged,
                      onPageSizeChanged: (s) => setState(() {
                        _pageSize    = s;
                        _currentPage = 1;
                      }),
                    ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _verifyChip(String label, bool ok) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: ok
            ? AppColors.accent2.withValues(alpha: 0.12)
            : AppColors.danger.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(4),
        border: Border.all(
          color: ok
              ? AppColors.accent2.withValues(alpha: 0.3)
              : AppColors.danger.withValues(alpha: 0.25),
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            ok ? Icons.check_circle_outline : Icons.cancel_outlined,
            size: 11,
            color: ok ? AppColors.accent2 : AppColors.danger,
          ),
          const SizedBox(width: 3),
          Text(
            label,
            style: TextStyle(
              fontSize: 10,
              fontWeight: FontWeight.w600,
              color: ok ? AppColors.accent2 : AppColors.danger,
            ),
          ),
        ],
      ),
    );
  }

  String _formatDateTime(DateTime dt) {
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
    ];
    final h = dt.hour.toString().padLeft(2, '0');
    final m = dt.minute.toString().padLeft(2, '0');
    return '${months[dt.month - 1]} ${dt.day}, ${dt.year}  $h:$m';
  }
}
