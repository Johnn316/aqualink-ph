import 'dart:async';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_application_1/core/constants/app_colors.dart';
import 'package:flutter_application_1/core/constants/app_text_styles.dart';
import 'package:flutter_application_1/core/services/firestore_service.dart';
import 'package:flutter_application_1/core/utils/date_format.dart';
import 'package:flutter_application_1/core/utils/sms_utils.dart';
import 'package:flutter_application_1/core/widgets/pagination_bar.dart';

class SmsScreen extends StatefulWidget {
  final String role;
  const SmsScreen({super.key, required this.role});
  @override
  State<SmsScreen> createState() => _SmsScreenState();
}

class _SmsScreenState extends State<SmsScreen>
    with SingleTickerProviderStateMixin {
  TabController? _tabCtrl;

  bool get _isAdmin => widget.role == 'admin';

  @override
  void initState() {
    super.initState();
    themeNotifier.addListener(_onTheme);
    if (_isAdmin) _tabCtrl = TabController(length: 2, vsync: this);
  }

  @override
  void dispose() {
    themeNotifier.removeListener(_onTheme);
    _tabCtrl?.dispose();
    super.dispose();
  }

  void _onTheme() => setState(() {});

  @override
  Widget build(BuildContext context) {
    if (!_isAdmin) {
      // Staff: log only, no tab bar.
      return Scaffold(
        backgroundColor: AppColors.bg,
        body: Column(children: [
          _header(showTabs: false),
          Expanded(child: _SmsLogTab()),
        ]),
      );
    }

    return Scaffold(
      backgroundColor: AppColors.bg,
      body: Column(children: [
        _header(showTabs: true),
        Expanded(
          child: TabBarView(
            controller: _tabCtrl,
            children: [
              _SmsLogTab(),
              _SmsSettingsTab(),
            ],
          ),
        ),
      ]),
    );
  }

  Widget _header({required bool showTabs}) => Container(
    width: double.infinity,
    decoration: BoxDecoration(
      color: AppColors.surface,
      border: Border(bottom: BorderSide(color: AppColors.border)),
    ),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Padding(
        padding: EdgeInsets.fromLTRB(24, 20, 24, showTabs ? 0 : 16),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('SMS', style: AppTextStyles.pageTitle),
              const SizedBox(height: 2),
              Text(
                'Text notifications sent to customers',
                style: TextStyle(fontSize: 12, color: AppColors.text2),
              ),
            ]),
          ),
          // Period chip — moved here from below the cards
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            decoration: BoxDecoration(
              color: AppColors.surface2,
              border: Border.all(color: AppColors.border),
              borderRadius: BorderRadius.circular(20),
            ),
            child: Text('Last 30 days',
                style: TextStyle(
                    fontSize: 11,
                    color: AppColors.text2,
                    fontWeight: FontWeight.w500)),
          ),
        ]),
      ),
      if (showTabs) ...[
        const SizedBox(height: 8),
        TabBar(
          controller: _tabCtrl,
          isScrollable: true,
          tabAlignment: TabAlignment.start,
          indicatorColor: AppColors.accent,
          indicatorSize: TabBarIndicatorSize.label,
          labelColor: AppColors.accent,
          unselectedLabelColor: AppColors.text2,
          labelStyle: const TextStyle(
              fontSize: 13, fontWeight: FontWeight.w600),
          unselectedLabelStyle: const TextStyle(
              fontSize: 13, fontWeight: FontWeight.w500),
          padding: const EdgeInsets.only(left: 24),
          tabs: const [
            Tab(text: 'Log'),
            Tab(text: 'Settings'),
          ],
        ),
      ],
    ]),
  );
}

// ============================================================================
// Log Tab
// ============================================================================

class _SmsLogTab extends StatefulWidget {
  @override
  State<_SmsLogTab> createState() => _SmsLogTabState();
}

class _SmsLogTabState extends State<_SmsLogTab> {
  static final _db = FirebaseFirestore.instance;

  int _currentPage = 1;
  int _pageSize    = 25;
  SmsOutcome? _filter; // null = All
  final _scrollCtrl = ScrollController();
  late final Stream<QuerySnapshot> _stream;

  @override
  void initState() {
    super.initState();
    final cutoff = Timestamp.fromDate(
        DateTime.now().subtract(const Duration(days: 30)));
    _stream = _db
        .collection('smsLog')
        .where('sentAt', isGreaterThanOrEqualTo: cutoff)
        .orderBy('sentAt', descending: true)
        .limit(500)
        .snapshots();
  }

  @override
  void dispose() {
    _scrollCtrl.dispose();
    super.dispose();
  }

  void _onPageChanged(int page) {
    setState(() => _currentPage = page);
    if (_scrollCtrl.hasClients) {
      _scrollCtrl.animateTo(0,
          duration: const Duration(milliseconds: 200), curve: Curves.easeOut);
    }
  }

  void _showMessageDialog(
      BuildContext context, Map<String, dynamic> d, SmsOutcome outcome) {
    final content     = d['content']      as String? ?? '';
    final customerName = d['customerName'] as String? ?? '—';
    final orderId     = d['orderId']      as String? ?? '';
    final status      = d['status']       as String? ?? '—';
    final sentAt      = (d['sentAt'] as Timestamp?)?.toDate();
    final manual      = d['manual'] as bool? ?? false;
    final errorMessage = d['errorMessage'] as String?;

    final displayId = orderId.length >= 6
        ? 'ORD-${orderId.substring(0, 6).toUpperCase()}'
        : orderId.toUpperCase();

    showDialog(
      context: context,
      builder: (_) => AlertDialog(
        backgroundColor: AppColors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: AppColors.border),
        ),
        constraints: const BoxConstraints(maxWidth: 460),
        title: Row(children: [
          Container(
            width: 28, height: 28,
            decoration: BoxDecoration(
              color: smsOutcomeColor(outcome).withValues(alpha: 0.12),
              shape: BoxShape.circle,
            ),
            child: Icon(smsOutcomeIcon(outcome),
                size: 14, color: smsOutcomeColor(outcome)),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              '$customerName · $displayId',
              style: TextStyle(
                  fontSize: 13, fontWeight: FontWeight.w700,
                  color: AppColors.text),
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ]),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _dialogRow('Status', status),
            _dialogRow('Trigger', manual ? 'Manual' : 'Auto'),
            _dialogRow('Result',  smsOutcomeLabel(outcome)),
            if (sentAt != null)
              _dialogRow('Sent at', fmtDateTime(sentAt)),
            if (outcome != SmsOutcome.sent && errorMessage != null)
              _dialogRow('Reason', smsLogReason(errorMessage)),
            if (content.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text('Message sent:',
                  style: TextStyle(fontSize: 11, color: AppColors.muted)),
              const SizedBox(height: 6),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppColors.surface2,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: AppColors.border),
                ),
                child: Text(content,
                    style: TextStyle(
                        fontSize: 12, color: AppColors.text, height: 1.5)),
              ),
            ] else if (outcome != SmsOutcome.sent) ...[
              const SizedBox(height: 8),
              Text('No message was sent.',
                  style: TextStyle(fontSize: 12, color: AppColors.muted)),
            ],
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text('Close',
                style: TextStyle(color: AppColors.accent, fontSize: 12)),
          ),
        ],
      ),
    );
  }

  Widget _dialogRow(String label, String value) => Padding(
    padding: const EdgeInsets.only(bottom: 6),
    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      SizedBox(
        width: 68,
        child: Text(label,
            style: TextStyle(fontSize: 11, color: AppColors.muted)),
      ),
      Expanded(
        child: Text(value,
            style: TextStyle(fontSize: 12, color: AppColors.text)),
      ),
    ]),
  );

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<QuerySnapshot>(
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
        final allDocs = snap.data?.docs ?? [];

        // Compute summary counts over all docs (last 30 days).
        int countSent = 0, countNotSent = 0, countFailed = 0;
        for (final doc in allDocs) {
          final d = doc.data() as Map<String, dynamic>;
          final outcome = smsOutcome(
            d['success'] as bool? ?? false,
            d['errorMessage'] as String?,
          );
          switch (outcome) {
            case SmsOutcome.sent:    countSent++;    break;
            case SmsOutcome.notSent: countNotSent++; break;
            case SmsOutcome.failed:  countFailed++;  break;
          }
        }

        // Apply filter.
        final filtered = _filter == null
            ? allDocs
            : allDocs.where((doc) {
                final d = doc.data() as Map<String, dynamic>;
                final o = smsOutcome(
                  d['success'] as bool? ?? false,
                  d['errorMessage'] as String?,
                );
                return o == _filter;
              }).toList();

        if (allDocs.isEmpty) {
          return Center(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Icon(Icons.sms_outlined, size: 48, color: AppColors.muted),
              const SizedBox(height: 12),
              Text('No SMS messages in the last 30 days.',
                  style: AppTextStyles.body.copyWith(color: AppColors.muted)),
            ]),
          );
        }

        final totalPages =
            (filtered.length / _pageSize).ceil().clamp(1, 999999);
        final page  = _currentPage.clamp(1, totalPages);
        final paged = filtered
            .skip((page - 1) * _pageSize)
            .take(_pageSize)
            .toList();

        final isPhone =
            MediaQuery.sizeOf(context).width < 600;

        return Column(children: [
          // Summary stat cards — tap to filter
          Container(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
            color: AppColors.bg,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(children: [
                  _statCard(SmsOutcome.sent,    countSent,    isPhone),
                  SizedBox(width: isPhone ? 6 : 10),
                  _statCard(SmsOutcome.notSent, countNotSent, isPhone),
                  SizedBox(width: isPhone ? 6 : 10),
                  _statCard(SmsOutcome.failed,  countFailed,  isPhone),
                ]),
                // Active filter pill — replaces the old filter chip row
                if (_filter != null) ...[
                  const SizedBox(height: 10),
                  _activeFilterChip(),
                ],
              ],
            ),
          ),

          // Table or cards
          Expanded(
            child: isPhone
                ? _cardList(paged)
                : _desktopTable(paged),
          ),

          PaginationBar(
            currentPage:       page,
            totalItems:        filtered.length,
            pageSize:          _pageSize,
            onPageChanged:     _onPageChanged,
            onPageSizeChanged: (s) => setState(() {
              _pageSize    = s;
              _currentPage = 1;
            }),
          ),
        ]);
      },
    );
  }

  // compact = true on phone: smaller vertical layout, smaller number
  Widget _statCard(SmsOutcome outcome, int count, bool compact) {
    final color    = smsOutcomeColor(outcome);
    final isActive = _filter == outcome;

    return Expanded(
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          onTap: () => setState(() {
            _filter      = isActive ? null : outcome;
            _currentPage = 1;
          }),
          child: Container(
            height: compact ? 80 : 88,
            padding: EdgeInsets.all(compact ? 10 : 14),
            decoration: BoxDecoration(
              color: isActive
                  ? color.withValues(alpha: 0.08)
                  : AppColors.surface,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: isActive ? color : AppColors.border,
                width: isActive ? 1.5 : 1.0,
              ),
            ),
            child: compact
                // Phone: stacked layout (icon → number → label)
                ? Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Container(
                        width: 28, height: 28,
                        decoration: BoxDecoration(
                          color: color.withValues(alpha: 0.12),
                          shape: BoxShape.circle,
                        ),
                        child: Icon(smsOutcomeIcon(outcome),
                            size: 13, color: color),
                      ),
                      const SizedBox(height: 4),
                      Text(count.toString(),
                          style: TextStyle(
                              fontSize: 20,
                              fontWeight: FontWeight.w700,
                              color: color,
                              height: 1.0,
                              fontFeatures: const [FontFeature('tnum')])),
                      const SizedBox(height: 2),
                      Text(
                        smsOutcomeLabel(outcome),
                        style: TextStyle(
                            fontSize: 9, color: AppColors.text2),
                        textAlign: TextAlign.center,
                        maxLines: 2,
                      ),
                    ],
                  )
                // Desktop/tablet: horizontal layout (icon + number/label)
                : Row(children: [
                    Container(
                      width: 36, height: 36,
                      decoration: BoxDecoration(
                        color: color.withValues(alpha: 0.12),
                        shape: BoxShape.circle,
                      ),
                      child: Icon(smsOutcomeIcon(outcome),
                          size: 16, color: color),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(count.toString(),
                              style: TextStyle(
                                  fontSize: 28,
                                  fontWeight: FontWeight.w700,
                                  color: color,
                                  height: 1.0,
                                  fontFeatures: const [
                                    FontFeature('tnum')
                                  ])),
                          const SizedBox(height: 2),
                          Text(
                            _outcomeFullLabel(outcome),
                            style: TextStyle(
                                fontSize: 12, color: AppColors.text2),
                            maxLines: 2,
                          ),
                        ],
                      ),
                    ),
                  ]),
          ),
        ),
      ),
    );
  }

  String _outcomeFullLabel(SmsOutcome outcome) => switch (outcome) {
    SmsOutcome.sent    => 'Sent',
    SmsOutcome.notSent => 'Not sent (skipped by limits)',
    SmsOutcome.failed  => 'Failed',
  };

  // "Showing: X ✕" chip that replaces the old filter chip row
  Widget _activeFilterChip() {
    final outcome = _filter!;
    final color   = smsOutcomeColor(outcome);
    return GestureDetector(
      onTap: () => setState(() { _filter = null; _currentPage = 1; }),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.10),
          border: Border.all(color: color.withValues(alpha: 0.35)),
          borderRadius: BorderRadius.circular(20),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(smsOutcomeIcon(outcome), size: 11, color: color),
          const SizedBox(width: 4),
          Text('Showing: ${smsOutcomeLabel(outcome)}',
              style: TextStyle(
                  fontSize: 11,
                  color: color,
                  fontWeight: FontWeight.w600)),
          const SizedBox(width: 6),
          Icon(Icons.close_rounded, size: 12, color: color),
        ]),
      ),
    );
  }

  // Phone card list
  Widget _cardList(List<QueryDocumentSnapshot> docs) {
    if (docs.isEmpty) return _emptyFiltered();
    return ListView.separated(
      controller: _scrollCtrl,
      padding: const EdgeInsets.all(16),
      itemCount: docs.length,
      separatorBuilder: (_, _) => const SizedBox(height: 8),
      itemBuilder: (_, i) {
        final doc  = docs[i];
        final d    = doc.data() as Map<String, dynamic>;
        final success      = d['success']      as bool?   ?? false;
        final errorMsg     = d['errorMessage'] as String?;
        final outcome      = smsOutcome(success, errorMsg);
        final customerName = d['customerName'] as String? ?? '—';
        final orderId      = d['orderId']      as String? ?? '';
        final status       = d['status']       as String? ?? '—';
        final sentAt       = (d['sentAt'] as Timestamp?)?.toDate();
        final displayId    = orderId.length >= 6
            ? 'ORD-${orderId.substring(0, 6).toUpperCase()}'
            : orderId.toUpperCase();
        final reason = (errorMsg != null && errorMsg.isNotEmpty)
            ? smsLogReason(errorMsg)
            : null;

        return GestureDetector(
          onTap: () => _showMessageDialog(context, d, outcome),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: AppColors.border),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Line 1: customer name + order ID
                Row(children: [
                  Expanded(
                    child: Text(
                      customerName,
                      style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                          color: AppColors.text),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    displayId,
                    style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: AppColors.accent,
                        fontFeatures: const [FontFeature('tnum')]),
                  ),
                ]),
                const SizedBox(height: 3),
                // Line 2: order status · sent time
                Text(
                  sentAt != null
                      ? '$status · ${_fmtCompact(sentAt)}'
                      : status,
                  style: TextStyle(fontSize: 13, color: AppColors.text2),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 7),
                // Line 3: result chip + one-line reason
                Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
                  _outcomeBadge(outcome),
                  if (outcome != SmsOutcome.sent && reason != null) ...[
                    const SizedBox(width: 7),
                    Expanded(
                      child: Text(
                        reason,
                        style: TextStyle(
                            fontSize: 12, color: AppColors.text2),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ]),
              ],
            ),
          ),
        );
      },
    );
  }

  // Desktop/tablet table
  Widget _desktopTable(List<QueryDocumentSnapshot> docs) {
    if (docs.isEmpty) return _emptyFiltered();

    // Column widths: 16 / 20 / 14 / 16 / 10 / 24 %
    const colWidths = <int, TableColumnWidth>{
      0: FlexColumnWidth(1.6),
      1: FlexColumnWidth(2.0),
      2: FlexColumnWidth(1.4),
      3: FlexColumnWidth(1.6),
      4: FlexColumnWidth(1.0),
      5: FlexColumnWidth(2.4),
    };

    Widget headerCell(String label) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Text(label.toUpperCase(),
          style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: AppColors.muted,
              letterSpacing: 0.8)),
    );

    const hoverColor = Color(0x0A000000); // subtle tint in both themes

    return SingleChildScrollView(
      controller: _scrollCtrl,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Container(
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: AppColors.border),
          ),
          child: Table(
            columnWidths: colWidths,
            children: [
              // Header row
              TableRow(
                decoration: BoxDecoration(
                  border: Border(
                      bottom: BorderSide(color: AppColors.border)),
                  color: AppColors.surface2,
                ),
                children: [
                  _tableCell(headerCell('Date & Time')),
                  _tableCell(headerCell('Customer')),
                  _tableCell(headerCell('Order')),
                  _tableCell(headerCell('Status')),
                  _tableCell(headerCell('Trigger')),
                  _tableCell(headerCell('Result')),
                ],
              ),
              // Data rows
              ...docs.asMap().entries.map((entry) {
                final i   = entry.key;
                final doc = entry.value;
                final d    = doc.data() as Map<String, dynamic>;
                final success      = d['success']      as bool?   ?? false;
                final errorMsg     = d['errorMessage'] as String?;
                final outcome      = smsOutcome(success, errorMsg);
                final manual       = d['manual']       as bool?   ?? false;
                final customerName = d['customerName'] as String? ?? '—';
                final orderId      = d['orderId']      as String? ?? '';
                final status       = d['status']       as String? ?? '—';
                final sentAt       = (d['sentAt'] as Timestamp?)?.toDate();
                final displayId    = orderId.length >= 6
                    ? 'ORD-${orderId.substring(0, 6).toUpperCase()}'
                    : orderId.toUpperCase();
                final reason = (errorMsg != null && errorMsg.isNotEmpty)
                    ? smsLogReason(errorMsg)
                    : null;
                final isLast   = i == docs.length - 1;
                final zebraClr = i.isOdd
                    ? AppColors.surface2.withValues(alpha: 0.45)
                    : null;

                InkWell cell(Widget child) => InkWell(
                  onTap: () => _showMessageDialog(context, d, outcome),
                  hoverColor: hoverColor,
                  child: child,
                );

                return TableRow(
                  decoration: BoxDecoration(
                    color: zebraClr,
                    border: isLast
                        ? null
                        : Border(
                            bottom: BorderSide(color: AppColors.border)),
                  ),
                  children: [
                    // Date & Time — text2, tabular
                    _tableCell(cell(
                      Text(
                        sentAt != null ? fmtDateTime(sentAt) : '—',
                        style: TextStyle(
                            fontSize: 14,
                            color: AppColors.text2,
                            fontFeatures: const [FontFeature('tnum')]),
                      ),
                    )),
                    // Customer — primary text, bold
                    _tableCell(cell(
                      Text(customerName,
                          style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                              color: AppColors.text),
                          overflow: TextOverflow.ellipsis),
                    )),
                    // Order ID — accent, bold, tabular
                    _tableCell(cell(
                      Text(displayId,
                          style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                              color: AppColors.accent,
                              fontFeatures: const [FontFeature('tnum')])),
                    )),
                    // Status — text2
                    _tableCell(cell(
                      Text(status,
                          style: TextStyle(
                              fontSize: 14, color: AppColors.text2),
                          overflow: TextOverflow.ellipsis),
                    )),
                    // Trigger — sized pill, left-aligned
                    _tableCell(cell(
                      Align(
                        alignment: Alignment.centerLeft,
                        child: _badge(
                          manual ? 'Manual' : 'Auto',
                          manual ? AppColors.accent : AppColors.muted,
                        ),
                      ),
                    )),
                    // Result — chip + one-line reason with tooltip
                    _tableCell(cell(
                      Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _outcomeBadge(outcome),
                          if (outcome != SmsOutcome.sent && reason != null) ...[
                            const SizedBox(height: 3),
                            Tooltip(
                              message: reason,
                              child: Text(
                                reason,
                                style: TextStyle(
                                    fontSize: 13, color: AppColors.text2),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ],
                      ),
                    )),
                  ],
                );
              }),
            ],
          ),
        ),
      ),
    );
  }

  Widget _tableCell(Widget child) => TableCell(
    verticalAlignment: TableCellVerticalAlignment.middle,
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
      child: child,
    ),
  );

  Widget _emptyFiltered() => Center(
    child: Column(mainAxisSize: MainAxisSize.min, children: [
      Icon(Icons.filter_list, size: 40, color: AppColors.muted),
      const SizedBox(height: 10),
      Text('No entries match the selected filter.',
          style: AppTextStyles.body.copyWith(color: AppColors.muted)),
    ]),
  );

  Widget _outcomeBadge(SmsOutcome outcome) {
    final color = smsOutcomeColor(outcome);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(smsOutcomeIcon(outcome), size: 10, color: color),
        const SizedBox(width: 3),
        Text(
          smsOutcomeLabel(outcome),
          style: TextStyle(
              fontSize: 10, fontWeight: FontWeight.w600, color: color),
        ),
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
          fontSize: 10, fontWeight: FontWeight.w600, color: color,
          letterSpacing: 0.3),
    ),
  );

  // Single-line compact date for phone cards: "Nov 3 · 2:30 PM"
  String _fmtCompact(DateTime dt) {
    const months = ['Jan','Feb','Mar','Apr','May','Jun',
                    'Jul','Aug','Sep','Oct','Nov','Dec'];
    final h    = dt.hour > 12 ? dt.hour - 12 : (dt.hour == 0 ? 12 : dt.hour);
    final m    = dt.minute.toString().padLeft(2, '0');
    final ampm = dt.hour >= 12 ? 'PM' : 'AM';
    return '${months[dt.month - 1]} ${dt.day} · $h:$m $ampm';
  }
}

// ============================================================================
// Settings Tab (admin only)
// ============================================================================

class _SmsSettingsTab extends StatefulWidget {
  @override
  State<_SmsSettingsTab> createState() => _SmsSettingsTabState();
}

class _SmsSettingsTabState extends State<_SmsSettingsTab> {
  StreamSubscription<DocumentSnapshot>? _configSub;

  bool   _enabled      = false;
  String _senderId     = 'system';
  bool   _linksEnabled = false;
  final  _siteUrlCtrl  = TextEditingController(text: 'aqualink-ph.com');

  final Map<String, TextEditingController> _tplCtrl = {
    'onTheWayToPickUp': TextEditingController(),
    'inTransitRefill':  TextEditingController(),
    'inTransit':        TextEditingController(),
    'readyForPickup':   TextEditingController(),
    'delivered':        TextEditingController(),
  };

  bool _saving = false;
  bool _dirty  = false;
  bool _loaded = false;

  static const _tplLabels = {
    'onTheWayToPickUp': 'On the Way to Pick Up  (Refill #1)',
    'inTransitRefill':  'In Transit — Refill     (Refill #2)',
    'inTransit':        'In Transit — New Gallon (Delivery #2)',
    'readyForPickup':   'Ready for Pickup        (Walk-in #1)',
    'delivered':        'Delivered               (Delivery #2)',
  };

  static const _defaultTemplates = {
    'onTheWayToPickUp':
        'Hi {{firstName}}, your AquaLink driver is on the way to pick up '
        'your gallon for {{orderId}}.',
    'inTransitRefill':
        'Hi {{firstName}}, your refilled AquaLink gallon {{orderId}} is on '
        "its way back. We'll be there shortly.",
    'inTransit':
        'Hi {{firstName}}, your AquaLink order {{orderId}} is on its way. '
        'Driver is heading to your location.',
    'readyForPickup':
        'Hi {{firstName}}, your AquaLink order {{orderId}} is ready for pickup '
        'at the station. See you soon!',
    'delivered':
        'Hi {{firstName}}, your AquaLink order {{orderId}} has been delivered. '
        'Thank you for choosing AquaLink.',
  };

  @override
  void initState() {
    super.initState();
    _configSub = FirestoreService.streamSmsConfig().listen((snap) {
      if (!mounted) return;
      final data      = snap.data() as Map<String, dynamic>? ?? {};
      final templates = (data['templates'] as Map<String, dynamic>?) ?? {};
      setState(() {
        _enabled      = data['enabled']      as bool?   ?? false;
        _senderId     = data['senderId']     as String? ?? 'system';
        _linksEnabled = data['linksEnabled'] as bool?   ?? false;
        _siteUrlCtrl.text = data['siteUrl'] as String? ?? 'aqualink-ph.com';
        for (final key in _tplCtrl.keys) {
          _tplCtrl[key]!.text =
              (templates[key] as String?) ?? _defaultTemplates[key]!;
        }
        _loaded = true;
        _dirty  = false;
      });
    });
  }

  @override
  void dispose() {
    _configSub?.cancel();
    _siteUrlCtrl.dispose();
    for (final c in _tplCtrl.values) { c.dispose(); }
    super.dispose();
  }

  void _markDirty() {
    if (!_dirty) setState(() => _dirty = true);
  }

  bool get _linksAllowed {
    final s = _senderId.trim().toLowerCase();
    return s.isNotEmpty && s != 'system' && s != 'unisoft';
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      final templates = {
        for (final e in _tplCtrl.entries) e.key: e.value.text.trim(),
      };
      await FirebaseFirestore.instance.doc('config/sms').set({
        'enabled':      _enabled,
        'senderId':     _senderId.trim().isEmpty ? 'system' : _senderId.trim(),
        'linksEnabled': _linksEnabled && _linksAllowed,
        'siteUrl':      _siteUrlCtrl.text.trim().isEmpty
            ? 'aqualink-ph.com'
            : _siteUrlCtrl.text.trim(),
        'templates': templates,
        'updatedAt': FieldValue.serverTimestamp(),
      });
      if (mounted) {
        setState(() { _saving = false; _dirty = false; });
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('SMS settings saved.')),
        );
      }
    } catch (e) {
      if (mounted) setState(() => _saving = false);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Save failed: $e')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_loaded) {
      return Center(child: CircularProgressIndicator(color: AppColors.accent));
    }
    return SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // ── Auto-trigger info box ──────────────────────────────────
          _infoBox(),
          const SizedBox(height: 20),

          // ── Save button row (only when dirty) ─────────────────────
          if (_dirty)
            Align(
              alignment: Alignment.centerRight,
              child: ElevatedButton.icon(
                onPressed: _saving ? null : _save,
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.accent,
                  foregroundColor: Colors.white,
                ),
                icon: _saving
                    ? const SizedBox(
                        width: 14, height: 14,
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: Colors.white))
                    : const Icon(Icons.save_outlined, size: 16),
                label: Text(_saving ? 'Saving…' : 'Save Changes'),
              ),
            ),
          if (_dirty) const SizedBox(height: 16),

          // ── Network info note ──────────────────────────────────────
          _networkInfoNote(),
          const SizedBox(height: 20),

          // ── Enable toggle ──────────────────────────────────────────
          _card(
            child: Row(children: [
              Expanded(child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('SMS Notifications',
                    style: TextStyle(
                        color: AppColors.text,
                        fontWeight: FontWeight.w600,
                        fontSize: 14)),
                const SizedBox(height: 4),
                Text(
                  _enabled
                      ? 'Active — sending on status changes'
                      : 'Disabled — no SMS will be sent',
                  style: TextStyle(color: AppColors.muted, fontSize: 12),
                ),
              ])),
              Switch(
                value: _enabled,
                activeThumbColor: AppColors.accent,
                onChanged: (v) {
                  setState(() => _enabled = v);
                  _markDirty();
                },
              ),
            ]),
          ),
          const SizedBox(height: 16),

          // ── Sender ID ──────────────────────────────────────────────
          _card(
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.start, children: [
              _fieldLabel('Sender ID'),
              const SizedBox(height: 8),
              TextField(
                style: TextStyle(fontSize: 13, color: AppColors.text),
                decoration: _inputDec(
                    hint: 'e.g. Unisoft — registered with UniSMS'),
                onChanged: (v) {
                  _senderId = v;
                  _markDirty();
                },
                controller: TextEditingController(text: _senderId),
              ),
              const SizedBox(height: 6),
              Text(
                'Default is "Unisoft". '
                'Custom IDs require registration with UniSMS.',
                style: TextStyle(fontSize: 11, color: AppColors.muted),
              ),
            ]),
          ),
          const SizedBox(height: 16),

          // ── Website link ───────────────────────────────────────────
          _websiteLinkCard(),
          const SizedBox(height: 16),

          // ── Message templates ──────────────────────────────────────
          _sectionLabel('Message Templates'),
          const SizedBox(height: 4),
          Text(
            'Use {{firstName}} and {{orderId}} as placeholders. '
            'A tracking reminder is appended automatically.',
            style: TextStyle(fontSize: 12, color: AppColors.muted),
          ),
          const SizedBox(height: 12),
          ..._tplCtrl.entries.map((entry) {
            final key   = entry.key;
            final label = _tplLabels[key] ?? key;
            return Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: _card(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start, children: [
                  _fieldLabel(label),
                  const SizedBox(height: 8),
                  TextField(
                    controller: entry.value,
                    maxLines: 3,
                    style: TextStyle(fontSize: 13, color: AppColors.text),
                    decoration: _inputDec(hint: _defaultTemplates[key]!),
                    onChanged: (_) => _markDirty(),
                  ),
                ]),
              ),
            );
          }),

          const SizedBox(height: 24),
        ],
      ),
    );
  }

  Widget _infoBox() => Container(
    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
    decoration: BoxDecoration(
      color: AppColors.accent.withValues(alpha: 0.07),
      border: Border.all(color: AppColors.accent.withValues(alpha: 0.25)),
      borderRadius: BorderRadius.circular(10),
    ),
    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Icon(Icons.auto_awesome_outlined, size: 16, color: AppColors.accent),
      const SizedBox(width: 10),
      Expanded(
        child: Text(
          'Texts are sent automatically when an order reaches '
          'On the Way to Pick Up, In Transit, Ready for Pickup, '
          'or Delivered status. '
          'Limits: 2 SMS per order, 5 per phone number per day. '
          'Staff can also send manual SMS from the order detail '
          '(subject to limits).',
          style: TextStyle(
              fontSize: 12, color: AppColors.text2, height: 1.5),
        ),
      ),
    ]),
  );

  Widget _networkInfoNote() => Container(
    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
    decoration: BoxDecoration(
      color: AppColors.accent.withValues(alpha: 0.07),
      border: Border.all(color: AppColors.accent.withValues(alpha: 0.25)),
      borderRadius: BorderRadius.circular(10),
    ),
    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Icon(Icons.info_outline_rounded, size: 16, color: AppColors.accent),
      const SizedBox(width: 10),
      Expanded(
        child: Text(
          'Delivers to Globe and DITO numbers. '
          'Smart, TNT, and Sun need a registered Sender ID.',
          style: TextStyle(fontSize: 12, color: AppColors.text2, height: 1.5),
        ),
      ),
    ]),
  );

  Widget _websiteLinkCard() {
    final toggle = Row(children: [
      Expanded(child: Column(
          crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('Include website link',
            style: TextStyle(
                color: _linksAllowed ? AppColors.text : AppColors.muted,
                fontWeight: FontWeight.w600,
                fontSize: 14)),
        const SizedBox(height: 4),
        Text(
          'Appends "Track it here: <url>" instead of the default reminder.',
          style: TextStyle(color: AppColors.muted, fontSize: 12),
        ),
      ])),
      Switch(
        value: _linksEnabled && _linksAllowed,
        activeThumbColor: AppColors.accent,
        onChanged: _linksAllowed
            ? (v) {
                setState(() => _linksEnabled = v);
                _markDirty();
              }
            : null,
      ),
    ]);

    return _card(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        _linksAllowed
            ? toggle
            : Tooltip(
                message: 'Links require a registered Sender ID. '
                    'Change the Sender ID from "Unisoft" to enable.',
                child: toggle,
              ),
        if (_linksEnabled && _linksAllowed) ...[
          const SizedBox(height: 12),
          _fieldLabel('Website URL'),
          const SizedBox(height: 8),
          TextField(
            controller: _siteUrlCtrl,
            style: TextStyle(fontSize: 13, color: AppColors.text),
            decoration: _inputDec(hint: 'aqualink-ph.com'),
            onChanged: (_) => _markDirty(),
          ),
          const SizedBox(height: 6),
          Text(
            'No "https://" — just the domain. '
            'Included verbatim in every outgoing SMS.',
            style: TextStyle(fontSize: 11, color: AppColors.muted),
          ),
        ],
      ]),
    );
  }

  Widget _card({required Widget child}) => Container(
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: AppColors.surface,
      border: Border.all(color: AppColors.border),
      borderRadius: BorderRadius.circular(10),
    ),
    child: child,
  );

  Widget _sectionLabel(String label) => Text(
    label.toUpperCase(),
    style: TextStyle(
        fontSize: 10,
        color: AppColors.muted,
        fontWeight: FontWeight.w600,
        letterSpacing: 1.2),
  );

  Widget _fieldLabel(String label) => Text(
    label,
    style: TextStyle(
        fontSize: 12, color: AppColors.text2, fontWeight: FontWeight.w600),
  );

  InputDecoration _inputDec({required String hint}) => InputDecoration(
    hintText: hint,
    hintStyle: TextStyle(fontSize: 12, color: AppColors.muted),
    filled: true,
    fillColor: AppColors.surface2,
    isDense: true,
    contentPadding:
        const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
    border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: BorderSide(color: AppColors.border)),
    enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: BorderSide(color: AppColors.border)),
    focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: BorderSide(color: AppColors.accent, width: 1.5)),
  );
}
