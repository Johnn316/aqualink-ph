import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_application_1/core/constants/app_colors.dart';
import 'package:flutter_application_1/core/constants/app_text_styles.dart';
import 'package:flutter_application_1/core/services/auth_service.dart';
import 'package:flutter_application_1/core/services/firestore_service.dart';
import 'package:flutter_application_1/core/widgets/pagination_bar.dart';
import 'package:flutter_application_1/features/expenses/models/expense_model.dart';

class ExpensesScreen extends StatefulWidget {
  const ExpensesScreen({super.key});
  @override
  State<ExpensesScreen> createState() => _ExpensesScreenState();
}

class _ExpensesScreenState extends State<ExpensesScreen> {
  // Month navigation
  DateTime _month = DateTime.now();
  late Stream<QuerySnapshot> _expenseStream;

  // Previous month total for vs-last-month chip
  double? _prevMonthTotal;

  // Fallback expenses: docs where 'date' is null, shown via createdAt
  List<ExpenseModel> _fallbackExpenses = [];

  // Filter + pagination
  String? _filterCategory;
  int _currentPage = 1;
  int _pageSize    = 25;
  final ScrollController _pageScrollCtrl = ScrollController();

  @override
  void initState() {
    super.initState();
    themeNotifier.addListener(_onTheme);
    _expenseStream = FirestoreService.streamExpensesByMonth(_month);
    _loadPrevMonthTotal();
    _loadFallbackExpenses();
  }

  @override
  void dispose() {
    themeNotifier.removeListener(_onTheme);
    _pageScrollCtrl.dispose();
    super.dispose();
  }

  void _onTheme() => setState(() {});

  bool get _atCurrentMonth {
    final now = DateTime.now();
    return _month.year == now.year && _month.month == now.month;
  }

  void _prevMonth() {
    final m = DateTime(_month.year, _month.month - 1);
    setState(() {
      _month          = m;
      _expenseStream  = FirestoreService.streamExpensesByMonth(m);
      _filterCategory = null;
    });
    _resetPage();
    _loadPrevMonthTotal();
    _loadFallbackExpenses();
  }

  void _nextMonth() {
    if (_atCurrentMonth) return;
    final m = DateTime(_month.year, _month.month + 1);
    setState(() {
      _month          = m;
      _expenseStream  = FirestoreService.streamExpensesByMonth(m);
      _filterCategory = null;
    });
    _resetPage();
    _loadPrevMonthTotal();
    _loadFallbackExpenses();
  }

  void _resetPage() {
    setState(() => _currentPage = 1);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_pageScrollCtrl.hasClients) {
        _pageScrollCtrl.animateTo(0,
            duration: const Duration(milliseconds: 200), curve: Curves.easeOut);
      }
    });
  }

  Future<void> _loadPrevMonthTotal() async {
    final prev  = DateTime(_month.year, _month.month - 1);
    final start = Timestamp.fromDate(DateTime(prev.year, prev.month, 1));
    final end   = Timestamp.fromDate(DateTime(prev.year, prev.month + 1, 1));
    try {
      final snap = await FirestoreService.expenses
          .where('date', isGreaterThanOrEqualTo: start)
          .where('date', isLessThan: end)
          .get();
      final total = snap.docs.fold(0.0, (s, d) {
        final data = d.data() as Map<String, dynamic>;
        return s + ((data['amount'] as num?)?.toDouble() ?? 0.0);
      });
      if (mounted) setState(() => _prevMonthTotal = total);
    } catch (_) {
      if (mounted) setState(() => _prevMonthTotal = null);
    }
  }

  Future<void> _loadFallbackExpenses() async {
    final start = DateTime(_month.year, _month.month, 1);
    final end   = DateTime(_month.year, _month.month + 1, 1);
    try {
      final snap = await FirestoreService.expenses
          .where('date', isNull: true)
          .get();
      final list = snap.docs
          .map((d) => ExpenseModel.fromMap(
              d.id, d.data() as Map<String, dynamic>))
          .where((e) {
            final ca = e.createdAt;
            return ca != null && !ca.isBefore(start) && ca.isBefore(end);
          })
          .toList();
      if (mounted) setState(() => _fallbackExpenses = list);
    } catch (_) {
      if (mounted) setState(() => _fallbackExpenses = []);
    }
  }

  void _showMonthPicker(BuildContext ctx) {
    final now      = DateTime.now();
    final earliest = DateTime(now.year - 3, 1);
    final ceiling  = DateTime(now.year, now.month);
    const abbr     = ['Jan','Feb','Mar','Apr','May','Jun',
                      'Jul','Aug','Sep','Oct','Nov','Dec'];

    showDialog(
      context: ctx,
      builder: (_) => Dialog(
        backgroundColor: AppColors.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 12),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 300),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                Text('Jump to Month',
                    style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700,
                        color: AppColors.text)),
                IconButton(
                  icon: Icon(Icons.close, size: 16, color: AppColors.muted),
                  onPressed: () => Navigator.pop(ctx),
                  style: IconButton.styleFrom(
                    minimumSize: const Size(28, 28),
                    fixedSize: const Size(28, 28),
                    padding: EdgeInsets.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                ),
              ]),
              const SizedBox(height: 12),
              ...List.generate(ceiling.year - earliest.year + 1, (yi) {
                final year   = earliest.year + yi;
                final mStart = year == earliest.year ? earliest.month : 1;
                final mEnd   = year == ceiling.year  ? ceiling.month  : 12;
                return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Text('$year', style: TextStyle(
                        fontSize: 10, color: AppColors.muted,
                        fontWeight: FontWeight.w600, letterSpacing: 0.5)),
                  ),
                  Wrap(spacing: 6, runSpacing: 6,
                      children: List.generate(mEnd - mStart + 1, (mi) {
                    final m   = mStart + mi;
                    final sel = _month.year == year && _month.month == m;
                    return GestureDetector(
                      onTap: () {
                        final newMonth = DateTime(year, m);
                        Navigator.pop(ctx);
                        setState(() {
                          _month          = newMonth;
                          _expenseStream  = FirestoreService.streamExpensesByMonth(newMonth);
                          _filterCategory = null;
                        });
                        _resetPage();
                        _loadPrevMonthTotal();
                        _loadFallbackExpenses();
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                        decoration: BoxDecoration(
                          color: sel ? AppColors.accent : AppColors.surface2,
                          border: Border.all(color: sel ? AppColors.accent : AppColors.border),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(abbr[m - 1], style: TextStyle(
                            fontSize: 12,
                            color: sel ? Colors.white : AppColors.text2,
                            fontWeight: sel ? FontWeight.w600 : FontWeight.normal)),
                      ),
                    );
                  })),
                  const SizedBox(height: 10),
                ]);
              }),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: Text('Cancel',
                      style: TextStyle(color: AppColors.muted, fontSize: 12)),
                ),
              ),
            ]),
          ),
        ),
      ),
    );
  }

  void _showAddEditDialog([ExpenseModel? expense]) {
    showDialog(
      context: context,
      builder: (_) => _AddEditDialog(month: _month, expense: expense),
    );
  }

  Future<void> _confirmDelete(ExpenseModel e) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (_) => Dialog(
        backgroundColor: AppColors.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 400),
            child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
              Text('Delete Expense?', style: TextStyle(
                  fontSize: 16, fontWeight: FontWeight.w700,
                  color: AppColors.text)),
              const SizedBox(height: 10),
              Text(
                'Delete ₱${e.amount.toStringAsFixed(2)} — ${e.category}? '
                'This cannot be undone.',
                style: TextStyle(fontSize: 13, color: AppColors.text2),
              ),
              const SizedBox(height: 24),
              Row(mainAxisAlignment: MainAxisAlignment.end, children: [
                TextButton(
                  onPressed: () => Navigator.pop(context, false),
                  child: Text('Cancel',
                      style: TextStyle(color: AppColors.muted)),
                ),
                const SizedBox(width: 8),
                ElevatedButton(
                  onPressed: () => Navigator.pop(context, true),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.danger,
                    foregroundColor: Colors.white,
                    elevation: 0,
                    shape: const StadiumBorder(),
                    padding: const EdgeInsets.symmetric(
                        horizontal: 20, vertical: 10),
                  ),
                  child: const Text('Delete',
                      style: TextStyle(fontWeight: FontWeight.w600)),
                ),
              ]),
            ]),
          ),
        ),
      ),
    );
    if (confirmed == true && e.id != null) {
      await FirestoreService.deleteExpense(e.id!);
    }
  }

  // ── Build ─────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final isPhone = MediaQuery.sizeOf(context).width < 600;
    return Container(
      color: AppColors.bg,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 0),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          // Page header
          if (isPhone) ...[
            Text('Expense Tracking', style: AppTextStyles.pageTitle),
            const SizedBox(height: 2),
            Text('Record business expenses to calculate accurate net profit.',
                style: TextStyle(fontSize: 12, color: AppColors.muted)),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              height: 44,
              child: ElevatedButton.icon(
                icon: const Icon(Icons.add_rounded, size: 16),
                label: const Text('Add Expense',
                    style: TextStyle(
                        fontWeight: FontWeight.w600, fontSize: 13)),
                onPressed: () => _showAddEditDialog(),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.accent,
                  foregroundColor: Colors.white,
                  shape: const StadiumBorder(),
                ),
              ),
            ),
          ] else
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                  Text('Expense Tracking', style: AppTextStyles.pageTitle),
                  const SizedBox(height: 2),
                  Text(
                    'Record business expenses to calculate accurate net profit.',
                    style: TextStyle(fontSize: 12, color: AppColors.muted),
                  ),
                ]),
              ),
              const SizedBox(width: 16),
              ElevatedButton.icon(
                icon: const Icon(Icons.add_rounded, size: 16),
                label: const Text('Add Expense',
                    style: TextStyle(
                        fontWeight: FontWeight.w600, fontSize: 13)),
                onPressed: () => _showAddEditDialog(),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.accent,
                  foregroundColor: Colors.white,
                  shape: const StadiumBorder(),
                  padding: const EdgeInsets.symmetric(
                      horizontal: 20, vertical: 10),
                ),
              ),
            ]),
          const SizedBox(height: 20),

          // Main panel
          Expanded(
            child: StreamBuilder<QuerySnapshot>(
              stream: _expenseStream,
              builder: (context, snap) {
                if (snap.hasError) return _errorState();

                final streamIds = (snap.data?.docs ?? [])
                    .map((d) => d.id)
                    .toSet();
                final allExpenses = [
                  ...(snap.data?.docs ?? []).map((d) => ExpenseModel.fromMap(
                      d.id, d.data() as Map<String, dynamic>)),
                  ..._fallbackExpenses.where((e) => !streamIds.contains(e.id)),
                ];

                final presentCats = kExpenseCategories
                    .where((c) => allExpenses.any((e) => e.category == c))
                    .toList();

                final filtered = _filterCategory == null
                    ? allExpenses
                    : allExpenses
                        .where((e) => e.category == _filterCategory)
                        .toList();

                final totalAmt  = allExpenses.fold(0.0, (s, e) => s + e.amount);
                final topCat    = _topCategory(allExpenses);
                final totalPgs  = (filtered.length / _pageSize)
                    .ceil()
                    .clamp(1, 999999);
                final page      = _currentPage.clamp(1, totalPgs);
                final visible   = filtered
                    .skip((page - 1) * _pageSize)
                    .take(_pageSize)
                    .toList();
                final isLoading =
                    snap.connectionState == ConnectionState.waiting;

                return _panel(
                  allExpenses: allExpenses,
                  filtered:    filtered,
                  visible:     visible,
                  presentCats: presentCats,
                  totalAmt:    totalAmt,
                  topCat:      topCat,
                  isLoading:   isLoading,
                );
              },
            ),
          ),
        ]),
      ),
    );
  }

  String? _topCategory(List<ExpenseModel> expenses) {
    if (expenses.isEmpty) return null;
    final totals = <String, double>{};
    for (final e in expenses) {
      totals[e.category] = (totals[e.category] ?? 0) + e.amount;
    }
    return totals.entries.reduce((a, b) => a.value >= b.value ? a : b).key;
  }

  // ── Main panel ────────────────────────────────────────────────────────────

  Widget _panel({
    required List<ExpenseModel> allExpenses,
    required List<ExpenseModel> filtered,
    required List<ExpenseModel> visible,
    required List<String>      presentCats,
    required double            totalAmt,
    required String?           topCat,
    required bool              isLoading,
  }) {
    const monthNames = [
      'January','February','March','April','May','June',
      'July','August','September','October','November','December',
    ];
    final monthLabel = '${monthNames[_month.month - 1]} ${_month.year}';

    // vs last month comparison
    String? vsLabel;
    Color?  vsColor;
    if (_prevMonthTotal != null) {
      if (_prevMonthTotal! > 0) {
        final pct = (totalAmt - _prevMonthTotal!) / _prevMonthTotal! * 100;
        vsLabel = pct >= 0
            ? '+${pct.toStringAsFixed(1)}%'
            : '${pct.toStringAsFixed(1)}%';
        vsColor = pct >= 0 ? AppColors.danger : AppColors.accent2;
      } else if (_prevMonthTotal! == 0 && totalAmt > 0) {
        vsLabel = 'New';
        vsColor = AppColors.muted;
      }
    }

    // Category breakdown amounts
    final catAmounts = <String, double>{};
    for (final e in allExpenses) {
      catAmounts[e.category] = (catAmounts[e.category] ?? 0) + e.amount;
    }

    return Container(
      decoration: BoxDecoration(
        color: AppColors.surface,
        border: Border.all(color: AppColors.border),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [

        // ── Header: title + month nav ───────────────────────────────────────
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 14, 14, 14),
          child: Row(children: [
            Text('Expenses', style: AppTextStyles.cardTitle),
            const Spacer(),
            _NavArrow(
              icon: Icons.chevron_left_rounded,
              disabled: false,
              onTap: _prevMonth,
            ),
            const SizedBox(width: 6),
            MouseRegion(
              cursor: SystemMouseCursors.click,
              child: GestureDetector(
                onTap: () => _showMonthPicker(context),
                child: Container(
                  height: 44,
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  decoration: BoxDecoration(
                    color: AppColors.surface2,
                    border: Border.all(color: AppColors.border),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    Icon(Icons.calendar_month_rounded,
                        size: 16, color: AppColors.muted),
                    const SizedBox(width: 6),
                    Text(monthLabel,
                        style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: AppColors.text)),
                    const SizedBox(width: 4),
                    Icon(Icons.expand_more_rounded,
                        size: 20, color: AppColors.muted),
                  ]),
                ),
              ),
            ),
            const SizedBox(width: 6),
            _NavArrow(
              icon: Icons.chevron_right_rounded,
              disabled: _atCurrentMonth,
              onTap: _atCurrentMonth ? null : _nextMonth,
            ),
          ]),
        ),

        // ── Summary stat chips ──────────────────────────────────────────────
        if (!isLoading)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 0),
            child: Wrap(spacing: 8, runSpacing: 8, children: [
              _statChip('Total', '₱${_fmtAmt(totalAmt)}', AppColors.text),
              _statChip('Entries', '${allExpenses.length}', AppColors.text),
              if (topCat != null)
                _statChip('Top Category', topCat, _categoryColor(topCat)),
              if (vsLabel != null && vsColor != null)
                _statChip('vs Last Month', vsLabel, vsColor),
            ]),
          ),

        // ── Category stacked bar ────────────────────────────────────────────
        if (!isLoading && allExpenses.isNotEmpty) ...[
          const SizedBox(height: 14),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 0),
            child: _categoryBar(catAmounts),
          ),
        ],

        const SizedBox(height: 12),

        // ── Category filter chips ───────────────────────────────────────────
        if (!isLoading && presentCats.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
            child: _filterChips(presentCats),
          ),

        Divider(color: AppColors.border, height: 1),

        // ── Body ────────────────────────────────────────────────────────────
        Expanded(
          child: isLoading
              ? const Center(child: CircularProgressIndicator())
              : allExpenses.isEmpty
                  ? _emptyState(monthLabel)
                  : LayoutBuilder(builder: (_, c) {
                      if (c.maxWidth < 640) {
                        return _cardScrollView(visible, filtered.length);
                      }
                      return _tableView(visible, filtered.length, c.maxWidth);
                    }),
        ),
      ]),
    );
  }

  // ── Summary stat chip ─────────────────────────────────────────────────────

  Widget _statChip(String label, String value, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      decoration: BoxDecoration(
        color: AppColors.surface2,
        border: Border.all(color: AppColors.border),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
        Text(value,
            style: AppTextStyles.heading2.copyWith(color: color)),
        const SizedBox(height: 2),
        Text(label,
            style: AppTextStyles.labelMd.copyWith(color: AppColors.muted)),
      ]),
    );
  }

  // ── Category stacked bar ──────────────────────────────────────────────────

  Widget _categoryBar(Map<String, double> catAmounts) {
    final total   = catAmounts.values.fold(0.0, (a, b) => a + b);
    final present = kExpenseCategories
        .where((c) => (catAmounts[c] ?? 0) > 0)
        .toList();
    if (present.isEmpty) return const SizedBox.shrink();

    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text('BREAKDOWN BY CATEGORY', style: TextStyle(
          fontSize: 10,
          color: AppColors.muted,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.5)),
      const SizedBox(height: 6),
      ClipRRect(
        borderRadius: BorderRadius.circular(4),
        child: Row(children: [
          for (final cat in present)
            Flexible(
              flex: ((catAmounts[cat]! / total) * 1000).round(),
              child: Container(
                  height: 8, color: _categoryColor(cat)),
            ),
        ]),
      ),
      const SizedBox(height: 6),
      Wrap(spacing: 10, runSpacing: 4, children: [
        for (final cat in present)
          Row(mainAxisSize: MainAxisSize.min, children: [
            Container(
              width: 8, height: 8,
              decoration: BoxDecoration(
                color: _categoryColor(cat),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            const SizedBox(width: 4),
            Text('$cat (₱${_fmtAmt(catAmounts[cat] ?? 0.0)})',
                style: TextStyle(fontSize: 11, color: AppColors.text2)),
          ]),
      ]),
    ]);
  }

  // ── Category filter chips ─────────────────────────────────────────────────

  Widget _filterChips(List<String> presentCats) {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(children: [
        _filterChip('All', _filterCategory == null, () {
          setState(() { _filterCategory = null; _currentPage = 1; });
        }),
        ...presentCats.map((cat) => Padding(
          padding: const EdgeInsets.only(left: 6),
          child: _filterChip(cat, _filterCategory == cat, () {
            setState(() {
              _filterCategory = _filterCategory == cat ? null : cat;
              _currentPage    = 1;
            });
          }),
        )),
      ]),
    );
  }

  Widget _filterChip(String label, bool selected, VoidCallback onTap) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: selected ? AppColors.accent : AppColors.surface2,
          border: Border.all(
              color: selected ? AppColors.accent : AppColors.border),
          borderRadius: BorderRadius.circular(20),
        ),
        child: Text(label,
            style: TextStyle(
                fontSize: 12,
                color: selected ? Colors.white : AppColors.text2,
                fontWeight: FontWeight.w500)),
      ),
    );
  }

  // ── Card view (phone / narrow) ────────────────────────────────────────────

  Widget _cardScrollView(List<ExpenseModel> visible, int total) {
    return CustomScrollView(
      controller: _pageScrollCtrl,
      slivers: [
        SliverList.builder(
          itemCount: visible.length,
          itemBuilder: (ctx, i) {
            final e = visible[i];
            return Container(
              margin: const EdgeInsets.fromLTRB(10, 6, 10, 0),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: AppColors.surface,
                border: Border.all(color: AppColors.border),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                Expanded(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                    Text(
                      e.description.isNotEmpty
                          ? e.description
                          : e.category,
                      style: TextStyle(
                          fontSize: 13,
                          color: AppColors.text,
                          fontWeight: FontWeight.w600),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 5),
                    Row(children: [
                      _catChip(e.category),
                      if (_isAutoExpense(e)) ...[
                        const SizedBox(width: 4),
                        _autoChip(),
                      ],
                      const SizedBox(width: 8),
                      Text(_fmtDateShort(e.date),
                          style: TextStyle(
                              fontSize: 11,
                              color: AppColors.muted,
                              fontFeatures: const [FontFeature('tnum')])),
                    ]),
                  ]),
                ),
                const SizedBox(width: 12),
                Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                  Text('₱${_fmtAmt(e.amount)}',
                      style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                          color: AppColors.text,
                          fontFeatures: const [FontFeature('tnum')])),
                  const SizedBox(height: 8),
                  Row(mainAxisSize: MainAxisSize.min, children: [
                    GestureDetector(
                      onTap: () => _showAddEditDialog(e),
                      child: Container(
                        width: 32, height: 32,
                        decoration: BoxDecoration(
                          color: AppColors.surface2,
                          border: Border.all(color: AppColors.border),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Icon(Icons.edit_outlined,
                            size: 14, color: AppColors.text2),
                      ),
                    ),
                    const SizedBox(width: 6),
                    GestureDetector(
                      onTap: () => _confirmDelete(e),
                      child: Container(
                        width: 32, height: 32,
                        decoration: BoxDecoration(
                          color: AppColors.danger.withValues(alpha: 0.08),
                          border: Border.all(
                              color: AppColors.danger.withValues(
                                  alpha: 0.35)),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Icon(Icons.delete_outline,
                            size: 14, color: AppColors.danger),
                      ),
                    ),
                  ]),
                ]),
              ]),
            );
          },
        ),
        SliverToBoxAdapter(child: _buildPaginationBar(total)),
      ],
    );
  }

  // ── Table view (desktop / wide) ───────────────────────────────────────────

  Widget _tableView(
      List<ExpenseModel> visible, int total, double availWidth) {
    const hPad = 16.0;
    final cols  = _ExpenseCols.from(availWidth - hPad * 2);

    return Column(children: [
      _tableHeader(cols, hPad),
      Container(height: 1, color: AppColors.border),
      Expanded(
        child: CustomScrollView(
          controller: _pageScrollCtrl,
          slivers: [
            SliverList.builder(
              itemCount: visible.length,
              itemBuilder: (ctx, i) =>
                  _tableRow(visible[i], i.isOdd, cols, hPad),
            ),
            SliverToBoxAdapter(child: _buildPaginationBar(total)),
          ],
        ),
      ),
    ]);
  }

  Widget _tableHeader(_ExpenseCols w, double hPad) {
    return Container(
      color: AppColors.surface2,
      padding: EdgeInsets.symmetric(horizontal: hPad, vertical: 10),
      child: Row(children: [
        SizedBox(width: w.date,
            child: Text('DATE',        style: _hdrStyle())),
        SizedBox(width: w.cat,
            child: Text('CATEGORY',    style: _hdrStyle())),
        SizedBox(width: w.desc,
            child: Text('DESCRIPTION', style: _hdrStyle())),
        SizedBox(width: w.amount,
            child: Text('AMOUNT',      style: _hdrStyle(),
                textAlign: TextAlign.right)),
        SizedBox(width: w.action, child: const SizedBox()),
      ]),
    );
  }

  Widget _tableRow(
      ExpenseModel e, bool odd, _ExpenseCols w, double hPad) {
    return _HoverRow(
      odd: odd,
      height: 52,
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: hPad),
        child: Row(children: [
          SizedBox(
            width: w.date,
            child: Text(_fmtDateShort(e.date),
                style: TextStyle(
                    fontSize: 13,
                    color: AppColors.text2,
                    fontFeatures: const [FontFeature('tnum')])),
          ),
          SizedBox(width: w.cat, child: _catChip(e.category)),
          SizedBox(
            width: w.desc,
            child: Row(children: [
              Expanded(
                child: Text(
                  e.description.isNotEmpty ? e.description : '—',
                  style: TextStyle(fontSize: 14, color: AppColors.text),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (_isAutoExpense(e)) ...[
                const SizedBox(width: 6),
                _autoChip(),
              ],
            ]),
          ),
          SizedBox(
            width: w.amount,
            child: Text('₱${_fmtAmt(e.amount)}',
                style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: AppColors.text,
                    fontFeatures: const [FontFeature('tnum')]),
                textAlign: TextAlign.right),
          ),
          SizedBox(
            width: w.action,
            child: Align(
              alignment: Alignment.centerRight,
              child: PopupMenuButton<String>(
                icon: Icon(Icons.more_vert_rounded,
                    size: 18, color: AppColors.text2),
                color: AppColors.surface,
                itemBuilder: (_) => [
                  PopupMenuItem(
                    value: 'edit',
                    child: Row(children: [
                      Icon(Icons.edit_outlined,
                          size: 14, color: AppColors.text2),
                      const SizedBox(width: 8),
                      Text('Edit',
                          style: TextStyle(
                              fontSize: 13, color: AppColors.text)),
                    ]),
                  ),
                  PopupMenuItem(
                    value: 'delete',
                    child: Row(children: [
                      Icon(Icons.delete_outline,
                          size: 14, color: AppColors.danger),
                      const SizedBox(width: 8),
                      Text('Delete',
                          style: TextStyle(
                              fontSize: 13, color: AppColors.danger)),
                    ]),
                  ),
                ],
                onSelected: (v) {
                  if (v == 'edit')   _showAddEditDialog(e);
                  if (v == 'delete') _confirmDelete(e);
                },
              ),
            ),
          ),
        ]),
      ),
    );
  }

  TextStyle _hdrStyle() => TextStyle(
      fontSize: 10,
      color: AppColors.muted,
      fontWeight: FontWeight.w600,
      letterSpacing: 0.5);

  // ── Pagination bar ────────────────────────────────────────────────────────

  Widget _buildPaginationBar(int total) => PaginationBar(
    currentPage: _currentPage.clamp(
        1, (total / _pageSize).ceil().clamp(1, 999999)),
    totalItems:        total,
    pageSize:          _pageSize,
    onPageChanged:     (p) {
      setState(() => _currentPage = p);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_pageScrollCtrl.hasClients) {
          _pageScrollCtrl.animateTo(0,
              duration: const Duration(milliseconds: 200),
              curve: Curves.easeOut);
        }
      });
    },
    onPageSizeChanged: (s) =>
        setState(() { _pageSize = s; _currentPage = 1; }),
  );

  // ── Category chip ─────────────────────────────────────────────────────────

  Widget _catChip(String category) {
    final color = _categoryColor(category);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.10),
        border: Border.all(color: color.withValues(alpha: 0.35)),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(category,
          style: TextStyle(
              fontSize: 10, color: color, fontWeight: FontWeight.w600)),
    );
  }

  // ── Empty / error states ──────────────────────────────────────────────────

  Widget _emptyState(String monthLabel) => Padding(
    padding: const EdgeInsets.all(40),
    child: Center(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Icon(Icons.receipt_long_outlined,
            size: 40, color: AppColors.muted),
        const SizedBox(height: 10),
        Text('No expenses recorded for $monthLabel.',
            style: TextStyle(fontSize: 13, color: AppColors.muted)),
        const SizedBox(height: 8),
        ElevatedButton.icon(
          icon: const Icon(Icons.add_rounded, size: 14),
          label: const Text('Add Expense',
              style: TextStyle(fontSize: 12)),
          onPressed: () => _showAddEditDialog(),
          style: ElevatedButton.styleFrom(
            backgroundColor: AppColors.accent,
            foregroundColor: Colors.white,
            shape: const StadiumBorder(),
            padding: const EdgeInsets.symmetric(
                horizontal: 16, vertical: 8),
          ),
        ),
      ]),
    ),
  );

  Widget _errorState() => Container(
    margin: const EdgeInsets.all(20),
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: AppColors.danger.withValues(alpha: 0.06),
      border: Border.all(color: AppColors.danger.withValues(alpha: 0.3)),
      borderRadius: BorderRadius.circular(8),
    ),
    child: Row(children: [
      Icon(Icons.cloud_off_outlined, size: 20, color: AppColors.danger),
      const SizedBox(width: 12),
      Text('Could not load expenses.',
          style: TextStyle(color: AppColors.text)),
    ]),
  );

  // ── Helpers ───────────────────────────────────────────────────────────────

  bool _isAutoExpense(ExpenseModel e) => e.description.startsWith('Restock:');

  Widget _autoChip() => Container(
    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
    decoration: BoxDecoration(
      color: AppColors.warn.withValues(alpha: 0.12),
      border: Border.all(color: AppColors.warn.withValues(alpha: 0.40)),
      borderRadius: BorderRadius.circular(4),
    ),
    child: Text('Auto', style: TextStyle(
        fontSize: 9, color: AppColors.warn, fontWeight: FontWeight.w700,
        letterSpacing: 0.3)),
  );

  Color _categoryColor(String cat) => switch (cat) {
    'Supplies'    => AppColors.accent,
    'Utilities'   => AppColors.warn,
    'Maintenance' => AppColors.accent2,
    'Labor'       => AppColors.danger,
    'Rent'        => AppColors.text2,
    _             => AppColors.muted,
  };

  String _fmtDateShort(DateTime dt) {
    const m = ['Jan','Feb','Mar','Apr','May','Jun',
               'Jul','Aug','Sep','Oct','Nov','Dec'];
    return '${m[dt.month - 1]} ${dt.day}';
  }

  String _fmtAmt(double v) {
    final parts   = v.toStringAsFixed(2).split('.');
    final intPart = parts[0];
    final buf     = StringBuffer();
    for (int i = 0; i < intPart.length; i++) {
      if (i > 0 && (intPart.length - i) % 3 == 0) buf.write(',');
      buf.write(intPart[i]);
    }
    return '$buf.${parts[1]}';
  }
}

// ── Add / Edit dialog ──────────────────────────────────────────────────────

class _AddEditDialog extends StatefulWidget {
  const _AddEditDialog({required this.month, this.expense});
  final DateTime      month;
  final ExpenseModel? expense;

  @override
  State<_AddEditDialog> createState() => _AddEditDialogState();
}

class _AddEditDialogState extends State<_AddEditDialog> {
  late final TextEditingController _descCtrl;
  late final TextEditingController _amtCtrl;
  late String   _category;
  late DateTime _date;
  bool    _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final e   = widget.expense;
    _descCtrl = TextEditingController(text: e?.description ?? '');
    _amtCtrl  = TextEditingController(
        text: e != null ? e.amount.toStringAsFixed(2) : '');
    _category = e?.category ?? kExpenseCategories.first;
    _date     = e?.date ?? _defaultDate();
  }

  DateTime _defaultDate() {
    final now = DateTime.now();
    if (now.year == widget.month.year && now.month == widget.month.month) {
      return DateTime(now.year, now.month, now.day);
    }
    return DateTime(widget.month.year, widget.month.month, 1);
  }

  @override
  void dispose() {
    _descCtrl.dispose();
    _amtCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: DateTime(2020),
      lastDate: DateTime.now(),
    );
    if (picked != null && mounted) setState(() => _date = picked);
  }

  Future<void> _save() async {
    setState(() => _error = null);

    final desc = _descCtrl.text.trim();
    if (desc.isEmpty) {
      setState(() => _error = 'Description is required.');
      return;
    }
    if (desc.length > 200) {
      setState(() => _error = 'Description must be 200 characters or fewer.');
      return;
    }
    final amt = double.tryParse(_amtCtrl.text.trim());
    if (amt == null || amt <= 0) {
      setState(() => _error = 'Enter a valid amount greater than zero.');
      return;
    }

    setState(() => _saving = true);
    try {
      final uid  = AuthService.currentUser?.uid ?? '';
      final base = {
        'description': desc,
        'category':    _category,
        'amount':      amt,
        'date':
            Timestamp.fromDate(DateTime(_date.year, _date.month, _date.day)),
      };
      if (widget.expense?.id != null) {
        await FirestoreService.updateExpense(widget.expense!.id!, base);
      } else {
        await FirestoreService.addExpense({...base, 'createdBy': uid});
      }
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) {
        setState(() { _error = 'Failed to save: $e'; _saving = false; });
      }
    }
  }

  String _fmtDate(DateTime dt) {
    const months = ['Jan','Feb','Mar','Apr','May','Jun',
                    'Jul','Aug','Sep','Oct','Nov','Dec'];
    return '${months[dt.month - 1]} ${dt.day}, ${dt.year}';
  }

  @override
  Widget build(BuildContext context) {
    final isEdit = widget.expense != null;
    return Dialog(
      backgroundColor: AppColors.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
            // Title row
            Row(children: [
              Text(isEdit ? 'Edit Expense' : 'Add Expense',
                  style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                      color: AppColors.text)),
              const Spacer(),
              IconButton(
                icon: Icon(Icons.close, size: 18, color: AppColors.muted),
                onPressed: () => Navigator.pop(context),
                style: IconButton.styleFrom(
                  minimumSize: const Size(32, 32),
                  fixedSize: const Size(32, 32),
                  padding: EdgeInsets.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
              ),
            ]),
            const SizedBox(height: 20),

            // Description
            _label('Description *'),
            const SizedBox(height: 4),
            TextField(
              controller: _descCtrl,
              maxLines: 2,
              style: TextStyle(fontSize: 13, color: AppColors.text),
              decoration: _inputDeco('e.g. Monthly electricity bill'),
              onChanged: (_) {
                if (_error != null) setState(() => _error = null);
              },
            ),
            const SizedBox(height: 12),

            // Category + Amount
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                _label('Category'),
                const SizedBox(height: 4),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  decoration: BoxDecoration(
                    color: AppColors.surface2,
                    border: Border.all(color: AppColors.border),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: DropdownButton<String>(
                    value: _category,
                    isExpanded: true,
                    underline: const SizedBox(),
                    dropdownColor: AppColors.surface,
                    style: TextStyle(fontSize: 13, color: AppColors.text),
                    items: kExpenseCategories.map((c) =>
                        DropdownMenuItem(
                          value: c,
                          child: Text(c,
                              style: TextStyle(color: AppColors.text)),
                        )).toList(),
                    onChanged: (v) {
                      if (v != null) setState(() => _category = v);
                    },
                  ),
                ),
              ])),
              const SizedBox(width: 12),
              Expanded(child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                _label('Amount (₱) *'),
                const SizedBox(height: 4),
                TextField(
                  controller: _amtCtrl,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  inputFormatters: [
                    FilteringTextInputFormatter.allow(
                        RegExp(r'^\d*\.?\d{0,2}')),
                  ],
                  style: TextStyle(fontSize: 13, color: AppColors.text),
                  decoration: _inputDeco('0.00'),
                  onChanged: (_) {
                    if (_error != null) setState(() => _error = null);
                  },
                ),
              ])),
            ]),
            const SizedBox(height: 12),

            // Date picker
            _label('Date'),
            const SizedBox(height: 4),
            GestureDetector(
              onTap: _pickDate,
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(
                    horizontal: 12, vertical: 11),
                decoration: BoxDecoration(
                  color: AppColors.surface2,
                  border: Border.all(color: AppColors.border),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Row(children: [
                  Icon(Icons.calendar_today_outlined,
                      size: 14, color: AppColors.muted),
                  const SizedBox(width: 8),
                  Text(_fmtDate(_date),
                      style: TextStyle(fontSize: 13, color: AppColors.text)),
                  const Spacer(),
                  Text('Change',
                      style: TextStyle(
                          fontSize: 11, color: AppColors.accent)),
                ]),
              ),
            ),

            // Error banner
            if (_error != null) ...[
              const SizedBox(height: 12),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(
                    horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  color: AppColors.danger.withValues(alpha: 0.08),
                  border: Border.all(
                      color: AppColors.danger.withValues(alpha: 0.35)),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(_error!,
                    style: TextStyle(
                        fontSize: 12, color: AppColors.danger)),
              ),
            ],
            const SizedBox(height: 24),

            // Action buttons (pill)
            Row(mainAxisAlignment: MainAxisAlignment.end, children: [
              TextButton(
                onPressed: _saving ? null : () => Navigator.pop(context),
                child:
                    Text('Cancel', style: TextStyle(color: AppColors.muted)),
              ),
              const SizedBox(width: 8),
              ElevatedButton(
                onPressed: _saving ? null : _save,
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.accent,
                  foregroundColor: Colors.white,
                  disabledBackgroundColor:
                      AppColors.accent.withValues(alpha: 0.5),
                  elevation: 0,
                  shape: const StadiumBorder(),
                  padding: const EdgeInsets.symmetric(
                      horizontal: 24, vertical: 12),
                ),
                child: _saving
                    ? const SizedBox(
                        width: 16, height: 16,
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: Colors.white))
                    : Text(isEdit ? 'Save Changes' : 'Add Expense',
                        style: const TextStyle(
                            fontWeight: FontWeight.w600)),
              ),
            ]),
          ]),
        ),
      ),
    );
  }

  Widget _label(String text) => Text(text,
      style: TextStyle(
          fontSize: 11,
          color: AppColors.text2,
          fontWeight: FontWeight.w500));

  InputDecoration _inputDeco(String hint) => InputDecoration(
    hintText: hint,
    hintStyle: TextStyle(fontSize: 12, color: AppColors.muted),
    filled: true,
    fillColor: AppColors.surface2,
    contentPadding:
        const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
    border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(6),
        borderSide: BorderSide(color: AppColors.border)),
    enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(6),
        borderSide: BorderSide(color: AppColors.border)),
    focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(6),
        borderSide: BorderSide(color: AppColors.accent, width: 1.5)),
  );
}

// ── Table column widths ────────────────────────────────────────────────────

class _ExpenseCols {
  final double date, cat, desc, amount, action;
  const _ExpenseCols({
    required this.date,
    required this.cat,
    required this.desc,
    required this.amount,
    required this.action,
  });

  factory _ExpenseCols.from(double w) => _ExpenseCols(
    date:   w * 0.14,
    cat:    w * 0.18,
    desc:   w * 0.40,
    amount: w * 0.16,
    action: w * 0.12,
  );
}

// ── Hover-highlight table row ──────────────────────────────────────────────

class _HoverRow extends StatefulWidget {
  const _HoverRow({
    required this.child,
    required this.height,
    required this.odd,
  });
  final Widget child;
  final double height;
  final bool   odd;

  @override
  State<_HoverRow> createState() => _HoverRowState();
}

class _HoverRowState extends State<_HoverRow> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit:  (_) => setState(() => _hovered = false),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 100),
        height: widget.height,
        decoration: BoxDecoration(
          color: _hovered
              ? AppColors.accent.withValues(alpha: 0.06)
              : widget.odd
                  ? AppColors.surface2.withValues(alpha: 0.35)
                  : Colors.transparent,
          border: Border(
              bottom: BorderSide(
                  color: AppColors.border.withValues(alpha: 0.3))),
        ),
        child: widget.child,
      ),
    );
  }
}

// ── Nav arrow button ──────────────────────────────────────────────────────

class _NavArrow extends StatelessWidget {
  const _NavArrow({
    required this.icon,
    required this.disabled,
    this.onTap,
  });
  final IconData      icon;
  final bool          disabled;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: disabled ? MouseCursor.defer : SystemMouseCursors.click,
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          width: 44, height: 44,
          decoration: BoxDecoration(
            color: AppColors.surface2,
            border: Border.all(
              color: disabled
                  ? AppColors.border.withValues(alpha: 0.5)
                  : AppColors.border,
            ),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Icon(icon, size: 22,
              color: disabled
                  ? AppColors.muted.withValues(alpha: 0.35)
                  : AppColors.text2),
        ),
      ),
    );
  }
}
